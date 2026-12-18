import SwiftUI

// MARK: - Recent names for Joey

/// Recent names for Joey (23 Nov): Joey's own focus_again tool, so "start my essay block again",
/// "do that again", "same as last time" or "go again on the emails" (typed or out loud, anywhere you
/// talk to Joey) starts a block you did lately again, with the same name, filed under the area it had
/// last time (kept for the whole block), for that name's usual length (the longest of its last three
/// blocks, so a block stopped early doesn't shrink it). It's the same list as the menu bar panel's,
/// welcome screen's and Focus screen's chips and ⌘K's "Start again" rows (MenuBarRecentNames.names),
/// so they all agree; "Streak saver" blocks are skipped like there.
///
/// With no name ("do that again") it's the newest block. With a name it matches the name in full first,
/// then a name that contains what was said ("essay" finds "history essay"), then the other way round,
/// then a shared word, newest first. A length or area the user says wins ("do the essay again for an
/// hour", "…but as Work"). If nothing matches, Joey gets the recent names to ask about instead of
/// guessing. "What have I been focusing on lately?" lists them (action "list"). Never starts a second
/// block while one is running or paused; Joey says so and asks.
///
/// Switches: Settings, Search, "Focus from the search box": "Joey can start a recent block again"
/// (UserDefaults assistant.focusAgain, on) and "Use the length from last time" for Joey
/// (assistant.focusAgainLength, on; off uses your usual focus length). Nothing new is saved or sent;
/// the block logs like any other.
@MainActor
enum FocusAgainJoey {
    static let key = "assistant.focusAgain"
    static let lengthKey = "assistant.focusAgainLength"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private static var useLast: Bool { UserDefaults.standard.object(forKey: lengthKey) as? Bool ?? true }

    /// The streak saver names its own blocks; starting one of those again by name makes no sense.
    private static let skipped: Set<String> = ["streak saver"]

    /// Little words people say around a block's name ("my essay block again").
    private static let filler: Set<String> = ["the", "my", "a", "an", "that", "this", "block", "session", "again",
                                              "focus", "on", "same", "one", "last", "time", "do", "start", "please"]

    /// Recent names, newest first, one per name, streak saver left out.
    static func recent(limit: Int = 40) -> [MenuBarRecentNames.Name] {
        MenuBarRecentNames.names(limit: limit + skipped.count)
            .filter { !skipped.contains($0.id) }
            .prefix(limit)
            .map { $0 }
    }

    /// The block's length: the name's usual length, or your usual focus length.
    static func minutes(for name: MenuBarRecentNames.Name) -> Int {
        let usual = AppStore.shared.data.settings.focusMinutes
        return useLast && name.minutes > 0 ? name.minutes : usual
    }

    /// The words of a name that count when matching, filler left out.
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !filler.contains($0) }
    }

    /// The recent name meant by what was said, or nil. Empty means the newest.
    /// Also returns the other names that matched as well, for Joey to mention.
    static func match(_ said: String, in names: [MenuBarRecentNames.Name]) -> (MenuBarRecentNames.Name?, [MenuBarRecentNames.Name]) {
        let wanted = words(said)
        guard !wanted.isEmpty else { return (names.first, []) }
        let query = wanted.joined(separator: " ")
        if let exact = names.first(where: { $0.id == query || words($0.label).joined(separator: " ") == query }) {
            return (exact, [])
        }
        let containing = names.filter { $0.id.contains(query) }
        if let first = containing.first { return (first, Array(containing.dropFirst())) }
        if let inside = names.filter({ !words($0.label).isEmpty && query.contains(words($0.label).joined(separator: " ")) })
            .max(by: { $0.id.count < $1.id.count }) {
            return (inside, [])
        }
        let sharing = names.filter { !Set(words($0.label)).isDisjoint(with: wanted) }
        if let first = sharing.first { return (first, Array(sharing.dropFirst())) }
        return (nil, [])
    }

    /// "essay (Mind, 45 min, today)"
    private static func describe(_ name: MenuBarRecentNames.Name) -> String {
        "\u{201C}\(name.label)\u{201D} (\(name.area?.title ?? "No area"), usually \(FocusQuickStart.lengthText(minutes(for: name))), last done \(MenuBarRecentNames.whenText(name.last)))"
    }

    /// Joey's focus_again answer, in plain words for him to turn into a reply.
    static func report(action: String, name said: String, minutes asked: Int?, areaName: String) -> String {
        guard isOn else {
            return "The user has switched off Joey starting recent blocks again (Settings, Search, \"Joey can start a recent block again\"). Say so; focus_timer can still start a new block by name."
        }
        let names = recent()
        guard !names.isEmpty else {
            return "No focus blocks with a name in the last \(MenuBarRecentNames.lookBackDays) days, so there's nothing to start again. Offer to start a new block with focus_timer (ask what it's for and how long)."
        }

        if action == "list" {
            let list = names.prefix(8).map { "- " + describe($0) }.joined(separator: "\n")
            return "Recent focus blocks, newest first:\n\(list)\nAnswer briefly. If the user wants one again, call focus_again with its name."
        }

        let (found, others) = match(said, in: names)
        guard let name = found else {
            let list = names.prefix(6).map(describe).joined(separator: "; ")
            return "No recent block matches \u{201C}\(said)\u{201D}. Recent ones, newest first: \(list). Ask which one they meant, or whether to start a new block called \u{201C}\(said)\u{201D} with focus_timer. Don't start anything yet."
        }

        let timer = FocusTimer.shared
        guard !timer.isActive else {
            let state = timer.status == .paused ? "paused" : "running"
            let current = timer.label.isEmpty ? "" : " on \u{201C}\(timer.label)\u{201D}"
            return "A focus block\(current) is already \(state) with \(timer.timeText) left, so \u{201C}\(name.label)\u{201D} wasn't started. Ask whether to stop this one first (focus_timer stop_and_keep), then call focus_again again."
        }

        let blockMinutes = max(1, min(180, asked ?? Self.minutes(for: name)))
        var area = name.area
        var why = name.area.map { "\($0.title), same as last time" } ?? "No area, same as last time"
        let lower = areaName.lowercased()
        if lower == "none" || lower == "no area" {
            area = nil
            why = "No area, as asked"
        } else if let named = LifeArea.allCases.first(where: { $0.rawValue == lower || $0.title.lowercased() == lower }) {
            area = named
            why = "\(named.title), as asked"
        }

        FocusQuickStart.start(label: name.label, minutes: blockMinutes, area: area)
        let ends = Date().addingTimeInterval(Double(blockMinutes) * 60).formatted(date: .omitted, time: .shortened)
        let length = asked != nil ? "as asked" : (useLast && name.minutes > 0 ? "its usual length" : "the usual focus length")
        var out = "Started \u{201C}\(name.label)\u{201D} again: \(FocusQuickStart.lengthText(blockMinutes)) (\(length)), ending at \(ends). Area: \(why). Last done \(MenuBarRecentNames.whenText(name.last))."
        if !others.isEmpty {
            let list = others.prefix(3).map { "\u{201C}\($0.label)\u{201D}" }.joined(separator: ", ")
            out += " Other recent blocks that also matched: \(list); mention them briefly in case they meant one of those."
        }
        return out + " Confirm in one short sentence."
    }
}

/// "Joey can start a recent block again" in Settings, Search, under "Focus from the search box".
struct FocusAgainJoeySettings: View {
    @AppStorage(FocusAgainJoey.key) private var isOn = true
    @AppStorage(FocusAgainJoey.lengthKey) private var useLast = true

    var body: some View {
        Toggle("Joey can start a recent block again", isOn: $isOn)
        Text("Say or type \u{201C}start my essay block again\u{201D} or \u{201C}do that again\u{201D} to Joey and he starts it with the same name and area as last time. Ask \u{201C}what have I been focusing on lately?\u{201D} for the list.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if isOn {
            Toggle("Use the length from last time when Joey starts it", isOn: $useLast)
                .help("On: the longest of that name's last three blocks. Off: your usual focus length. A length you say always wins.")
        }
    }
}
