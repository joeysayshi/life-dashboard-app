import SwiftUI
import AppKit

// MARK: - More things Joey can do on this Mac (overnight, 12–13 Dec)

/// Five small tools for Joey, all local:
/// - scratchpad: "Joey, jot down 0412 555 123", "what's on my scratchpad?", "clear the scratchpad"
///   (the Today screen's Scratchpad; adding switches that panel on).
/// - copy_to_clipboard: "copy that to my clipboard", "put the address on my clipboard". Joey can only
///   put text there; he never reads the clipboard.
/// - gentle_reminders: "remind me to stretch every 45 minutes", "stop the water reminders",
///   "send me a summary of the day at 9" (Services/GentleReminders.swift).
/// - today_panels: "show the moon on my Today screen", "hide the progress bars" (Views/Today/TodayExtras.swift).
/// - exact_answer: exact answers worked out on this Mac for things a language model gets wrong:
///   SHA-256 / MD5, base64, UUIDs, Unix times, Roman numerals, colour conversions, the moon phase,
///   the ISO week, days until a date, a person's age (Services/Launcher/LauncherToolsCore.swift).
/// One switch: Settings, Joey, "Controlling the Mac", "Joey can use the scratchpad, clipboard and
/// gentle reminders" (UserDefaults joey.extraTools, on). Nothing goes online.
@MainActor
enum JoeyExtraTools {
    nonisolated static let key = "joey.extraTools"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static let names: Set<String> = ["scratchpad", "copy_to_clipboard", "gentle_reminders", "today_panels", "exact_answer"]

    static func toolDefinitions() -> [[String: Any]] {
        guard isOn else { return [] }
        typealias C = ClaudeAPI
        return [
            C.tool("scratchpad", "The scratchpad on the Today screen: a box for quick notes (a phone number, a thought). Use add for \u{201C}jot this down\u{201D}, read for \u{201C}what's on my scratchpad?\u{201D}, clear only when asked to clear it.", [
                "action": C.choice("What to do", ["add", "read", "clear"]),
                "text": C.string("For add: the line to add")
            ], required: ["action"]),
            C.tool("copy_to_clipboard", "Put text on the Mac's clipboard so the user can paste it (\u{201C}copy that\u{201D}, \u{201C}put the address on my clipboard\u{201D}). You can't read the clipboard.", [
                "text": C.string("Exactly the text to copy")
            ], required: ["text"]),
            C.tool("gentle_reminders", "Quiet notifications while the user is at the Mac: stretch (after a long stretch at the Mac without a break), water (every so often), eyes (20-20-20 rule), and an evening summary of the day once a day. Use status to see what's on.", [
                "action": C.choice("What to do", ["on", "off", "status"]),
                "kind": C.choice("Which reminder", ["stretch", "water", "eyes", "evening_summary"]),
                "minutes": C.integer("For stretch, water or eyes: how often, in minutes (10 to 240)"),
                "hour": C.integer("For evening_summary: the hour to send it, 17 to 23")
            ], required: ["action"]),
            C.tool("today_panels", "Show or hide the optional panels on the Today screen: progress (day, week, month and year bars), sky (sunrise, sunset and the moon), scratchpad, clips (recently copied), quicklinks, mac (disk space and uptime), week_number (beside the date).", [
                "panel": C.choice("Which panel", ["progress", "sky", "scratchpad", "clips", "quicklinks", "mac", "week_number"]),
                "show": C.boolean("True to show it, false to hide it")
            ], required: ["panel", "show"]),
            C.tool("exact_answer", "Exact answers worked out on this Mac, for things you might get wrong by guessing. Pass the request in these forms: \u{201C}sha256 <text>\u{201D}, \u{201C}md5 <text>\u{201D}, \u{201C}base64 <text>\u{201D}, \u{201C}base64 decode <text>\u{201D}, \u{201C}uuid\u{201D}, \u{201C}unix\u{201D} (now) or \u{201C}unix 1700000000\u{201D}, \u{201C}roman 2026\u{201D}, \u{201C}#ff8800\u{201D} or \u{201C}rgb 255 136 0\u{201D}, \u{201C}moon\u{201D}, \u{201C}week number\u{201D}, \u{201C}days until 25 dec\u{201D}, \u{201C}days since 1 jan 2020\u{201D}, \u{201C}age 14 march 1990\u{201D}, \u{201C}hex 255\u{201D}, \u{201C}slug <text>\u{201D}, \u{201C}count <text>\u{201D}.", [
                "request": C.string("The request, in one of the forms above")
            ], required: ["request"])
        ]
    }

    /// Nil when the name isn't one of these tools.
    static func handle(_ name: String, _ input: [String: Any]) -> String? {
        guard names.contains(name) else { return nil }
        guard isOn else { return "That's switched off (Settings, Joey). Say so in one short sentence." }
        func text(_ key: String) -> String { (input[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func int(_ key: String) -> Int? { (input[key] as? NSNumber)?.intValue }
        let defaults = UserDefaults.standard

        switch name {
        case "scratchpad":
            let current = defaults.string(forKey: TodayExtras.scratchTextKey) ?? ""
            switch text("action") {
            case "add":
                let line = text("text")
                guard !line.isEmpty else { return "What should go on the scratchpad?" }
                defaults.set(current.isEmpty ? line : current + "\n" + line, forKey: TodayExtras.scratchTextKey)
                defaults.set(true, forKey: TodayExtras.scratchKey)
                return "Added to the scratchpad on the Today screen. Confirm in a few words."
            case "clear":
                defaults.set("", forKey: TodayExtras.scratchTextKey)
                return current.isEmpty ? "The scratchpad was already empty." : "Cleared the scratchpad."
            default:
                return current.isEmpty ? "The scratchpad is empty." : "The scratchpad says:\n" + current
            }

        case "copy_to_clipboard":
            let value = input["text"] as? String ?? ""
            guard !value.isEmpty else { return "Nothing to copy." }
            Paste.copy(value, message: "Joey copied it")
            return "Copied to the clipboard; the user can paste it with ⌘V. Confirm in a few words."

        case "gentle_reminders":
            let action = text("action")
            if action == "status" || text("kind").isEmpty {
                let g = GentleReminders.shared
                var lines = GentleReminders.Kind.allCases.map { kind in
                    "\(kind.rawValue): \(g.isOn(kind) ? "on, every \(g.minutes(kind)) min" : "off")"
                }
                let hour = defaults.object(forKey: GentleReminders.eveningHourKey) as? Int ?? 21
                lines.append("evening summary: \(defaults.bool(forKey: GentleReminders.eveningKey) ? "on, at \(hour):00" : "off")")
                return lines.joined(separator: "\n")
            }
            let on = action == "on"
            if text("kind") == "evening_summary" {
                defaults.set(on, forKey: GentleReminders.eveningKey)
                if let hour = int("hour"), (17...23).contains(hour) { defaults.set(hour, forKey: GentleReminders.eveningHourKey) }
                let hour = defaults.object(forKey: GentleReminders.eveningHourKey) as? Int ?? 21
                return on ? "The evening summary is on, once a day from \(hour):00." : "The evening summary is off."
            }
            guard let kind = GentleReminders.Kind(rawValue: text("kind")) else { return "Which reminder: stretch, water or eyes?" }
            defaults.set(on, forKey: kind.onKey)
            if let minutes = int("minutes"), (10...240).contains(minutes) { defaults.set(minutes, forKey: kind.minutesKey) }
            return on ? "\(kind.rawValue.capitalized) reminders are on, every \(GentleReminders.shared.minutes(kind)) minutes while the user is at the Mac."
                      : "\(kind.rawValue.capitalized) reminders are off."

        case "today_panels":
            let keys = ["progress": TodayExtras.progressKey, "sky": TodayExtras.skyKey, "scratchpad": TodayExtras.scratchKey,
                        "clips": TodayExtras.clipsKey, "quicklinks": TodayExtras.linksKey, "mac": TodayExtras.macKey,
                        "week_number": TodayExtras.weekKey]
            guard let key = keys[text("panel")] else { return "Which panel?" }
            let show = input["show"] as? Bool ?? true
            defaults.set(show, forKey: key)
            return show ? "It's on the Today screen now." : "Hidden from the Today screen."

        case "exact_answer":
            let request = text("request")
            if let answer = LauncherToolsCore.answers(request).first {
                return "\(answer.note): \(answer.answer)\n(\(answer.question))"
            }
            return "That isn't one of the forms this tool understands. Answer as best you can and say it's not worked out exactly."

        default:
            return nil
        }
    }
}

/// Settings, Joey, "Controlling the Mac".
struct JoeyExtraToolsSettings: View {
    @AppStorage(JoeyExtraTools.key) private var isOn = true

    var body: some View {
        Toggle("Joey can use the scratchpad, clipboard and gentle reminders", isOn: $isOn)
            .help("\u{201C}Jot this down\u{201D}, \u{201C}copy that\u{201D}, \u{201C}remind me to stretch\u{201D}, \u{201C}show the moon on Today\u{201D}, and exact hashes, dates and conversions worked out on this Mac. Joey can put text on the clipboard but never reads it.")
    }
}
