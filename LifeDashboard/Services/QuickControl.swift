import AppKit
import CoreGraphics

/// The mouse, keyboard and Mac commands Joey can use without looking at the screen: move the
/// pointer, click, double or right click, drag, scroll, press keys and shortcuts, type text,
/// and Mac commands (lock, sleep, screenshots, dark mode, Mission Control, desktops, brightness,
/// folders). Used by Joey's instant commands (JoeyFast) and his quick_input / mac_command tools.
///
/// Mouse and keyboard need "Let Joey see and control the screen" (Settings, Joey) and
/// Accessibility, and never work while Tap In is Away (RemotePad.check). Keys and clicks go to
/// the app behind Life Dashboard, so talking to Joey doesn't type into Joey.
@MainActor
enum QuickControl {
    static var allowed: Bool { AppStore.shared.data.settings.computerUse }
    static let offMessage = "Mouse and keyboard control is off. Switch on \u{201C}Let Joey see and control the screen\u{201D} in Settings, under Joey, then ask again."

    private static let source = CGEventSource(stateID: .hidSystemState)

    // MARK: Which app

    /// Brings the app behind Life Dashboard forward when Life Dashboard is in front.
    static func focusBehindUs() async {
        let own = ProcessInfo.processInfo.processIdentifier
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == own,
              let target = MacAX.appBehindUs(), target.processIdentifier != own else { return }
        target.activate()
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        try? await Task.sleep(for: .milliseconds(60))
    }

    // MARK: Mouse

    private static var cursor: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// The display the pointer is on, in CGEvent (top-left) coordinates.
    private static var screenUnderPointer: CGRect {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        CGGetActiveDisplayList(8, &ids, &count)
        let screens = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        return screens.first { $0.contains(cursor) } ?? CGDisplayBounds(CGMainDisplayID())
    }

    static func move(dx: Int, dy: Int) async throws {
        try RemotePad.check()
        // RemotePad moves at most 600 points at a time; glide there in small steps so it looks like a hand.
        let steps = max(1, min(12, (abs(dx) + abs(dy)) / 40))
        for _ in 0..<steps {
            try RemotePad.move(dx: Double(dx) / Double(steps), dy: Double(dy) / Double(steps))
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    static func move(to spot: String) async throws {
        try RemotePad.check()
        let s = screenUnderPointer.insetBy(dx: 2, dy: 2)
        let point: CGPoint
        switch spot {
        case "topLeft": point = CGPoint(x: s.minX + s.width * 0.08, y: s.minY + s.height * 0.08)
        case "topRight": point = CGPoint(x: s.maxX - s.width * 0.08, y: s.minY + s.height * 0.08)
        case "bottomLeft": point = CGPoint(x: s.minX + s.width * 0.08, y: s.maxY - s.height * 0.08)
        case "bottomRight": point = CGPoint(x: s.maxX - s.width * 0.08, y: s.maxY - s.height * 0.08)
        case "top": point = CGPoint(x: s.midX, y: s.minY + s.height * 0.08)
        case "bottom": point = CGPoint(x: s.midX, y: s.maxY - s.height * 0.08)
        case "left": point = CGPoint(x: s.minX + s.width * 0.08, y: s.midY)
        case "right": point = CGPoint(x: s.maxX - s.width * 0.08, y: s.midY)
        default: point = CGPoint(x: s.midX, y: s.midY)
        }
        let from = cursor
        try await move(dx: Int((point.x - from.x).rounded()), dy: Int((point.y - from.y).rounded()))
    }

    /// "left" or "right", once, twice (double click) or three times, where the pointer is.
    static func click(_ button: String, count: Int) async throws {
        try RemotePad.check()
        for _ in 0..<max(1, min(count, 3)) {
            // Clicks close together count as a double or triple click to macOS.
            try RemotePad.click(button, count: 1)
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    static func hold(_ down: Bool) throws {
        try RemotePad.press(down)
    }

    /// dy > 0 scrolls down (the page moves up), dx > 0 scrolls right.
    static func scroll(dx: Int, dy: Int) async throws {
        try RemotePad.check()
        let parts = max(1, min(20, (abs(dx) + abs(dy)) / 120))
        for _ in 0..<parts {
            try RemotePad.scroll(dx: Double(-dx) / Double(parts), dy: Double(-dy) / Double(parts))
            try? await Task.sleep(for: .milliseconds(12))
        }
    }

    // MARK: Keyboard

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
        "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41,
        "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "backspace": 51, "delete": 51, "forwarddelete": 117, "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "plus": 24, "minus": 27,
    ]

    /// A key or shortcut like "return", "cmd+t" or "ctrl+shift+tab", in any order.
    static func press(_ chord: String) async throws {
        try RemotePad.check()
        var flags: CGEventFlags = []
        var key: String?
        for raw in chord.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init) {
            let part = raw.isEmpty ? "=" : raw   // "cmd++" means cmd and the plus/equals key
            switch part {
            case "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            case "fn": flags.insert(.maskSecondaryFn)
            default: key = part
            }
        }
        guard let key, let code = keyCodes[key] else {
            throw MacControl.ControlError(message: "I don't know the key in \u{201C}\(chord)\u{201D}.")
        }
        let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
        down?.flags = flags
        down?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(20))
        let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
        up?.flags = flags
        up?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(30))
    }

    /// Types text into the front app, a few characters at a time.
    static func type(_ text: String) async throws {
        try RemotePad.check()
        let characters = Array(text.utf16)
        var index = 0
        while index < characters.count {
            let chunk = Array(characters[index..<min(index + 16, characters.count)])
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown)
                chunk.withUnsafeBufferPointer { buffer in
                    event?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                }
                event?.post(tap: .cghidEventTap)
            }
            index += 16
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Special keys (media and brightness), as the keyboard's own keys send them

    private static func specialKey(_ type: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((type << 16) | ((down ? 0xa : 0xb) << 8))
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Play/pause, next and previous for whatever's playing (Music, YouTube, Podcasts...), when it isn't Spotify.
    static func mediaKey(_ action: String) {
        switch action {
        case "next": specialKey(17)
        case "previous": specialKey(18)
        default: specialKey(16)
        }
    }

    // MARK: Mac commands

    static func system(_ command: String) async -> String {
        if command.hasPrefix("folder:") {
            let name = String(command.dropFirst("folder:".count))
            let url = name.hasPrefix("/") ? URL(fileURLWithPath: name)
                : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name)
            NSWorkspace.shared.open(url)
            let shown = name.isEmpty ? "your home folder" : (name == ".Trash" ? "the Trash" : url.lastPathComponent)
            return "Opened \(shown)."
        }
        switch command {
        case "lock": return await MacActions.lockScreen()
        case "sleepDisplay": return await MacActions.sleepDisplay()
        case "sleep":
            _ = await MacActions.power("sleep")
            return "Putting the Mac to sleep."
        case "screenshot": return await MacActions.saveScreenshot()
        case "screenshotArea":
            let file = screenshotFile()
            let result = await Shell.run("/usr/sbin/screencapture", ["-i", file.path])
            let saved = FileManager.default.fileExists(atPath: file.path)
            return result.ok && saved ? "Saved your screenshot to the Desktop." : "No screenshot taken."
        case "screenshotWindow":
            guard let app = MacAX.appBehindUs(), let window = frontWindowNumber(of: app.processIdentifier) else {
                return "There's no window to screenshot."
            }
            let file = screenshotFile()
            let result = await Shell.run("/usr/sbin/screencapture", ["-x", "-o", "-l\(window)", file.path])
            return result.ok ? "Saved a screenshot of \(app.localizedName ?? "the window") to the Desktop." : "Couldn't take a screenshot."
        case "darkOn", "darkOff":
            let on = command == "darkOn"
            let result = await Shell.appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)")
            return result.ok ? (on ? "Dark mode on." : "Light mode on.") : "Couldn't switch appearance. Allow Life Dashboard to control System Events."
        case "darkToggle": return await MacActions.toggleDarkMode()
        case "missionControl":
            _ = await Shell.run("/usr/bin/open", ["-a", "Mission Control"])
            return "Mission Control."
        case "showDesktop":
            _ = await Shell.run("/System/Applications/Mission Control.app/Contents/MacOS/Mission Control", ["1"])
            return "Showing the desktop."
        case "launchpad":
            if await Shell.run("/usr/bin/open", ["-a", "Launchpad"]).ok { return "Opened Launchpad." }
            _ = await Shell.run("/usr/bin/open", ["-a", "Apps"])
            return "Showing your apps."
        case "nextDesktop", "previousDesktop":
            do {
                try await press(command == "nextDesktop" ? "ctrl+right" : "ctrl+left")
                return command == "nextDesktop" ? "Next desktop." : "Previous desktop."
            } catch {
                return error.localizedDescription
            }
        case "hideOthers", "hideAll":
            let own = ProcessInfo.processInfo.processIdentifier
            let keep = command == "hideOthers" ? MacAX.appBehindUs()?.processIdentifier : nil
            var hidden = 0
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular
                && app.processIdentifier != own && app.processIdentifier != keep && !app.isHidden {
                if app.hide() { hidden += 1 }
            }
            if command == "hideOthers" { return "Hid \(hidden) other app\(hidden == 1 ? "" : "s")." }
            return "Hid \(hidden) app\(hidden == 1 ? "" : "s")."
        case "brightnessUp":
            specialKey(2); specialKey(2)
            return "Brighter."
        case "brightnessDown":
            specialKey(3); specialKey(3)
            return "Dimmer."
        case "ipAddress":
            return "This Mac's local IP address is \(await MacActions.ipAddress())."
        default:
            return "I don't know that Mac command."
        }
    }

    private static func screenshotFile() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            .appendingPathComponent("Screenshot \(formatter.string(from: Date())).png")
    }

    private static func frontWindowNumber(of pid: pid_t) -> Int? {
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return windows.first {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }?[kCGWindowNumber as String] as? Int
    }

    // MARK: Joey's quick_input tool

    static func tool(_ input: [String: Any]) async throws -> String {
        guard allowed else { return offMessage }
        let action = input["action"] as? String ?? ""
        let amount = (input["amount"] as? Int) ?? (input["amount"] as? Double).map { Int($0) }
        let direction = (input["direction"] as? String ?? "").lowercased()
        let vector: (Int, Int) = ["left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1)][direction] ?? (0, 1)
        switch action {
        case "click", "double_click", "triple_click", "right_click":
            await focusBehindUs()
            let count = action == "double_click" ? 2 : action == "triple_click" ? 3 : 1
            try await click(action == "right_click" ? "right" : "left", count: count)
            return "Clicked."
        case "mouse_down":
            try hold(true); return "Holding the mouse button."
        case "mouse_up":
            try hold(false); return "Let go."
        case "move_pointer":
            if let spot = input["spot"] as? String, !spot.isEmpty {
                try await move(to: spot)
            } else {
                let size = amount ?? 150
                try await move(dx: vector.0 * size, dy: vector.1 * size)
            }
            return "Moved the pointer."
        case "scroll":
            let size = amount ?? 450
            try await scroll(dx: vector.0 * size, dy: vector.1 * size)
            return "Scrolled \(direction.isEmpty ? "down" : direction)."
        case "press_keys":
            guard let keys = input["keys"] as? String, !keys.isEmpty else { return "Say which keys, like cmd+t." }
            await focusBehindUs()
            let times = max(1, min((input["times"] as? Int) ?? 1, 20))
            for _ in 0..<times { try await press(keys) }
            return "Pressed \(keys)."
        case "type_text":
            guard let text = input["text"] as? String, !text.isEmpty else { return "Nothing to type." }
            await focusBehindUs()
            try await type(text)
            return "Typed it."
        default:
            return "Unknown action \(action)."
        }
    }
}
