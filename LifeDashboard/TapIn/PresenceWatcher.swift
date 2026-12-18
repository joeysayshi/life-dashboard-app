import SwiftUI
import AVFoundation
import Vision
import CoreImage
import ImageIO

/// The faces Tap In knows as you, and how close a new face must be to count.
struct FaceReference {
    var prints: [VNFeaturePrintObservation]
    var limit: Float

    /// The distance from this face to the nearest known one; smaller is more alike.
    func distance(to print: VNFeaturePrintObservation) -> Float? {
        var best: Float? = nil
        for known in prints {
            var distance: Float = 0
            if (try? known.computeDistance(&distance, to: print)) != nil {
                best = min(best ?? distance, distance)
            }
        }
        return best
    }
}

/// Looks through the camera a couple of times a second.
///
/// In `.watch` mode it waits for a person to stay in view, then decides whether they are you
/// (a face close enough to the ones you taught it) or someone else, and says so once per visit.
/// In `.collect` mode it sends back a print of each clear face it sees, for learning and testing.
///
/// Telling one face from another uses Vision's general image prints on the face, not Face ID.
/// It is fine at a desk in steady light, but a photo of you or someone who looks like you
/// can fool it, which is why face unlock is off unless switched on.
final class PresenceWatcher: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Mode {
        case watch, collect
    }

    enum Event {
        case status(String)
        case failed(String)
        case owner(distance: Float)
        case stranger(jpeg: Data)
        case faceSample(VNFeaturePrintObservation)
    }

    /// Called on the watcher's own queue.
    var onEvent: ((Event) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "com.joey.LifeDashboard.presence")
    private let context = CIContext()

    // Only touched on `queue`.
    private var mode: Mode = .watch
    private var reference: FaceReference?
    private var running = false
    private var lastLook: TimeInterval = 0
    private var presentFrames = 0
    private var absentFrames = 0
    private var mismatches = 0
    /// Matching looks one after another. Two are needed before it says it's you.
    private var matchesInRow = 0
    /// The stranger decision has been made for this visit (at most one photo and alert).
    private var handled = false
    /// You've been recognised this visit, so it stops looking.
    private var recognised = false
    private var lastStatus = ""

    // MARK: Starting and stopping

    func start(mode: Mode, reference: FaceReference?) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            begin(mode, reference)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    self?.begin(mode, reference)
                } else {
                    self?.queue.async { self?.emit(.failed("Camera access was turned down.")) }
                }
            }
        default:
            queue.async {
                self.emit(.failed("Life Dashboard isn't allowed to use the camera. Turn it on in System Settings, Privacy & Security, Camera."))
            }
        }
    }

    private func begin(_ mode: Mode, _ reference: FaceReference?) {
        queue.async {
            self.mode = mode
            self.reference = reference
            self.presentFrames = 0
            self.absentFrames = 0
            self.mismatches = 0
            self.matchesInRow = 0
            self.handled = false
            self.recognised = false
            self.lastStatus = ""
            self.lastLook = 0
            if !self.running {
                if let problem = self.configure() {
                    self.emit(.failed(problem))
                    return
                }
                self.session.startRunning()
                self.running = true
            }
            self.say(mode == .watch ? "Watching" : "Looking for your face")
        }
    }

    func stop() {
        queue.async {
            guard self.running else { return }
            self.running = false
            self.session.stopRunning()
        }
    }

    /// Picks the Studio Display's camera when it's there, otherwise any camera.
    private func configure() -> String? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for input in session.inputs { session.removeInput(input) }
        for existing in session.outputs { session.removeOutput(existing) }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        let devices = discovery.devices
        let chosen = devices.first { $0.localizedName.localizedCaseInsensitiveContains("Studio Display") }
            ?? devices.first
            ?? AVCaptureDevice.default(for: .video)
        guard let device = chosen else { return "No camera was found." }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { return "The camera is busy." }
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
        guard session.canAddOutput(output) else { return "Couldn't read from the camera." }
        session.addOutput(output)
        return nil
    }

    // MARK: Frames (on `queue`)

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLook >= (mode == .collect ? 0.35 : 0.5) else { return }
        lastLook = now
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let faceRequest = VNDetectFaceRectanglesRequest()
        let bodyRequest = VNDetectHumanRectanglesRequest()
        bodyRequest.upperBodyOnly = true
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
        let requests: [VNRequest] = mode == .watch ? [faceRequest, bodyRequest] : [faceRequest]
        do {
            try handler.perform(requests)
        } catch {
            return
        }
        let faces = (faceRequest.results ?? []).filter { $0.confidence > 0.6 }
        let bodies = (bodyRequest.results ?? []).filter { $0.confidence > 0.5 }
        let image = CIImage(cvPixelBuffer: pixels)

        switch mode {
        case .collect:
            collect(image, faces)
        case .watch:
            watch(image, faces: faces, bodies: bodies)
        }
    }

    private func collect(_ image: CIImage, _ faces: [VNFaceObservation]) {
        guard faces.count == 1, let face = faces.first else {
            say(faces.isEmpty ? "Can't see a face yet" : "Just you in front of the camera, please")
            return
        }
        guard let print = featurePrint(of: face, in: image) else {
            say("Come a little closer")
            return
        }
        say("Got it")
        emit(.faceSample(print))
    }

    private func watch(_ image: CIImage, faces: [VNFaceObservation], bodies: [VNHumanObservation]) {
        guard !faces.isEmpty || !bodies.isEmpty else {
            absentFrames += 1
            // Ten seconds with nobody there: whoever comes next is a new visit.
            if absentFrames >= 20 {
                presentFrames = 0
                mismatches = 0
                matchesInRow = 0
                handled = false
                recognised = false
            }
            if !handled && !recognised { say("Watching. No one there.") }
            return
        }
        absentFrames = 0
        presentFrames += 1
        guard !recognised else { return }
        if !handled { say("Someone is in view") }
        // A second and a half in view, so a passing shadow isn't a person.
        guard presentFrames >= 3 else { return }

        // You're looked for the whole time someone is in view, not just in the first few
        // seconds. Walking up and sitting down at an angle used to count against you, and
        // after that it never looked again. Two matching looks in a row are needed.
        if let reference, let face = largest(faces), let print = featurePrint(of: face, in: image),
           let distance = reference.distance(to: print) {
            if distance <= reference.limit {
                matchesInRow += 1
                if matchesInRow >= 2 {
                    recognised = true
                    emit(.owner(distance: distance))
                } else {
                    say("Checking your face")
                }
                return
            }
            matchesInRow = 0
            mismatches += 1
        }
        // The photo and alert happen at most once a visit.
        guard !handled else { return }
        // Not you: two faces that didn't match, or about five seconds without a face that does.
        guard reference == nil || mismatches >= 2 || presentFrames >= 10 else { return }
        handled = true
        if let jpeg = jpeg(image) {
            emit(.stranger(jpeg: jpeg))
        }
    }

    // MARK: Helpers

    private func largest(_ faces: [VNFaceObservation]) -> VNFaceObservation? {
        faces.max { a, b in
            a.boundingBox.width * a.boundingBox.height < b.boundingBox.width * b.boundingBox.height
        }
    }

    private func featurePrint(of face: VNFaceObservation, in image: CIImage) -> VNFeaturePrintObservation? {
        let extent = image.extent
        var rect = VNImageRectForNormalizedRect(face.boundingBox, Int(extent.width), Int(extent.height))
        rect = rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.2).intersection(extent)
        guard rect.width >= 60, rect.height >= 60,
              let crop = context.createCGImage(image, from: rect) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: crop, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        return request.results?.first as? VNFeaturePrintObservation
    }

    private func jpeg(_ image: CIImage) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return context.jpegRepresentation(
            of: image,
            colorSpace: space,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7]
        )
    }

    private func say(_ text: String) {
        guard text != lastStatus else { return }
        lastStatus = text
        emit(.status(text))
    }

    private func emit(_ event: Event) {
        onEvent?(event)
    }
}

// MARK: - Learning your face

/// The face prints Tap In knows as you, learned from a few seconds in front of the camera.
/// Kept next to the app's data, readable only by this Mac account.
@MainActor
final class FaceBook: ObservableObject {
    @Published private(set) var prints: [VNFeaturePrintObservation] = []
    @Published private(set) var baseLimit: Float = 0
    /// Above 1 lets in faces that are less alike; below 1 is stricter.
    @Published var looseness: Double {
        didSet { UserDefaults.standard.set(looseness, forKey: "tapIn.faceLooseness") }
    }
    @Published private(set) var isBusy = false
    @Published private(set) var progress = 0
    @Published private(set) var message = ""
    @Published private(set) var hint = ""

    static let learnCount = 12
    static let testCount = 3

    private enum Job {
        case none, learn, test
    }

    private let camera = PresenceWatcher()
    private var job: Job = .none
    private var collected: [VNFeaturePrintObservation] = []
    private var timeout: Task<Void, Never>?

    init() {
        looseness = UserDefaults.standard.object(forKey: "tapIn.faceLooseness") as? Double ?? 1.0
        load()
        camera.onEvent = { event in
            Task { @MainActor in TapIn.shared.faces.cameraSaid(event) }
        }
    }

    var isEnrolled: Bool { prints.count >= 5 && baseLimit > 0 }
    var limit: Float { baseLimit * Float(looseness) }
    var reference: FaceReference? { isEnrolled ? FaceReference(prints: prints, limit: limit) : nil }
    var wanted: Int { job == .test ? FaceBook.testCount : FaceBook.learnCount }

    // MARK: Learning and testing

    func learn() {
        guard !isBusy else { return }
        guard TapIn.shared.state == .home else {
            message = "Come back in first."
            return
        }
        begin(.learn)
        message = "Look at the camera and turn your head a little from side to side."
    }

    func test() {
        guard !isBusy else { return }
        guard isEnrolled else {
            message = "Teach it your face first."
            return
        }
        begin(.test)
        message = "Look at the camera."
    }

    func cancel() {
        guard isBusy else { return }
        camera.stop()
        timeout?.cancel()
        isBusy = false
        job = .none
        collected = []
        hint = ""
        message = "Stopped."
    }

    func forget() {
        cancel()
        prints = []
        baseLimit = 0
        try? FileManager.default.removeItem(at: fileURL)
        UserDefaults.standard.removeObject(forKey: "tapIn.faceLimit")
        message = "Forgot your face."
    }

    private func begin(_ job: Job) {
        self.job = job
        collected = []
        progress = 0
        hint = ""
        isBusy = true
        camera.start(mode: .collect, reference: nil)
        timeout?.cancel()
        timeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled else { return }
            TapIn.shared.faces.finish()
        }
    }

    fileprivate func cameraSaid(_ event: PresenceWatcher.Event) {
        guard isBusy else { return }
        switch event {
        case .faceSample(let print):
            collected.append(print)
            progress = collected.count
            if collected.count >= wanted { finish() }
        case .status(let text):
            hint = text
        case .failed(let text):
            cancel()
            message = text
        case .owner, .stranger:
            break
        }
    }

    fileprivate func finish() {
        guard isBusy else { return }
        camera.stop()
        timeout?.cancel()
        isBusy = false
        hint = ""
        let finished = job
        job = .none
        defer { collected = [] }

        switch finished {
        case .learn:
            guard collected.count >= 6 else {
                message = "Couldn't see your face clearly enough. Sit facing the camera with the room lit, then try again."
                return
            }
            // The limit is just past the furthest apart two of your own looks were.
            var widest: Float = 0
            for i in 0..<collected.count {
                for j in (i + 1)..<collected.count {
                    var distance: Float = 0
                    if (try? collected[i].computeDistance(&distance, to: collected[j])) != nil {
                        widest = max(widest, distance)
                    }
                }
            }
            guard widest > 0 else {
                message = "Something went wrong reading your face. Try again."
                return
            }
            prints = collected
            baseLimit = widest * 1.1
            save()
            message = "Learned your face from \(collected.count) looks. Try Test to check it."
        case .test:
            guard let reference else { return }
            let distances = collected.compactMap { reference.distance(to: $0) }.sorted()
            guard !distances.isEmpty else {
                message = "Couldn't see a face. Try again."
                return
            }
            let typical = distances[distances.count / 2]
            if typical <= limit {
                message = String(format: "That's you: %.2f, inside the limit of %.2f.", typical, limit)
            } else {
                message = String(format: "Not a match: %.2f, over the limit of %.2f. Learn again, or make it a little looser.", typical, limit)
            }
        case .none:
            break
        }
    }

    // MARK: Storage

    private var folder: URL {
        AppStore.shared.folderURL.appendingPathComponent("TapIn", isDirectory: true)
    }

    private var fileURL: URL {
        folder.appendingPathComponent("face.prints")
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: prints, requiringSecureCoding: true) {
            try? data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
        UserDefaults.standard.set(Double(baseLimit), forKey: "tapIn.faceLimit")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let loaded = try? NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClass: VNFeaturePrintObservation.self, from: data)
        else { return }
        prints = loaded
        baseLimit = Float(UserDefaults.standard.double(forKey: "tapIn.faceLimit"))
    }
}
