// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics

/// A snapshot of tracked hand landmarks for a single video frame.
/// All points are normalized to the 0...1 range in Vision's coordinate
/// space (origin at the bottom-left of the image).
struct HandPose: Equatable {
    struct Point: Equatable {
        var location: CGPoint
        var confidence: Float
    }

    var wrist: Point?
    var thumbTip: Point?
    var thumbIP: Point?
    var indexTip: Point?
    var indexPIP: Point?
    var indexMCP: Point?
    var middleTip: Point?
    var middleMCP: Point?
    var ringTip: Point?
    var ringMCP: Point?
    var littleTip: Point?
    var littleMCP: Point?

    /// Average confidence across every joint that was detected this frame.
    var overallConfidence: Float

    /// True once enough joints were found to consider the hand "tracked".
    /// Cursor position and gestures both key off this.
    var isValid: Bool

    static let empty = HandPose(
        wrist: nil, thumbTip: nil, thumbIP: nil,
        indexTip: nil, indexPIP: nil, indexMCP: nil,
        middleTip: nil, middleMCP: nil,
        ringTip: nil, ringMCP: nil,
        littleTip: nil, littleMCP: nil,
        overallConfidence: 0, isValid: false
    )

    /// Euclidean distance between two optional joints in normalized space.
    /// Returns nil if either joint wasn't detected this frame.
    static func distance(_ a: Point?, _ b: Point?) -> Double? {
        guard let a, let b else { return nil }
        let dx = Double(a.location.x - b.location.x)
        let dy = Double(a.location.y - b.location.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Simple, fast "is this finger extended" heuristic: a fingertip is
    /// considered extended when it sits noticeably farther from the wrist
    /// than its own knuckle does. Used for scroll / open-palm gestures.
    static func isExtended(tip: Point?, knuckle: Point?, wrist: Point?) -> Bool {
        guard let tip, let knuckle, let wrist else { return false }
        let tipDist = distance(tip, wrist) ?? 0
        let knuckleDist = distance(knuckle, wrist) ?? 0
        return tipDist > knuckleDist * 1.25
    }
}
