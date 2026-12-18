import SwiftUI
import Combine
import AVFoundation
import UniformTypeIdentifiers

/// Hand Mouse Controller as a screen of Life Dashboard: the live camera view with the hand
/// skeleton, calibration, and all of its tuning. Tracking stays off (and the camera dark)
/// until it's switched on here.
struct HandMouseView: View {
    var body: some View {
        HandMouseScreen(tracker: HandMouseHub.shared.model, store: HandMouseHub.shared.store)
    }
}

private struct HandMouseScreen: View {
    @ObservedObject var tracker: HandTrackingViewModel
    @ObservedObject var store: HandMouseStore

    enum Tab: String, CaseIterable, Identifiable {
        case live = "Live"
        case calibration = "Calibration"
        case tuning = "Tuning"

        var id: String { rawValue }
    }

    @State private var tab: Tab = .live
    @State private var canControl = MacControl.canControl
    @State private var cameraAllowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var subtitle: String {
        guard tracker.isOn else { return "Move the pointer with your hand. The camera is off." }
        if tracker.isPaused { return "Paused. Press \(pauseKey) to carry on." }
        switch tracker.cameraStatus {
        case .running: return tracker.currentPose.isValid ? "Tracking your hand." : "Looking for a hand."
        case .starting, .authorized: return "Starting the camera."
        case .notAuthorized: return "Camera access is off."
        case .interrupted: return "The camera was interrupted."
        case .disconnected: return "The camera is disconnected."
        case .error(let message): return message
        }
    }

    private var pauseKey: String {
        KeyCodes.description(keyCode: store.settings.pauseShortcutKeyCode, modifiers: store.settings.pauseShortcutModifiers)
    }

    private var trackingBinding: Binding<Bool> {
        Binding(
            get: { tracker.isOn },
            set: { wanted in
                if wanted {
                    tracker.start()
                } else {
                    tracker.stop()
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Hand Mouse", subtitle: subtitle) {
                    HStack(spacing: 12) {
                        Picker("Section", selection: $tab) {
                            ForEach(Tab.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 280)
                        Toggle("Tracking", isOn: trackingBinding)
                            .toggleStyle(.switch)
                    }
                }

                if !canControl || !cameraAllowed {
                    permissions
                }

                switch tab {
                case .live:
                    live
                case .calibration:
                    Surface {
                        if tracker.isOn {
                            CalibrationWizardView(viewModel: tracker, settingsStore: store)
                                .frame(minHeight: 520)
                        } else {
                            EmptyHint(symbol: "scope", title: "Turn tracking on to calibrate",
                                      message: "Calibration needs the camera so it can see where your hand reaches.")
                        }
                    }
                case .tuning:
                    HandMouseTuning(store: store, tracker: tracker)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1300, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onReceive(poll) { _ in
            canControl = MacControl.canControl
            cameraAllowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        }
    }

    private var permissions: some View {
        Surface {
            VStack(alignment: .leading, spacing: 10) {
                Text("Two permissions are needed")
                    .font(.headline)
                permissionRow("Camera", detail: "To see your hand.", granted: cameraAllowed) {
                    AVCaptureDevice.requestAccess(for: .video) { _ in }
                    MacControl.openPrivacySettings("Privacy_Camera")
                }
                permissionRow("Accessibility", detail: "To move the pointer and click.", granted: canControl) {
                    MacControl.askToControl()
                    MacControl.openPrivacySettings("Privacy_Accessibility")
                }
            }
        }
    }

    private func permissionRow(_ name: String, detail: String, granted: Bool, fix: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Theme.good : Theme.ember)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Allow…", action: fix)
            }
        }
    }

    // MARK: Live

    @ViewBuilder
    private var live: some View {
        if tracker.isOn {
            HStack(alignment: .top, spacing: Theme.gap) {
                Surface(padding: 12) {
                    VStack(spacing: 12) {
                        ZStack(alignment: .topLeading) {
                            CameraPreviewView(session: tracker.cameraManager.previewSession)
                            HandSkeletonOverlay(pose: tracker.currentPose)
                            GestureBadgeView(gesture: tracker.lastGesture)
                                .padding(12)
                        }
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        HStack(spacing: 10) {
                            Button {
                                tracker.togglePause()
                            } label: {
                                Label(tracker.isPaused ? "Resume" : "Pause", systemImage: tracker.isPaused ? "play.fill" : "pause.fill")
                            }
                            Button("Recalibrate") { tab = .calibration }
                            Spacer()
                            Text("\(pauseKey) pauses from anywhere")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                VStack(spacing: Theme.gap) {
                    HStack(spacing: Theme.gap) {
                        StatTile(value: String(format: "%.0f", tracker.fps), label: "Frames a second")
                        StatTile(value: String(format: "%.0f%%", tracker.currentPose.overallConfidence * 100), label: "Confidence")
                    }
                    gestures
                }
                .frame(width: 360)
            }
        } else {
            HStack(alignment: .top, spacing: Theme.gap) {
                Surface {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Tracking is off")
                            .font(.headline)
                        Text("Switch it on and the Mac's camera follows your index finger to move the pointer. Pinch to click. The camera only runs while this is on.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Turn tracking on") { tracker.start() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                gestures
                    .frame(width: 360)
            }
        }
    }

    private var gestures: some View {
        Panel("Gestures") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                gesture("hand.point.up.left.fill", "Move", "Point with your index finger")
                gesture("hand.pinch.fill", "Click", "Pinch thumb and index")
                gesture("hand.tap.fill", "Double-click", "Two quick pinches")
                gesture("hand.draw.fill", "Drag", "Pinch and hold, then move")
                gesture("hand.point.up.fill", "Right-click", "Pinch thumb and middle finger")
                gesture("arrow.up.arrow.down", "Scroll", "Two fingers up, move up or down")
                gesture("square.grid.3x3.fill", "Mission Control", "Hold an open palm still")
                gesture("arrow.left.arrow.right", "Switch desktop", "Sweep an open palm sideways")
            }
        }
    }

    private func gesture(_ symbol: String, _ name: String, _ how: String) -> some View {
        GridRow {
            Image(systemName: symbol)
                .foregroundStyle(Theme.accent)
                .frame(width: 22)
            Text(name)
            Text(how)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Tuning

/// Every adjustable threshold from the original settings window.
private struct HandMouseTuning: View {
    @ObservedObject var store: HandMouseStore
    @ObservedObject var tracker: HandTrackingViewModel
    @State private var isRecordingShortcut = false
    @State private var shortcutMonitor: Any? = nil

    private var shortcutTitle: String {
        if isRecordingShortcut { return "Press a key" }
        return KeyCodes.description(keyCode: store.settings.pauseShortcutKeyCode,
                                    modifiers: store.settings.pauseShortcutModifiers)
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.gap) {
            VStack(spacing: Theme.gap) {
                Panel("Motion") {
                    VStack(spacing: 10) {
                        slider("Sensitivity", $store.settings.sensitivity, 0.2...3.0)
                        slider("Smoothing", $store.settings.smoothingMinCutoff, 0.1...5.0)
                        slider("Responsiveness", $store.settings.smoothingBeta, 0.0...0.5)
                        slider("Acceleration", $store.settings.acceleration, 0...2)
                        slider("Deadzone", $store.settings.deadzoneRadius, 0...0.02)
                        Toggle("Invert left and right", isOn: $store.settings.invertX)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Toggle("Invert up and down", isOn: $store.settings.invertY)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Toggle("Keep the pointer on the main screen", isOn: $store.settings.confineCursorToSingleScreen)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Panel("Camera") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Camera", selection: $store.settings.cameraUniqueID) {
                            Text("System default").tag(String?.none)
                            ForEach(tracker.cameraManager.availableDevices, id: \.uniqueID) { device in
                                Text("\(device.localizedName) (\(CameraManager.typeLabel(for: device)))")
                                    .tag(String?.some(device.uniqueID))
                            }
                        }
                        Picker("Frame rate", selection: $store.settings.targetFrameRate) {
                            Text("30 a second").tag(30.0)
                            Text("60 a second").tag(60.0)
                        }
                        .pickerStyle(.segmented)
                        Button("Look for cameras again") {
                            tracker.cameraManager.rescanDevices()
                        }
                    }
                }
            }
            VStack(spacing: Theme.gap) {
                Panel("Gestures") {
                    VStack(spacing: 10) {
                        slider("Pinch distance", $store.settings.pinchThreshold, 0.02...0.09)
                        slider("Release distance", $store.settings.pinchReleaseThreshold, 0.03...0.12)
                        slider("Hold before dragging (s)", $store.settings.dragHoldDuration, 0.05...0.6)
                        slider("Double-click gap (s)", $store.settings.doubleClickInterval, 0.15...0.8)
                        slider("Scroll speed", $store.settings.scrollSensitivity, 200...2000)
                    }
                }
                Panel("Behaviour") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Show a ripple where a click lands", isOn: $store.settings.clickFeedbackEnabled)
                        HStack {
                            Text("Pause shortcut")
                            Spacer()
                            Button(shortcutTitle, action: recordShortcut)
                        }
                        HStack {
                            Button("Export settings…", action: exportSettings)
                            Button("Import settings…", action: importSettings)
                        }
                        Text("Import accepts a settings file exported from the standalone Hand Mouse Controller app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onChange(of: store.settings.cameraUniqueID) { _, newValue in
            if tracker.isOn {
                tracker.cameraManager.switchDevice(to: newValue, frameRate: store.settings.targetFrameRate)
            }
        }
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: range.upperBound > 10 ? "%.0f" : "%.3f", value.wrappedValue))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range)
                .controlSize(.small)
                .accessibilityLabel(label)
        }
    }

    private func recordShortcut() {
        guard !isRecordingShortcut else { return }
        isRecordingShortcut = true
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            store.settings.pauseShortcutKeyCode = event.keyCode
            store.settings.pauseShortcutModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
            isRecordingShortcut = false
            if let monitor = shortcutMonitor { NSEvent.removeMonitor(monitor) }
            shortcutMonitor = nil
            return nil
        }
    }

    private func exportSettings() {
        guard let data = store.exportData() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "HandMouseController-Settings.json"
        panel.allowedContentTypes = [UTType.json]
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url)
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.json]
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            store.importData(data)
        }
    }
}
