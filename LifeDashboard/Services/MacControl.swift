import SwiftUI
import ScreenCaptureKit
import ApplicationServices

/// Joey's eyes and hands on this Mac: screenshots through ScreenCaptureKit, and mouse and
/// keyboard through CGEvent. This is the native replacement for joey-server's pyautogui loop,
/// speaking the Claude API's computer toolset.
final class MacControl {
    static let shared = MacControl()

    struct ControlError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// Marks events this app synthesises, so the global "Esc to stop" watcher can tell
    /// Joey pressing Escape apart from the person pressing it.
    static let eventTag: Int64 = 0x4A4F_4559

    /// Longest edge of the screenshots sent to the model.
    /// 1024 is what the computer-use models are tuned for, and a third fewer tokens per look than 1280.
    private let longEdge: CGFloat = 1024
    /// Screen points per screenshot pixel, from the most recent screenshot.
    private var pointsPerPixel: CGFloat = 1
    private var displayOrigin = CGPoint.zero
    private var displaySize = CGSize(width: 1440, height: 900)
    private let source = CGEventSource(stateID: .hidSystemState)

    private init() {}

    // MARK: Permissions

    static var canControl: Bool { AXIsProcessTrusted() }
    static var canSeeScreen: Bool { CGPreflightScreenCaptureAccess() }

    static func askToControl() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func askToSeeScreen() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openPrivacySettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Seeing

    private func capture(region: CGRect?, includeOwnWindows: Bool = false) async throws -> Data {
        try await shoot(region: region, includeOwnWindows: includeOwnWindows).jpeg
    }

    /// One picture of the screen. `remoteEdge` is for a person watching from a browser: they
    /// choose how detailed it is, and Joey's own coordinate scale is left untouched.
    private func shoot(region: CGRect?, includeOwnWindows: Bool, remoteEdge: CGFloat? = nil,
                       quality: CGFloat = 0.62) async throws -> (jpeg: Data, width: Int, height: Int) {
        guard MacControl.canSeeScreen else {
            MacControl.askToSeeScreen()
            throw ControlError(message: "Screen Recording permission is off for Life Dashboard. Turn it on in System Settings, Privacy & Security, Screen & System Audio Recording, then try again.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw ControlError(message: "No display found to capture.")
        }
        // Life Dashboard's own windows are left out, so Joey sees the desktop, not himself.
        let ownID = Bundle.main.bundleIdentifier
        let own = includeOwnWindows ? [] : content.applications.filter { $0.bundleIdentifier == ownID }
        // While the phone is using the Mac away from home, it sees the desktop under Tap In's lock.
        let lockIDs = await AwayLock.shared.remoteWindowIDs
        let filter = lockIDs.isEmpty
            ? SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            : SCContentFilter(display: display, excludingWindows: content.windows.filter { lockIDs.contains($0.windowID) })

        let pointsWide = CGFloat(display.width)
        let pointsHigh = CGFloat(display.height)
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = true

        if let region {
            // A closer look at part of the screen, at up to twice the detail.
            let clamped = region.intersection(CGRect(x: 0, y: 0, width: pointsWide, height: pointsHigh))
            guard clamped.width > 4, clamped.height > 4 else {
                throw ControlError(message: "That zoom region is empty.")
            }
            let factor = min(2, longEdge / max(clamped.width, clamped.height))
            configuration.sourceRect = clamped
            configuration.width = max(8, Int((clamped.width * factor).rounded()))
            configuration.height = max(8, Int((clamped.height * factor).rounded()))
        } else if let remoteEdge {
            // Never more detail than the display really has.
            var sharpest: CGFloat = 1
            if let mode = CGDisplayCopyDisplayMode(display.displayID), mode.width > 0 {
                sharpest = max(1, CGFloat(mode.pixelWidth) / CGFloat(mode.width))
            }
            let factor = min(sharpest, remoteEdge / max(pointsWide, pointsHigh))
            configuration.width = max(8, Int((pointsWide * factor).rounded()))
            configuration.height = max(8, Int((pointsHigh * factor).rounded()))
        } else {
            let factor = min(1, longEdge / max(pointsWide, pointsHigh))
            let wide = max(8, Int((pointsWide * factor).rounded()))
            let high = max(8, Int((pointsHigh * factor).rounded()))
            configuration.width = wide
            configuration.height = high
            pointsPerPixel = pointsWide / CGFloat(wide)
            displayOrigin = CGDisplayBounds(display.displayID).origin
            displaySize = CGSize(width: pointsWide, height: pointsHigh)
        }

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            throw ControlError(message: "Couldn't encode the screenshot.")
        }
        return (jpeg, image.width, image.height)
    }

    /// A picture of the whole main screen for the iPhone's Screen view. Unlike Joey's view this
    /// includes Life Dashboard's own windows, because the person needs to see what a tap will land on.
    func snapshotForRemote() async throws -> Data {
        try await capture(region: nil, includeOwnWindows: true)
    }

    /// The same view for the web page, at the detail and JPEG quality the browser asked for.
    /// For "Joey notices" (DeskBuddy): the screen without Life Dashboard's own windows.
    func snapshotForDesk() async throws -> Data {
        try await capture(region: nil, includeOwnWindows: false)
    }

    func snapshotForBrowser(longEdge: Int, quality: Double) async throws -> (jpeg: Data, width: Int, height: Int) {
        try await shoot(region: nil, includeOwnWindows: true, remoteEdge: CGFloat(longEdge), quality: CGFloat(quality))
    }

    /// A place on the main screen, given as fractions of its width and height, in the
    /// coordinates `perform` takes. The web page sends positions this way so they don't
    /// depend on how large a picture it happened to be shown.
    func coordinate(fractionX: Double, fractionY: Double) -> [Double] {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        displayOrigin = bounds.origin
        displaySize = bounds.size
        let x = CGFloat(min(1, max(0, fractionX))) * bounds.width
        let y = CGFloat(min(1, max(0, fractionY))) * bounds.height
        return [Double(x / pointsPerPixel), Double(y / pointsPerPixel)]
    }

    private func imageBlock(_ jpeg: Data) -> [[String: Any]] {
        [[
            "type": "image",
            "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]
        ]]
    }

    // MARK: Acting

    private func requireControl() throws {
        guard MacControl.canControl else {
            MacControl.askToControl()
            throw ControlError(message: "Accessibility permission is off for Life Dashboard, so it can't move the mouse or type. Turn it on in System Settings, Privacy & Security, Accessibility, then try again.")
        }
    }

    /// Screenshot pixels to global screen points.
    private func screenPoint(_ coordinate: [Double]) throws -> CGPoint {
        guard coordinate.count >= 2 else { throw ControlError(message: "A coordinate needs an x and a y.") }
        let x = min(max(0, CGFloat(coordinate[0]) * pointsPerPixel), displaySize.width - 1)
        let y = min(max(0, CGFloat(coordinate[1]) * pointsPerPixel), displaySize.height - 1)
        return CGPoint(x: displayOrigin.x + x, y: displayOrigin.y + y)
    }

    private var cursor: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    private func post(_ event: CGEvent?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: MacControl.eventTag)
        event.post(tap: .cghidEventTap)
    }

    private func mouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .left,
                       clicks: Int64 = 1, flags: CGEventFlags = []) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: clicks)
        if !flags.isEmpty { event?.flags = flags }
        post(event)
    }

    /// Glides the pointer so the person can follow what's happening.
    private func glide(to target: CGPoint, dragging: Bool = false) async {
        let start = cursor
        let distance = hypot(target.x - start.x, target.y - start.y)
        // Quick but still visible: at most about 60 ms per move.
        let steps = max(2, min(10, Int(distance / 80)))
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let eased = t * t * (3 - 2 * t)
            let point = CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
            mouse(dragging ? .leftMouseDragged : .mouseMoved, at: point)
            await pause(0.006)
        }
    }

    private func click(at point: CGPoint, button: CGMouseButton, count: Int, flags: CGEventFlags) async {
        await glide(to: point)
        let down: CGEventType = button == .left ? .leftMouseDown : (button == .right ? .rightMouseDown : .otherMouseDown)
        let up: CGEventType = button == .left ? .leftMouseUp : (button == .right ? .rightMouseUp : .otherMouseUp)
        for index in 1...max(1, count) {
            mouse(down, at: point, button: button, clicks: Int64(index), flags: flags)
            await pause(0.02)
            mouse(up, at: point, button: button, clicks: Int64(index), flags: flags)
            await pause(0.04)
        }
    }

    private func typeText(_ text: String) async {
        let lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            var units = Array(line.utf16)
            while !units.isEmpty {
                var chunk = Array(units.prefix(16))
                units.removeFirst(chunk.count)
                let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
                down?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                post(down)
                let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
                up?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                post(up)
                await pause(0.012)
            }
            if index < lines.count - 1 {
                await press(keyCode: 36, flags: [])
            }
        }
    }

    private func press(keyCode: CGKeyCode, flags: CGEventFlags, hold: Double = 0.02) async {
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        down?.flags = flags
        post(down)
        await pause(hold)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        up?.flags = flags
        post(up)
        await pause(0.03)
    }

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
        "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31,
        "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "kp_enter": 76, "tab": 48, "space": 49, " ": 49,
        "backspace": 51, "delete": 117, "forward_delete": 117, "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "page_up": 116, "pageup": 116, "prior": 116,
        "page_down": 121, "pagedown": 121, "next": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "minus": 27, "equal": 24, "plus": 24, "comma": 43, "period": 47, "slash": 44,
        "semicolon": 41, "apostrophe": 39, "grave": 50, "bracketleft": 33, "bracketright": 30,
        "backslash": 42
    ]

    private static func modifier(_ name: String) -> CGEventFlags? {
        switch name {
        case "cmd", "command", "super", "meta", "win", "windows": return .maskCommand
        case "ctrl", "control": return .maskControl
        case "alt", "option", "opt": return .maskAlternate
        case "shift": return .maskShift
        case "fn": return .maskSecondaryFn
        default: return nil
        }
    }

    private static func flags(from text: String?) -> CGEventFlags {
        var result: CGEventFlags = []
        for part in (text ?? "").lowercased().split(separator: "+") {
            if let flag = modifier(String(part).trimmingCharacters(in: .whitespaces)) {
                result.insert(flag)
            }
        }
        return result
    }

    /// Presses a key or chord such as "Return", "cmd+space" or "ctrl+shift+Tab".
    private func pressChord(_ chord: String, hold: Double = 0.02) async throws {
        var flags: CGEventFlags = []
        var key: String? = nil
        let pieces = chord == "+" ? ["+"] : chord.split(separator: "+").map { String($0).trimmingCharacters(in: .whitespaces) }
        for piece in pieces {
            let lowered = piece.lowercased()
            if let flag = MacControl.modifier(lowered) {
                flags.insert(flag)
            } else {
                key = piece
            }
        }
        guard let key else {
            // Only modifiers were given; nothing sensible to press.
            return
        }
        let name = key.lowercased().replacingOccurrences(of: "kp_", with: "")
        if let code = MacControl.keyCodes[name] {
            if name == "plus" { flags.insert(.maskShift) }
            await press(keyCode: code, flags: flags, hold: hold)
        } else if key.count == 1, flags.isEmpty {
            await typeText(key)
        } else {
            throw ControlError(message: "Unknown key \"\(key)\".")
        }
    }

    // MARK: The toolset

    private func doubles(_ value: Any?) -> [Double]? {
        guard let list = value as? [Any] else { return nil }
        let numbers = list.compactMap { ($0 as? NSNumber)?.doubleValue }
        return numbers.count == list.count ? numbers : nil
    }

    /// True for the members that only look or wait, and so never need approving.
    static func isPassive(_ name: String) -> Bool {
        ["screenshot", "zoom", "cursor_position", "wait", "mouse_move"].contains(name)
    }

    /// A plain description of an action, for the approval prompt and the activity line.
    static func describe(_ name: String, _ input: [String: Any]) -> String {
        let text = input["text"] as? String ?? ""
        switch name {
        case "screenshot": return "Looking at the screen"
        case "zoom": return "Taking a closer look"
        case "left_click": return "Click"
        case "right_click": return "Right-click"
        case "middle_click": return "Middle-click"
        case "double_click": return "Double-click"
        case "triple_click": return "Triple-click"
        case "left_click_drag": return "Drag"
        case "mouse_move": return "Moving the pointer"
        case "left_mouse_down": return "Press the mouse button"
        case "left_mouse_up": return "Release the mouse button"
        case "cursor_position": return "Checking the pointer"
        case "scroll": return "Scroll \(input["scroll_direction"] as? String ?? "")"
        case "type": return "Type \u{201C}\(text.count > 60 ? String(text.prefix(60)) + "…" : text)\u{201D}"
        case "key": return "Press \(text)"
        case "hold_key": return "Hold \(text)"
        case "wait": return "Waiting"
        default: return name
        }
    }

    /// Runs one member of the computer toolset and returns the content blocks for its result.
    func perform(_ name: String, _ input: [String: Any]) async throws -> [[String: Any]] {
        let ok: [[String: Any]] = [["type": "text", "text": "OK"]]
        let flags = MacControl.flags(from: input["text"] as? String)

        switch name {
        case "screenshot":
            return imageBlock(try await capture(region: nil))

        case "zoom":
            guard let region = doubles(input["region"]), region.count == 4 else {
                throw ControlError(message: "zoom needs region [x0, y0, x1, y1].")
            }
            let rect = CGRect(
                x: CGFloat(min(region[0], region[2])) * pointsPerPixel,
                y: CGFloat(min(region[1], region[3])) * pointsPerPixel,
                width: CGFloat(abs(region[2] - region[0])) * pointsPerPixel,
                height: CGFloat(abs(region[3] - region[1])) * pointsPerPixel
            )
            return imageBlock(try await capture(region: rect))

        case "cursor_position":
            let position = cursor
            let x = Int(((position.x - displayOrigin.x) / pointsPerPixel).rounded())
            let y = Int(((position.y - displayOrigin.y) / pointsPerPixel).rounded())
            return [["type": "text", "text": "X=\(x), Y=\(y)"]]

        case "wait":
            let seconds = (input["duration"] as? NSNumber)?.doubleValue ?? 1
            await pause(min(30, seconds))
            return ok

        case "left_click", "right_click", "middle_click", "double_click", "triple_click":
            try requireControl()
            let point = try doubles(input["coordinate"]).map { try screenPoint($0) } ?? cursor
            let button: CGMouseButton = name == "right_click" ? .right : (name == "middle_click" ? .center : .left)
            let count = name == "double_click" ? 2 : (name == "triple_click" ? 3 : 1)
            await click(at: point, button: button, count: count, flags: flags)
            return ok

        case "mouse_move":
            try requireControl()
            guard let coordinate = doubles(input["coordinate"]) else {
                throw ControlError(message: "mouse_move needs a coordinate.")
            }
            await glide(to: try screenPoint(coordinate))
            return ok

        case "left_mouse_down":
            try requireControl()
            mouse(.leftMouseDown, at: cursor)
            return ok

        case "left_mouse_up":
            try requireControl()
            mouse(.leftMouseUp, at: cursor)
            return ok

        case "left_click_drag":
            try requireControl()
            guard let from = doubles(input["start_coordinate"]), let to = doubles(input["coordinate"]) else {
                throw ControlError(message: "left_click_drag needs start_coordinate and coordinate.")
            }
            let start = try screenPoint(from)
            let end = try screenPoint(to)
            await glide(to: start)
            mouse(.leftMouseDown, at: start, flags: flags)
            await pause(0.08)
            await glide(to: end, dragging: true)
            await pause(0.05)
            mouse(.leftMouseUp, at: end, flags: flags)
            return ok

        case "scroll":
            try requireControl()
            if let coordinate = doubles(input["coordinate"]) {
                await glide(to: try screenPoint(coordinate))
            }
            let amount = Int32(max(1, min(50, (input["scroll_amount"] as? NSNumber)?.intValue ?? 3))) * 3
            var vertical: Int32 = 0
            var horizontal: Int32 = 0
            switch (input["scroll_direction"] as? String ?? "down").lowercased() {
            case "up": vertical = amount
            case "down": vertical = -amount
            case "left": horizontal = amount
            case "right": horizontal = -amount
            default: vertical = -amount
            }
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                wheel1: vertical, wheel2: horizontal, wheel3: 0)
            if !flags.isEmpty { event?.flags = flags }
            post(event)
            await pause(0.15)
            return ok

        case "type":
            try requireControl()
            await typeText(input["text"] as? String ?? "")
            return ok

        case "key":
            try requireControl()
            let chord = input["text"] as? String ?? ""
            let times = max(1, min(100, (input["repeat"] as? NSNumber)?.intValue ?? 1))
            for _ in 0..<times {
                try await pressChord(chord)
            }
            return ok

        case "hold_key":
            try requireControl()
            let seconds = min(10, (input["duration"] as? NSNumber)?.doubleValue ?? 1)
            try await pressChord(input["text"] as? String ?? "", hold: seconds)
            return ok

        default:
            throw ControlError(message: "Unknown computer action: \(name).")
        }
    }
}
