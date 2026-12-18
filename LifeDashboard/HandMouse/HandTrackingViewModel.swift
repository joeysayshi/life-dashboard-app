// Brought across from HandMouseController. Changes from the standalone app: tracking is
// opt-in (off until switched on from the Hand Mouse screen), the camera is released when it
// is off, and the pause shortcut is only armed while tracking is on.

import Foundation
import Combine
import CoreGraphics
import CoreMedia
import AppKit

/// The central orchestrator: owns the camera, the Vision tracking engine,
/// the smoothing filter, the coordinate mapper, the gesture recognizer, and
/// the mouse controller, and wires them together into one low-latency
/// pipeline. Also publishes everything the UI needs (pose, FPS, CPU,
/// camera status) as @Published properties.
@MainActor
final class HandTrackingViewModel: ObservableObject {
    // Published state consumed by the UI
    @Published var currentPose: HandPose = .empty
    @Published var cursorScreenPoint: CGPoint = .zero
    @Published var fps: Double = 0
    /// Whether hand tracking is switched on at all. Off means the camera is off.
    @Published private(set) var isOn: Bool = false
    @Published var cameraStatus: CameraStatus = .notAuthorized
    @Published var isPaused: Bool = false
    @Published var lastGesture: GestureType = .none

    let settingsStore: HandMouseStore
    let cameraManager = CameraManager()

    private let trackingEngine = HandTrackingEngine()
    private let mouseController = MouseController()
    private var gestureRecognizer: GestureRecognizer
    private var filter: OneEuroFilter2D
    private let fpsCounter = FPSCounter()

    private var globalPauseMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private var hasInitializedCursor = false
    private var debugSamples: [GestureSample] = []

    init(settingsStore: HandMouseStore) {
        self.settingsStore = settingsStore
        self.gestureRecognizer = GestureRecognizer(settings: settingsStore.settings)
        self.filter = OneEuroFilter2D(
            minCutoff: settingsStore.settings.smoothingMinCutoff,
            beta: settingsStore.settings.smoothingBeta
        )

        trackingEngine.delegate = self
        cameraManager.delegate = self
        gestureRecognizer.delegate = self

        cameraManager.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.cameraStatus = $0 }
            .store(in: &cancellables)

        settingsStore.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSettings in
                self?.applySettingsChange(newSettings)
            }
            .store(in: &cancellables)

    }

    /// Turns tracking on: asks for the camera if needed, starts it, and arms the pause shortcut.
    func start() {
        guard !isOn else { return }
        isOn = true
        isPaused = false
        hasInitializedCursor = false
        gestureRecognizer.reset()
        filter.reset()
        installPauseShortcut(settingsStore.settings)
        cameraManager.requestAccessAndStart(
            preferredDeviceID: settingsStore.settings.cameraUniqueID,
            frameRate: settingsStore.settings.targetFrameRate
        )
    }

    /// Turns tracking off and releases the camera.
    func stop() {
        guard isOn else { return }
        isOn = false
        mouseController.endDrag(at: cursorScreenPoint)
        removePauseShortcut()
        cameraManager.stop()
        currentPose = .empty
        lastGesture = .none
        fps = 0
    }

    /// Holds the pointer still without turning the camera off (used while Joey has the mouse).
    func setPaused(_ paused: Bool) {
        guard isOn, isPaused != paused else { return }
        togglePause()
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            mouseController.endDrag(at: cursorScreenPoint)
            gestureRecognizer.reset()
            filter.reset()
        }
    }

    func exportDebugSamples() -> URL? {
        guard let data = try? JSONEncoder().encode(debugSamples) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("handmouse-gesture-log-\(Int(Date().timeIntervalSince1970)).json")
        try? data.write(to: url)
        return url
    }

    private func applySettingsChange(_ newSettings: HandMouseSettings) {
        gestureRecognizer.settings = newSettings
        filter.update(minCutoff: newSettings.smoothingMinCutoff, beta: newSettings.smoothingBeta)
        if isOn { installPauseShortcut(newSettings) }
    }

    private func removePauseShortcut() {
        if let existing = globalPauseMonitor {
            NSEvent.removeMonitor(existing)
            globalPauseMonitor = nil
        }
    }

    private func installPauseShortcut(_ settings: HandMouseSettings) {
        removePauseShortcut()
        globalPauseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return }
            let modifiersMatch = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
                == settings.pauseShortcutModifiers
            if event.keyCode == settings.pauseShortcutKeyCode && modifiersMatch {
                Task { @MainActor in self.togglePause() }
            }
        }
    }

    /// The core per-frame pipeline: raw hand point -> calibrated absolute
    /// screen point -> One Euro smoothing -> deadzone -> acceleration ->
    /// move the real cursor -> feed the gesture recognizer.
    ///
    /// Acceleration is applied as a transient boost on top of the freshly
    /// computed absolute position each frame (not accumulated into state),
    /// so a fast flick moves the cursor extra far without ever permanently
    /// drifting away from where your hand is actually pointing.
    private func handlePoseUpdate(_ pose: HandPose, timestamp: TimeInterval) {
        currentPose = pose
        fps = fpsCounter.tick()

        guard isOn, !isPaused, pose.isValid, let indexTip = pose.indexTip else { return }

        let profile = settingsStore.activeProfile
        let s = settingsStore.settings
        let mapper = CoordinateMapper(
            profile: profile, invertX: s.invertX, invertY: s.invertY,
            confineToSingleScreen: s.confineCursorToSingleScreen,
            sensitivity: s.sensitivity
        )

        let basePoint = mapper.map(handPoint: indexTip.location)
        let smoothed = filter.filter(basePoint, timestamp: timestamp)

        if !hasInitializedCursor {
            hasInitializedCursor = true
            cursorScreenPoint = smoothed
            mouseController.moveCursor(to: smoothed)
            gestureRecognizer.process(pose: pose, mappedCursorPoint: smoothed, timestamp: timestamp)
            return
        }

        let desktop = CoordinateMapper.virtualDesktopFrame(confineToMain: s.confineCursorToSingleScreen)
        let dx = smoothed.x - cursorScreenPoint.x
        let dy = smoothed.y - cursorScreenPoint.y
        let dist = (dx * dx + dy * dy).squareRoot()

        // Deadzone: hold position through tiny jitter instead of chasing it.
        let deadzonePixels = s.deadzoneRadius * desktop.width
        guard dist >= deadzonePixels else {
            // Still feed drag/scroll gestures so a held pinch keeps dragging
            // smoothly even while the hand is essentially stationary.
            gestureRecognizer.process(pose: pose, mappedCursorPoint: cursorScreenPoint, timestamp: timestamp)
            return
        }

        let velocity = dist / max(1.0 / 240.0, 1.0 / max(fps, 30)) // pixels/sec, approx
        let accelBoost = 1.0 + s.acceleration * min(velocity / 3000.0, 2.0)
        let boosted = CGPoint(x: cursorScreenPoint.x + dx * accelBoost, y: cursorScreenPoint.y + dy * accelBoost)
        let clamped = CGPoint(
            x: min(max(boosted.x, desktop.minX), desktop.maxX),
            y: min(max(boosted.y, desktop.minY), desktop.maxY)
        )

        cursorScreenPoint = clamped
        mouseController.moveCursor(to: clamped)
        gestureRecognizer.process(pose: pose, mappedCursorPoint: clamped, timestamp: timestamp)

        if s.debugModeEnabled {
            recordDebugSample(pose: pose, timestamp: timestamp)
        }
    }

    private func recordDebugSample(pose: HandPose, timestamp: TimeInterval) {
        let sample = GestureSample(
            timestamp: timestamp,
            thumbIndexDistance: HandPose.distance(pose.thumbTip, pose.indexTip) ?? -1,
            thumbMiddleDistance: HandPose.distance(pose.thumbTip, pose.middleTip) ?? -1,
            indexTipConfidence: Double(pose.indexTip?.confidence ?? 0),
            recognizedGesture: lastGesture
        )
        debugSamples.append(sample)
        if debugSamples.count > 5000 { debugSamples.removeFirst() }
    }

}

// MARK: - CameraManagerDelegate

extension HandTrackingViewModel: CameraManagerDelegate {
    nonisolated func cameraManager(_ manager: CameraManager, didOutput sampleBuffer: CMSampleBuffer) {
        trackingEngine.process(sampleBuffer: sampleBuffer)
    }
}

// MARK: - HandTrackingEngineDelegate

extension HandTrackingViewModel: HandTrackingEngineDelegate {
    nonisolated func handTrackingEngine(_ engine: HandTrackingEngine, didDetect pose: HandPose, timestamp: TimeInterval) {
        Task { @MainActor in
            self.handlePoseUpdate(pose, timestamp: timestamp)
        }
    }
}

// MARK: - GestureRecognizerDelegate

extension HandTrackingViewModel: GestureRecognizerDelegate {
    nonisolated func gestureRecognizer(_ recognizer: GestureRecognizer, didRecognize gesture: GestureType, at point: CGPoint) {
        Task { @MainActor in
            self.lastGesture = gesture
            let feedbackEnabled = self.settingsStore.settings.clickFeedbackEnabled

            switch gesture {
            case .leftClick:
                self.mouseController.leftClick(at: point)
                if feedbackEnabled { ClickFeedbackController.shared.showRipple(at: point, kind: .leftClick) }
            case .rightClick:
                self.mouseController.rightClick(at: point)
                if feedbackEnabled { ClickFeedbackController.shared.showRipple(at: point, kind: .rightClick) }
            case .doubleClick:
                self.mouseController.doubleClick(at: point)
                if feedbackEnabled { ClickFeedbackController.shared.showRipple(at: point, kind: .doubleClick) }
            case .dragStart:
                self.mouseController.beginDrag(at: point)
                if feedbackEnabled { ClickFeedbackController.shared.showRipple(at: point, kind: .dragStart) }
            case .dragging: break // movement already sent via moveCursor every frame
            case .dragEnd:
                self.mouseController.endDrag(at: point)
                if feedbackEnabled { ClickFeedbackController.shared.showRipple(at: point, kind: .dragEnd) }
            case .missionControl: self.mouseController.triggerMissionControl()
            case .swipeLeft: self.mouseController.switchDesktop(direction: .left)
            case .swipeRight: self.mouseController.switchDesktop(direction: .right)
            case .scroll, .none: break
            }
        }
    }

    nonisolated func gestureRecognizer(_ recognizer: GestureRecognizer, didScroll deltaY: Double, deltaX: Double) {
        Task { @MainActor in
            self.mouseController.scroll(deltaY: Int32(deltaY), deltaX: Int32(deltaX))
        }
    }
}
