import AppKit
import ApplicationServices

/// Joey's instant path, after Atticus (github.com/SaarthurR/atticus-mac, MIT): simple requests are
/// done straight away on this Mac, with no AI call, so they take a blink instead of a few seconds.
/// JoeyIntent works out what was asked ("open Chrome and Terminal in split screen", "Spotify on the
/// left, Xcode on the right", "close Slack", "go to youtube.com", "next song", "volume 30"); this
/// carries it out. Anything it isn't sure about returns nil and goes to Claude as usual.
@MainActor
enum JoeyFast {
    static var isOn: Bool { UserDefaults.standard.object(forKey: "joey.instant") as? Bool ?? true }

    /// Apps that live outside the folders AppIndex reads.
    private static let extraApps: [InstalledApp] = [
        InstalledApp(name: "Finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), bundleID: "com.apple.finder"),
    ]

    private static var apps: [InstalledApp] { AppIndex.shared.apps + extraApps }

    static func handle(_ raw: String) async -> String? {
        guard isOn else { return nil }
        // "Initiate House Party Protocol": a named list of steps (Services/Protocols.swift).
        // What you're pointing at in JARVIS mode is added for the AI only; instant commands use what you said.
        let raw = raw.components(separatedBy: "\n\n(In JARVIS mode").first ?? raw
        // "Copy that as a list": the list from Joey's last answer onto the clipboard (Views/Joey/ChatCopyJoey.swift).
        if let reply = ChatCopyJoey.instant(raw) { return reply }
        // "What's on tomorrow?": tomorrow's first event and what's due, then "add milk for tomorrow" (Views/Joey/ChatCopyTomorrow.swift).
        if let reply = await ChatCopyTomorrow.instant(raw) { return reply }
        // "Move number 2 to tomorrow": changes a due date after "what's due today?" (Views/Joey/ChatCopyMove.swift).
        if let reply = await ChatCopyMove.instant(raw) { return reply }
        // "What's due today?": Tasks and Reminders due today or overdue, then "tick off number 2" (Views/Joey/ChatCopyDue.swift).
        if let reply = await ChatCopyDue.instant(raw) { return reply }
        // "Read my lists": every Reminders list with how many are left, then "read number 2" (Views/Joey/ChatCopyLists.swift).
        if let reply = await ChatCopyLists.instant(raw) { return reply }
        // "Read my Groceries list": a Reminders list or a note as a list, with Copy list under it (Views/Joey/ChatCopyRead.swift).
        if let reply = await ChatCopyRead.instant(raw) { return reply }
        // "Tick off milk" / "I got the eggs": ticks it in Reminders after a list was read (Views/Joey/ChatCopyTick.swift).
        if let reply = await ChatCopyTick.instant(raw) { return reply }
        // "Add bread" / "put cheese on it too": adds to the list Joey just read (Views/Joey/ChatCopyAdd.swift).
        if let reply = await ChatCopyAdd.instant(raw) { return reply }
        if let reply = await Jarvis.shared.command(raw) { return reply }
        if let name = await Protocols.asked(raw) { return await Protocols.shared.run(named: name) }
        // "Play my Mind songs" / "stop the mix": an area's saved songs as a mix (Services/FocusMusicMix.swift).
        if let reply = await FocusMusicMix.shared.instant(raw) { return reply }
        // "Use my saved songs for this block": the timer's saved-songs offer (Services/FocusMusicBlockOfferJoey.swift).
        if let reply = FocusMusicBlockOfferJoey.instant(raw) { return reply }
        // "Where's Mum?": read it off Find My (Services/FindPeople.swift). Only for family words and people in Contacts.
        if let people = await FindPeople.names(in: raw) {
            var allPeople = true
            for person in people where await !FindPeople.isPerson(person) { allPeople = false }
            if allPeople { return await FindPeople.whereIs(people) }
        }
        let index = AppIndex.shared
        if index.apps.isEmpty {
            // First request since launch: the app list is still being read. Claude takes this one.
            index.refresh()
            return nil
        }
        index.refreshIfStale()
        guard let steps = JoeyIntent.parse(raw, apps: apps.map(\.name)), !steps.isEmpty else { return nil }
        // Mouse and keyboard: only with "Let Joey see and control the screen" on. With "ask before every
        // action" on, Claude does it instead, so it can ask first.
        if steps.contains(where: \.usesInput) {
            guard QuickControl.allowed else { return QuickControl.offMessage }
            if AppStore.shared.data.settings.approveEveryAction { return nil }
            guard AXIsProcessTrusted() else {
                MacControl.askToControl()
                return "I need Accessibility permission to use the mouse and keyboard. Turn on Life Dashboard in System Settings, Privacy & Security, Accessibility, then ask again."
            }
        }
        return await run(steps)
    }

    // MARK: Doing the steps

    private static func installed(_ name: String) -> InstalledApp? {
        apps.first { $0.name == name }
    }

    private static func running(_ app: InstalledApp) -> NSRunningApplication? {
        if let found = AppIndex.shared.isRunning(app) { return found }
        if let id = app.bundleID { return NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == app.url.standardizedFileURL }
    }

    @discardableResult
    private static func launch(_ app: InstalledApp) async -> NSRunningApplication? {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Opening an app that's already running "reopens" it, which makes a new window if it has none.
        return try? await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
    }

    private static func hasWindow(_ app: NSRunningApplication) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return false }
        return !windows.isEmpty
    }

    /// Waits (up to about 6 seconds) until the app is running with a window to move.
    private static func windowReady(_ app: InstalledApp) async -> NSRunningApplication? {
        for attempt in 0..<60 {
            if let found = running(app), found.isFinishedLaunching, hasWindow(found) { return found }
            // Still no window after a couple of seconds: ask again, which makes one.
            if attempt == 20 || attempt == 40 { await launch(app) }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private static func words(_ spot: String) -> String {
        switch spot {
        case "leftHalf": return "on the left"
        case "rightHalf": return "on the right"
        case "topHalf": return "on the top half"
        case "bottomHalf": return "on the bottom half"
        case "topLeft": return "top left"
        case "topRight": return "top right"
        case "bottomLeft": return "bottom left"
        case "bottomRight": return "bottom right"
        case "leftThird": return "on the left third"
        case "centerThird": return "in the middle third"
        case "rightThird": return "on the right third"
        case "leftTwoThirds": return "on the left two thirds"
        case "rightTwoThirds": return "on the right two thirds"
        case "maximize": return "full screen"
        case "almostMaximize": return "almost full screen"
        case "center": return "in the middle"
        case "reasonableSize": return "at a normal size"
        case "nextDisplay": return "on the other screen"
        case "restore": return "back where it was"
        default: return spot
        }
    }

    private static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    private static func run(_ steps: [JoeyIntent.Step]) async -> String? {
        var said: [String] = []

        // Windows: open every app that's going somewhere, then place each one, in the order said.
        // "" is the window in front (behind Life Dashboard): worked out before anything else opens.
        let front = MacAX.appBehindUs()
        var frontSpots: [String] = []
        let placing: [(InstalledApp, String)] = steps.compactMap { step in
            guard case .place(let name, let spot) = step else { return nil }
            if name.isEmpty { frontSpots.append(spot); return nil }
            guard let app = installed(name) else { return nil }
            return (app, spot)
        }
        if !frontSpots.isEmpty {
            guard AXIsProcessTrusted() else {
                MacControl.askToControl()
                return "I need Accessibility permission to move windows. Turn on Life Dashboard in System Settings, Privacy & Security, Accessibility, then ask again."
            }
            if let front, let name = front.localizedName {
                do {
                    for spot in frontSpots { _ = try await MacAX.arrange(app: name, spot: spot) }
                    said.append("\(name) \(frontSpots.map(words).joined(separator: ", ")).")
                } catch {
                    said.append(error.localizedDescription)
                }
            } else {
                said.append("There's no window in front to move.")
            }
        }
        if !placing.isEmpty {
            guard AXIsProcessTrusted() else {
                MacControl.askToControl()
                return "I need Accessibility permission to move windows. Turn on Life Dashboard in System Settings, Privacy & Security, Accessibility, then ask again."
            }
            for (app, _) in placing where running(app) == nil { await launch(app) }
            var placed: [String] = []
            for (app, spot) in placing {
                guard let ready = await windowReady(app) else {
                    said.append("\(app.name) didn't open a window I could move.")
                    continue
                }
                do {
                    _ = try await MacAX.arrange(app: ready.localizedName ?? app.name, spot: spot)
                    placed.append("\(app.name) \(words(spot))")
                } catch {
                    said.append(error.localizedDescription)
                }
            }
            if !placed.isEmpty { said.append(list(placed) + ".") }
        }

        var opened: [String] = [], closed: [String] = [], notOpen: [String] = [], hidden: [String] = [], minimized: [String] = []
        // Keys and typing after "open X" go to X, not to the window behind Life Dashboard.
        var target: InstalledApp? = placing.last?.0
        // Opening an app with no window makes one, so a "new window" straight after it isn't needed.
        var freshWindow = false
        for step in steps {
            switch step {
            case .place:
                break
            case .open(let name):
                guard let app = installed(name) else { continue }
                let hadWindow = running(app).map(hasWindow) ?? false
                await launch(app)
                opened.append(app.name)
                target = app
                freshWindow = !hadWindow
            case .site(let address, let browser):
                guard let url = URL(string: address) else { continue }
                if let browser, let app = installed(browser) {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    _ = try? await NSWorkspace.shared.open([url], withApplicationAt: app.url, configuration: configuration)
                } else {
                    NSWorkspace.shared.open(url)
                }
                opened.append(url.host?.replacingOccurrences(of: "www.", with: "") ?? address)
            case .quit(let name):
                guard let app = installed(name) else { continue }
                if let found = running(app) {
                    found.terminate()
                    closed.append(app.name)
                } else {
                    notOpen.append(app.name)
                }
            case .hide(let name):
                guard let app = installed(name), let found = running(app) else { continue }
                found.hide()
                hidden.append(app.name)
            case .minimize(let name):
                guard let app = installed(name), let found = running(app) else { continue }
                if minimizeWindows(of: found) { minimized.append(app.name) } else { found.hide(); hidden.append(app.name) }
            case .search(let query):
                var components = URLComponents(string: "https://www.google.com/search")!
                components.queryItems = [URLQueryItem(name: "q", value: query)]
                if let url = components.url { NSWorkspace.shared.open(url) }
                said.append("Searched for \(query).")
            case .media(let action) where !MacActions.isRunning("Spotify"):
                // Not Spotify: the keyboard's own play/next/previous keys, for whatever's playing.
                QuickControl.mediaKey(action)
                said.append(["pause": "Paused.", "play": "Playing.", "next": "Skipped."][action] ?? "Back a song.")
            case .media(let action):
                // While a focus block plays its own music, keep it in step (Services/FocusMusicJoey.swift).
                if let reply = await FocusMusicJoey.routeSpotify(action) { said.append(reply); continue }
                let spotify = SpotifyService.shared
                switch action {
                case "pause": await spotify.pause(); said.append("Paused.")
                case "play": await spotify.play(); said.append("Playing.")
                case "next": await spotify.next(); said.append("Skipped.")
                default: await spotify.previous(); said.append("Back a song.")
                }
            case .setVolume(let level):
                said.append(await MacActions.setVolume(level))
            case .changeVolume(let by):
                let now = await MacActions.volume() ?? 50
                said.append(await MacActions.setVolume(min(100, max(0, now + by))))
            case .mute(let on):
                said.append(await MacActions.setMuted(on))
            case .system(let command):
                said.append(await QuickControl.system(command))
            case .pointer, .pointerTo, .click, .hold, .scroll, .keys, .type:
                if case .keys("cmd+n") = step, freshWindow {
                    freshWindow = false
                    said.append("New window.")
                    continue
                }
                freshWindow = false
                do {
                    if let target { await bringForward(target) }
                    said.append(try await input(step, focused: target != nil))
                } catch {
                    said.append(error.localizedDescription)
                    return said.joined(separator: " ")
                }
            }
        }
        if !closed.isEmpty { said.append("Closed \(list(closed)).") }
        if !notOpen.isEmpty { said.append("\(list(notOpen)) \(notOpen.count == 1 ? "isn't" : "aren't") open.") }
        if !opened.isEmpty { said.append("Opened \(list(opened)).") }
        if !hidden.isEmpty { said.append("Hid \(list(hidden)).") }
        if !minimized.isEmpty { said.append("Minimised \(list(minimized)).") }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    /// One mouse or keyboard step. Keys, typing and clicks go to the app behind Life Dashboard.
    /// Waits (up to about 4 seconds) for an app that was just opened to be in front and ready for keys.
    private static func bringForward(_ app: InstalledApp) async {
        var waited = false
        for _ in 0..<40 {
            if let found = running(app), found.isFinishedLaunching {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == found.processIdentifier { break }
                found.activate()
            }
            waited = true
            try? await Task.sleep(for: .milliseconds(100))
        }
        // A moment for its menus to be ready, so the shortcut lands.
        try? await Task.sleep(for: .milliseconds(waited ? 350 : 80))
    }

    private static func input(_ step: JoeyIntent.Step, focused: Bool = false) async throws -> String {
        switch step {
        case .pointer(let dx, let dy):
            try await QuickControl.move(dx: dx, dy: dy)
            return "Moved the pointer."
        case .pointerTo(let spot):
            try await QuickControl.move(to: spot)
            return "Moved the pointer."
        case .click(let button, let count):
            if !focused { await QuickControl.focusBehindUs() }
            try await QuickControl.click(button, count: count)
            return button == "right" ? "Right clicked." : count == 2 ? "Double clicked." : count == 3 ? "Triple clicked." : "Clicked."
        case .hold(let down):
            try QuickControl.hold(down)
            return down ? "Holding the mouse button. Say \u{201C}move the mouse\u{201D} to drag, then \u{201C}let go\u{201D}." : "Let go."
        case .scroll(let dx, let dy):
            try await QuickControl.scroll(dx: dx, dy: dy)
            return dy > 0 ? "Scrolled down." : dy < 0 ? "Scrolled up." : dx > 0 ? "Scrolled right." : "Scrolled left."
        case .keys(let chord):
            if !focused { await QuickControl.focusBehindUs() }
            try await QuickControl.press(chord)
            return ["cmd+n": "New window.", "cmd+t": "New tab."][chord] ?? "Pressed \(shown(chord))."
        case .type(let text):
            if !focused { await QuickControl.focusBehindUs() }
            try await QuickControl.type(text)
            return "Typed it."
        default:
            return ""
        }
    }

    /// "cmd+shift+t" -> "⌘⇧T".
    private static func shown(_ chord: String) -> String {
        let symbols = ["cmd": "⌘", "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "fn": "fn ", "return": "Return", "escape": "Esc",
                       "tab": "Tab", "space": "Space", "backspace": "Delete", "up": "↑", "down": "↓", "left": "←", "right": "→",
                       "pageup": "Page Up", "pagedown": "Page Down"]
        return chord.split(separator: "+").map { symbols[String($0)] ?? String($0).uppercased() }.joined()
    }

    private static func minimizeWindows(of app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty else { return false }
        for window in windows {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
        return true
    }

    /// An installed app, from what was said (used elsewhere for "open X" style lookups).
    static func findApp(named spoken: String) -> InstalledApp? {
        let names = apps.map(\.name)
        guard let steps = JoeyIntent.parse("open " + spoken, apps: names), steps.count == 1,
              case .open(let name) = steps[0] else { return nil }
        return installed(name)
    }
}
