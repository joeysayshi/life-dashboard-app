import SwiftUI
import AppKit

// MARK: - Joey uses the iPhone through iPhone-use (18 Dec, Joey's request)

/// Joey drives the real iPhone over the cable (or the local network) with the iPhone-use command-line
/// tool (github.com/hughlee824/iphone-use, MIT, installed by Joey at ~/.local/bin/iphone-use; its
/// "standard" mode puts nothing on the phone). Unlike iPhone Mirroring it never moves the Mac's mouse.
///
/// One tool, use_iphone: look, tap, swipe, type, press a key, Home, open an app, list apps, finish a
/// paste, done. Each runs one iphone-use command with fixed arguments (never a shell string) and comes
/// back with the tool's text and the new screenshot, scaled to screen points so Joey's numbers line up.
/// iphone-use's own checks (the screen must match what Joey last saw, no automatic retries) stay on.
/// Its live preview window opens while Joey works, so you can watch.
///
/// Rules: only while "Let Joey use my iPhone" (iphoneUse.on, off at first) and "See and control the
/// screen" are on, never while Tap In is Away, never Wallet or Passwords, never a passcode, and
/// Joey asks before anything consequential. Settings in UserDefaults iphoneUse.on, iphoneUse.device.
@MainActor
final class IPhoneUse: ObservableObject {
    static let shared = IPhoneUse()

    nonisolated static let key = "iphoneUse.on"
    nonisolated static let deviceKey = "iphoneUse.device"
    nonisolated static let toolName = "use_iphone"

    /// Apps Joey may never open on the phone.
    static let blockedApps: Set<String> = ["com.apple.Passbook", "com.apple.Passwords", "com.apple.Preferences.Passwords"]

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    static var cli: String { NSHomeDirectory() + "/.local/bin/iphone-use" }
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: cli) }

    struct Phone: Identifiable, Hashable { let id: String; let name: String; let connection: String }

    @Published private(set) var phones: [Phone] = []
    @Published var device: String = UserDefaults.standard.string(forKey: IPhoneUse.deviceKey) ?? "" {
        didSet { UserDefaults.standard.set(device, forKey: Self.deviceKey) }
    }
    /// The session this app opened (nil when none), and the latest observation ID in it.
    @Published private(set) var session: String?
    @Published private(set) var lastAction = ""
    private var observation: String?

    // MARK: Phones

    /// Real iPhones the Mac knows (not simulators); picks the first cabled one if none is chosen.
    func refreshPhones() async {
        guard Self.isInstalled else { phones = []; return }
        let out = await run(["devices"], timeout: 30)
        guard let data = out.text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (json["result"] as? [String: Any])?["devices"] as? [[String: Any]] else { return }
        phones = list.compactMap { item in
            guard item["deviceType"] as? String == "iPhone", let id = item["id"] as? String,
                  let connection = item["connection"] as? [String: Any],
                  let transport = connection["transport"] as? String, transport != "sameMachine" else { return nil }
            return Phone(id: id, name: item["name"] as? String ?? "iPhone",
                         connection: transport == "wired" ? "cable" : "Wi-Fi")
        }
        if device.isEmpty || !phones.contains(where: { $0.id == device }) {
            device = phones.first(where: { $0.connection == "cable" })?.id ?? phones.first?.id ?? device
        }
    }

    // MARK: Joey's tool

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, """
        Use the user's real iPhone (connected to the Mac). Start with action "look" to see the screen: you get the \
        screen as text (elements with @x,y,width,height in screen points) and a screenshot scaled to screen points. \
        Then tap/swipe at screen-point coordinates from the latest look; every action returns the new screen. \
        To open an app use "apps" to find its bundle id, then "open_app". To type: tap the field, then "type" \
        (mode insert, replace or append); if the result says restorePending with a transaction id, check the text \
        is right on the new screenshot, then "finish_text" with that transaction. "press" sends return/backspace/tab \
        etc. to the focused field. "home" goes to the Home Screen. Say "done" when finished. Never type a passcode \
        or password: if the phone asks for one, stop and tell the user. Ask before sending messages, paying, \
        deleting or changing settings. If an action is refused because the screen changed, look again; never \
        repeat an action whose result was unknown without checking first.
        """, [
            "action": ClaudeAPI.choice("What to do", ["look", "tap", "long_press", "swipe", "type", "press", "home", "open_app",
                                            "apps", "finish_text", "done"]),
            "x": ClaudeAPI.number("Screen-point x for tap, long_press or the start of a swipe"),
            "y": ClaudeAPI.number("Screen-point y for tap, long_press or the start of a swipe"),
            "to_x": ClaudeAPI.number("Swipe end x (screen points)"),
            "to_y": ClaudeAPI.number("Swipe end y (screen points)"),
            "element": ClaudeAPI.string("Optional element reference like e12 from the latest look, instead of x and y"),
            "text": ClaudeAPI.string("Text for type"),
            "mode": ClaudeAPI.choice("For type (default insert)", ["insert", "replace", "append"]),
            "key": ClaudeAPI.choice("For press", ["return", "backspace", "left", "right", "up", "down", "tab", "shift-tab", "escape"]),
            "bundle_id": ClaudeAPI.string("For open_app: the app's bundle id from apps"),
            "transaction": ClaudeAPI.string("For finish_text: the transaction id from type"),
            "page": ClaudeAPI.integer("For apps: page number when there are more than 50")
        ], required: ["action"])
    }

    /// One action. Returns text, or [text, image] blocks.
    func handle(_ input: [String: Any]) async -> Any {
        guard Self.isOn else { return "Using the iPhone is switched off (iPhone screen, \u{201C}Let Joey use my iPhone\u{201D}). Say so in one sentence." }
        guard TapIn.shared.state == .home else { return "Tap In is Away, so the iPhone isn't used. Say so in one sentence." }
        guard Self.isInstalled else { return "iPhone-use isn't installed on this Mac (~/.local/bin/iphone-use). Say so in one sentence." }
        let action = input["action"] as? String ?? ""
        func num(_ key: String) -> String? { (input[key] as? NSNumber).map { String(format: "%.1f", $0.doubleValue) } }
        func str(_ key: String) -> String { (input[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

        if action == "done" {
            await disconnect()
            return "Disconnected from the iPhone."
        }
        if let problem = await ensureSession() { return problem }
        guard let session else { return "Couldn't connect to the iPhone." }

        // The reference: an element from the latest look, or the latest look itself with coordinates.
        let element = str("element")
        let current = observation ?? "o1"
        let reference = element.isEmpty ? current : (element.contains(":") ? element : "\(current):\(element)")

        var args: [String]
        switch action {
        case "look":
            args = ["observe"]
        case "tap", "long_press":
            args = [action == "tap" ? "tap" : "long-press", reference]
            if element.isEmpty {
                guard let x = num("x"), let y = num("y") else { return "tap needs x and y (or an element)." }
                args += ["--x", x, "--y", y]
            }
            args += ["--observe"]
        case "swipe":
            guard let x = num("x"), let y = num("y"), let tx = num("to_x"), let ty = num("to_y") else {
                return "swipe needs x, y, to_x and to_y."
            }
            args = ["swipe", current, "--from-x", x, "--from-y", y, "--to-x", tx, "--to-y", ty, "--observe"]
        case "type":
            let text = input["text"] as? String ?? ""
            let mode = str("mode").isEmpty ? "insert" : str("mode")
            args = ["type", reference, "--mode", mode, "--text", text, "--observe"]
        case "press":
            args = ["press", reference, "--key", str("key").isEmpty ? "return" : str("key"), "--observe"]
        case "home":
            args = ["home", current, "--observe"]
        case "open_app":
            let bundle = str("bundle_id")
            guard !bundle.isEmpty else { return "open_app needs a bundle_id (use apps first)." }
            guard !Self.blockedApps.contains(bundle) else { return "That app is off limits for Joey. Tell the user to open it themselves." }
            args = ["open", bundle, "--observe"]
        case "apps":
            args = ["apps"]
            if let page = (input["page"] as? NSNumber)?.intValue, page > 1 { args += ["--page", String(page)] }
        case "finish_text":
            let transaction = str("transaction")
            guard !transaction.isEmpty else { return "finish_text needs the transaction id from type." }
            args = ["text-finish", current, "--transaction", transaction]
        default:
            return "Unknown action \(action)."
        }

        lastAction = action
        let out = await run(["--session", session] + args, timeout: 90)
        var text = out.text.isEmpty ? out.error : out.text
        if text.isEmpty { text = out.ok ? "Done." : "iphone-use failed (status \(out.status))." }
        if text.contains("invalid_session") || text.contains("session_not_found") {
            self.session = nil
            observation = nil
            return text + "\nThe session ended; call look again to reconnect."
        }
        // An action with --observe answers with one JSON object: what happened, then the new screen.
        if let data = text.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let seen = json["observation"] as? [String: Any] {
            var parts: [String] = []
            if let act = json["action"] {
                let raw = (try? JSONSerialization.data(withJSONObject: act, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                parts.append("Action: " + String(raw.prefix(3000)))
            }
            let result = seen["result"] as? [String: Any] ?? [:]
            if seen["ok"] as? Bool == true {
                parts.append(result["text"] as? String ?? "")
                if let shot = result["screenshot"] as? String { parts.append("screenshot=\"\(shot)\"") }
            } else {
                parts.append("The new look failed; call look before anything else.")
            }
            text = parts.joined(separator: "\n")
        }
        // The newest observation ID and screenshot in the answer.
        if let id = Self.lastMatch(#"obs=(o\d+)"#, in: text) ?? Self.lastMatch(#""observation(?:Id|ID)?"\s*:\s*"(o\d+)""#, in: text) {
            observation = id
        }
        let shown = String(text.prefix(12000))
        guard let path = Self.lastMatch(#"screenshot="([^"]+)""#, in: text) ?? Self.lastMatch(#""screenshot"\s*:\s*"([^"]+)""#, in: text),
              let image = Self.pointImage(path, width: Self.screenWidth(in: text)) else {
            return shown
        }
        return [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()]],
            ["type": "text", "text": shown]
        ]
    }

    // MARK: Session

    /// Connects (or reuses this app's session). Returns a problem to tell Joey, or nil.
    private func ensureSession() async -> String? {
        if session != nil { return nil }
        if device.isEmpty { await refreshPhones() }
        guard !device.isEmpty else { return "No iPhone is connected to the Mac. Ask the user to plug it in and unlock it." }
        let out = await run(["connect", "--device", device, "--mode", "standard", "--reuse", "--idle-timeout", "10m"], timeout: 120)
        guard let data = out.text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "Couldn't connect to the iPhone: \(out.error.isEmpty ? out.text : out.error)"
        }
        let result = json["result"] as? [String: Any] ?? [:]
        guard json["ok"] as? Bool == true, result["controlAvailable"] as? Bool == true else {
            let why = result["controlError"] as? String ?? ((json["error"] as? [String: Any])?["message"] as? String) ?? "unknown"
            return "The iPhone can't be controlled right now: \(why). It must be unlocked, trusted and plugged in. Tell the user."
        }
        // The session name is the last part of its folder ("s36f…").
        if let directory = json["directory"] as? String {
            session = (directory as NSString).lastPathComponent
        }
        observation = nil
        return session == nil ? "Connected, but no session name came back." : nil
    }

    func disconnect() async {
        guard let session else { return }
        _ = await run(["--session", session, "disconnect"], timeout: 30)
        self.session = nil
        observation = nil
    }

    /// Runs iphone-use with its live preview window on, so what Joey does can be watched.
    private func run(_ arguments: [String], timeout: TimeInterval) async -> Shell.Output {
        await Shell.run("/usr/bin/env", ["IPHONE_USE_CODEX_INTERACTIVE=1", "IPHONE_USE_MANAGED_VIEWER=1", Self.cli] + arguments,
                        timeout: timeout)
    }

    /// Opens the live preview in the browser without starting a control session.
    func watch() async -> String? {
        if device.isEmpty { await refreshPhones() }
        guard !device.isEmpty else { return "No iPhone is connected." }
        // Another program may hold the usual port (8765 was taken by room_live.py): try the next few.
        var out = await run(["preview", "--device", device], timeout: 60)
        for port in 8766...8772 where !out.ok && (out.text + out.error).contains("preview_port_in_use") {
            out = await run(["preview", "--device", device, "--port", String(port)], timeout: 60)
        }
        return out.ok ? nil : Self.message(out)
    }

    /// iphone-use's error in plain words, without the JSON around it.
    nonisolated static func message(_ out: Shell.Output) -> String {
        let raw = out.text.isEmpty ? out.error : out.text
        if let data = raw.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? [String: Any], let text = error["message"] as? String {
            return "The live view didn't start: \(text)"
        }
        return raw.isEmpty ? "The live view didn't start." : "The live view didn't start: \(raw.prefix(200))"
    }

    // MARK: Helpers

    nonisolated static func lastMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.matches(in: text, range: range).last, match.numberOfRanges > 1,
              let found = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[found])
    }

    /// The screen's width in points from the "[app] … @0,0,402,874" line, if present.
    nonisolated static func screenWidth(in text: String) -> CGFloat? {
        guard let value = lastMatch(#"@0,0,(\d+),\d+"#, in: text), let width = Double(value) else { return nil }
        return CGFloat(width)
    }

    /// The screenshot as a JPEG one pixel per screen point (or a third of its pixels), so coordinates match.
    nonisolated static func pointImage(_ path: String, width: CGFloat?) -> Data? {
        guard let image = NSImage(contentsOfFile: path), let rep = image.representations.first else { return nil }
        let pixelsWide = CGFloat(rep.pixelsWide), pixelsHigh = CGFloat(rep.pixelsHigh)
        guard pixelsWide > 0, pixelsHigh > 0 else { return nil }
        let targetWidth = width ?? (pixelsWide / 3)
        let size = NSSize(width: targetWidth, height: (pixelsHigh * targetWidth / pixelsWide).rounded())
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }
}
