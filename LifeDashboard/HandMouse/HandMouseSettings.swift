// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation

/// Every user-tunable behavior lives in this single Codable struct so it
/// can be persisted, exported, and imported as one unit.
struct HandMouseSettings: Codable, Equatable {
    // Motion
    var sensitivity: Double = 1.4              // 0.2 ... 3.0 -- shrinks/grows the calibrated rectangle
    var smoothingMinCutoff: Double = 1.0        // One Euro filter: lower = smoother, more lag
    var smoothingBeta: Double = 0.02            // One Euro filter: higher = snappier on fast moves
    var acceleration: Double = 1.0              // 0 = none, up to 2 = strong boost on fast moves
    var deadzoneRadius: Double = 0.004          // normalized units; ignores jitter smaller than this
    var invertX: Bool = false
    var invertY: Bool = false

    // Gestures
    var pinchThreshold: Double = 0.045          // normalized distance below which fingers count as "pinched"
    var pinchReleaseThreshold: Double = 0.065   // hysteresis: must open past this to release
    var dragHoldDuration: Double = 0.18         // seconds a pinch must be held before it becomes a drag
    var doubleClickInterval: Double = 0.35      // seconds between pinches to register as a double click
    var scrollSensitivity: Double = 900.0       // pixels per normalized unit of vertical travel

    // Camera
    var cameraUniqueID: String? = nil           // nil = system default
    var targetFrameRate: Double = 60

    // Behavior
    var launchAtLogin: Bool = false
    var pauseShortcutKeyCode: UInt16 = 53       // Escape by default
    var pauseShortcutModifiers: UInt = 0        // NSEvent.ModifierFlags rawValue; 0 = no modifier
    var soundEffectsEnabled: Bool = true
    var clickFeedbackEnabled: Bool = true       // shows a brief ripple wherever a gesture click lands
    var debugModeEnabled: Bool = false

    // Multi-monitor
    var confineCursorToSingleScreen: Bool = false

    // Active calibration profile
    var activeCalibrationProfileID: UUID? = nil

    static let `default` = HandMouseSettings()
}
