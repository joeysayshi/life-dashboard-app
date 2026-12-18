import AppKit
import CoreGraphics

/// The iPhone as a trackpad for this Mac (what Tracepad does). The phone sends small finger
/// movements over the encrypted link ("pad.move", "pad.scroll", "pad.click", "pad.button") and
/// this moves the real pointer with CGEvents. It uses the same switch as seeing and controlling
/// the screen from the phone (Settings, iPhone), needs Accessibility permission, and never works
/// while Tap In is in Away mode.
@MainActor
enum RemotePad {
    private static let source = CGEventSource(stateID: .hidSystemState)
    private static var holding = false
    private static var lastClick = Date.distantPast
    private static var clickCount = 0

    static func check() throws {
        // Away: only during the phone's remote session (PhoneAnywhere, switch in Settings, iPhone).
        guard TapIn.shared.state != .away || AwayLock.shared.remoteSession else {
            throw LinkError("The Mac is locked in Away mode, so the trackpad is off until you're back.")
        }
        guard MacControl.canControl else {
            throw LinkError("The Mac needs to allow Accessibility for Life Dashboard before the trackpad can move the pointer.")
        }
    }

    /// Where the pointer is now, in the same top-left screen space CGEvents use.
    private static var cursor: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Keeps the pointer on a screen.
    private static func clamp(_ point: CGPoint) -> CGPoint {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        CGGetActiveDisplayList(8, &ids, &count)
        let screens = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        if screens.contains(where: { $0.contains(point) }) { return point }
        // Off every screen: pull it back onto the nearest one.
        let nearest = screens.min { distance(point, $0) < distance(point, $1) } ?? CGDisplayBounds(CGMainDisplayID())
        return CGPoint(x: min(max(point.x, nearest.minX), nearest.maxX - 1),
                       y: min(max(point.y, nearest.minY), nearest.maxY - 1))
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }

    static func move(dx: Double, dy: Double) throws {
        try check()
        guard dx.isFinite, dy.isFinite else { return }
        let step = CGFloat(max(-600, min(600, dx)))
        let rise = CGFloat(max(-600, min(600, dy)))
        let start = cursor
        let target = clamp(CGPoint(x: start.x + step, y: start.y + rise))
        let type: CGEventType = holding ? .leftMouseDragged : .mouseMoved
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: target, mouseButton: .left)
        // Apps that read relative motion (games, 3D views) get it too.
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(step.rounded()))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(rise.rounded()))
        event?.post(tap: .cghidEventTap)
    }

    static func scroll(dx: Double, dy: Double) throws {
        try check()
        guard dx.isFinite, dy.isFinite else { return }
        let vertical = Int32(max(-2000, min(2000, dy)).rounded())
        let horizontal = Int32(max(-2000, min(2000, dx)).rounded())
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                            wheel1: vertical, wheel2: horizontal, wheel3: 0)
        event?.post(tap: .cghidEventTap)
    }

    /// "left" or "right"; count 2 for a double click.
    static func click(_ button: String, count: Int) throws {
        try check()
        if holding { try press(false) }
        let right = button == "right"
        let point = cursor
        // A second click soon after the first, near the same spot, is a double click to macOS.
        let now = Date()
        clickCount = (!right && now.timeIntervalSince(lastClick) < 0.45) ? min(clickCount + 1, 3) : 1
        if count >= 2 { clickCount = max(clickCount, 2) }
        lastClick = now
        let down = CGEvent(mouseEventSource: source, mouseType: right ? .rightMouseDown : .leftMouseDown,
                           mouseCursorPosition: point, mouseButton: right ? .right : .left)
        let up = CGEvent(mouseEventSource: source, mouseType: right ? .rightMouseUp : .leftMouseUp,
                         mouseCursorPosition: point, mouseButton: right ? .right : .left)
        let state = Int64(right ? 1 : clickCount)
        down?.setIntegerValueField(.mouseEventClickState, value: state)
        up?.setIntegerValueField(.mouseEventClickState, value: state)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: Keys held from the phone (Motion mode in games: W A S D, jump...)

    /// Keys the phone is holding down, and when it last said so. The phone repeats itself every
    /// second; a key it stops mentioning for 2.5 seconds (the phone left, the link dropped) is let go.
    private static var heldKeys: [String: Date] = [:]
    private static var releaser: Timer?

    private static let gameKeys: [String: CGKeyCode] = [
        "w": 13, "a": 0, "s": 1, "d": 2, "space": 49, "shift": 56, "ctrl": 59, "e": 14, "q": 12, "r": 15, "f": 3,
        "c": 8, "x": 7, "z": 6, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "tab": 48, "escape": 53, "return": 36,
        "up": 126, "down": 125, "left": 123, "right": 124,
    ]

    static func key(_ name: String, down: Bool) throws {
        if down { try check() }
        guard let code = gameKeys[name] else { throw LinkError("The Mac doesn't know the key \(name).") }
        if down {
            let already = heldKeys[name] != nil
            heldKeys[name] = Date()
            if already { return }
        } else {
            guard heldKeys.removeValue(forKey: name) != nil else { return }
        }
        postKey(code, down: down)
        if releaser == nil {
            releaser = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                MainActor.assumeIsolated { RemotePad.releaseStaleKeys() }
            }
        }
    }

    /// Lets go of every key the phone is holding (and stops checking once there are none).
    static func releaseStaleKeys(all: Bool = false) {
        let now = Date()
        for (name, said) in heldKeys where all || now.timeIntervalSince(said) > 2.5 {
            heldKeys[name] = nil
            if let code = gameKeys[name] { postKey(code, down: false) }
        }
        if heldKeys.isEmpty {
            releaser?.invalidate()
            releaser = nil
        }
    }

    private static func postKey(_ code: CGKeyCode, down: Bool) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.post(tap: .cghidEventTap)
    }

    /// Holds or lets go of the left button, for dragging.
    static func press(_ down: Bool) throws {
        if down { try check() }
        guard down != holding else { return }
        holding = down
        let event = CGEvent(mouseEventSource: source, mouseType: down ? .leftMouseDown : .leftMouseUp,
                            mouseCursorPosition: cursor, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
    }
}
