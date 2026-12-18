import SwiftUI
import AVFoundation
import Vision
import CoreImage

// Desk-level hand gestures for JARVIS mode. A camera that looks at the desk (your iPhone on a stand,
// as a Continuity Camera, or any webcam pointed down at it) feeds Apple's Vision hand tracking,
// on this Mac, for up to two hands. Frames are only looked at, never recorded or saved.
//
// You calibrate once by pointing at the four corners of the patch of desk you'll use; after that a
// point on the desk maps to a point on the screen, whatever angle the camera is at.
//
//   Open palm (held)         → gestures on        Closed fist (held)   → gestures paused
//   Index finger             → moves the cursor   Pinch (quick)        → select / click
//   Pinch and move           → grab: turn a 3D model or drag
//   Quick slide left/right   → previous/next panel
//   Index + middle, forward/back → scroll
//   Both hands pinching      → resize and rotate a 3D model
//   Hands resting            → nothing happens: gestures only start after an open palm, and stop by
//                              themselves after 25 s without a deliberate gesture.

struct TrackedHand: Sendable {
    var left: Bool?
    var confidence: Float
    var wrist: CGPoint?
    var thumbTip: CGPoint?
    var indexTip: CGPoint?
    var indexMCP: CGPoint?
    var indexPIP: CGPoint?
    var middleTip: CGPoint?
    var middleMCP: CGPoint?
    var ringTip: CGPoint?
    var ringMCP: CGPoint?
    var littleTip: CGPoint?
    var littleMCP: CGPoint?

    private static func d(_ a: CGPoint?, _ b: CGPoint?) -> Double? {
        guard let a, let b else { return nil }
        return Double(hypot(a.x - b.x, a.y - b.y))
    }
    var size: Double { TrackedHand.d(wrist, middleMCP) ?? TrackedHand.d(indexMCP, littleMCP).map { $0 * 1.4 } ?? 0.15 }
    /// Thumb-to-index gap against hand size: small means pinching.
    var pinchRatio: Double? { TrackedHand.d(thumbTip, indexTip).map { $0 / max(size, 0.02) } }
    private func extended(_ tip: CGPoint?, _ knuckle: CGPoint?) -> Bool {
        guard let tip, let knuckle, let wrist else { return false }
        return (TrackedHand.d(tip, wrist) ?? 0) > (TrackedHand.d(knuckle, wrist) ?? 1) * 1.3
    }
    var fingersOut: Int {
        [extended(indexTip, indexMCP), extended(middleTip, middleMCP), extended(ringTip, ringMCP), extended(littleTip, littleMCP)].filter { $0 }.count
    }
    var openPalm: Bool { fingersOut == 4 && (pinchRatio ?? 0) > 0.6 }
    var fist: Bool { fingersOut == 0 && wrist != nil && indexTip != nil }
    var twoFingers: Bool { extended(indexTip, indexMCP) && extended(middleTip, middleMCP) && !extended(ringTip, ringMCP) && !extended(littleTip, littleMCP) }
}

/// One desk picture for Joey. `pointing` is the fingertip, 0…1 from the picture's top-left corner.
struct DeskSnapshot: Sendable {
    var jpeg: Data
    var pointing: CGPoint?
}

/// A small brightness-only frame (every 4th pixel), rows from the top.
struct DeskGray: Sendable {
    var width: Int
    var height: Int
    var pixels: [UInt8]
}

/// The camera for the desk: prefers an iPhone (Continuity Camera), then Desk View, then any other.
final class DeskCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "jarvis.desk.camera", qos: .userInteractive)
    private let output = AVCaptureVideoDataOutput()
    private let request: VNDetectHumanHandPoseRequest = { let r = VNDetectHumanHandPoseRequest(); r.maximumHandCount = 2; return r }()
    private var busy = false
    var onHands: (@Sendable ([TrackedHand], Double) -> Void)?
    /// The size of the camera's pictures, so the live desk view can draw on top of them.
    var onSize: (@Sendable (CGSize) -> Void)?
    private var frames = 0
    private var frameClock = Date()
    private var lastSize = CGSize.zero
    /// Waiting for one picture for Joey ("what's this?", Services/JoeyVision.swift). Only on this queue.
    private var wanted: [(id: UUID, waiting: CheckedContinuation<DeskSnapshot?, Never>)] = []
    private var wantedGray: [(id: UUID, waiting: CheckedContinuation<DeskGray?, Never>)] = []

    /// One picture of the desk for Joey, with a ring drawn where your index fingertip is. Taken from
    /// the next frame, kept in memory only, never saved. Nil if the camera isn't running or no frame
    /// comes within 3 seconds.
    func snapshot() async -> DeskSnapshot? {
        guard session.isRunning else { return nil }
        return await withCheckedContinuation { waiting in
            let id = UUID()
            queue.async {
                self.wanted.append((id, waiting))
                self.queue.asyncAfter(deadline: .now() + 3) {
                    guard let index = self.wanted.firstIndex(where: { $0.id == id }) else { return }
                    self.wanted.remove(at: index).waiting.resume(returning: nil)
                }
            }
        }
    }

    /// A small black-and-white copy of the next frame, for lining up a projector
    /// (Views/Joey/JarvisProjector.swift). Memory only. Nil if the camera isn't running.
    func grayFrame() async -> DeskGray? {
        guard session.isRunning else { return nil }
        return await withCheckedContinuation { waiting in
            let id = UUID()
            queue.async {
                self.wantedGray.append((id, waiting))
                self.queue.asyncAfter(deadline: .now() + 3) {
                    guard let index = self.wantedGray.firstIndex(where: { $0.id == id }) else { return }
                    self.wantedGray.remove(at: index).waiting.resume(returning: nil)
                }
            }
        }
    }

    /// Every 4th pixel's brightness, rows from the top.
    private static func gray(_ pixels: CVPixelBuffer) -> DeskGray? {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let row = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let w = width / 4, h = height / 4
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let p = bytes + (y * 4) * row + (x * 4) * 4   // BGRA
                out[y * w + x] = UInt8((Int(p[2]) * 30 + Int(p[1]) * 59 + Int(p[0]) * 11) / 100)
            }
        }
        return DeskGray(width: w, height: h, pixels: out)
    }

    /// The camera picture as a JPEG, with a cyan ring round the pointing fingertip.
    private static func picture(_ pixels: CVPixelBuffer, hands: [TrackedHand]) -> DeskSnapshot? {
        let image = CIImage(cvPixelBuffer: pixels)
        guard let frame = CIContext().createCGImage(image, from: image.extent) else { return nil }
        let w = frame.width, h = frame.height
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        canvas.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
        // The hand that's pointing (only the index finger out), or else the clearest one.
        let hand = hands.filter { $0.indexTip != nil }
            .max { ($0.fingersOut == 1 ? 1 : 0, $0.confidence) < ($1.fingersOut == 1 ? 1 : 0, $1.confidence) }
        var pointing: CGPoint?
        if let tip = hand?.indexTip {
            // Vision and Core Graphics both count up from the bottom-left.
            let centre = CGPoint(x: tip.x * CGFloat(w), y: tip.y * CGFloat(h))
            let r = CGFloat(min(w, h)) * 0.06
            canvas.setStrokeColor(CGColor(red: 0, green: 0.9, blue: 1, alpha: 1))
            canvas.setLineWidth(max(3, r * 0.12))
            canvas.strokeEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
            pointing = CGPoint(x: tip.x, y: 1 - tip.y)
        }
        guard let marked = canvas.makeImage(),
              let jpeg = NSBitmapImageRep(cgImage: marked).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        return DeskSnapshot(jpeg: jpeg, pointing: pointing)
    }

    static func cameras() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external, .deskViewCamera]
        types.append(.continuityCamera)
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
    }

    /// A camera that looks at you rather than the desk: the Studio Display's, a built-in FaceTime camera.
    static func facesYou(_ device: AVCaptureDevice) -> Bool {
        if device.deviceType == .continuityCamera || device.deviceType == .deskViewCamera { return false }
        let name = device.localizedName.lowercased()
        return device.deviceType == .builtInWideAngleCamera || name.contains("studio display") || name.contains("facetime")
    }

    static func describe(_ device: AVCaptureDevice) -> String {
        switch device.deviceType {
        case .continuityCamera: return "\(device.localizedName) (iPhone)"
        case .deskViewCamera: return "\(device.localizedName) (Desk View)"
        case .builtInWideAngleCamera: return "\(device.localizedName) (faces you: hands in the air)"
        default: return device.localizedName
        }
    }

    func start(deviceID: String?) throws -> AVCaptureDevice {
        let all = DeskCamera.cameras()
        guard let device = all.first(where: { $0.uniqueID == deviceID })
                ?? all.first(where: { $0.deviceType == .continuityCamera })
                ?? all.first(where: { $0.deviceType == .deskViewCamera })
                ?? all.first else {
            throw NSError(domain: "Desk", code: 1, userInfo: [NSLocalizedDescriptionKey: "No camera found. Put your iPhone near the Mac (same Apple Account, Wi-Fi and Bluetooth on) so it shows up as a Continuity Camera."])
        }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { session.commitConfiguration(); throw NSError(domain: "Desk", code: 2, userInfo: [NSLocalizedDescriptionKey: "That camera is busy in another app."]) }
        session.addInput(input)
        if session.outputs.isEmpty {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
        }
        session.commitConfiguration()
        queue.async { if !self.session.isRunning { self.session.startRunning() } }
        return device
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !busy, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        busy = true
        defer { busy = false }
        frames += 1
        let elapsed = Date().timeIntervalSince(frameClock)
        var fps = -1.0
        if elapsed >= 1 { fps = Double(frames) / elapsed; frames = 0; frameClock = Date() }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
        var hands: [TrackedHand] = []
        if (try? handler.perform([request])) != nil {
            for observation in request.results ?? [] {
                func p(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
                    guard let point = try? observation.recognizedPoint(joint), point.confidence > 0.3 else { return nil }
                    return point.location
                }
                hands.append(TrackedHand(left: observation.chirality == .unknown ? nil : observation.chirality == .left,
                                         confidence: observation.confidence, wrist: p(.wrist), thumbTip: p(.thumbTip),
                                         indexTip: p(.indexTip), indexMCP: p(.indexMCP), indexPIP: p(.indexPIP),
                                         middleTip: p(.middleTip), middleMCP: p(.middleMCP), ringTip: p(.ringTip), ringMCP: p(.ringMCP),
                                         littleTip: p(.littleTip), littleMCP: p(.littleMCP)))
            }
        }
        let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        if size != lastSize { lastSize = size; onSize?(size) }
        if !wantedGray.isEmpty {
            let frame = DeskCamera.gray(pixels)
            let waiting = wantedGray
            wantedGray = []
            waiting.forEach { $0.waiting.resume(returning: frame) }
        }
        if !wanted.isEmpty {
            let shot = DeskCamera.picture(pixels, hands: hands)
            let waiting = wanted
            wanted = []
            waiting.forEach { $0.waiting.resume(returning: shot) }
        }
        onHands?(hands, fps)
    }
}

/// Just the parts of hand tracking that change rarely, for views that shouldn't redraw every frame.
@MainActor
final class DeskStatus: ObservableObject {
    static let shared = DeskStatus()
    @Published var running = false
    @Published var engaged = false
    @Published var hovered: String?
}

/// Where things are on the JARVIS screen, so a pinch knows what it's pointing at.
@MainActor
final class GestureTargets {
    static let shared = GestureTargets()
    struct Target {
        var frame: CGRect
        var title: String
        var detail: (() -> String)?
        var grabbable: Bool
        var action: () -> Void
    }
    var items: [String: Target] = [:]

    func target(at point: CGPoint) -> (String, Target)? {
        items.filter { $0.value.frame.insetBy(dx: -6, dy: -6).contains(point) }
            .min { $0.value.frame.width * $0.value.frame.height < $1.value.frame.width * $1.value.frame.height }
            .map { ($0.key, $0.value) }
    }
}

@MainActor
final class DeskGestures: ObservableObject {
    static let shared = DeskGestures()

    struct HandDot: Identifiable {
        var id: Int
        var point: CGPoint
        var pinching: Bool
        var left: Bool?
    }

    private(set) var running = false { didSet { if running != oldValue { DeskStatus.shared.running = running; objectWillChange.send() } } }
    private(set) var engaged = false { didSet { if engaged != oldValue { DeskStatus.shared.engaged = engaged; objectWillChange.send() } } }
    @Published private(set) var cursor: CGPoint?
    @Published private(set) var pinching = false
    @Published private(set) var dots: [HandDot] = []
    private(set) var hovered: String? { didSet { if hovered != oldValue { DeskStatus.shared.hovered = hovered } } }
    @Published private(set) var toast = ""
    @Published private(set) var cameraText = "Off"
    @Published private(set) var fps: Double = 0
    @Published private(set) var quality: Double = 0
    @Published private(set) var rawHands: [TrackedHand] = []
    @Published private(set) var calibrating = false
    @Published private(set) var calibrationStep = 0
    @Published private(set) var seenLeft = false
    @Published private(set) var seenRight = false
    @Published private(set) var scrollTick = 0
    private(set) var scrollDelta: CGFloat = 0
    /// The camera picture's size in pixels, for the live desk view (Views/Joey/JarvisDesk.swift).
    @Published private(set) var frameSize = CGSize.zero

    @Published var cameraID = UserDefaults.standard.string(forKey: "desk.camera") ?? "" {
        didSet { UserDefaults.standard.set(cameraID, forKey: "desk.camera") }
    }
    @Published var pinchThreshold = UserDefaults.standard.object(forKey: "desk.pinch") as? Double ?? 0.32 {
        didSet { UserDefaults.standard.set(pinchThreshold, forKey: "desk.pinch") }
    }
    @Published var smoothing = UserDefaults.standard.object(forKey: "desk.smoothing") as? Double ?? 0.55 {
        didSet { UserDefaults.standard.set(smoothing, forKey: "desk.smoothing") }
    }
    private var cornersRaw: String {
        get { UserDefaults.standard.string(forKey: "desk.corners") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "desk.corners"); objectWillChange.send() }
    }

    /// Mirror the hand left to right, like looking in a mirror. On unless switched off.
    @Published var mirror = UserDefaults.standard.object(forKey: "desk.mirror") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mirror, forKey: "desk.mirror") }
    }
    /// Hands held up in front of the screen (a camera that faces you, like the Studio Display's) instead
    /// of on the desk. Set by itself from the camera in use; can be changed in Gestures.
    @Published var inAir = UserDefaults.standard.bool(forKey: "desk.air") {
        didSet { UserDefaults.standard.set(inAir, forKey: "desk.air") }
    }
    /// In the air: how big a box your hand moves in to cover the whole screen (share of the camera's view).
    @Published var reach = UserDefaults.standard.object(forKey: "air.reach") as? Double ?? 0.55 {
        didSet { UserDefaults.standard.set(reach, forKey: "air.reach") }
    }

    let camera = DeskCamera()
    var screenSize = CGSize(width: 2560, height: 1440)
    private var homography: [Double]?
    private var pending: [CGPoint] = []
    private var palmSince: Date?
    private var fistSince: Date?
    private var lastIntent = Date()
    private var pinchStart: Date?
    private var pinchOrigin: CGPoint?
    private var pinchTarget: (String, GestureTargets.Target)?
    private var dragged = false
    private var lastCursor: CGPoint?
    private var history: [(Date, CGPoint)] = []
    private var cooldownUntil = Date.distantPast
    private var twoHand: (distance: Double, angle: Double, mid: CGPoint)?
    private var scrollLast: CGPoint?
    private var smoothCursor: CGPoint?
    private var toastClear: Task<Void, Never>?

    static let prompts = [
        "Point at the FAR LEFT corner of your desk area, then pinch (or press Space).",
        "Now the FAR RIGHT corner, then pinch.",
        "Now the NEAR RIGHT corner (closest to you), then pinch.",
        "Last one: the NEAR LEFT corner, then pinch.",
        "Test: hold your LEFT hand, then your RIGHT hand, over the desk. Esc when both show as seen.",
    ]

    private init() {
        let values = cornersRaw.split(separator: ",").compactMap { Double($0) }
        if values.count == 8 { homography = DeskGestures.solve(from: stride(from: 0, to: 8, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }) }
        camera.onHands = { hands, fps in
            Task { @MainActor in DeskGestures.shared.update(hands, fps: fps) }
        }
        camera.onSize = { size in
            Task { @MainActor in DeskGestures.shared.frameSize = size }
        }
    }

    var isCalibrated: Bool { homography != nil }

    // MARK: On and off

    /// preferFacingYou: holding a 3D model in the air (Services/ModelHands.swift) wants the camera that
    /// faces you (the Studio Display's), even when a desk camera is picked for gestures.
    func start(preferFacingYou: Bool = false) {
        guard !running else { return }
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            Task { @MainActor in
                guard allowed else { DeskGestures.shared.cameraText = "Camera access is off (System Settings, Privacy & Security, Camera)"; return }
                do {
                    var id: String? = DeskGestures.shared.cameraID.isEmpty ? nil : DeskGestures.shared.cameraID
                    if preferFacingYou {
                        let all = DeskCamera.cameras()
                        let chosen = all.first { $0.uniqueID == id }
                        if chosen.map(DeskCamera.facesYou) != true, let facing = all.first(where: DeskCamera.facesYou) { id = facing.uniqueID }
                    }
                    let device = try DeskGestures.shared.camera.start(deviceID: id)
                    DeskGestures.shared.cameraText = DeskCamera.describe(device)
                    DeskGestures.shared.inAir = DeskCamera.facesYou(device)
                    DeskGestures.shared.running = true
                    DeskGestures.shared.say(DeskGestures.shared.inAir
                        ? "Hand tracking on. Hold a hand up in front of the screen, open palm, to begin."
                        : "Hand tracking on. Show an open palm to begin.")
                } catch {
                    DeskGestures.shared.cameraText = error.localizedDescription
                }
            }
        }
    }

    func stop() {
        camera.stop()
        running = false
        engaged = false
        cursor = nil
        dots = []
        calibrating = false
        cameraText = "Off"
    }

    func pause() { engaged = false; cursor = nil }

    func useCamera(_ id: String) {
        cameraID = id
        if running { stop(); start() }
    }

    private func say(_ text: String) {
        toast = text
        toastClear?.cancel()
        toastClear = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { DeskGestures.shared.toast = "" }
        }
    }

    // MARK: Calibration

    func beginCalibration() {
        if !running { start() }
        pending = []
        calibrationStep = 0
        seenLeft = false
        seenRight = false
        calibrating = true
        Jarvis.shared.section = .gestures
    }

    func cancelCalibration() {
        calibrating = false
        pending = []
    }

    /// Takes the index fingertip as this corner (pinch or Space).
    func captureCorner() {
        guard calibrating else { return }
        if calibrationStep >= 4 { calibrating = false; say("Calibration saved."); return }
        guard let tip = rawHands.compactMap(\.indexTip).first else { say("I can't see a fingertip. Move your hand into view."); return }
        pending.append(tip)
        NSSound(named: "Tink")?.play()
        calibrationStep += 1
        if pending.count == 4 {
            homography = DeskGestures.solve(from: pending)
            cornersRaw = pending.flatMap { [Double($0.x), Double($0.y)] }.map { String($0) }.joined(separator: ",")
            say(homography == nil ? "Those corners didn't make a shape. Try again." : "Desk mapped.")
            if homography == nil { pending = []; calibrationStep = 0 }
        }
    }

    func resetCalibration() {
        homography = nil
        cornersRaw = ""
    }

    var corners: [CGPoint] {
        let values = cornersRaw.split(separator: ",").compactMap { Double($0) }
        guard values.count == 8 else { return [] }
        return stride(from: 0, to: 8, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
    }

    /// Camera point → 0…1 across and down the desk area (top-left is the far-left corner).
    func map(_ point: CGPoint) -> CGPoint {
        var out: CGPoint
        if inAir {
            // A box in the middle of the camera's view, around chest-to-face height, covers the whole
            // screen. Camera points have y going up; the screen's go down.
            let w = reach, h = reach * 0.9, centre = CGPoint(x: 0.5, y: 0.55)
            out = CGPoint(x: (Double(point.x) - (centre.x - w / 2)) / w, y: ((centre.y + h / 2) - Double(point.y)) / h)
            out = CGPoint(x: min(max(out.x, 0), 1), y: min(max(out.y, 0), 1))
        } else if let h = homography {
            let x = Double(point.x), y = Double(point.y)
            let w = h[6] * x + h[7] * y + 1
            out = CGPoint(x: (h[0] * x + h[1] * y + h[2]) / w, y: (h[3] * x + h[4] * y + h[5]) / w)
        } else {
            out = point   // no calibration yet: a rough guess for a camera looking down
        }
        if mirror { out.x = 1 - out.x }
        return out
    }

    /// The perspective transform taking the four corners to the unit square.
    static func solve(from c: [CGPoint]) -> [Double]? {
        let target: [(Double, Double)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
        var a = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let x = Double(c[i].x), y = Double(c[i].y), u = target[i].0, v = target[i].1
            a[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            a[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        for col in 0..<8 {
            guard let pivot = (col..<8).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }), abs(a[pivot][col]) > 1e-9 else { return nil }
            a.swapAt(col, pivot)
            for row in 0..<8 where row != col {
                let f = a[row][col] / a[col][col]
                for k in col..<9 { a[row][k] -= f * a[col][k] }
            }
        }
        return (0..<8).map { a[$0][8] / a[$0][$0] }
    }

    // MARK: Every frame

    private func update(_ hands: [TrackedHand], fps: Double) {
        guard running else { return }
        if fps >= 0 { self.fps = fps }
        rawHands = hands
        quality = hands.isEmpty ? 0 : Double(hands.map(\.confidence).reduce(0, +)) / Double(hands.count)
        let now = Date()
        let size = screenSize

        dots = hands.enumerated().compactMap { index, hand in
            guard let tip = hand.indexTip else { return nil }
            let m = map(tip)
            return HandDot(id: index, point: CGPoint(x: m.x * size.width, y: m.y * size.height),
                           pinching: (hand.pinchRatio ?? 1) < pinchThreshold, left: hand.left)
        }

        if calibrating {
            if calibrationStep >= 4 {
                for hand in hands where hand.confidence > 0.5 { if hand.left == true { seenLeft = true } else if hand.left == false { seenRight = true } }
                if seenLeft && seenRight { calibrating = false; say("Both hands tracked. Calibration done.") }
            } else if let hand = hands.first, let ratio = hand.pinchRatio {
                let isPinch = ratio < pinchThreshold
                if isPinch && !pinching { captureCorner() }
                pinching = isPinch
            }
            return
        }

        // Holding a 3D model in the air: the hands are for the model only.
        if ModelHands.shared.active {
            cursor = nil
            ModelHands.shared.handle(hands)
            return
        }

        // Waking JARVIS from standby with an open palm.
        if Jarvis.shared.stage == .standby {
            if hands.contains(where: \.openPalm) {
                if palmSince == nil { palmSince = now }
                if now.timeIntervalSince(palmSince!) > 0.6 { palmSince = nil; Jarvis.shared.wake(); engage() }
            } else { palmSince = nil }
            return
        }

        // Open palm held: on. Fist held: paused.
        if hands.contains(where: \.openPalm) {
            if palmSince == nil { palmSince = now }
            if !engaged, now.timeIntervalSince(palmSince!) > 0.5 { engage() }
        } else { palmSince = nil }
        if engaged, hands.contains(where: \.fist), !hands.contains(where: { ($0.pinchRatio ?? 1) < pinchThreshold }) {
            if fistSince == nil { fistSince = now }
            if now.timeIntervalSince(fistSince!) > 0.6 { disengage("Gestures paused") }
        } else { fistSince = nil }
        if engaged, now.timeIntervalSince(lastIntent) > 25, !pinching { disengage("Resting: open your palm to carry on") }
        guard engaged else { cursor = nil; return }

        // The live desk view is up (Views/Joey/JarvisDesk.swift): your hand is for pointing at things
        // on the desk, so it doesn't move the cursor or press anything hidden underneath. A hand busy
        // over the desk counts as still using it.
        if JarvisDesk.shared.shown || JarvisProjector.shared.mode == .desk {
            cursor = nil
            hovered = nil
            if pinching { pinching = false; pinchStart = nil; pinchOrigin = nil; pinchTarget = nil }
            if hands.contains(where: { $0.indexTip != nil && $0.fingersOut >= 1 }) { lastIntent = now }
            return
        }

        // Two hands pinching: resize and rotate.
        let pinchers = hands.filter { ($0.pinchRatio ?? 1) < pinchThreshold && $0.indexTip != nil }
        if pinchers.count == 2 {
            let a = map(pinchers[0].indexTip!), b = map(pinchers[1].indexTip!)
            let distance = Double(hypot(a.x - b.x, a.y - b.y))
            let angle = Double(atan2(b.y - a.y, b.x - a.x))
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            if let start = twoHand, start.distance > 0.01 {
                JarvisScene.shared.twoHand(scale: distance / start.distance, rotate: angle - start.angle, move: CGPoint(x: mid.x - start.mid.x, y: mid.y - start.mid.y))
            }
            twoHand = (distance, angle, mid)
            lastIntent = now
            Jarvis.shared.touched(by: "Gestures")
            return
        }
        if twoHand != nil { twoHand = nil; JarvisScene.shared.endTwoHand() }

        // One hand: the one pointing (or the most confident) drives the cursor.
        guard let hand = hands.max(by: { ($0.fingersOut == 1 ? 1 : 0, $0.confidence) < ($1.fingersOut == 1 ? 1 : 0, $1.confidence) }),
              let tip = hand.indexTip else { cursor = nil; return }
        let m = map(tip)
        let raw = CGPoint(x: min(max(m.x, 0), 1) * size.width, y: min(max(m.y, 0), 1) * size.height)
        let alpha = 1 - smoothing * 0.9
        let smooth = smoothCursor.map { CGPoint(x: $0.x + (raw.x - $0.x) * alpha, y: $0.y + (raw.y - $0.y) * alpha) } ?? raw
        smoothCursor = smooth
        cursor = smooth
        hovered = GestureTargets.shared.target(at: smooth)?.0

        // Pinch, with a little hysteresis so a near-pinch doesn't flicker.
        let ratio = hand.pinchRatio ?? 1
        let nowPinching = pinching ? ratio < pinchThreshold * 1.35 : ratio < pinchThreshold
        if nowPinching && !pinching {
            pinchStart = now
            pinchOrigin = smooth
            pinchTarget = GestureTargets.shared.target(at: smooth)
            dragged = false
            lastIntent = now
            if let target = pinchTarget { Jarvis.shared.focus = (target.1.title, target.1.detail?() ?? target.1.title) }
        } else if nowPinching, let origin = pinchOrigin {
            let moved = hypot(smooth.x - origin.x, smooth.y - origin.y)
            if moved > 18 { dragged = true }
            if dragged, let last = lastCursor {
                JarvisScene.shared.drag(dx: smooth.x - last.x, dy: smooth.y - last.y)
            }
            lastIntent = now
        } else if !nowPinching && pinching {
            // A short pinch that didn't move is a click.
            if !dragged, let start = pinchStart, now.timeIntervalSince(start) < 0.7, let target = pinchTarget, now > cooldownUntil {
                target.1.action()
                NSSound(named: "Pop")?.play()
                say("Selected \(target.1.title)")
                cooldownUntil = now.addingTimeInterval(0.35)
            }
            pinchStart = nil
            pinchOrigin = nil
            pinchTarget = nil
        }
        pinching = nowPinching
        if nowPinching { Jarvis.shared.touched(by: "Gestures") }

        // Two fingers forward/back: scroll.
        if !nowPinching, hand.twoFingers {
            if let last = scrollLast {
                let dy = (smooth.y - last.y)
                if abs(dy) > 3 { scrollDelta = -dy * 1.6; scrollTick += 1; lastIntent = now; Jarvis.shared.touched(by: "Gestures") }
            }
            scrollLast = smooth
        } else { scrollLast = nil }

        // A quick slide sideways (not pinching): next/previous panel.
        history.append((now, smooth))
        history.removeAll { now.timeIntervalSince($0.0) > 0.35 }
        if !nowPinching, !hand.twoFingers, now > cooldownUntil, let first = history.first {
            let dx = (smooth.x - first.1.x) / size.width
            let dy = (smooth.y - first.1.y) / size.height
            if abs(dx) > 0.30, abs(dy) < 0.12 {
                Jarvis.shared.step(dx > 0 ? 1 : -1)
                say(dx > 0 ? "Next: \(Jarvis.shared.section.title)" : "Back: \(Jarvis.shared.section.title)")
                cooldownUntil = now.addingTimeInterval(0.9)
                history.removeAll()
                lastIntent = now
            }
        }
        lastCursor = smooth
    }

    private func engage() {
        engaged = true
        lastIntent = Date()
        smoothCursor = nil
        NSSound(named: "Tink")?.play()
        say("Gesture control active")
        Jarvis.shared.touched(by: "Gestures")
    }

    private func disengage(_ why: String) {
        engaged = false
        cursor = nil
        pinching = false
        say(why)
    }
}

// MARK: - Marking things the hand can point at

struct GestureTarget: ViewModifier {
    var id: String
    var title: String
    var detail: (() -> String)?
    var grabbable: Bool
    var action: () -> Void
    @ObservedObject private var hands = DeskStatus.shared

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { register(geo.frame(in: .global)) }
                    .onChange(of: geo.frame(in: .global)) { _, frame in register(frame) }
            })
            .onDisappear { GestureTargets.shared.items[id] = nil }
            .onHover { inside in
                if inside { Jarvis.shared.focus = (title, detail?() ?? title) }
            }
            .overlay {
                if hands.engaged && hands.hovered == id {
                    RoundedRectangle(cornerRadius: 6).stroke(JarvisStyle.cyan, lineWidth: 1.5)
                        .shadow(color: JarvisStyle.cyan, radius: 6)
                        .padding(-4)
                        .allowsHitTesting(false)
                }
            }
    }

    private func register(_ frame: CGRect) {
        GestureTargets.shared.items[id] = .init(frame: frame, title: title, detail: detail, grabbable: grabbable, action: action)
    }
}

extension View {
    func gestureTarget(_ id: String, title: String, detail: (() -> String)? = nil, grabbable: Bool = false, action: @escaping () -> Void) -> some View {
        modifier(GestureTarget(id: id, title: title, detail: detail, grabbable: grabbable, action: action))
    }
}

/// Two-finger desk scrolling for a JARVIS scroll view.
struct GestureScroll: ViewModifier {
    @ObservedObject private var hands = DeskGestures.shared
    @State private var position = ScrollPosition(edge: .top)
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }, action: { _, y in offset = y })
            .onChange(of: hands.scrollTick) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) { position.scrollTo(y: max(0, offset + hands.scrollDelta)) }
            }
    }
}

// MARK: - The cursor and hands on screen

struct GestureOverlay: View {
    var size: CGSize
    @ObservedObject private var hands = DeskGestures.shared

    var body: some View {
        ZStack {
            Color.clear.onAppear { hands.screenSize = size }.onChange(of: size) { _, s in hands.screenSize = s }
            if hands.engaged || hands.calibrating {
                ForEach(hands.dots) { dot in
                    Circle().stroke(JarvisStyle.cyan.opacity(0.5), lineWidth: 1)
                        .frame(width: 14, height: 14)
                        .position(dot.point)
                }
            }
            if let cursor = hands.cursor, hands.engaged {
                ZStack {
                    Circle().fill(JarvisStyle.cyan.opacity(hands.pinching ? 0.55 : 0.12)).frame(width: hands.pinching ? 26 : 34, height: hands.pinching ? 26 : 34)
                    Circle().stroke(JarvisStyle.cyan, lineWidth: 1.5).frame(width: 34, height: 34)
                    Circle().stroke(JarvisStyle.cyan.opacity(0.4), lineWidth: 1).frame(width: 52, height: 52)
                        .rotationEffect(.degrees(hands.pinching ? 90 : 0))
                    Circle().fill(.white).frame(width: 4, height: 4)
                }
                .shadow(color: JarvisStyle.cyan, radius: 10)
                .position(cursor)
                .animation(.easeOut(duration: 0.12), value: hands.pinching)
            }
            VStack {
                HStack(spacing: 8) {
                    Image(systemName: hands.engaged ? "hand.raised.fill" : "hand.raised.slash")
                    Text(hands.engaged ? "GESTURES ACTIVE" : "GESTURES PAUSED · OPEN PALM TO START").font(JarvisStyle.label(10)).tracking(2)
                    if !hands.toast.isEmpty { Text("·  " + hands.toast.uppercased()).font(JarvisStyle.label(10)) }
                }
                .foregroundStyle(hands.engaged ? JarvisStyle.cyan : JarvisStyle.dim)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .overlay(Capsule().stroke(JarvisStyle.cyan.opacity(0.3)))
                .padding(.top, 70)
                Spacer()
            }
            if hands.calibrating {
                VStack(spacing: 14) {
                    Text("CALIBRATING DESK · STEP \(min(hands.calibrationStep + 1, 5)) OF 5").font(JarvisStyle.label(12)).tracking(4).foregroundStyle(JarvisStyle.cyan)
                    Text(DeskGestures.prompts[min(hands.calibrationStep, 4)]).font(.system(size: 26, weight: .light)).foregroundStyle(JarvisStyle.text).multilineTextAlignment(.center)
                    if hands.calibrationStep >= 4 {
                        HStack(spacing: 30) {
                            Label(hands.seenLeft ? "LEFT HAND SEEN" : "LEFT HAND…", systemImage: hands.seenLeft ? "checkmark.circle.fill" : "circle")
                            Label(hands.seenRight ? "RIGHT HAND SEEN" : "RIGHT HAND…", systemImage: hands.seenRight ? "checkmark.circle.fill" : "circle")
                        }
                        .font(JarvisStyle.label(12)).foregroundStyle(JarvisStyle.cyan)
                    }
                    Text("Tracking quality \(Int(hands.quality * 100))%  ·  \(Int(hands.fps)) frames a second  ·  Esc to cancel").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                }
                .padding(30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(JarvisStyle.cyan.opacity(0.5)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - The Gestures section: camera, calibration, sensitivity

struct CameraPreview: NSViewRepresentable {
    var session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct GesturesSection: View {
    @ObservedObject private var hands = DeskGestures.shared

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: "Desk camera", symbol: "camera") {
                ZStack {
                    if hands.running {
                        CameraPreview(session: hands.camera.session)
                        // What the tracker sees: fingertips and the calibrated desk area.
                        GeometryReader { geo in
                            Canvas { canvas, size in
                                func place(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
                                let corners = hands.inAir ? {
                                    let w = hands.reach, h = hands.reach * 0.9
                                    return [CGPoint(x: 0.5 - w / 2, y: 0.55 + h / 2), CGPoint(x: 0.5 + w / 2, y: 0.55 + h / 2),
                                            CGPoint(x: 0.5 + w / 2, y: 0.55 - h / 2), CGPoint(x: 0.5 - w / 2, y: 0.55 - h / 2)]
                                }() : hands.corners
                                if corners.count == 4 {
                                    var quad = Path()
                                    quad.move(to: place(corners[0])); corners.dropFirst().forEach { quad.addLine(to: place($0)) }; quad.closeSubpath()
                                    canvas.stroke(quad, with: .color(JarvisStyle.cyan), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                                }
                                for hand in hands.rawHands {
                                    for point in [hand.wrist, hand.thumbTip, hand.indexTip, hand.middleTip, hand.ringTip, hand.littleTip].compactMap({ $0 }) {
                                        let p = place(point)
                                        canvas.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(JarvisStyle.cyan))
                                    }
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                    } else {
                        Text("Camera off").font(JarvisStyle.label(12)).foregroundStyle(JarvisStyle.dim)
                    }
                }
                .frame(height: 380)
                .background(Color.black)
                HStack {
                    Picker("Camera", selection: Binding(get: { hands.cameraID }, set: { hands.useCamera($0) })) {
                        Text("Automatic (iPhone first)").tag("")
                        ForEach(DeskCamera.cameras(), id: \.uniqueID) { Text(DeskCamera.describe($0)).tag($0.uniqueID) }
                    }
                    .frame(maxWidth: 360)
                    Spacer()
                    Button(hands.running ? "STOP CAMERA" : "START CAMERA") { hands.running ? hands.stop() : hands.start() }
                        .buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                }
                Text(hands.cameraText + (hands.running ? "  ·  \(Int(hands.fps)) fps  ·  quality \(Int(hands.quality * 100))%" : ""))
                    .font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                Text("The Studio Display's camera faces you, so it can't see hands resting on the desk, but it works with your hand held up in front of the screen (In the air). For gestures on the desk itself, stand your iPhone above the desk or angled down at it (same Apple Account, Wi-Fi and Bluetooth on) and pick it here. Nothing is recorded: frames are only looked at for hand positions, on this Mac.")
                    .font(.system(size: 12, weight: .light)).foregroundStyle(JarvisStyle.dim)
            }
            VStack(spacing: 18) {
                JarvisPanel(title: hands.inAir ? "Hands in the air" : "Calibration", symbol: hands.inAir ? "hand.raised" : "viewfinder") {
                  Picker("Where your hands are", selection: $hands.inAir) {
                      Text("On the desk (iPhone camera)").tag(false)
                      Text("In the air (Studio Display camera)").tag(true)
                  }
                  .pickerStyle(.segmented)
                  if hands.inAir {
                    Text("No calibration needed. Hold a hand up in front of the screen, about face height, and move it inside the box shown on the camera. Make the box smaller if you have to reach too far.")
                        .font(.system(size: 13, weight: .light))
                    Text("REACH").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                    Slider(value: $hands.reach, in: 0.3...0.9).tint(JarvisStyle.cyan)
                  } else {
                    Text(hands.isCalibrated ? "Your desk is mapped. Recalibrate any time the camera moves." : "Not calibrated yet: map the patch of desk you'll use so a point on it lands on the right spot on screen.")
                        .font(.system(size: 13, weight: .light))
                    HStack(spacing: 16) {
                        Button("CALIBRATE") { hands.beginCalibration() }
                            .gestureTarget("cal.start", title: "Calibrate") { hands.beginCalibration() }
                        if hands.isCalibrated { Button("FORGET") { hands.resetCalibration() } }
                    }
                    .buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                  }
                }
                JarvisPanel(title: "Sensitivity", symbol: "dial.medium") {
                    VStack(alignment: .leading) {
                        Text("PINCH: \(hands.pinchThreshold < 0.28 ? "FIRM" : hands.pinchThreshold > 0.38 ? "LIGHT" : "NORMAL")").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                        Slider(value: $hands.pinchThreshold, in: 0.2...0.5)
                        Toggle("MIRRORED", isOn: $hands.mirror).font(JarvisStyle.label(10)).toggleStyle(.switch)
                        Text("SMOOTHING").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                        Slider(value: $hands.smoothing, in: 0.1...0.9)
                    }
                    .tint(JarvisStyle.cyan)
                }
                JarvisPanel(title: "Gestures", symbol: "hand.raised") {
                    ForEach([("hand.raised", "Open palm (hold)", "Start"), ("hand.point.up.left", "Index finger", "Move the cursor"),
                             ("hand.pinch", "Quick pinch", "Select"), ("arrow.up.and.down.and.arrow.left.and.right", "Pinch and move", "Grab and turn"),
                             ("arrow.left.and.right", "Quick slide", "Next / previous panel"), ("hand.point.up.braille", "Two fingers, forward/back", "Scroll"),
                             ("hands.clap", "Both hands pinching", "Resize and rotate 3D"), ("hand.raised.slash", "Fist (hold)", "Pause")], id: \.1) { item in
                        HStack {
                            Image(systemName: item.0).frame(width: 22).foregroundStyle(JarvisStyle.cyan)
                            Text(item.1).font(.system(size: 13, weight: .light))
                            Spacer()
                            Text(item.2.uppercased()).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.dim)
                        }
                    }
                    Text("Resting your hands does nothing: gestures only start after an open palm and pause themselves after 25 seconds without one. A finger tap on the desk isn't used: one camera can't tell a tap from a hover reliably, so a quick pinch is the click.")
                        .font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
            }
            .frame(width: 400)
        }
    }
}
