import SwiftUI
import ApplicationServices

// MARK: - Joey knows what you're doing (14 Dec)

/// Joey asked (14 Dec) to say "make it 8 hours" in Bambu Studio and have Joey just do it, and the
/// same for any app: Joey should know what app you're in and what you're working on.
///
/// 1. With every question Joey gets a "What the user is doing right now" section in his prompt
///    (Assistant.systemPrompt): the app in front (the one behind Life Dashboard, MacAX.appBehindUs),
///    its window title or document name, text you've selected there (never from a password field),
///    and the apps you've used in the last 30 minutes. He's told that "this", "it", "make it…"
///    mean that app, and to act on it straight away.
/// 2. App know-how (JoeyAppKnowHow): built-in notes for some apps (Bambu Studio: where the time
///    estimate is, which settings cut time and by roughly how much, slice with ⌘R, never start a
///    print without asking), plus Joey's own notes per app, saved with his app_notes tool whenever he
///    works something out, in ~/Library/Application Support/LifeDashboard/app-notes.json (0600).
///    Only the front app's notes go into the prompt.
///
/// Switch UserDefaults joey.now (on; Joey chose on). Apps never included: password managers and
/// Keychain plus anything in joey.now.skip (comma list, Settings, Joey, "Controlling the Mac").
/// Window titles that look like banking or passwords are left out. It all goes only to Claude,
/// with the question, like the rest of Joey's prompt. Nothing while Tap In is Away.
@MainActor
final class JoeyNow {
    static let shared = JoeyNow()

    nonisolated static let key = "joey.now"
    nonisolated static let skipKey = "joey.now.skip"
    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Never mentioned to Joey, whatever the setting.
    static let alwaysSkip = ["1password", "bitwarden", "keychain access", "passwords", "dashlane", "lastpass", "enpass", "keeper", "proton pass"]
    /// Window titles with these in them are left out (the app name still shows).
    static let privateTitleWords = ["bank", "netbank", "password", "login", "sign in", "log in", "paypal", "super", "tax", "mygov", "medicare", "credit card"]

    private var recent: [(name: String, at: Date)] = []
    private var watcher: Any?

    private init() {}

    /// Called at launch: notes which apps you switch to, names and times only, in memory.
    func start() {
        guard watcher == nil else { return }
        watcher = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let name = app.localizedName else { return }
            MainActor.assumeIsolated { JoeyNow.shared.used(name) }
        }
    }

    private func used(_ name: String) {
        let now = Date()
        recent.removeAll { $0.name == name || now.timeIntervalSince($0.at) > 1800 }
        recent.append((name, now))
    }

    static func skipped(_ name: String) -> Bool {
        let lower = name.lowercased()
        let mine = (UserDefaults.standard.string(forKey: skipKey) ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return (alwaysSkip + mine).contains { lower.contains($0) }
    }

    // MARK: Reading the front app

    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var out: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
    }

    /// The front window's title (or document name) and selected text. Quick: a busy app (Bambu
    /// Studio slicing) gets a quarter of a second, then is skipped.
    private static func details(of app: NSRunningApplication) -> (title: String, selected: String) {
        guard AXIsProcessTrusted() else { return ("", "") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        var title = ""
        if let window = value(root, kAXFocusedWindowAttribute) {
            let element = window as! AXUIElement
            title = (value(element, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let document = value(element, kAXDocumentAttribute) as? String, let url = URL(string: document) {
                let file = url.lastPathComponent
                if !file.isEmpty, !title.contains(file) { title += title.isEmpty ? file : " (\(file))" }
            }
        }
        var selected = ""
        if let focused = value(root, kAXFocusedUIElementAttribute) {
            let element = focused as! AXUIElement
            let role = value(element, kAXRoleAttribute) as? String ?? ""
            let subrole = value(element, kAXSubroleAttribute) as? String ?? ""
            if role != "AXSecureTextField", subrole != "AXSecureTextField" {
                selected = (value(element, kAXSelectedTextAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let lowerTitle = title.lowercased()
        if privateTitleWords.contains(where: { lowerTitle.contains($0) }) { title = "" }
        return (String(title.prefix(160)), String(selected.prefix(600)))
    }

    /// The front app's name, when it's one Joey may hear about.
    var frontAppName: String? {
        guard JoeyNow.isOn, TapIn.shared.state != .away,
              let name = MacAX.appBehindUs()?.localizedName, !JoeyNow.skipped(name) else { return nil }
        return name
    }

    // MARK: For Joey's prompt

    func promptSection() -> String {
        guard JoeyNow.isOn, TapIn.shared.state != .away else { return "" }
        guard let app = MacAX.appBehindUs(), let name = app.localizedName else { return "" }
        var out = "\n## What the user is doing right now\n"
        if JoeyNow.skipped(name) {
            out += "- The app in front is private (left out on purpose). Don't try to look at it.\n"
        } else {
            let (title, selected) = JoeyNow.details(of: app)
            out += "- In front: \(name)" + (title.isEmpty ? "" : ", window \u{201C}\(title)\u{201D}") + "\n"
            if !selected.isEmpty { out += "- Selected text there: \u{201C}\(selected)\u{201D}\n" }
        }
        let now = Date()
        let earlier = recent.reversed().filter { $0.name != name && !JoeyNow.skipped($0.name) && now.timeIntervalSince($0.at) <= 1800 }.prefix(5)
        if !earlier.isEmpty {
            out += "- Also used in the last half hour: " + earlier.map { "\($0.name) (\(max(1, Int(now.timeIntervalSince($0.at) / 60))) min ago)" }.joined(separator: ", ") + "\n"
        }
        out += "When the user says this, that, it, here, \u{201C}make it…\u{201D}, \u{201C}change that\u{201D} or names a setting without an app, they mean the app in front. "
        out += "Act on it straight away with read_window, press_button, quick_input and the computer tools, then tell them in a sentence what you changed and the result. "
        out += "Only ask first when it's unclear what they want or it's consequential (sending, deleting, buying, starting a print or a job).\n"
        if !JoeyNow.skipped(name) { out += JoeyAppKnowHow.shared.section(for: name) }
        return out
    }
}

// MARK: - App know-how

@MainActor
final class JoeyAppKnowHow {
    static let shared = JoeyAppKnowHow()

    nonisolated static let toolName = "app_notes"

    struct Note: Codable, Hashable {
        var text: String
        var added: Date
    }

    private(set) var notes: [String: [Note]] = [:]
    private let fileURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("app-notes.json")
        if let raw = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([String: [Note]].self, from: raw) { notes = saved }
    }

    private func save() {
        guard let raw = try? JSONEncoder().encode(notes) else { return }
        try? raw.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func key(_ app: String) -> String { app.trimmingCharacters(in: .whitespaces).lowercased() }

    /// Built-in know-how, by a word in the app's name.
    static let builtIn: [(match: String, title: String, text: String)] = [
        ("bambu", "Bambu Studio", """
        Bambu Studio is Bambu Lab's slicer.
        - Print time: after slicing, the Preview tab shows the estimate (the slice summary, "Total time" / "Model printing time"). If the plate isn't sliced or a setting changed, slice with cmd+r (Slice plate) and wait a few seconds. Its panels are often not readable with read_window, so a screenshot is normal here.
        - Settings are in the left sidebar: Printer, Filament, then Process with the tabs Quality, Strength, Speed, Support and Others (switch on Advanced to see everything). The process preset menu at the top of Process has ready-made ones (0.20 mm Standard, 0.24 mm Draft, 0.28 mm Extra Draft). To change a number: triple-click its field, type the value, press tab.
        - To reach a target time ("make it 8 hours" from 9 h 30 is about 16% less), use the cheapest levers first, roughly:
          1. Layer height (Quality, or the preset): 0.20 to 0.24 mm saves about 15 to 20%, to 0.28 mm about 25 to 30%. Biggest lever; layers show a little more.
          2. Sparse infill density (Strength): e.g. 15% to 10% saves a few percent on big parts, less on small ones.
          3. Wall loops (Strength): 3 to 2 saves about 5 to 10%; a bit weaker.
          4. Supports (Support): tree supports or fewer supports save a lot when the model needs them.
          5. Wall and infill speeds (Speed): small gains, can hurt quality.
          Change one or two, slice, read the new time, adjust once more if needed. Aim just under the target, not far under.
        - Then say what you changed and the new time in one or two sentences, and that cmd+z undoes it.
        - A print that's already running can't be changed in the slicer: use the printer tool's speed actions (Sport is about 1.24 times faster, Ludicrous about 1.66) after saying what it does.
        - Never press Print plate, Send or anything that starts a print without ask_user_confirmation.
        """)
    ]

    func section(for app: String) -> String {
        var out = ""
        let lower = JoeyAppKnowHow.key(app)
        for item in JoeyAppKnowHow.builtIn where lower.contains(item.match) {
            out += "\n### \(item.title): how it works\n\(item.text)\n"
        }
        if let mine = notes[lower], !mine.isEmpty {
            out += "\n### Your own notes for \(app) (saved earlier with app_notes)\n"
            for note in mine.suffix(20) { out += "- \(note.text)\n" }
        }
        out += "Whenever you work out something useful about how \(app) works (where a setting is, a shortcut, what worked or didn't), save it with app_notes so you're quicker next time. Keep each note short.\n"
        return out
    }

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Your own notes on how an app works, so you're faster next time: save one after you work out where a setting is, a shortcut, or what worked (\u{201C}Bambu Studio: infill is under Process, Strength\u{201D}); list them; or forget one when it turns out wrong. Notes for the app in front are already in your instructions.", [
            "action": ClaudeAPI.choice("save (default), list or forget", ["save", "list", "forget"]),
            "app": ClaudeAPI.string("The app's name; leave out for the app in front"),
            "note": ClaudeAPI.string("For save: one short line. For forget: words from the note to remove")
        ])
    }

    /// Joey's answer for app_notes.
    func joey(_ input: [String: Any]) -> String {
        let given = (input["app"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard let app = given.isEmpty ? JoeyNow.shared.frontAppName : given, !JoeyNow.skipped(app) else {
            return "No app to keep notes for. Name the app."
        }
        let key = JoeyAppKnowHow.key(app)
        let note = (input["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch input["action"] as? String ?? "save" {
        case "list":
            let mine = notes[key] ?? []
            return mine.isEmpty ? "No notes yet for \(app)." : "Notes for \(app):\n" + mine.map { "- \($0.text)" }.joined(separator: "\n")
        case "forget":
            guard !note.isEmpty else { return "Say which note to forget." }
            let before = notes[key]?.count ?? 0
            notes[key]?.removeAll { $0.text.localizedCaseInsensitiveContains(note) }
            save()
            let removed = before - (notes[key]?.count ?? 0)
            return removed == 0 ? "No note for \(app) matched that." : "Forgot \(removed) note\(removed == 1 ? "" : "s") for \(app)."
        default:
            guard !note.isEmpty else { return "Nothing to save." }
            var mine = notes[key] ?? []
            mine.removeAll { $0.text.caseInsensitiveCompare(note) == .orderedSame }
            mine.append(Note(text: String(note.prefix(300)), added: Date()))
            notes[key] = Array(mine.suffix(30))
            save()
            return "Saved for \(app). No need to mention it unless asked."
        }
    }
}

// MARK: - Settings

/// In Settings, Joey, "Controlling the Mac".
struct JoeyNowSettings: View {
    @AppStorage(JoeyNow.key) private var isOn = true
    @AppStorage(JoeyNow.skipKey) private var skip = ""

    var body: some View {
        Toggle("Joey knows which app I'm in and what I'm working on", isOn: $isOn)
        if isOn {
            TextField("Never tell Joey about these apps (commas)", text: $skip, prompt: Text("e.g. CommBank, Messages"))
        }
        Text("With each question Joey gets the app in front, its window title, any text you've selected there and the apps you've used in the last half hour, so \u{201C}make it 8 hours\u{201D} in Bambu Studio just works. It goes only to Claude with your question. Password managers, password fields and banking-looking window titles are always left out. Joey keeps short notes on how each app works so he gets quicker.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
