import SwiftUI
import AppKit

// MARK: - Named timers Joey remembers ("pasta" = 12 min) (13 Dec daily feature)

/// Joey's kitchen timers (Services/JoeyTimers.swift) can remember how long a named timer usually
/// is, so "Joey, pasta timer" or "timer pasta" in the ⌘K box starts 12 minutes without saying the
/// minutes again.
///
/// - Each time a named timer starts (from Joey or ⌘K), its length is remembered under its name
///   (the latest length wins), unless "Learn the length…" is switched off.
/// - "Joey, remember the tea timer is 4 minutes" or "forget the pasta timer" changes the list, and
///   "what timers do you remember?" reads it.
/// - In the ⌘K box, "timer" alone lists the saved timers, and "timer pasta" or "pasta timer"
///   starts the one that matches. A length typed with it ("pasta timer 15") still wins.
/// - Settings, Joey, under "Joey can set timers": the switch, the learning switch, and the list
///   with a remove button and a row to add one by hand.
///
/// Switch UserDefaults joey.timers.presets.on (off at first); learning joey.timers.presets.learn
/// (on); the list in joey.timers.presets (up to 20). Everything stays on this Mac; nothing goes
/// online and Tap In isn't touched.
@MainActor
final class JoeyTimerPresets: ObservableObject {
    static let shared = JoeyTimerPresets()

    nonisolated static let key = "joey.timers.presets.on"
    nonisolated static let learnKey = "joey.timers.presets.learn"
    nonisolated static let listKey = "joey.timers.presets"
    /// The most names kept; the one used longest ago goes first.
    static let most = 20

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    nonisolated static var learns: Bool { UserDefaults.standard.object(forKey: learnKey) as? Bool ?? true }

    struct Preset: Codable, Identifiable, Hashable {
        /// The name as typed or said ("pasta"), without the word "timer".
        var name: String
        var seconds: TimeInterval
        /// The last time it was started or saved, to keep the most used at the top.
        var used: Date
        var id: String { JoeyTimerPresets.normal(name) }
    }

    @Published private(set) var presets: [Preset] = []

    private init() {
        presets = Self.load()
    }

    // MARK: Names

    /// "Pasta Timer " → "pasta": lower case, trimmed, no trailing "timer" and no "the"/"my" in front.
    nonisolated static func normal(_ name: String) -> String {
        var words = name.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .split(separator: " ").map(String.init)
        while let first = words.first, ["the", "my", "a", "an"].contains(first) { words.removeFirst() }
        while let last = words.last, ["timer", "timers"].contains(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// The saved timer a name points at: the same name, or else one that starts with it
    /// ("pas" finds "pasta") when only one does.
    func preset(named name: String) -> Preset? {
        let wanted = Self.normal(name)
        guard !wanted.isEmpty else { return nil }
        if let exact = presets.first(where: { $0.id == wanted }) { return exact }
        let starts = presets.filter { $0.id.hasPrefix(wanted) }
        return starts.count == 1 ? starts.first : nil
    }

    // MARK: Changing the list

    /// Called by JoeyTimers.add whenever a timer starts: remembers a named one's length.
    func noteStarted(label: String, seconds: TimeInterval) {
        guard Self.isOn, Self.learns else { return }
        remember(label, seconds: seconds)
    }

    @discardableResult
    func remember(_ name: String, seconds: TimeInterval) -> Preset? {
        let id = Self.normal(name)
        guard !id.isEmpty, seconds >= 1, seconds <= 24 * 3600 else { return nil }
        let preset = Preset(name: id, seconds: seconds.rounded(), used: Date())
        presets.removeAll { $0.id == id }
        presets.insert(preset, at: 0)
        if presets.count > Self.most { presets = Array(presets.prefix(Self.most)) }
        save()
        return preset
    }

    @discardableResult
    func forget(_ name: String) -> Preset? {
        guard let preset = preset(named: name) else { return nil }
        presets.removeAll { $0.id == preset.id }
        save()
        return preset
    }

    /// Starts a saved timer and moves it to the top. Nil when ten are already running.
    @discardableResult
    func start(_ preset: Preset) -> JoeyTimers.Item? {
        // JoeyTimers.add remembers it again (when learning is on), which also moves it to the top.
        let item = JoeyTimers.shared.add(label: preset.name, seconds: preset.seconds)
        if item != nil, !Self.learns, let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index].used = Date()
            presets.sort { $0.used > $1.used }
            save()
        }
        return item
    }

    // MARK: Saving

    nonisolated private static func load() -> [Preset] {
        guard let data = UserDefaults.standard.data(forKey: listKey),
              let saved = try? JSONDecoder().decode([Preset].self, from: data) else { return [] }
        return saved.sorted { $0.used > $1.used }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: Self.listKey)
        }
    }

    // MARK: Joey

    /// A line for set_timer's description, so Joey knows a name alone is enough. Empty while off.
    nonisolated static func toolHint() -> String {
        guard isOn else { return "" }
        let names = load().prefix(8).map { "\($0.name) = \(JoeyTimers.lengthText($0.seconds))" }
        let saved = names.isEmpty ? "None saved yet." : "Saved now: " + names.joined(separator: ", ") + "."
        return " Named timers are remembered: when the user names a timer without a length (\u{201C}pasta timer\u{201D}, \u{201C}start the tea timer\u{201D}), call set with just the label and the saved length is used; if there isn't one you'll be told to ask. \u{201C}Remember the tea timer is 4 minutes\u{201D} is remember (label and length), \u{201C}forget the pasta timer\u{201D} is forget, \u{201C}what timers do you remember?\u{201D} is saved. " + saved + usualHint()
    }

    /// The extra actions while this is on.
    nonisolated static var toolActions: [String] { isOn ? ["remember", "forget", "saved"] : [] }

    /// Joey's remember / forget / saved actions on set_timer.
    func joey(action: String, label: String, seconds: TimeInterval) -> String {
        guard Self.isOn else {
            return "Remembering named timers is switched off (Settings, Joey, \u{201C}Remember named timers\u{201D}). Say so in one short sentence."
        }
        switch action {
        case "remember":
            guard !Self.normal(label).isEmpty else { return "Which timer should be remembered? Ask for its name." }
            guard seconds >= 1 else { return "How long is the \(Self.normal(label)) timer? Ask, then call remember again." }
            guard let preset = remember(label, seconds: seconds) else { return "A timer can be from 1 second to 24 hours." }
            return "Remembered: \(preset.name) timer = \(JoeyTimers.lengthText(preset.seconds)). Saying \u{201C}\(preset.name) timer\u{201D} starts it now. Nothing has started."
        case "forget":
            guard let preset = forget(label) else {
                return presets.isEmpty ? "No timers are saved." : "No saved timer by that name. Saved: " + presets.map(\.name).joined(separator: ", ")
            }
            return "Forgot the \(preset.name) timer."
        default:
            guard !presets.isEmpty else { return "No timers are saved yet. Any timer started with a name is remembered from now on." }
            return "Saved timers:\n" + presets.map { "- \($0.name): \(JoeyTimers.lengthText($0.seconds))" }.joined(separator: "\n")
        }
    }

    // MARK: ⌘K

    /// "timer" lists the saved timers; "timer pasta" / "pasta timer" starts the one that matches.
    /// Only used when the box didn't find a length (JoeyTimersMore.instantRows).
    func paletteRows(_ text: String) -> [PaletteCommand] {
        guard Self.isOn, !presets.isEmpty else { return [] }
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard words.contains("timer") || words.contains("timers") else { return [] }
        let fillers: Set<String> = ["timer", "timers", "a", "the", "my", "start", "set", "saved"]
        let query = words.filter { !fillers.contains($0) }.joined(separator: " ")
        // "timer usual" / "usual timer": the one you usually start around now (end of this file; off at first).
        if Self.usualOn, Self.usualWords.contains(query) { return usualPaletteRows() }
        let matches = query.isEmpty
            ? Array(presets.prefix(6))
            : presets.filter { $0.id.contains(query) }
        return matches.map { preset in
            let item = JoeyTimers.Item(label: preset.name, ends: Date().addingTimeInterval(preset.seconds), length: preset.seconds)
            let name = JoeyTimers.title(item)
            return PaletteCommand(id: "joey.timer.saved.\(preset.id)", title: "Start \(name): \(JoeyTimers.lengthText(preset.seconds))",
                                  subtitle: "Saved timer · ends at \(item.ends.formatted(date: .omitted, time: .shortened))",
                                  symbol: "timer", group: "Timers", keywords: "timer timers saved \(preset.name)",
                                  accessory: "Saved Timer", verb: "Start",
                                  actions: [
                                    PaletteAction(title: "Forget \(name)", symbol: "trash") {
                                        _ = JoeyTimerPresets.shared.forget(preset.name)
                                        LauncherHUD.show("Forgot \(name)", symbol: "trash")
                                    }
                                  ], remember: false) {
                if JoeyTimerPresets.shared.start(preset) != nil {
                    LauncherHUD.show("\(name) · \(JoeyTimers.lengthText(preset.seconds))", symbol: "timer")
                } else {
                    LauncherHUD.show("\(JoeyTimers.most) timers are already running", symbol: "exclamationmark.triangle")
                }
            }
        }
    }
}

// MARK: - Settings

/// Under "Joey can set timers" in Settings, Joey: the switch and the saved list.
struct JoeyTimerPresetsSettings: View {
    @ObservedObject private var store = JoeyTimerPresets.shared
    @AppStorage(JoeyTimerPresets.key) private var isOn = false
    @AppStorage(JoeyTimerPresets.learnKey) private var learns = true
    @State private var newName = ""
    @State private var newLength = ""

    var body: some View {
        Toggle("Remember named timers (\u{201C}pasta\u{201D} = 12 min), so \u{201C}Joey, pasta timer\u{201D} or \u{201C}timer pasta\u{201D} in the search box starts one without the minutes", isOn: $isOn)
        if isOn {
            Toggle("Learn the length each time I start a named timer", isOn: $learns)
            if store.presets.isEmpty {
                Text(learns
                     ? "Nothing saved yet. Start a timer with a name, like \u{201C}Joey, tea timer for 4 minutes\u{201D}, and it's remembered."
                     : "Nothing saved yet. Add one below, or tell Joey \u{201C}remember the tea timer is 4 minutes\u{201D}.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.presets) { preset in
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .foregroundStyle(Theme.ember)
                        Text(verbatim: preset.name.prefix(1).uppercased() + String(preset.name.dropFirst()))
                        Spacer(minLength: 8)
                        Text(JoeyTimers.lengthText(preset.seconds))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button { _ = JoeyTimerPresets.shared.start(preset) } label: {
                            Image(systemName: "play.circle")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Start it now")
                        Button { _ = JoeyTimerPresets.shared.forget(preset.name) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Forget this timer")
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Name", text: $newName, prompt: Text("Name, like eggs"))
                    .textFieldStyle(.roundedBorder)
                TextField("Length", text: $newLength, prompt: Text("7, 4:30 or 90s"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(newSeconds == nil || JoeyTimerPresets.normal(newName).isEmpty)
            }
            Text("The latest length wins, up to \(JoeyTimerPresets.most) names. A length you say or type with the name still wins. Kept on this Mac only.")
                .font(.callout)
                .foregroundStyle(.secondary)
            // One-click chips for these on the Today screen (Services/JoeyTimerChips.swift; off at first).
            JoeyTimerChipsSettings()
            // The top saved timers as rows in the empty ⌘K box (further down this file; off at first).
            JoeyTimerHomeRowsSettings()
            // "Joey, the usual timer" and "timer usual" in the search box (end of this file; off at first).
            JoeyTimerUsualSettings()
        }
    }

    /// The typed length, read the same way as "timer 7" in the search box (plain numbers are minutes).
    private var newSeconds: TimeInterval? {
        JoeyTimersMore.parse("timer " + newLength)?.seconds
    }

    private func add() {
        guard let seconds = newSeconds, !JoeyTimerPresets.normal(newName).isEmpty else { return }
        JoeyTimerPresets.shared.remember(newName, seconds: seconds)
        newName = ""
        newLength = ""
    }
}

// MARK: - Saved timers in the empty ⌘K box (13 Dec daily feature)

/// When the ⌘K box opens with nothing typed, the top saved timers show as rows
/// ("Start Pasta · 12 min") in their own "Saved Timers" group, straight under Favourites and
/// Recent, so a pasta timer is ⌘K then Return with no typing at all.
///
/// - Most recently used first, the same order as the Today and menu bar chips.
/// - Return starts it with its saved length (the same as "Joey, pasta timer"). ⌘↩ starts it a
///   minute longer, and the actions list (⌘K on the row) can also forget it.
/// - A timer that's already running says so in the row; Return starts another one.
///
/// Needs "Remember named timers" on, since the rows are that list. Switch UserDefaults
/// joey.timers.presets.home (off at first) and joey.timers.presets.home.count (2), in Settings,
/// Joey, under "Remember named timers". Everything stays on this Mac; nothing goes online and
/// Tap In isn't touched.
extension JoeyTimerPresets {
    nonisolated static let homeKey = "joey.timers.presets.home"
    nonisolated static let homeCountKey = "joey.timers.presets.home.count"

    nonisolated static var inHome: Bool { UserDefaults.standard.bool(forKey: homeKey) }

    /// How many rows (1 to 5, two at first).
    nonisolated static var homeCount: Int {
        let saved = UserDefaults.standard.integer(forKey: homeCountKey)
        return saved == 0 ? 2 : max(1, min(saved, 5))
    }

    /// The rows for the empty box (PaletteView.home). Empty while switched off or nothing is saved.
    func homeRows() -> [PaletteCommand] {
        guard Self.inHome, Self.isOn, JoeyTimers.isOn, !presets.isEmpty else { return [] }
        let running = Set(JoeyTimers.shared.items.map { Self.normal($0.label) })
        // The one you usually start around now goes first (switch joey.timers.presets.home.usual).
        let usual = Self.homeUsual()
        var chosen = Array(presets)
        if let usual, let index = chosen.firstIndex(where: { $0.id == usual.preset.id }) {
            chosen.insert(chosen.remove(at: index), at: 0)
        }
        return chosen.prefix(Self.homeCount).map { preset -> PaletteCommand in
            let shown = preset.name.prefix(1).uppercased() + String(preset.name.dropFirst())
            let length = JoeyTimers.lengthText(preset.seconds)
            let ends = Date().addingTimeInterval(preset.seconds).formatted(date: .omitted, time: .shortened)
            let isUsual = usual?.preset.id == preset.id
            let note: String
            if running.contains(preset.id) {
                note = "Already running · Return starts another, ending at \(ends)"
            } else if let usual, isUsual {
                let time = usual.usual.formatted(date: .omitted, time: .shortened)
                note = "Usually around now (about \(time), \(usual.days) days lately) · ends at \(ends)"
            } else {
                note = "Saved timer · ends at \(ends)"
            }
            var actions: [PaletteAction] = [
                PaletteAction(title: "Start with 1 Minute More", symbol: "plus.circle") {
                    JoeyTimerChips.start(preset, extra: 60)
                }
            ]
            if isUsual {
                // Shared with the Today and menu bar chips' "No ring today".
                actions.append(PaletteAction(title: "Not First Today", symbol: "moon.zzz") {
                    JoeyTimerChips.noRingToday(preset)
                    LauncherHUD.show("\(shown) won't go first today", symbol: "moon.zzz")
                })
            }
            return PaletteCommand(id: "joey.timer.home.\(preset.id)", title: "Start \(shown) · \(length)",
                                  subtitle: note, symbol: isUsual ? "timer.circle.fill" : "timer", group: "Saved Timers",
                                  keywords: "timer timers saved \(preset.name)",
                                  accessory: isUsual ? "Usually Now" : "Saved Timer", verb: "Start",
                                  actions: actions + [
                                    PaletteAction(title: "Forget \(shown)", symbol: "trash") {
                                        _ = JoeyTimerPresets.shared.forget(preset.name)
                                        LauncherHUD.show("Forgot \(shown)", symbol: "trash")
                                    }
                                  ], remember: false) {
                // The same start as a Today chip: moves it to the top and shows a small note.
                JoeyTimerChips.start(preset)
            }
        }
    }
}

// MARK: - The usual timer first in the empty ⌘K box (13 Dec daily feature)

/// When the box opens empty, the saved timer you usually start around this time of day goes
/// first in "Saved Timers", with "Usually around now (about 6:30, 3 days lately)" under it and a
/// filled timer icon, even if it wouldn't otherwise be in the top rows. The rule is the same as
/// the Today and menu bar chips' soft orange ring and the welcome screen's "Pasta timer?"
/// (TapIn/WelcomeAskTimer.swift): started on at least two days in the last four weeks within 45
/// minutes of now, not running and not started in the last three hours. ⌘K on the row has
/// "Not First Today", shared with the chips' "No ring today".
/// Switch UserDefaults joey.timers.presets.home.usual (off at first), in Settings, Joey, under the
/// rows' own switch. Uses only the start times already kept on this Mac; nothing goes online and
/// Tap In isn't touched.
extension JoeyTimerPresets {
    nonisolated static let homeUsualKey = "joey.timers.presets.home.usual"

    /// The saved timer to put first now, or nil.
    static func homeUsual(now: Date = Date()) -> WelcomeAskTimer.Starter? {
        guard UserDefaults.standard.bool(forKey: homeUsualKey) else { return nil }
        return WelcomeAskTimer.usual(now: now, skip: JoeyTimerChips.usualClosedToday)
    }
}

/// Under "Remember named timers" in Settings, Joey (shown while that's on).
struct JoeyTimerHomeRowsSettings: View {
    @AppStorage(JoeyTimerPresets.homeKey) private var isOn = false
    @AppStorage(JoeyTimerPresets.homeCountKey) private var howMany = 2
    @AppStorage(JoeyTimerPresets.homeUsualKey) private var usualFirst = false

    var body: some View {
        Toggle("Show the top saved timers as rows when the search box opens empty (\u{201C}Start Pasta \u{00B7} 12 min\u{201D})", isOn: $isOn)
        if isOn {
            Picker("How many rows", selection: $howMany) {
                ForEach([1, 2, 3, 4, 5], id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .frame(maxWidth: 220)
            Toggle("Put the one you usually start around now first, with \u{201C}usually around now\u{201D}", isOn: $usualFirst)
                .help("Started on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of now, the same as the soft orange ring on the Today chips. Not while it's running or if you started it in the last three hours. \u{2318}K on the row has \u{201C}Not First Today\u{201D}.")
            Text("They sit under Favourites and Recent in the \u{2318}K box, most recently used first. Return starts one, \u{2318}\u{21A9} starts it a minute longer, and \u{2318}K on the row can forget it.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - "The usual timer" for Joey and ⌘K (13 Dec daily feature)

/// "Joey, the usual timer" (or "my usual timer", "the regular timer") and "timer usual" or
/// "usual timer" in the ⌘K box start the saved timer you usually start around this time of day,
/// with its saved length, so you don't have to say which one.
///
/// - "Usually" is the same rule as the welcome screen's "Pasta timer?" and the chips' soft orange
///   ring (TapIn/WelcomeAskTimer.swift): started on at least two different days in the last four
///   weeks within 45 minutes either side of now; the most days wins, then the nearest time.
/// - Because you asked for it, it still works when you started it a little while ago, and the
///   rings' "No ring today" and the welcome chip's "Never" don't hide it. If that timer is already
///   running, Joey says so and asks before starting another; in ⌘K the row says
///   "Already running · Return starts another".
/// - When nothing is usual around now, Joey lists your saved timers and asks which one, and ⌘K
///   shows the saved timers with a line saying why.
///
/// Needs "Remember named timers" (its start times are what "usually" is worked out from). Switch
/// UserDefaults joey.timers.usual (off at first), in Settings, Joey, under "Remember named
/// timers". Uses only the start times already kept on this Mac; nothing goes online and Tap In
/// isn't touched.
extension JoeyTimerPresets {
    nonisolated static let usualKey = "joey.timers.usual"
    nonisolated static var usualOn: Bool { UserDefaults.standard.bool(forKey: usualKey) }

    /// Names that mean "the usual one" once "the", "my" and "timer" are taken off.
    nonisolated static let usualWords: Set<String> = ["usual", "usual one", "regular", "regular one", "normal one"]

    /// The extra line for set_timer's description while this is on.
    nonisolated static func usualHint() -> String {
        guard usualOn else { return "" }
        return " \u{201C}The usual timer\u{201D}, \u{201C}my usual\u{201D} or \u{201C}start the regular timer\u{201D} is set with the label \u{201C}usual\u{201D} and no length: it starts the saved timer the user usually starts around this time of day."
    }

    /// The saved timer you usually start around now, for "the usual timer".
    struct UsualPick {
        let preset: Preset
        /// How many different days it was started around now.
        let days: Int
        /// About when you usually start it today.
        let usual: Date
        /// Already running right now.
        let running: Bool
    }

    /// First the rings' own choice; if that's empty (say you started it an hour ago or it's
    /// running), the same rule without those two exceptions.
    static func usualPick(now: Date = Date()) -> UsualPick? {
        guard isOn else { return nil }
        let running = Set(JoeyTimers.shared.items.map { normal($0.label) })
        if let starter = WelcomeAskTimer.usual(now: now) {
            return UsualPick(preset: starter.preset, days: starter.days, usual: starter.usual,
                             running: running.contains(starter.preset.id))
        }
        let calendar = Calendar.current
        let all = WelcomeAskTimer.starts()
        let since = now.addingTimeInterval(-Double(WelcomeAskTimer.lookBackDays) * 86400)
        func minute(_ date: Date) -> Int {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        let nowMinute = minute(now)
        let windowMinutes = Int(WelcomeAskTimer.window / 60)
        var best: (pick: UsualPick, gap: Int)?
        for preset in shared.presets {
            var nearestByDay: [Date: Int] = [:]
            for time in (all[preset.id] ?? []) where time > since && time <= now {
                var gap = minute(time) - nowMinute
                if gap > 720 { gap -= 1440 }
                if gap < -720 { gap += 1440 }
                guard abs(gap) <= windowMinutes else { continue }
                let day = calendar.startOfDay(for: time)
                if let seen = nearestByDay[day], abs(seen) <= abs(gap) { continue }
                nearestByDay[day] = gap
            }
            guard nearestByDay.count >= WelcomeAskTimer.fewestDays else { continue }
            let average = nearestByDay.values.reduce(0, +) / nearestByDay.count
            let pick = UsualPick(preset: preset, days: nearestByDay.count,
                                 usual: calendar.date(byAdding: .minute, value: average, to: now) ?? now,
                                 running: running.contains(preset.id))
            if let current = best {
                if pick.days > current.pick.days || (pick.days == current.pick.days && abs(average) < current.gap) {
                    best = (pick, abs(average))
                }
            } else {
                best = (pick, abs(average))
            }
        }
        return best?.pick
    }

    /// "Pasta" for "pasta".
    static func shown(_ preset: Preset) -> String {
        preset.name.prefix(1).uppercased() + String(preset.name.dropFirst())
    }

    /// Joey's answer for set_timer with the label "usual", or nil when the label means something else.
    func joeyUsual(label: String) -> String? {
        let name = Self.normal(label)
        guard Self.usualWords.contains(name) else { return nil }
        // A timer really called "usual" keeps working as before.
        if presets.contains(where: { $0.id == name }) { return nil }
        guard Self.isOn else {
            return "Remembering named timers is switched off (Settings, Joey, \u{201C}Remember named timers\u{201D}), so there's no usual timer. Say so in one short sentence and ask how long the timer should be."
        }
        guard Self.usualOn else {
            return "Starting \u{201C}the usual timer\u{201D} is switched off (Settings, Joey, under \u{201C}Remember named timers\u{201D}). Say so in one short sentence and ask which saved timer to start: " + presets.prefix(6).map { "\($0.name) (\(JoeyTimers.lengthText($0.seconds)))" }.joined(separator: ", ") + "."
        }
        guard let pick = Self.usualPick() else {
            if presets.isEmpty { return "No timers are saved yet, so there's no usual one. Ask how long the timer should be." }
            return "No saved timer is usually started around this time yet (it needs starting on \(WelcomeAskTimer.fewestDays) different days within 45 minutes of now). Nothing has started. Ask which one: " + presets.prefix(6).map { "\($0.name) (\(JoeyTimers.lengthText($0.seconds)))" }.joined(separator: ", ") + "."
        }
        let time = pick.usual.formatted(date: .omitted, time: .shortened)
        if pick.running, let item = JoeyTimers.shared.find(pick.preset.name) {
            let left = JoeyTimers.lengthText(item.ends.timeIntervalSinceNow)
            return "The usual one around now is the \(pick.preset.name) timer, and it's already running (\(left) left, ends at \(item.ends.formatted(date: .omitted, time: .shortened))). Nothing new has started. Ask whether to start another; if yes, call set with the label \u{201C}\(pick.preset.name)\u{201D}."
        }
        guard let item = start(pick.preset) else {
            return "There are already \(JoeyTimers.most) timers running; cancel one first."
        }
        return "Started the usual: \(JoeyTimers.title(item)), \(JoeyTimers.lengthText(pick.preset.seconds)) (the saved length), ends at \(item.ends.formatted(date: .omitted, time: .shortened)). It's usually started around \(time) (\(pick.days) days lately). It shows on the Today screen and rings on this Mac."
    }

    /// The ⌘K rows for "timer usual".
    func usualPaletteRows() -> [PaletteCommand] {
        guard let pick = Self.usualPick() else {
            // Nothing usual yet: the saved timers, with a line saying why.
            let saved = Array(presets.prefix(6))
            var rows = paletteRows("timer")
            let why = PaletteCommand(id: "joey.timer.usual.none", title: "No Usual Timer Around Now",
                                     subtitle: "One becomes usual after you start it on \(WelcomeAskTimer.fewestDays) days around this time" + (saved.isEmpty ? "" : ". Your saved timers are above"),
                                     symbol: "clock.badge.questionmark", group: "Timers", keywords: "timer usual regular",
                                     accessory: "Usual Timer", verb: "Close", remember: false) {
                LauncherHUD.show("No usual timer around now", symbol: "clock.badge.questionmark")
            }
            rows.append(why)
            return rows
        }
        let preset = pick.preset
        let shown = Self.shown(preset)
        let length = JoeyTimers.lengthText(preset.seconds)
        let ends = Date().addingTimeInterval(preset.seconds).formatted(date: .omitted, time: .shortened)
        let time = pick.usual.formatted(date: .omitted, time: .shortened)
        let note = pick.running
            ? "Already running · Return starts another, ending at \(ends)"
            : "Usually around \(time) (\(pick.days) days lately) · ends at \(ends)"
        return [PaletteCommand(id: "joey.timer.usual.\(preset.id)", title: "Start the Usual: \(shown) · \(length)",
                               subtitle: note, symbol: "timer.circle.fill", group: "Timers",
                               keywords: "timer usual regular \(preset.name)",
                               accessory: "Usual Timer", verb: "Start",
                               actions: [
                                PaletteAction(title: "Start with 1 Minute More", symbol: "plus.circle") {
                                    JoeyTimerChips.start(preset, extra: 60)
                                }
                               ], remember: false) {
            // The same start as a Today chip: moves it to the top and shows a small note.
            JoeyTimerChips.start(preset)
        }]
    }
}

/// Under "Remember named timers" in Settings, Joey (shown while that's on).
struct JoeyTimerUsualSettings: View {
    @AppStorage(JoeyTimerPresets.usualKey) private var isOn = false

    var body: some View {
        Toggle("\u{201C}Joey, the usual timer\u{201D} or \u{201C}timer usual\u{201D} in the search box starts the one I usually start around now", isOn: $isOn)
            .help("Started on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of now, the same rule as the soft orange ring on the chips. If it's already running, Joey asks before starting another.")
        if isOn {
            Text("Also \u{201C}my usual timer\u{201D} or \u{201C}the regular timer\u{201D}. When nothing is usual around now, Joey asks which saved timer you'd like.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
