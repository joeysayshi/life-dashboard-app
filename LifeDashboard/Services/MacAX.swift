import AppKit
import ApplicationServices

/// Fast Mac control for Joey through Accessibility, without a screenshot round trip:
/// put an app's window somewhere on screen, press a button or menu item by its name,
/// and read the text in an app's front window. Each takes a fraction of a second, where
/// looking, clicking and looking again takes several model turns.
@MainActor
enum MacAX {
    // MARK: Finding apps and elements

    static func runningApp(named name: String) -> NSRunningApplication? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if wanted.isEmpty { return appBehindUs() }
        return apps.first { ($0.localizedName ?? "").lowercased() == wanted }
            ?? apps.first { ($0.localizedName ?? "").lowercased().contains(wanted) }
    }

    /// "The app in front", ignoring Life Dashboard itself: when you ask Joey "what does it say?"
    /// you mean the window you were looking at, not Joey's own window. Uses the on-screen window
    /// order, front to back, so it's whatever was showing right behind Life Dashboard.
    static func appBehindUs() -> NSRunningApplication? {
        let own = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own { return front }
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
            return app
        }
        return nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String {
        (attribute(element, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func frontWindow(of app: NSRunningApplication) -> AXUIElement? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if let window = attribute(root, kAXFocusedWindowAttribute) { return (window as! AXUIElement) }
        return (attribute(root, kAXWindowsAttribute) as? [AXUIElement])?.first
    }

    /// Walks the tree breadth-first, up to a limit, so a huge web page can't stall Joey.
    private static func walk(_ start: AXUIElement, limit: Int, _ visit: (AXUIElement, String) -> Bool) {
        var queue = [start]
        var seen = 0
        while !queue.isEmpty, seen < limit {
            let element = queue.removeFirst()
            seen += 1
            let role = string(element, kAXRoleAttribute)
            if visit(element, role) { return }
            queue.append(contentsOf: children(element))
        }
    }

    private static func requireAccess() throws {
        guard AXIsProcessTrusted() else {
            MacControl.askToControl()
            throw MacControl.ControlError(message: "Accessibility permission is off for Life Dashboard. Turn it on in System Settings, Privacy & Security, Accessibility.")
        }
    }

    // MARK: Windows

    /// Brings the app forward and puts its front window in a spot (left half, right half, maximise...).
    static func arrange(app name: String, spot: String) async throws -> String {
        try requireAccess()
        // No app named: the window behind Life Dashboard, not Life Dashboard's own.
        let name = name.isEmpty ? (appBehindUs()?.localizedName ?? "") : name
        guard let place = WindowSpot(rawValue: spot) else {
            throw MacControl.ControlError(message: "Unknown spot \(spot).")
        }
        if !name.isEmpty {
            var found = runningApp(named: name)
            if found == nil {
                // Not open yet: open it and wait for it, so "Chrome on the left" works in one go.
                let opened = await MacActions.openApp(name)
                guard opened.hasPrefix("Opened") else { throw MacControl.ControlError(message: opened) }
                for _ in 0..<60 {
                    if let app = runningApp(named: name), app.isFinishedLaunching { found = app; break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            guard let app = found else {
                throw MacControl.ControlError(message: "\(name) didn't open.")
            }
            // A window to move: some apps take a moment to show one after opening.
            for attempt in 0..<40 where frontWindow(of: app) == nil {
                if attempt == 15, let url = app.bundleURL {
                    // Reopening an app with no windows makes it open one.
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard frontWindow(of: app) != nil else {
                throw MacControl.ControlError(message: "\(name) has no window to move.")
            }
            app.activate()
            // Give the window a moment to come forward before moving it.
            for _ in 0..<10 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { break }
                try? await Task.sleep(for: .milliseconds(40))
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        WindowManager.apply(place)
        Haptic.snap()
        let who = name.isEmpty ? (NSWorkspace.shared.frontmostApplication?.localizedName ?? "The front app") : name
        return "\(who)'s window is now: \(place.title)."
    }

    // MARK: Pressing

    private static let pressable: Set<String> = [
        "AXButton", "AXMenuItem", "AXMenuBarItem", "AXLink", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXMenuButton", "AXTab", "AXDisclosureTriangle", "AXCell", "AXRow",
    ]

    private static func label(_ element: AXUIElement) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute] {
            let text = string(element, key)
            if !text.isEmpty { return text }
        }
        return ""
    }

    /// Presses the first control in the app's front window (or menu bar) whose name matches,
    /// exact matches first. Works even when it's scrolled out of view or under another window.
    static func press(_ title: String, in appName: String) throws -> String {
        try requireAccess()
        let wanted = title.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { throw MacControl.ControlError(message: "Say which button to press.") }
        guard let app = runningApp(named: appName) else {
            throw MacControl.ControlError(message: "\(appName.isEmpty ? "No app" : appName) isn't open.")
        }
        var roots: [AXUIElement] = []
        if let window = frontWindow(of: app) { roots.append(window) }
        if let bar = attribute(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute) {
            roots.append(bar as! AXUIElement)
        }
        var exact: AXUIElement?
        var partial: AXUIElement?
        for root in roots where exact == nil {
            walk(root, limit: 4000) { element, role in
                guard pressable.contains(role) else { return false }
                let name = label(element).lowercased()
                guard !name.isEmpty else { return false }
                if name == wanted { exact = element; return true }
                if partial == nil && name.contains(wanted) { partial = element }
                return false
            }
        }
        guard let target = exact ?? partial else {
            throw MacControl.ControlError(message: "No button or menu item called \"\(title)\" in \(app.localizedName ?? "that app")'s front window. Try read_window to see what's there, or use the screen.")
        }
        let name = label(target)
        let result = AXUIElementPerformAction(target, kAXPressAction as CFString)
        guard result == .success else {
            throw MacControl.ControlError(message: "\"\(name)\" was found but wouldn't press (error \(result.rawValue)). Click it on screen instead.")
        }
        return "Pressed \"\(name)\" in \(app.localizedName ?? "the app")."
    }

    // MARK: Reading

    /// The text of the app's front window as a compact outline: headings, labels, buttons,
    /// fields and their contents, links. Much quicker and cheaper than a screenshot for reading.
    static func read(app appName: String) throws -> String {
        try requireAccess()
        guard let app = runningApp(named: appName), let window = frontWindow(of: app) else {
            throw MacControl.ControlError(message: "\(appName.isEmpty ? "The front app" : appName) has no window open.")
        }
        var lines: [String] = []
        var total = 0
        let names: [String: String] = [
            "AXButton": "button", "AXLink": "link", "AXTextField": "field", "AXTextArea": "text box",
            "AXCheckBox": "checkbox", "AXRadioButton": "option", "AXPopUpButton": "menu", "AXTab": "tab",
            "AXMenuButton": "menu", "AXHeading": "heading", "AXImage": "image", "AXSearchField": "search",
        ]
        walk(window, limit: 3000) { element, role in
            let text: String
            if role == "AXStaticText" {
                text = string(element, kAXValueAttribute)
            } else if let kind = names[role] {
                let name = label(element)
                var value = ""
                if role == "AXTextField" || role == "AXTextArea" || role == "AXSearchField" {
                    value = String(string(element, kAXValueAttribute).prefix(200))
                }
                if name.isEmpty && value.isEmpty { return false }
                text = "[\(kind)] \(name)" + (value.isEmpty || value == name ? "" : ": \(value)")
            } else {
                return false
            }
            guard !text.isEmpty, lines.last != text else { return false }
            lines.append(text)
            total += text.count
            return total > 6000
        }
        let title = string(window, kAXTitleAttribute)
        let header = "\(app.localizedName ?? "App") – \(title.isEmpty ? "front window" : title)"
        return lines.isEmpty ? "\(header): no readable text (it may be a picture or a game). Use a screenshot." :
            header + "\n" + lines.joined(separator: "\n")
    }
}
