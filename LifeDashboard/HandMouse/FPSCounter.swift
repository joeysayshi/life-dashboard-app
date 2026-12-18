// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation

/// Rolling-average FPS counter fed one timestamp per processed frame.
final class FPSCounter {
    private var timestamps: [TimeInterval] = []
    private let window: TimeInterval = 1.0

    func tick(at timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Double {
        timestamps.append(timestamp)
        timestamps.removeAll { timestamp - $0 > window }
        guard timestamps.count > 1 else { return 0 }
        let span = timestamps.last! - timestamps.first!
        guard span > 0 else { return 0 }
        return Double(timestamps.count - 1) / span
    }
}
