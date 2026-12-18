// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import AppKit

/// Small helper that renders a human-readable label for a recorded pause
/// shortcut (e.g. "^Space" or "Escape").
enum KeyCodes {
    static func description(keyCode: UInt16, modifiers: UInt) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var parts = ""
        if flags.contains(.control) { parts += "\u{2303}" }
        if flags.contains(.option) { parts += "\u{2325}" }
        if flags.contains(.shift) { parts += "\u{21E7}" }
        if flags.contains(.command) { parts += "\u{2318}" }
        parts += keyName(for: keyCode)
        return parts
    }

    private static func keyName(for keyCode: UInt16) -> String {
        let map: [UInt16: String] = [
            53: "Escape", 49: "Space", 36: "Return", 48: "Tab",
            123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}"
        ]
        return map[keyCode] ?? "Key \(keyCode)"
    }
}
