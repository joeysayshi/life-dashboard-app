// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics
import Combine

/// Drives the step-by-step calibration wizard: positioning guidance, hand
/// size measurement, capturing the comfortable top-left/bottom-right
/// corners, a live sensitivity test, and finally saving a named profile.
@MainActor
final class CalibrationViewModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case introduction
        case positionCamera
        case measureHandSize
        case topLeftCorner
        case bottomRightCorner
        case testSensitivity
        case nameAndSave
    }

    @Published var step: Step = .introduction
    @Published var capturedTopLeft: CGPoint?
    @Published var capturedBottomRight: CGPoint?
    @Published var measuredHandSize: Double = 0.22
    @Published var profileName: String = "My Calibration"
    @Published var previewSensitivity: Double = 1.4
    @Published var countdown: Int = 0

    private var countdownTimer: Timer?

    func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else { return }
        step = next
    }

    func back() {
        guard step.rawValue > 0, let previous = Step(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    /// Captures the current index fingertip position after a short
    /// countdown, giving the user time to hold their hand steady at that
    /// screen corner.
    func captureCorner(currentIndexTip: CGPoint?, isTopLeft: Bool) {
        countdown = 3
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { return }
                self.countdown -= 1
                if self.countdown <= 0 {
                    timer.invalidate()
                    if isTopLeft {
                        self.capturedTopLeft = currentIndexTip
                    } else {
                        self.capturedBottomRight = currentIndexTip
                    }
                }
            }
        }
    }

    func measureHandSize(wrist: CGPoint?, middleTip: CGPoint?) {
        guard let wrist, let middleTip else { return }
        let dx = Double(wrist.x - middleTip.x)
        let dy = Double(wrist.y - middleTip.y)
        measuredHandSize = (dx * dx + dy * dy).squareRoot()
    }

    func buildProfile() -> CalibrationProfile? {
        guard let topLeft = capturedTopLeft, let bottomRight = capturedBottomRight else { return nil }
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Calibration \(Date().formatted(date: .abbreviated, time: .shortened))"
            : profileName
        return CalibrationProfile(
            name: name, topLeft: topLeft, bottomRight: bottomRight,
            handSizeReference: measuredHandSize
        )
    }

    func reset() {
        step = .introduction
        capturedTopLeft = nil
        capturedBottomRight = nil
        countdownTimer?.invalidate()
    }
}
