// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics
import AppKit

/// Converts a normalized hand position (0...1, Vision coordinate space,
/// origin bottom-left) into an absolute macOS screen coordinate, honoring
/// the active calibration rectangle, sensitivity, inversion, and
/// multi-monitor layout.
struct CoordinateMapper {
    var profile: CalibrationProfile
    var invertX: Bool
    var invertY: Bool
    var confineToSingleScreen: Bool
    /// >1 shrinks the effective calibration rectangle around its center, so
    /// less physical hand travel is needed to cross the whole screen.
    var sensitivity: Double

    /// The full virtual desktop rectangle spanning every connected display,
    /// in Quartz's global coordinate space (origin top-left of the primary
    /// screen, Y growing downward -- matching CGEvent's coordinate system).
    static func virtualDesktopFrame(confineToMain: Bool) -> CGRect {
        if confineToMain, let main = NSScreen.main {
            return quartzFrame(for: main)
        }
        let frames = NSScreen.screens.map(quartzFrame(for:))
        guard var union = frames.first else { return .zero }
        for f in frames.dropFirst() { union = union.union(f) }
        return union
    }

    /// AppKit screen frames use a bottom-left origin; CGEvent/Quartz use a
    /// top-left origin anchored to the primary screen. This converts one to
    /// the other so cursor placement lines up correctly on multi-monitor
    /// setups.
    private static func quartzFrame(for screen: NSScreen) -> CGRect {
        guard let primary = NSScreen.screens.first else { return screen.frame }
        let primaryHeight = primary.frame.height
        let f = screen.frame
        return CGRect(x: f.origin.x, y: primaryHeight - f.origin.y - f.height, width: f.width, height: f.height)
    }

    /// Maps a normalized hand point to an absolute screen point using the
    /// calibrated active rectangle, scaled by sensitivity around its
    /// center. Points outside the effective rectangle are clamped so the
    /// cursor still reaches every screen edge without overshooting.
    func map(handPoint: CGPoint) -> CGPoint {
        let rectMinX = min(profile.topLeft.x, profile.bottomRight.x)
        let rectMaxX = max(profile.topLeft.x, profile.bottomRight.x)
        let rectMinY = min(profile.topLeft.y, profile.bottomRight.y)
        let rectMaxY = max(profile.topLeft.y, profile.bottomRight.y)

        let centerX = (rectMinX + rectMaxX) / 2
        let centerY = (rectMinY + rectMaxY) / 2
        let safeSensitivity = max(sensitivity, 0.05)
        let halfWidth = max((rectMaxX - rectMinX) / 2, 0.0005) / safeSensitivity
        let halfHeight = max((rectMaxY - rectMinY) / 2, 0.0005) / safeSensitivity

        var normalizedX = ((handPoint.x - centerX) + halfWidth) / (halfWidth * 2)
        // Vision's Y grows upward; screen Y (Quartz) grows downward, so
        // it's flipped here by default. invertY flips it back again.
        var normalizedY = 1.0 - (((handPoint.y - centerY) + halfHeight) / (halfHeight * 2))

        if invertX { normalizedX = 1.0 - normalizedX }
        if invertY { normalizedY = 1.0 - normalizedY }

        normalizedX = min(max(normalizedX, 0), 1)
        normalizedY = min(max(normalizedY, 0), 1)

        let desktop = Self.virtualDesktopFrame(confineToMain: confineToSingleScreen)
        return CGPoint(
            x: desktop.origin.x + normalizedX * desktop.width,
            y: desktop.origin.y + normalizedY * desktop.height
        )
    }
}
