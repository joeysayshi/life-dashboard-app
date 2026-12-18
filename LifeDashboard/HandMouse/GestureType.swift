// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation

enum GestureType: String, Codable, CaseIterable, Equatable {
    case none
    case leftClick
    case rightClick
    case doubleClick
    case dragStart
    case dragging
    case dragEnd
    case scroll
    case missionControl
    case swipeLeft
    case swipeRight
}

/// A single recorded sample, used by Debug Mode to export raw gesture data
/// for offline threshold tuning.
struct GestureSample: Codable {
    let timestamp: TimeInterval
    let thumbIndexDistance: Double
    let thumbMiddleDistance: Double
    let indexTipConfidence: Double
    let recognizedGesture: GestureType
}
