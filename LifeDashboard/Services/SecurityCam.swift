import SwiftUI
import AVFoundation
import CoreImage

/// Captures frames from a chosen camera, works out whether anything moved, and writes video
/// clips on request. Off the main actor, like Tap In's PresenceWatcher, since the camera
/// session, CoreImage and the writer don't need to be; it reports back through its callbacks,
/// called on its own queue.
private final class SecurityCamEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                       AVCaptureAudioDataOutputSampleBufferDelegate {
    /// (jpeg, sawMotion) twice a second, called on `queue`.
    var onFrame: ((Data, Bool) -> Void)?
    /// (clip file, seconds) when a clip has been written, or (file, 0) when it failed.
    var onClipFinished: ((URL, Double) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "com.joey.LifeDashboard.securitycam")
    private let context = CIContext()

    private var lastProcessedAt: TimeInterval = 0
    private var lastLiveAt: TimeInterval = 0
    private var previousGrid: [UInt8]?
    private var latestJPEG: Data?
    private var frameNumber = 0
    /// While someone is watching live, pictures are made for every frame (up to 12 a second)
    /// instead of twice a second.
    private var liveUntil: TimeInterval = 0

    // The clip being written, if any.
    private var writer: AVAssetWriter?
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var pendingClip: URL?
    private var clipURL: URL?
    private var clipStartedAt: CMTime = .invalid
    private var clipLastAt: CMTime = .invalid
    private var recordUntil: TimeInterval = 0
    private var recordHardStop: TimeInterval = 0

    func start(deviceID: String, withSound: Bool, completion: @escaping (String?) -> Void) {
        queue.async {
            let failure = self.configure(deviceID: deviceID, withSound: withSound)
            if failure == nil { self.session.startRunning() }
            completion(failure)
        }
    }

    func stop() {
        queue.async {
            self.finishClip()
            self.session.stopRunning()
            self.previousGrid = nil
            self.latestJPEG = nil
        }
    }

    func current(_ completion: @escaping (Data?, Int) -> Void) {
        queue.async { completion(self.latestJPEG, self.frameNumber) }
    }

    func watchLive() {
        queue.async { self.liveUntil = ProcessInfo.processInfo.systemUptime + 3 }
    }

    /// Records into `url` for `seconds` from now (starting a clip, or making the one already
    /// being written run longer, up to 90 seconds in all). Returns through `started` whether
    /// a new clip was begun (false = an existing one was extended).
    func record(to url: URL, seconds: Double, started: @escaping (Bool) -> Void) {
        queue.async {
            let now = ProcessInfo.processInfo.systemUptime
            if self.writer != nil || self.pendingClip != nil {
                self.recordUntil = min(max(self.recordUntil, now + seconds), self.recordHardStop)
                started(false)
                return
            }
            self.pendingClip = url
            self.recordUntil = now + seconds
            self.recordHardStop = now + 90
            started(true)
        }
    }

    /// Makes a running clip go on for at least `seconds` more (within its 90 second limit).
    func extendClip(by seconds: Double) {
        queue.async {
            guard self.writer != nil else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.recordUntil = min(max(self.recordUntil, now + seconds), self.recordHardStop)
        }
    }

    /// Picks the chosen camera, or the system default if none was chosen or it's gone.
    private func configure(deviceID: String, withSound: Bool) -> String? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for input in session.inputs { session.removeInput(input) }
        for existing in session.outputs { session.removeOutput(existing) }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        let devices = discovery.devices
        let chosen = (deviceID.isEmpty ? nil : devices.first { $0.uniqueID == deviceID })
            ?? devices.first
            ?? AVCaptureDevice.default(for: .video)
        guard let device = chosen else { return "No camera was found." }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { return "That camera is busy with something else." }
            session.addInput(input)
        } catch {
            return "Couldn't open the camera: \(error.localizedDescription)"
        }
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return "Couldn't read from that camera." }
        session.addOutput(output)

        // Sound for clips: only when switched on and the microphone is allowed. Without it,
        // clips are silent and everything else works the same.
        if withSound, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
            audioOutput.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        }
        return nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            appendAudio(sampleBuffer)
            return
        }
        appendVideo(sampleBuffer)

        let now = ProcessInfo.processInfo.systemUptime
        let motionDue = now - lastProcessedAt >= 0.5
        let liveDue = now < liveUntil && now - lastLiveAt >= 1.0 / 12
        guard motionDue || liveDue, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        makeJPEG(image, quality: now < liveUntil ? 0.5 : 0.6)
        lastLiveAt = now
        if motionDue {
            lastProcessedAt = now
            checkMotion(image)
        }
    }

    // MARK: Pictures and motion (only ever on `queue`)

    private func makeJPEG(_ image: CIImage, quality: Double) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let jpeg = context.jpegRepresentation(
                of: image, colorSpace: space,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
              ) else { return }
        latestJPEG = jpeg
        frameNumber &+= 1
    }

    private func checkMotion(_ image: CIImage) {
        // A small grid of brightness, to notice movement without keeping any frame around.
        let gridWidth = 24, gridHeight = 18
        let scale = CGAffineTransform(scaleX: CGFloat(gridWidth) / max(image.extent.width, 1),
                                      y: CGFloat(gridHeight) / max(image.extent.height, 1))
        var sawMotion = false
        if let tiny = context.createCGImage(
            image.transformed(by: scale),
            from: CGRect(x: 0, y: 0, width: gridWidth, height: gridHeight),
            format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()
        ), let data = tiny.dataProvider?.data {
            let grid = [UInt8](data as Data)
            if let previousGrid, previousGrid.count == grid.count {
                var changed = 0
                for i in 0..<grid.count where abs(Int(grid[i]) - Int(previousGrid[i])) > 18 { changed += 1 }
                sawMotion = changed > grid.count / 14
            }
            previousGrid = grid
        }
        if let latestJPEG { onFrame?(latestJPEG, sawMotion) }
    }

    // MARK: Clips (only ever on `queue`)

    private func appendVideo(_ sample: CMSampleBuffer) {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        if writer == nil, let url = pendingClip {
            pendingClip = nil
            beginClip(url, first: sample)
        }
        guard let writer, let videoIn else { return }
        if ProcessInfo.processInfo.systemUptime >= recordUntil {
            finishClip()
            return
        }
        if !clipStartedAt.isValid {
            writer.startSession(atSourceTime: time)
            clipStartedAt = time
        }
        if videoIn.isReadyForMoreMediaData, videoIn.append(sample) {
            clipLastAt = time
        }
    }

    private func appendAudio(_ sample: CMSampleBuffer) {
        guard clipStartedAt.isValid, let audioIn, audioIn.isReadyForMoreMediaData,
              CMSampleBufferGetPresentationTimeStamp(sample) >= clipStartedAt else { return }
        audioIn.append(sample)
    }

    private func beginClip(_ url: URL, first sample: CMSampleBuffer) {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        try? FileManager.default.removeItem(at: url)
        guard let made = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            onClipFinished?(url, 0)
            return
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_200_000,
                AVVideoMaxKeyFrameIntervalKey: 30,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        guard made.canAdd(video) else {
            onClipFinished?(url, 0)
            return
        }
        made.add(video)
        if session.outputs.contains(where: { $0 === audioOutput }) {
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 44_100,
                AVEncoderBitRateKey: 64_000,
            ])
            sound.expectsMediaDataInRealTime = true
            if made.canAdd(sound) {
                made.add(sound)
                audioIn = sound
            }
        }
        guard made.startWriting() else {
            audioIn = nil
            onClipFinished?(url, 0)
            return
        }
        writer = made
        videoIn = video
        clipURL = url
        clipStartedAt = .invalid
        clipLastAt = .invalid
    }

    private func finishClip() {
        pendingClip = nil
        guard let writer, let url = clipURL else { return }
        let seconds = (clipStartedAt.isValid && clipLastAt.isValid)
            ? max(0, CMTimeGetSeconds(CMTimeSubtract(clipLastAt, clipStartedAt))) : 0
        videoIn?.markAsFinished()
        audioIn?.markAsFinished()
        self.writer = nil
        videoIn = nil
        audioIn = nil
        clipURL = nil
        clipStartedAt = .invalid
        clipLastAt = .invalid
        let done = onClipFinished
        if writer.status == .writing {
            writer.finishWriting {
                done?(url, writer.status == .completed ? seconds : 0)
            }
        } else {
            writer.cancelWriting()
            done?(url, 0)
        }
    }
}

/// A security camera of its own, separate from Tap In's Away watch and from Hand Mouse's
/// camera. Arm it any time (not tied to Tap In being Home or Away) to get a live look from
/// the iPhone app and a photo plus a short video clip whenever something moves in frame.
///
/// Nothing is recorded unless it's armed (or a clip is asked for from the phone), and then
/// only a photo and a clip of up to 90 seconds per event, kept on this Mac only.
@MainActor
final class SecurityCam: ObservableObject {
    static let shared = SecurityCam()

    struct CameraChoice: Identifiable, Hashable {
        var id: String
        var name: String
    }

    struct Event: Identifiable, Equatable {
        var id: String
        var at: Date
        var fileURL: URL
        /// Length of the clip, once it's been written; nil when there's no clip (yet).
        var clipSeconds: Double?
        var clipURL: URL { fileURL.deletingPathExtension().appendingPathExtension("mp4") }
    }

    @Published private(set) var problem: String?
    @Published private(set) var isRunning = false
    @Published private(set) var events: [Event] = []
    @Published private(set) var lastMotionAt: Date?
    /// The id of the event whose clip is being written.
    @Published private(set) var recordingID: String?

    private let engine = SecurityCamEngine()
    private var motionStreak = 0
    private var lastEventAt: Date = .distantPast
    private var idleStopTask: Task<Void, Never>?
    private var keepAliveUntil: Date = .distantPast
    private let context = CIContext()

    private var folder: URL {
        AppStore.shared.folderURL.appendingPathComponent("SecurityCam", isDirectory: true)
    }
    private var indexURL: URL { folder.appendingPathComponent("events.json") }

    private init() {
        engine.onFrame = { [weak self] jpeg, sawMotion in
            Task { @MainActor in self?.motionTick(sawMotion, jpeg: jpeg) }
        }
        engine.onClipFinished = { [weak self] url, seconds in
            Task { @MainActor in self?.clipFinished(url, seconds: seconds) }
        }
        loadEvents()
        if armed { apply() }
    }

    // MARK: Switching on and off

    /// Watching for motion and saving an event when it sees some. Off by default; nothing is
    /// recorded until this is turned on.
    var armed: Bool {
        get { UserDefaults.standard.bool(forKey: "securityCam.armed") }
        set {
            guard newValue != armed else { return }
            UserDefaults.standard.set(newValue, forKey: "securityCam.armed")
            objectWillChange.send()
            apply()
        }
    }

    /// The camera to use, by its uniqueID. Empty means "the system default".
    var chosenCamera: String {
        get { UserDefaults.standard.string(forKey: "securityCam.deviceID") ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: "securityCam.deviceID")
            objectWillChange.send()
            restartIfRunning()
        }
    }

    /// Clips are recorded when something moves (on by default; photos only when off).
    var recordsClips: Bool {
        get { UserDefaults.standard.object(forKey: "securityCam.clips") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "securityCam.clips")
            objectWillChange.send()
        }
    }

    /// Clips include sound from the Mac's microphone (on by default).
    var clipSound: Bool {
        get { UserDefaults.standard.object(forKey: "securityCam.clipSound") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "securityCam.clipSound")
            objectWillChange.send()
            if newValue { askForMicrophone() }
            restartIfRunning()
        }
    }

    /// Also sends motion alerts to Tap In's ntfy topic. Off by default: the iPhone app
    /// notifies by itself.
    var alsoNtfy: Bool {
        get { UserDefaults.standard.bool(forKey: "securityCam.ntfy") }
        set {
            UserDefaults.standard.set(newValue, forKey: "securityCam.ntfy")
            objectWillChange.send()
        }
    }

    /// Every camera this Mac can see, for the picker in Settings.
    static func availableCameras() -> [CameraChoice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices.map { CameraChoice(id: $0.uniqueID, name: $0.localizedName) }
    }

    private func apply() {
        if armed {
            begin()
        } else if keepAliveUntil < Date() {
            stop()
        }
    }

    private func restartIfRunning() {
        guard isRunning else { return }
        stop()
        begin()
    }

    private func askForMicrophone() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            guard granted else { return }
            Task { @MainActor in self?.restartIfRunning() }
        }
    }

    private func begin() {
        guard !isRunning else { return }
        if clipSound { askForMicrophone() }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startEngine()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    if granted { self?.startEngine() } else { self?.problem = "Camera access was turned down." }
                }
            }
        default:
            problem = "Life Dashboard isn't allowed to use the camera. Turn it on in System Settings, Privacy & Security, Camera."
        }
    }

    private func startEngine() {
        // Set straight away so a second request doesn't start it twice.
        isRunning = true
        engine.start(deviceID: chosenCamera, withSound: clipSound) { [weak self] failure in
            Task { @MainActor in
                guard let self else { return }
                if let failure {
                    self.problem = failure
                    self.isRunning = false
                } else {
                    self.problem = nil
                }
            }
        }
    }

    private func stop() {
        idleStopTask?.cancel()
        idleStopTask = nil
        guard isRunning else { return }
        isRunning = false
        engine.stop()
    }

    // MARK: A look, on request (works even while disarmed)

    /// The latest frame, starting the camera briefly if it wasn't already running. With
    /// `after`, waits (up to about half a second) for a newer picture than that one, so the
    /// phone can ask again straight away without getting the same frame twice. Stops again
    /// after being left alone for 20 seconds, unless armed keeps it running.
    func look(after: Int? = nil) async throws -> (jpeg: Data, frame: Int) {
        keepAliveUntil = Date().addingTimeInterval(20)
        if !isRunning { begin() }
        if after != nil { engine.watchLive() }
        scheduleIdleStop()
        var newest: (Data, Int)?
        for step in 0..<50 {
            let (jpeg, frame) = await current()
            if let jpeg {
                newest = (jpeg, frame)
                if after == nil || frame != after || step >= 6 { break }
            } else if let problem {
                throw LinkError(problem)
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        guard let newest else { throw LinkError("Couldn't get a picture from the camera in time.") }
        return newest
    }

    private func current() async -> (Data?, Int) {
        await withCheckedContinuation { continuation in
            engine.current { continuation.resume(returning: ($0, $1)) }
        }
    }

    private func scheduleIdleStop() {
        idleStopTask?.cancel()
        idleStopTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, !self.armed, self.keepAliveUntil <= Date(),
                  self.recordingID == nil else { return }
            self.stop()
        }
    }

    // MARK: Motion and events

    private func motionTick(_ sawMotion: Bool, jpeg: Data) {
        guard armed else { motionStreak = 0; return }
        guard sawMotion else { motionStreak = 0; return }
        motionStreak += 1
        lastMotionAt = Date()
        // Movement while a clip is running keeps it going a little longer.
        if recordingID != nil { engine.extendClip(by: 10) }
        guard motionStreak >= 2 else { return }
        motionStreak = 0
        guard recordingID == nil, Date().timeIntervalSince(lastEventAt) >= 20 else { return }
        lastEventAt = Date()
        recordEvent(jpeg: jpeg, clipSeconds: recordsClips ? 20 : nil, alert: true)
    }

    /// From the phone: save a photo and a clip now, armed or not.
    func recordNow(seconds: Double = 30) async throws {
        let shot = try await look()
        if recordingID != nil {
            engine.extendClip(by: seconds)
            return
        }
        recordEvent(jpeg: shot.jpeg, clipSeconds: seconds, alert: false)
    }

    private func recordEvent(jpeg: Data, clipSeconds: Double?, alert: Bool) {
        let id = UUID().uuidString
        let at = Date()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appendingPathComponent("\(id).jpg")
        do {
            try jpeg.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            return
        }
        let event = Event(id: id, at: at, fileURL: fileURL)
        events.insert(event, at: 0)
        if events.count > 100 {
            for old in events.dropFirst(100) {
                try? FileManager.default.removeItem(at: old.fileURL)
                try? FileManager.default.removeItem(at: old.clipURL)
            }
            events = Array(events.prefix(100))
        }
        saveEvents()
        if let clipSeconds {
            recordingID = id
            keepAliveUntil = max(keepAliveUntil, Date().addingTimeInterval(clipSeconds + 5))
            engine.record(to: event.clipURL, seconds: clipSeconds) { _ in }
            // If the camera never sends a frame, don't let a clip that never started block new events.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(100))
                if self.recordingID == id, !FileManager.default.fileExists(atPath: event.clipURL.path) {
                    self.recordingID = nil
                }
            }
        }
        if alert, alsoNtfy { sendAlert(jpeg: jpeg, at: at) }
    }

    private func clipFinished(_ url: URL, seconds: Double) {
        let id = url.deletingPathExtension().lastPathComponent
        if recordingID == id { recordingID = nil }
        guard let index = events.firstIndex(where: { $0.id == id }) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        if seconds > 0.5 {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            events[index].clipSeconds = seconds
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        saveEvents()
        scheduleIdleStop()
    }

    /// For the iPhone app: the most recent events, with a small thumbnail each. With `since`
    /// (seconds since 1970), only events after then.
    func recentEvents(limit: Int = 12, since: Double? = nil) -> [CameraEventDTO] {
        events
            .filter { since == nil || $0.at.timeIntervalSince1970 > since! }
            .prefix(limit)
            .compactMap { event in
                guard let data = try? Data(contentsOf: event.fileURL),
                      let image = CIImage(data: data) else { return nil }
                let edge: CGFloat = 320
                let scale = min(1, edge / max(image.extent.width, 1))
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let thumb = context.jpegRepresentation(
                        of: image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
                        colorSpace: space,
                        options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.6]
                      ) else { return nil }
                var bytes: Int?
                if event.clipSeconds != nil {
                    bytes = (try? FileManager.default.attributesOfItem(atPath: event.clipURL.path))?[.size] as? Int
                }
                return CameraEventDTO(id: event.id, at: event.at.timeIntervalSince1970, thumb: thumb.base64EncodedString(),
                                      clipSeconds: bytes == nil ? nil : event.clipSeconds, clipBytes: bytes)
            }
    }

    /// For the iPhone app: up to 512 KB of a clip's file, from `offset`.
    func clipPart(id: String, offset: Int) throws -> CameraClipPartDTO {
        guard let event = events.first(where: { $0.id == id }), event.clipSeconds != nil,
              let handle = try? FileHandle(forReadingFrom: event.clipURL) else {
            throw LinkError("That clip isn't on the Mac any more.")
        }
        defer { try? handle.close() }
        let total = Int((try? handle.seekToEnd()) ?? 0)
        guard offset >= 0, offset <= total else { throw LinkError("That part of the clip doesn't exist.") }
        try handle.seek(toOffset: UInt64(offset))
        let data = try handle.read(upToCount: 512 * 1024) ?? Data()
        return CameraClipPartDTO(data: data.base64EncodedString(), total: total)
    }

    func clearEvents() {
        for event in events where event.id != recordingID {
            try? FileManager.default.removeItem(at: event.fileURL)
            try? FileManager.default.removeItem(at: event.clipURL)
        }
        events = events.filter { $0.id == recordingID }
        saveEvents()
    }

    private struct SavedEvent: Codable { var id: String; var at: Date; var clipSeconds: Double? }

    private func saveEvents() {
        let saved = events.map { SavedEvent(id: $0.id, at: $0.at, clipSeconds: $0.clipSeconds) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: indexURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }

    private func loadEvents() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([SavedEvent].self, from: data) else { return }
        events = saved.compactMap { entry in
            let fileURL = folder.appendingPathComponent("\(entry.id).jpg")
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            var event = Event(id: entry.id, at: entry.at, fileURL: fileURL, clipSeconds: entry.clipSeconds)
            if !FileManager.default.fileExists(atPath: event.clipURL.path) { event.clipSeconds = nil }
            return event
        }
    }

    /// Optional (alsoNtfy): reuses Tap In's alert topic and style, the same way the Nightly
    /// Recap does, so there's nothing new to set up in ntfy.
    private func sendAlert(jpeg: Data, at date: Date) {
        let topic = TapIn.shared.alertTopic
        guard !topic.isEmpty else { return }
        let when = date.formatted(date: .omitted, time: .shortened)
        Task { @MainActor in
            _ = await PushAlert.send(
                topic: topic,
                title: "Motion on the security camera",
                message: "Something moved in view at \(when).",
                jpeg: jpeg,
                style: TapIn.shared.alertStyle,
                actions: nil
            )
        }
    }
}
