import Foundation
import AppKit
import IOKit.pwr_mgt
import ServiceManagement

/// Use this Mac from a work computer's browser (mac.joeysbarmitzvah.site), full screen, with that
/// computer's keyboard and mouse.
///
/// How a session starts (Joey chose password-only on 12 Dec 2026, no iPhone code):
/// 1. While the switch is on, the Mac keeps asking the ld-screen relay "anyone for me?".
/// 2. The browser makes a random session id and sends a "hello"; the relay passes it to this Mac,
///    which answers with a WebRTC offer; the browser sends back its answer.
/// 3. The picture and the keyboard and mouse then go straight between them, encrypted by WebRTC.
///    Nothing works until the browser sends this Mac's own password over that encrypted link,
///    checked here with the same check Tap In uses (MacPassword). One try per connection; five
///    wrong in an hour and the Mac refuses every browser for an hour. The relay also limits how
///    often anyone can knock.
///
/// While Tap In is Away this only works with "Also while I'm away" on, exactly like the iPhone's
/// remote session: the lock stays on this screen (left out of the picture), Tap In stays Away,
/// and the session ends after 5 minutes without input. Nothing here can tap in or unlock.
@MainActor
final class ScreenShare: ObservableObject {
    static let shared = ScreenShare()

    static let endpoint = URL(string: "https://lncakveiajvhtvgweiaq.supabase.co/functions/v1/ld-screen")!
    static let site = "mac.joeysbarmitzvah.site"

    // MARK: Settings

    /// The whole feature. Off until Joey turns it on (Settings, iPhone).
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: "screenshare.on") }
        set {
            UserDefaults.standard.set(newValue, forKey: "screenshare.on")
            if newValue { shared.start() } else { shared.end("Turned off on the Mac."); shared.stopListening() }
        }
    }
    /// Also while Tap In is Away (Joey chose this on 12 Dec 2026, like the iPhone's remote session).
    static var whileAway: Bool {
        get { UserDefaults.standard.bool(forKey: "screenshare.away") }
        set { UserDefaults.standard.set(newValue, forKey: "screenshare.away") }
    }
    /// Keep the Mac from going to sleep on its own while this is on, so it can be reached from work.
    /// The screen can still go dark; a browser connecting wakes it. On by default with the feature.
    static var keepAwake: Bool {
        get { UserDefaults.standard.object(forKey: "screenshare.keepAwake") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "screenshare.keepAwake")
            shared.updateAwake()
        }
    }
    /// Open Life Dashboard when Joey logs in (a login item the app registers for itself), so the
    /// Mac is reachable again after a restart. Off until Joey turns it on.
    static var openAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                ScreenShareHost.debug("login item: \(error.localizedDescription)")
            }
        }
    }
    /// A Tap In alert (ntfy) when a session starts. On by default once the feature is on.
    static var alertOnStart: Bool {
        get { UserDefaults.standard.object(forKey: "screenshare.alert") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "screenshare.alert") }
    }

    // MARK: State

    @Published private(set) var listening = false
    @Published private(set) var connected = false        // password accepted, picture flowing
    @Published private(set) var log: [Entry] = []

    struct Entry: Codable, Identifiable {
        var id = UUID()
        var started: Date
        var ended: Date?
        var ok: Bool
        var away: Bool
        var note: String
    }

    private var session = ""            // the browser's random id for the connection being set up
    private var polling: Task<Void, Never>?
    private var checking = false
    private var lastInput = Date()
    private var watchdog: Timer?
    private var weStartedRemote = false
    private var current: Entry?
    private var held = Set<CGKeyCode>()
    private var buttonsDown = Set<Int>()
    private var flags: CGEventFlags = []
    private let source = CGEventSource(stateID: .hidSystemState)
    private var awake: IOPMAssertionID = 0

    private let host: ScreenShareHost

    private init() {
        host = ScreenShareHost()
        log = Self.loadLog()
        host.onMessage = { [weak self] text in self?.received(text) }
        host.onClosed = { [weak self] in self?.end("The browser disconnected.") }
    }

    // MARK: Listening for a browser

    /// Called at launch and when the switch goes on.
    func start() {
        guard Self.isOn, polling == nil else { return }
        listening = true
        updateAwake()
        polling = Task { [weak self] in
            var pause = 3.0
            while !Task.isCancelled {
                guard let self, Self.isOn else { return }
                guard let token = Secrets.shared.get(.accountToken) else {
                    try? await Task.sleep(for: .seconds(60))
                    continue
                }
                do {
                    let reply = try await Self.post(["action": "next", "mailbox": RemoteRelay.shared.mailbox], token: token)
                    pause = 3
                    for message in (reply["messages"] as? [[String: Any]]) ?? [] {
                        guard let id = message["code_hash"] as? String, let body = message["body"] as? String else { continue }
                        await self.handle(body, session: id, token: token)
                    }
                } catch {
                    try? await Task.sleep(for: .seconds(pause))
                    pause = min(60, pause * 2)
                }
            }
        }
    }

    func stopListening() {
        polling?.cancel()
        polling = nil
        listening = false
        updateAwake()
    }

    private var reachable: IOPMAssertionID = 0

    /// Holds (or lets go of) "don't sleep on your own" while listening with keepAwake on.
    func updateAwake() {
        let want = listening && Self.isOn && Self.keepAwake
        if want, reachable == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Life Dashboard: reachable from a work computer" as CFString, &reachable)
        } else if !want, reachable != 0 {
            IOPMAssertionRelease(reachable)
            reachable = 0
        }
    }

    private func reply(_ object: [String: Any], session: String, token: String) async {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        _ = try? await Self.post(["action": "reply", "mailbox": RemoteRelay.shared.mailbox,
                                  "code_hash": session, "body": text], token: token)
    }

    private func handle(_ body: String, session id: String, token: String) async {
        guard let data = body.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["type"] as? String else { return }
        switch type {
        case "hello":
            ScreenShareHost.debug("hello from a browser")
            // Wake the screen so there's a picture (the lock still covers it here while Away).
            var woke: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Life Dashboard: browser connecting" as CFString, kIOPMUserActiveLocal, &woke)
            if let refusal = refusal() {
                ScreenShareHost.debug("refused: \(refusal)")
                await reply(["type": "error", "error": refusal], session: id, token: token)
                return
            }
            if connected {
                await reply(["type": "error", "error": "Your Mac is already being used from a browser."], session: id, token: token)
                return
            }
            session = id
            do {
                let ice: [[String: Any]] = [["urls": ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]]]
                let sdp = try await host.makeOffer(ice: ice, sharp: true)
                await reply(["type": "offer", "sdp": sdp, "ice": ice], session: id, token: token)
                // If no password arrives soon, give up on this one.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(40))
                    guard let self, self.session == id, !self.connected, self.host.isRunning else { return }
                    self.end("No password arrived.")
                }
            } catch {
                await reply(["type": "error", "error": "The Mac couldn't start the picture."], session: id, token: token)
            }
        case "answer":
            guard id == session, !connected, let sdp = object["sdp"] as? String else { return }
            try? await host.setAnswer(sdp)
        default:
            break
        }
    }

    /// Why a browser can't connect right now, or nil.
    private func refusal() -> String? {
        if !Self.isOn { return "Using this Mac from a browser is switched off." }
        if Self.recentFailures() >= 5 { return "Too many wrong passwords in the last hour. Try again later." }
        if TapIn.shared.state == .away && !Self.whileAway {
            return "Your Mac is in Away mode, and using it from a browser while you're away is switched off."
        }
        return nil
    }

    // MARK: Messages from the browser (over the WebRTC data channel)

    private func received(_ text: String) {
        guard let data = text.data(using: .utf8),
              let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = m["t"] as? String else { return }
        if t == "auth" {
            authenticate(m["p"] as? String ?? "")
            return
        }
        guard connected else { return }
        if t == "bye" { end("Disconnected from the browser."); return }
        guard allowedNow() else { return }
        lastInput = Date()
        switch t {
        case "m": move(m)
        case "d", "u": mouseButton(m, down: t == "d")
        case "w": scroll(m)
        case "kd", "ku": key(m, down: t == "kd")
        case "release": releaseAll()
        case "quality": host.setQuality(sharp: (m["v"] as? String) != "smooth")
        default: break
        }
    }

    private func authenticate(_ password: String) {
        guard !connected, !checking, host.isRunning else { return }
        if let refusal = refusal() {
            host.send(["t": "auth", "ok": false, "msg": refusal])
            end(nil)
            return
        }
        checking = true
        Task { [weak self] in
            let ok = await MacPassword.check(password)
            guard let self else { return }
            self.checking = false
            if !ok {
                Self.noteFailure()
                self.addLog(Entry(started: Date(), ended: Date(), ok: false,
                                  away: TapIn.shared.state == .away, note: "Wrong password"))
                self.alertWrongPassword()
                self.host.send(["t": "auth", "ok": false, "msg": "That password wasn't right."])
                self.end(nil)
                return
            }
            let away = TapIn.shared.state == .away
            if away && !Self.whileAway {
                self.host.send(["t": "auth", "ok": false, "msg": "Your Mac is in Away mode, and using it from work while away is switched off."])
                self.end(nil)
                return
            }
            guard MacControl.canControl else {
                self.host.send(["t": "auth", "ok": false, "msg": "Life Dashboard needs Accessibility permission on the Mac to use your keyboard and mouse."])
                self.end(nil)
                return
            }
            self.connected = true
            self.lastInput = Date()
            self.current = Entry(started: Date(), ok: true, away: away, note: "Connected")
            self.syncAway()
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Life Dashboard work-computer session" as CFString, &self.awake)
            self.host.send(["t": "auth", "ok": true])
            self.startWatchdog()
            self.alert(away: away)
        }
    }

    /// Before every input: still on, still allowed, and the lock let go of the screen if Away.
    private func allowedNow() -> Bool {
        guard Self.isOn, MacControl.canControl else { return false }
        if TapIn.shared.state == .away {
            guard Self.whileAway else { end("Your Mac went into Away mode."); return false }
            if !AwayLock.shared.remoteSession { syncAway() }
            return AwayLock.shared.remoteSession
        }
        return true
    }

    /// While Away, the lock lets clicks through and is left out of the picture (as for the iPhone).
    private func syncAway() {
        guard connected, TapIn.shared.state == .away, Self.whileAway else { return }
        if !AwayLock.shared.remoteSession {
            AwayLock.shared.beginRemote()
            weStartedRemote = AwayLock.shared.remoteSession
            var assertion: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Life Dashboard work-computer session" as CFString, kIOPMUserActiveLocal, &assertion)
        }
        host.refreshFilter()
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.connected else { return }
                if Date().timeIntervalSince(self.lastInput) > 5 * 60 {
                    self.host.send(["t": "bye", "msg": "Ended after 5 minutes without use."])
                    self.end("Ended after 5 minutes without use.")
                    return
                }
                if TapIn.shared.state == .away {
                    if !Self.whileAway { self.host.send(["t": "bye", "msg": "Your Mac went into Away mode."]); self.end("Away mode"); return }
                    self.syncAway()
                }
            }
        }
    }

    /// Ends whatever is going on: the picture, held keys, and the lock's remote pass.
    func end(_ note: String?) {
        if host.isRunning || connected { ScreenShareHost.debug("end: \(note ?? "refused")") }
        releaseAll()
        watchdog?.invalidate()
        watchdog = nil
        session = ""
        host.stop()
        if weStartedRemote {
            weStartedRemote = false
            AwayLock.shared.endRemote()
        }
        if awake != 0 { IOPMAssertionRelease(awake); awake = 0 }
        if connected, var entry = current {
            entry.ended = Date()
            if let note { entry.note = note }
            addLog(entry)
        }
        current = nil
        connected = false
    }

    private func alertWrongPassword() {
        guard Self.alertOnStart else { return }
        let topic = TapIn.shared.alertTopic
        guard !topic.isEmpty else { return }
        let count = Self.recentFailures()
        Task {
            _ = await PushAlert.send(topic: topic, title: "Wrong Mac password from a browser",
                                     message: "Someone tried your Mac password at \(Self.site) (\(count) in the last hour). After 5 the Mac refuses every browser for an hour.",
                                     jpeg: nil, style: .normal)
        }
    }

    private func alert(away: Bool) {
        guard Self.alertOnStart else { return }
        let topic = TapIn.shared.alertTopic
        guard !topic.isEmpty else { return }
        Task {
            _ = await PushAlert.send(topic: topic, title: "Your Mac is being used from a browser",
                                     message: away ? "Signed in from \(Self.site) while you're away. Not you? End it in the iPhone app (Mac, Work computer)."
                                                   : "Signed in from \(Self.site).",
                                     jpeg: nil, style: .normal)
        }
    }

    // MARK: Mouse

    private func screenPoint(_ m: [String: Any]) -> CGPoint? {
        guard let x = (m["x"] as? NSNumber)?.doubleValue, let y = (m["y"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite else { return nil }
        let bounds = CGDisplayBounds(host.displayID)
        return CGPoint(x: bounds.minX + max(0, min(1, x)) * bounds.width,
                       y: bounds.minY + max(0, min(1, y)) * bounds.height)
    }

    private func move(_ m: [String: Any]) {
        guard let point = screenPoint(m) else { return }
        let type: CGEventType = buttonsDown.contains(0) ? .leftMouseDragged
            : buttonsDown.contains(2) ? .rightMouseDragged
            : buttonsDown.contains(1) ? .otherMouseDragged : .mouseMoved
        let button: CGMouseButton = buttonsDown.contains(2) ? .right : buttonsDown.contains(1) ? .center : .left
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }

    private func mouseButton(_ m: [String: Any], down: Bool) {
        guard let point = screenPoint(m) else { return }
        let which = (m["b"] as? NSNumber)?.intValue ?? 0
        let clicks = max(1, min(3, (m["c"] as? NSNumber)?.intValue ?? 1))
        setFlags((m["k"] as? NSNumber)?.intValue ?? 0)
        let type: CGEventType
        let button: CGMouseButton
        switch which {
        case 2: type = down ? .rightMouseDown : .rightMouseUp; button = .right
        case 1: type = down ? .otherMouseDown : .otherMouseUp; button = .center
        default: type = down ? .leftMouseDown : .leftMouseUp; button = .left
        }
        if down { buttonsDown.insert(which) } else { buttonsDown.remove(which) }
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }

    private func scroll(_ m: [String: Any]) {
        let dx = (m["dx"] as? NSNumber)?.doubleValue ?? 0
        let dy = (m["dy"] as? NSNumber)?.doubleValue ?? 0
        guard dx.isFinite, dy.isFinite else { return }
        // Browsers count down as positive; the Mac counts it the other way.
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                            wheel1: Int32(max(-3000, min(3000, -dy)).rounded()),
                            wheel2: Int32(max(-3000, min(3000, -dx)).rounded()), wheel3: 0)
        event?.post(tap: .cghidEventTap)
    }

    // MARK: Keyboard

    private func setFlags(_ bits: Int) {
        var f: CGEventFlags = []
        if bits & 1 != 0 { f.insert(.maskCommand) }
        if bits & 2 != 0 { f.insert(.maskShift) }
        if bits & 4 != 0 { f.insert(.maskAlternate) }
        if bits & 8 != 0 { f.insert(.maskControl) }
        flags = f
    }

    private func key(_ m: [String: Any], down: Bool) {
        guard let name = m["c"] as? String, let code = ScreenShareKeys.code[name] else { return }
        setFlags((m["k"] as? NSNumber)?.intValue ?? 0)
        if ScreenShareKeys.modifiers.contains(name) {
            // A modifier on its own: a flags-changed event, so holding ⌘ and clicking works.
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.type = .flagsChanged
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            if down { held.insert(code) } else { held.remove(code) }
            return
        }
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.flags = flags
        if (m["r"] as? NSNumber)?.intValue == 1 { event?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event?.post(tap: .cghidEventTap)
        if down { held.insert(code) } else { held.remove(code) }
    }

    /// Lets go of every key and mouse button this session pressed, so nothing stays stuck down.
    private func releaseAll() {
        for code in held {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        held.removeAll()
        let point = CGEvent(source: nil)?.location ?? .zero
        for which in buttonsDown {
            let (type, button): (CGEventType, CGMouseButton) = which == 2 ? (.rightMouseUp, .right)
                : which == 1 ? (.otherMouseUp, .center) : (.leftMouseUp, .left)
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)?
                .post(tap: .cghidEventTap)
        }
        buttonsDown.removeAll()
        flags = []
    }

    // MARK: Log (App Support/LifeDashboard/screenshare-log.json, 0600, newest 50)

    private static var logURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("screenshare-log.json")
    }

    private static func loadLog() -> [Entry] {
        guard let data = try? Data(contentsOf: logURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Entry].self, from: data)) ?? []
    }

    private func addLog(_ entry: Entry) {
        log.insert(entry, at: 0)
        if log.count > 50 { log = Array(log.prefix(50)) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(log) else { return }
        try? data.write(to: Self.logURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.logURL.path)
    }

    // MARK: Wrong-password counting (UserDefaults screenshare.failures, last hour only)

    private static func noteFailure() {
        var times = (UserDefaults.standard.array(forKey: "screenshare.failures") as? [Double]) ?? []
        times.append(Date().timeIntervalSince1970)
        UserDefaults.standard.set(times.filter { $0 > Date().timeIntervalSince1970 - 3600 }, forKey: "screenshare.failures")
    }

    private static func recentFailures() -> Int {
        let times = (UserDefaults.standard.array(forKey: "screenshare.failures") as? [Double]) ?? []
        return times.filter { $0 > Date().timeIntervalSince1970 - 3600 }.count
    }

    // MARK: Phone requests

    static func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "screenshare.status":
            let formatter = ISO8601DateFormatter()
            let entries: [JSONValue] = shared.log.prefix(30).map { entry in
                .object(["started": .string(formatter.string(from: entry.started)),
                         "ended": entry.ended.map { JSONValue.string(formatter.string(from: $0)) } ?? JSONValue.null,
                         "ok": .bool(entry.ok), "away": .bool(entry.away), "note": .string(entry.note)])
            }
            return .object(["on": .bool(isOn), "away": .bool(whileAway), "connected": .bool(shared.connected),
                            "site": .string(site), "log": .array(entries)])
        case "screenshare.end":
            shared.host.send(["t": "bye", "msg": "Ended from your iPhone."])
            shared.end("Ended from the iPhone.")
            return .object(["ok": .bool(true)])
        case "screenshare.off":
            // Turn the whole thing off from the phone (for example after a wrong-password alert).
            shared.host.send(["t": "bye", "msg": "Turned off from your iPhone."])
            isOn = false
            return .object(["ok": .bool(true)])
        default:
            return nil
        }
    }

    private static func post(_ body: [String: Any], token: String) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw LinkError((json["error"] as? String) ?? "The connect service answered \(status).")
        }
        return json
    }
}

/// Browser key names (KeyboardEvent.code) to Mac key codes. US layout positions, which is what
/// .code describes, so the Mac's own keyboard layout decides the character.
enum ScreenShareKeys {
    static let modifiers: Set<String> = ["ShiftLeft", "ShiftRight", "ControlLeft", "ControlRight",
                                         "AltLeft", "AltRight", "MetaLeft", "MetaRight", "OSLeft", "OSRight", "CapsLock"]
    static let code: [String: CGKeyCode] = [
        "KeyA": 0, "KeyS": 1, "KeyD": 2, "KeyF": 3, "KeyH": 4, "KeyG": 5, "KeyZ": 6, "KeyX": 7, "KeyC": 8, "KeyV": 9,
        "IntlBackslash": 10, "KeyB": 11, "KeyQ": 12, "KeyW": 13, "KeyE": 14, "KeyR": 15, "KeyY": 16, "KeyT": 17,
        "Digit1": 18, "Digit2": 19, "Digit3": 20, "Digit4": 21, "Digit6": 22, "Digit5": 23, "Equal": 24, "Digit9": 25,
        "Digit7": 26, "Minus": 27, "Digit8": 28, "Digit0": 29, "BracketRight": 30, "KeyO": 31, "KeyU": 32,
        "BracketLeft": 33, "KeyI": 34, "KeyP": 35, "Enter": 36, "KeyL": 37, "KeyJ": 38, "Quote": 39, "KeyK": 40,
        "Semicolon": 41, "Backslash": 42, "Comma": 43, "Slash": 44, "KeyN": 45, "KeyM": 46, "Period": 47, "Tab": 48,
        "Space": 49, "Backquote": 50, "Backspace": 51, "Escape": 53, "MetaRight": 54, "OSRight": 54, "MetaLeft": 55,
        "OSLeft": 55, "ShiftLeft": 56, "CapsLock": 57, "AltLeft": 58, "ControlLeft": 59, "ShiftRight": 60,
        "AltRight": 61, "ControlRight": 62, "F17": 64, "NumpadDecimal": 65, "NumpadMultiply": 67, "NumpadAdd": 69,
        "NumLock": 71, "NumpadDivide": 75, "NumpadEnter": 76, "NumpadSubtract": 78, "F18": 79, "F19": 80,
        "NumpadEqual": 81, "Numpad0": 82, "Numpad1": 83, "Numpad2": 84, "Numpad3": 85, "Numpad4": 86, "Numpad5": 87,
        "Numpad6": 88, "Numpad7": 89, "F20": 90, "Numpad8": 91, "Numpad9": 92, "F5": 96, "F6": 97, "F7": 98,
        "F3": 99, "F8": 100, "F9": 101, "F11": 103, "F13": 105, "F16": 106, "F14": 107, "F10": 109, "ContextMenu": 110,
        "F12": 111, "F15": 113, "Insert": 114, "Help": 114, "Home": 115, "PageUp": 116, "Delete": 117, "F4": 118,
        "End": 119, "F2": 120, "PageDown": 121, "F1": 122, "ArrowLeft": 123, "ArrowRight": 124, "ArrowDown": 125,
        "ArrowUp": 126,
    ]
}
