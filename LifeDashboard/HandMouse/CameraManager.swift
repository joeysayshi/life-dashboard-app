// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import AVFoundation
import CoreMedia

protocol CameraManagerDelegate: AnyObject {
    func cameraManager(_ manager: CameraManager, didOutput sampleBuffer: CMSampleBuffer)
}

enum CameraStatus: Equatable {
    case notAuthorized
    case authorized
    case starting
    case running
    case interrupted(reason: String)
    case disconnected
    case error(String)
}

/// Owns the AVCaptureSession, handles permission requests, device
/// selection, and frame rate configuration, and automatically restarts the
/// session if the camera is unplugged or the session is interrupted.
final class CameraManager: NSObject, ObservableObject {
    @Published private(set) var status: CameraStatus = .notAuthorized
    @Published private(set) var availableDevices: [AVCaptureDevice] = []

    weak var delegate: CameraManagerDelegate?

    /// Exposed read-only so SwiftUI's AVCaptureVideoPreviewLayer can attach
    /// to the same session that's feeding frames to the tracking engine.
    var previewSession: AVCaptureSession { session }

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.handmouse.camera.session")
    private let videoOutput = AVCaptureVideoDataOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var reconnectWorkItem: DispatchWorkItem?
    private var reconnectAttempts = 0

    override init() {
        super.init()
        refreshAvailableDevices()
        NotificationCenter.default.addObserver(
            self, selector: #selector(deviceListChanged),
            name: .AVCaptureDeviceWasConnected, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(deviceListChanged),
            name: .AVCaptureDeviceWasDisconnected, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionWasInterrupted(_:)),
            name: .AVCaptureSessionWasInterrupted, object: session)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionInterruptionEnded(_:)),
            name: .AVCaptureSessionInterruptionEnded, object: session)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionRuntimeError(_:)),
            name: .AVCaptureSessionRuntimeError, object: session)
    }

    // MARK: - Permission

    func requestAccessAndStart(preferredDeviceID: String?, frameRate: Double) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            status = .authorized
            start(preferredDeviceID: preferredDeviceID, frameRate: frameRate)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.status = granted ? .authorized : .notAuthorized
                    if granted { self.start(preferredDeviceID: preferredDeviceID, frameRate: frameRate) }
                }
            }
        default:
            status = .notAuthorized
        }
    }

    // MARK: - Session control

    func start(preferredDeviceID: String?, frameRate: Double) {
        DispatchQueue.main.async { self.status = .starting }
        sessionQueue.async { [weak self] in
            self?.configureAndStart(preferredDeviceID: preferredDeviceID, frameRate: frameRate)
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.status = .disconnected }
        }
    }

    func switchDevice(to deviceID: String?, frameRate: Double) {
        start(preferredDeviceID: deviceID, frameRate: frameRate)
    }

    private func configureAndStart(preferredDeviceID: String?, frameRate: Double) {
        // NOTE: commitConfiguration() is called explicitly at each exit
        // point below rather than via `defer`. startRunning() is not
        // allowed to run while a beginConfiguration/commitConfiguration
        // transaction is still open, and `defer` only fires when this
        // function returns -- which is *after* the startRunning() call
        // further down, not before it. Deferring the commit was the bug.
        session.beginConfiguration()

        session.sessionPreset = .high

        if let current = currentInput {
            session.removeInput(current)
            currentInput = nil
        }

        guard let device = selectDevice(preferredID: preferredDeviceID) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.status = .error("No camera found") }
            scheduleReconnect(preferredDeviceID: preferredDeviceID, frameRate: frameRate)
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                DispatchQueue.main.async { self.status = .error("Cannot add camera input") }
                return
            }
            session.addInput(input)
            currentInput = input

            configureFrameRate(for: device, target: frameRate)

            if session.outputs.isEmpty {
                videoOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)
                if session.canAddOutput(videoOutput) {
                    session.addOutput(videoOutput)
                }
            }

            if let connection = videoOutput.connection(with: .video) {
                connection.isEnabled = true
                if connection.isVideoMirroringSupported {
                    // Mirror the feed so hand motion feels natural, the way
                    // looking in a mirror does (move right -> cursor right).
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = true
                }
            }

            // Commit the configuration transaction BEFORE starting the
            // session -- startRunning() must not be called while a
            // beginConfiguration/commitConfiguration pair is still open.
            session.commitConfiguration()

            if !session.isRunning {
                session.startRunning()
            }
            reconnectAttempts = 0
            DispatchQueue.main.async { self.status = .running }
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async { self.status = .error(error.localizedDescription) }
            scheduleReconnect(preferredDeviceID: preferredDeviceID, frameRate: frameRate)
        }
    }

    private func configureFrameRate(for device: AVCaptureDevice, target: Double) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard !ranges.isEmpty else { return }

        // Pick whichever supported range's max frame rate is closest to what
        // was asked for, then use THAT range's own CMTime durations
        // verbatim. Reconstructing our own CMTime from a rounded Double
        // (e.g. CMTime(value: 1, timescale: 30) for "30 fps") can land a few
        // parts-per-million outside what some cameras -- notably Continuity
        // Camera / other virtual devices -- report as their exact supported
        // duration (e.g. 1000000/30000030s instead of a clean 1/30s). That
        // mismatch throws an uncatchable Objective-C exception at runtime
        // even though the numbers look equal, so we avoid ever constructing
        // our own CMTime here.
        let bestRange = ranges.min(by: { abs($0.maxFrameRate - target) < abs($1.maxFrameRate - target) }) ?? ranges[0]

        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = bestRange.minFrameDuration
            device.activeVideoMaxFrameDuration = bestRange.maxFrameDuration
            device.unlockForConfiguration()
        } catch {
            HandMouseLog.note("Could not lock device for frame rate configuration: \(error)")
        }
    }

    /// SDKs before macOS 14 use `.externalUnknown`; macOS 14+ deprecates it
    /// in favor of `.external`. Branching keeps this compiling cleanly
    /// across the macOS 13 minimum target and newer SDKs.
    ///
    /// `.deskViewCamera` is gated behind macOS 14 as a conservative safety
    /// margin -- Desk View itself shipped in macOS 13 (Ventura), so this
    /// symbol may well be available there too, but availability guesses
    /// have bitten this project twice already, so this errs toward "always
    /// compiles" over "available on the oldest possible OS." If you're
    /// building for macOS 13 specifically and confirm `.deskViewCamera`
    /// compiles fine there, feel free to loosen this to `macOS 13.0`.
    private func discoveryDeviceTypes() -> [AVCaptureDevice.DeviceType] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types.append(.external)
            types.append(.deskViewCamera)
        } else {
            types.append(.externalUnknown)
        }
        return types
    }

    /// Human-readable label for a device's type, used in the camera picker
    /// so Desk View, external, and built-in cameras are easy to tell apart
    /// even when their `localizedName` alone doesn't make that obvious.
    static func typeLabel(for device: AVCaptureDevice) -> String {
        switch device.deviceType {
        case .builtInWideAngleCamera: return "Built-in"
        default: break
        }
        if #available(macOS 14.0, *) {
            switch device.deviceType {
            case .deskViewCamera: return "Desk View"
            case .external: return "External"
            default: break
            }
        } else if device.deviceType == .externalUnknown {
            return "External"
        }
        return "Camera"
    }

    /// Re-scans for currently connected/available cameras. Useful right
    /// after enabling Desk View or connecting/disconnecting an external or
    /// Continuity Camera device, since the picker only reflects whatever
    /// was found at the last scan.
    func rescanDevices() {
        refreshAvailableDevices()
    }

    private func selectDevice(preferredID: String?) -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: discoveryDeviceTypes(), mediaType: .video, position: .unspecified)
        if let preferredID, let match = discovery.devices.first(where: { $0.uniqueID == preferredID }) {
            return match
        }
        return discovery.devices.first
    }

    @objc private func deviceListChanged() {
        refreshAvailableDevices()
        // If our active device just disappeared, fall back automatically.
        if let current = currentInput?.device, !AVCaptureDevice.DiscoverySession(
            deviceTypes: discoveryDeviceTypes(), mediaType: .video, position: .unspecified
        ).devices.contains(current) {
            scheduleReconnect(preferredDeviceID: nil, frameRate: 60)
        }
    }

    private func refreshAvailableDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: discoveryDeviceTypes(), mediaType: .video, position: .unspecified)
        DispatchQueue.main.async { self.availableDevices = discovery.devices }
    }

    // MARK: - Auto reconnect

    @objc private func sessionWasInterrupted(_ note: Notification) {
        // Note: AVCaptureSession.InterruptionReason and its userInfo key are
        // only available on iOS / Mac Catalyst -- native macOS doesn't expose
        // a typed interruption reason (those reasons are tied to iOS's
        // foreground/background app lifecycle, which doesn't apply the same
        // way to a normal Mac app). We still get the notification itself on
        // macOS, so we just report that an interruption happened.
        DispatchQueue.main.async { self.status = .interrupted(reason: "Camera session interrupted") }
    }

    @objc private func sessionInterruptionEnded(_ note: Notification) {
        DispatchQueue.main.async { self.status = .running }
    }

    @objc private func sessionRuntimeError(_ note: Notification) {
        DispatchQueue.main.async { self.status = .error("Camera runtime error, reconnecting...") }
        scheduleReconnect(preferredDeviceID: currentInput?.device.uniqueID, frameRate: 60)
    }

    private func scheduleReconnect(preferredDeviceID: String?, frameRate: Double) {
        reconnectWorkItem?.cancel()
        reconnectAttempts += 1
        let delay = min(0.5 * Double(reconnectAttempts), 5.0) // exponential-ish backoff, capped at 5s
        let work = DispatchWorkItem { [weak self] in
            self?.configureAndStart(preferredDeviceID: preferredDeviceID, frameRate: frameRate)
        }
        reconnectWorkItem = work
        sessionQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        delegate?.cameraManager(self, didOutput: sampleBuffer)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Frame dropped under load; the next frame will arrive shortly. No action needed --
        // dropping late frames instead of queueing them is what keeps latency low.
    }
}
