// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation

/// Tracks timing and hysteresis state that the recognizer needs to keep
/// between frames, kept separate from the recognition logic for clarity.
struct PinchState {
    var isPinchingLeft = false      // thumb + index
    var isPinchingRight = false     // thumb + middle
    var pinchStartTime: TimeInterval?
    var lastClickTime: TimeInterval = 0
    var isDragging = false
    var isScrolling = false
    var lastScrollY: Double?
    var lastSystemGestureTime: TimeInterval?
}
