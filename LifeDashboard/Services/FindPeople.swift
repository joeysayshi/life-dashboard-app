import AppKit
import ApplicationServices

// "Where's Mum?": reads the answer off Apple's own Find My app on this Mac. Apple gives apps no
// way to ask Find My directly, so this opens Find My (in the background), switches it to People,
// and reads the person's row with Accessibility, the same way Joey reads any window. It only
// reads what Find My already shows you; nothing is stored, and the Mac sends nothing anywhere.

@MainActor
enum FindPeople {
    static let bundleID = "com.apple.findmy"

    private static let family: [String: [String]] = [
        "mum": ["mum", "mom", "mother", "mummy", "mama", "ima", "eema"],
        "dad": ["dad", "father", "daddy", "papa", "abba"],
        "grandma": ["grandma", "nana", "granny", "nan", "safta", "bubbe", "bubby", "grandmother"],
        "grandpa": ["grandpa", "pop", "grandad", "granddad", "saba", "zaide", "zayde", "grandfather"],
    ]

    /// What you call people, and the name each is saved under in your Find My. Kept only on this Mac
    /// (App Support/LifeDashboard/find-people.json, 0600: [{"saved": "Name in Find My", "spoken": ["mum", ...]}]),
    /// never in the app itself, so a downloaded copy carries nobody's names. Joey's list moved there on 18 Dec 2026.
    private static let known: [String: String] = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard/find-people.json")
        struct Person: Decodable { let saved: String; let spoken: [String] }
        guard let data = try? Data(contentsOf: url), let people = try? JSONDecoder().decode([Person].self, from: data) else { return [:] }
        var table: [String: String] = [:]
        for person in people { for word in person.spoken { table[word.lowercased()] = person.saved } }
        return table
    }()

    /// "where's mum", "where is my dad right now", "where are mum and dad", "locate Sam" → the names asked for.
    /// Nil when the sentence isn't asking where a person is.
    static func names(in raw: String) -> [String]? {
        var text = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        for lead in ["hey joey ", "joey ", "can you tell me ", "tell me ", "do you know ", "please "] where text.hasPrefix(lead) {
            text = String(text.dropFirst(lead.count))
        }
        guard let lead = ["where is ", "where's ", "wheres ", "where are ", "where has ", "locate ", "find out where ", "is "].first(where: { text.hasPrefix($0) }) else { return nil }
        var rest = String(text.dropFirst(lead.count))
        if lead == "is " {
            // "is mum home", "is dad nearly here"
            guard let cut = rest.range(of: #" (?:home|nearly|almost|on (?:his|her|their) way|close|here)\b.*$"#, options: .regularExpression) else { return nil }
            rest = String(rest[..<cut.lowerBound])
        }
        for tail in [" right now", " now", " at the moment", " at", " currently", " gone", " got to", " is", " are", " located", " today"] where rest.hasSuffix(tail) {
            rest = String(rest.dropLast(tail.count))
        }
        let names = rest.replacingOccurrences(of: " and ", with: ",").split(separator: ",").map {
            var name = $0.trimmingCharacters(in: .whitespaces)
            for start in ["my ", "the "] where name.hasPrefix(start) { name = String(name.dropFirst(start.count)) }
            return name
        }.filter { !$0.isEmpty }
        guard !names.isEmpty, names.allSatisfy({ $0.split(separator: " ").count <= 3 }) else { return nil }
        return names
    }

    /// True for family words and for first names or nicknames in your Contacts, so "where's the remote" isn't sent to Find My.
    static func isPerson(_ name: String) -> Bool {
        let lower = name.lowercased()
        if known[lower] != nil { return true }
        if family.values.contains(where: { $0.contains(lower) }) { return true }
        if ["brother", "sister", "wife", "husband", "bro", "sis"].contains(lower) { return true }
        let first = lower.split(separator: " ").first.map(String.init) ?? lower
        return ContactsStore.shared.people.contains { person in
            !person.isCompany && (person.givenName.lowercased() == first || person.nickname.lowercased() == lower || person.name.lowercased() == lower)
        }
    }

    /// The other things someone might be called in Find My ("Mum" could be saved as "Mom").
    private static func spellings(_ name: String) -> [String] {
        let lower = name.lowercased()
        if let saved = known[lower] { return [saved.lowercased()] }
        return family.values.first { $0.contains(lower) } ?? [lower]
    }

    // MARK: Asking Find My

    static func whereIs(_ names: [String]) async -> String {
        guard AXIsProcessTrusted() else {
            MacControl.askToControl()
            return "To read Find My I need Accessibility permission. Turn on Life Dashboard in System Settings, Privacy & Security, Accessibility, then ask again."
        }
        guard TapIn.shared.state != .away else { return "The Mac is locked in Away mode." }
        guard let app = await openFindMy() else { return "I couldn't open Find My on this Mac." }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // People tab, then give the list a moment to fill in.
        var rows: [String] = []
        for attempt in 0..<8 {
            if attempt == 0 || attempt == 3 { pressPeople(root) }
            try? await Task.sleep(nanoseconds: 700_000_000)
            rows = texts(root)
            if names.contains(where: { name in rows.contains { matches($0, name) } }) { break }
        }
        var answers: [String] = []
        for name in names {
            let title = name.prefix(1).uppercased() + name.dropFirst()
            if let detail = detail(for: name, root: root) {
                answers.append(detail.isEmpty ? "\(title) is in Find My, but it isn't showing where right now." : "\(title): \(detail)")
            } else {
                answers.append("I couldn't see \(title) in Find My's People list. They need to be sharing their location with you, under the name you said.")
            }
        }
        return answers.joined(separator: " ")
    }

    private static func openFindMy() async -> NSRunningApplication? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, hasWindow(running) { return running }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        for _ in 0..<24 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, hasWindow(running) { return running }
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    private static func hasWindow(_ app: NSRunningApplication) -> Bool {
        !children(AXUIElementCreateApplication(app.processIdentifier), "AXWindows").isEmpty
    }

    // MARK: Reading the window

    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var out: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String {
        (value(element, name) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func children(_ element: AXUIElement, _ name: String = "AXChildren") -> [AXUIElement] {
        value(element, name) as? [AXUIElement] ?? []
    }

    /// Everything an element says about itself.
    private static func words(_ element: AXUIElement) -> [String] {
        var out: [String] = []
        for attribute in ["AXTitle", "AXValue", "AXDescription", "AXLabel", "AXHelp"] {
            let text = string(element, attribute)
            if !text.isEmpty, !out.contains(text) { out.append(text) }
        }
        return out
    }

    private static func walk(_ start: AXUIElement, limit: Int = 3000, _ visit: (AXUIElement) -> Bool) {
        var queue = [start]
        var seen = 0
        while !queue.isEmpty, seen < limit {
            let element = queue.removeFirst()
            seen += 1
            if !visit(element) { return }
            queue.append(contentsOf: children(element))
        }
    }

    private static func texts(_ root: AXUIElement) -> [String] {
        var out: [String] = []
        walk(root) { element in
            out.append(contentsOf: words(element))
            return true
        }
        return out
    }

    private static func pressPeople(_ root: AXUIElement) {
        walk(root) { element in
            let role = string(element, "AXRole")
            guard ["AXRadioButton", "AXButton", "AXTab", "AXCheckBox"].contains(role),
                  words(element).contains(where: { $0.caseInsensitiveCompare("People") == .orderedSame }) else { return true }
            AXUIElementPerformAction(element, "AXPress" as CFString)
            return false
        }
    }

    private static func matches(_ text: String, _ name: String) -> Bool {
        let lower = text.lowercased()
        return spellings(name).contains { spelling in
            lower.range(of: #"(?<![a-z])"# + NSRegularExpression.escapedPattern(for: spelling) + #"(?![a-z])"#, options: .regularExpression) != nil
        }
    }

    /// What Find My shows next to the person: the place and how long ago. Nil if they're not in the list.
    private static func detail(for name: String, root: AXUIElement) -> String? {
        // The person shows up twice: as a pin on the map ("Map pin") and as a row in the list.
        // We want the list row, which is the match that says the most.
        var found: AXUIElement?
        var own: [String] = []
        var best = -1
        walk(root) { element in
            let said = words(element)
            guard said.contains(where: { matches($0, name) && $0.count < 200 }) else { return true }
            let isPin = said.contains { $0.lowercased().contains("map pin") || $0.lowercased().contains("annotation") }
            let isRow = ["AXButton", "AXCell", "AXRow", "AXStaticText", "AXGroup"].contains(string(element, "AXRole"))
            let score = (isPin ? 0 : 1000) + (isRow ? 100 : 0) + min(said.joined().count, 99)
            if score > best {
                best = score
                found = element
                own = isPin ? [] : said
            }
            return true
        }
        guard let found else { return nil }
        // Often the row says it all in one label: "Mum, Bondi Beach NSW, Now".
        var pieces = own
        // Otherwise the place is in the texts beside the name: look at the row around it.
        var parent = value(found, "AXParent")
        for _ in 0..<3 where pieces.joined().count < name.count + 6 {
            guard let up = parent, CFGetTypeID(up) == AXUIElementGetTypeID() else { break }
            let row = up as! AXUIElement
            var gathered: [String] = []
            walk(row, limit: 60) { element in
                gathered.append(contentsOf: words(element))
                return true
            }
            if gathered.count <= 12 { pieces = gathered }
            parent = value(row, "AXParent")
        }
        var seen = Set<String>()
        let cleaned = pieces
            .flatMap { $0.components(separatedBy: CharacterSet(charactersIn: ",\n•")) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !spellings(name).contains($0.lowercased()) && $0.lowercased() != "map pin" && seen.insert($0.lowercased()).inserted }
        return cleaned.prefix(4).joined(separator: ", ")
    }
}
