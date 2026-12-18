// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics

/// Describes the rectangle, in the camera's normalized 0...1 space, that
/// the user's hand comfortably sweeps across. That rectangle is stretched
/// to cover the full screen (or virtual desktop) so every corner is
/// reachable without straining.
struct CalibrationProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var topLeft: CGPoint          // normalized camera-space corner
    var bottomRight: CGPoint      // normalized camera-space corner
    var handSizeReference: Double // average measured wrist-to-middle-tip length, for sanity checks
    var createdAt: Date = Date()

    static func makeDefault() -> CalibrationProfile {
        CalibrationProfile(
            name: "Default",
            topLeft: CGPoint(x: 0.25, y: 0.75),
            bottomRight: CGPoint(x: 0.75, y: 0.25),
            handSizeReference: 0.22
        )
    }
}
