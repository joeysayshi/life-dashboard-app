// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics
import AppKit

/// Posts real HID-level mouse and keyboard events using CGEvent. This is
/// what actually moves the system cursor, clicks, drags, and scrolls.
///
/// Note: moving the system cursor and posting synthetic HID events requires
/// the app to be granted Accessibility permission (System Settings >
/// Privacy & Security > Accessibility), and the app must NOT be sandboxed.
final class MouseController {
    enum SwipeDirection { case left, right }

    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private(set) var isDragging = false
    private var lastPosition: CGPoint = .zero

    // MARK: - Movement

    func moveCursor(to point: CGPoint) {
        lastPosition = point
        if isDragging {
            post(type: .leftMouseDragged, at: point, button: .left)
        } else {
            post(type: .mouseMoved, at: point, button: .left)
        }
    }

    // MARK: - Clicks

    func leftClick(at point: CGPoint) {
        post(type: .leftMouseDown, at: point, button: .left)
        post(type: .leftMouseUp, at: point, button: .left)
    }

    func rightClick(at point: CGPoint) {
        post(type: .rightMouseDown, at: point, button: .right)
        post(type: .rightMouseUp, at: point, button: .right)
    }

    func doubleClick(at point: CGPoint) {
        for _ in 0..<2 {
            let down = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
            down?.setIntegerValueField(.mouseEventClickState, value: 2)
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
            up?.setIntegerValueField(.mouseEventClickState, value: 2)
            up?.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Drag

    func beginDrag(at point: CGPoint) {
        guard !isDragging else { return }
        isDragging = true
        post(type: .leftMouseDown, at: point, button: .left)
    }

    func endDrag(at point: CGPoint) {
        guard isDragging else { return }
        post(type: .leftMouseUp, at: point, button: .left)
        isDragging = false
    }

    // MARK: - Scroll

    /// Posts a smooth pixel-based scroll event. Positive deltaY scrolls
    /// content up (matching natural-scrolling conventions).
    func scroll(deltaY: Int32, deltaX: Int32 = 0) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: deltaY,
            wheel2: deltaX,
            wheel3: 0
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    // MARK: - System gestures (simulated via their default keyboard shortcuts)

    /// Triggers Mission Control the same way pressing its default keyboard
    /// shortcut (Control+Up Arrow) would. Requires that shortcut to still
    /// be enabled in System Settings > Keyboard > Keyboard Shortcuts.
    func triggerMissionControl() {
        postKeyCombo(keyCode: 126, flags: .maskControl) // Up Arrow
    }

    /// Switches desktop spaces via Control+Left/Right, matching macOS's
    /// default "Move left/right a space" shortcuts.
    func switchDesktop(direction: SwipeDirection) {
        let keyCode: CGKeyCode = direction == .left ? 123 : 124 // Left / Right Arrow
        postKeyCombo(keyCode: keyCode, flags: .maskControl)
    }

    private func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        let down = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true)
        down?.flags = flags
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false)
        up?.flags = flags
        up?.post(tap: .cghidEventTap)
    }

    // MARK: - Helpers

    private func post(type: CGEventType, at point: CGPoint, button: CGMouseButton) {
        guard let event = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.post(tap: .cghidEventTap)
    }
}
