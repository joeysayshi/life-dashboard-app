import SwiftUI

/// Recent block names in the ⌘K box: type "focus" on its own (or "focus again") and your last few
/// focus block names show as rows, newest first. Return starts one again with the same name, filed
/// under the area it had last time (kept for the whole block), for that name's usual length (the
/// longest of its last three blocks, so a block stopped early doesn't shrink it). It's the same list
/// as the menu bar panel's, welcome screen's and Focus screen's chips (MenuBarRecentNames.names), so
/// they all agree. Keep typing ("focus ess") and the rows narrow to the names that match; a name typed
/// in full ("focus essay") gets its own "again" row with its usual length and last area.
///
/// Where they go: right under the top result by default, so "focus" then Return still opens the Focus
/// screen as before; a switch puts them first instead. With a length typed ("focus essay 45") the
/// quick start row is what you want, so these stay away. Hidden while a block is running (the stop,
/// pause and add time rows take over). ⌘K on a row starts it for your usual length or under another area.
///
/// Switches: Settings, Search, "Focus from the search box": "Recent block names when you type focus"
/// (UserDefaults launcher.focusRecent, on), "How many" (launcher.focusRecentCount, 5),
/// "Use the length from last time" (launcher.focusRecentLength, on) and "Put them first"
/// (launcher.focusRecentFirst, off). Nothing new is saved or sent; the block logs like any other.
@MainActor
enum FocusRecentPalette {
    static let key = "launcher.focusRecent"
    static let countKey = "launcher.focusRecentCount"
    static let lengthKey = "launcher.focusRecentLength"
    static let firstKey = "launcher.focusRecentFirst"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// Put the rows above the top result instead of right under it.
    static var first: Bool {
        UserDefaults.standard.object(forKey: firstKey) as? Bool ?? false
    }

    private static var count: Int {
        let n = UserDefaults.standard.integer(forKey: countKey)
        return n > 0 ? n : 5
    }

    private static var useLast: Bool {
        UserDefaults.standard.object(forKey: lengthKey) as? Bool ?? true
    }

    /// The streak saver names its own blocks; starting one of those again by name makes no sense.
    private static let skipped: Set<String> = ["streak saver"]

    // MARK: Reading what was typed

    /// The name typed after "focus" ("" for "focus" alone or "focus again"), or nil when this
    /// isn't a "focus …" search or a length was typed (then the quick start row is the one).
    static func typedName(_ query: String) -> String? {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        if ["focus", "focusing", "focus again", "focus recent"].contains(text) { return "" }
        guard text.hasPrefix("focus ") else { return nil }
        if let request = FocusQuickStart.parse(query), request.minutes != nil { return nil }
        var rest = String(text.dropFirst("focus ".count)).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("on ") { rest = String(rest.dropFirst(3)) }
        if rest.hasSuffix(" again") { rest = String(rest.dropLast(6)) }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// Newest first, one per name, the name typed in full first.
    static func names(_ query: String) -> [MenuBarRecentNames.Name] {
        guard let typed = typedName(query) else { return [] }
        var list: [MenuBarRecentNames.Name] = []
        if !typed.isEmpty,
           let exact = MenuBarRecentNames.names(limit: 40).first(where: { $0.id == typed }) {
            list.append(exact)
        }
        list += MenuBarRecentNames.names(limit: count + skipped.count + 1, matching: typed)
        var seen = Set<String>()
        return Array(list.filter { !skipped.contains($0.id) && seen.insert($0.id).inserted }.prefix(count))
    }

    // MARK: Rows for the search box

    static func rows(_ query: String) -> [PaletteCommand] {
        guard isOn, !FocusTimer.shared.isActive else { return [] }
        return names(query).map(row)
    }

    /// How long a row's block runs: the name's usual length, or your usual focus length.
    static func minutes(for name: MenuBarRecentNames.Name) -> Int {
        let usual = AppStore.shared.data.settings.focusMinutes
        return useLast && name.minutes > 0 ? name.minutes : usual
    }

    private static func row(_ name: MenuBarRecentNames.Name) -> PaletteCommand {
        let minutes = minutes(for: name)
        let usual = AppStore.shared.data.settings.focusMinutes
        let label = name.label
        let area = name.area
        let length = FocusQuickStart.lengthText(minutes)

        var actions: [PaletteAction] = []
        if usual != minutes {
            actions.append(PaletteAction(title: "Start for \(FocusQuickStart.lengthText(usual)) instead", symbol: "timer") {
                FocusQuickStart.start(label: label, minutes: usual, area: area)
            })
        }
        actions += LifeArea.allCases.filter { $0 != area }.map { other in
            PaletteAction(title: "Start as \(other.title)", symbol: other.symbol) {
                FocusQuickStart.start(label: label, minutes: minutes, area: other)
            }
        }
        if area != nil {
            actions.append(PaletteAction(title: "Start with No area", symbol: "circle.dashed") {
                FocusQuickStart.start(label: label, minutes: minutes, area: nil)
            })
        }
        actions.append(PaletteAction(title: "Open the Focus screen", symbol: "timer") {
            Router.shared.pane = .focus
        })

        let subtitle = "\(area?.title ?? "No area")  ·  last done \(MenuBarRecentNames.whenText(name.last))  ·  ⌘K for another length or area"
        return PaletteCommand(id: "focus.recent.\(name.id)",
                              title: "Focus on \u{201C}\(label)\u{201D} again for \(length)",
                              subtitle: subtitle,
                              symbol: area?.symbol ?? "arrow.counterclockwise", group: "Start again",
                              keywords: "focus again recent block \(label)",
                              accessory: area?.title ?? "Again", verb: "Start Focus",
                              actions: actions, remember: false) {
            FocusQuickStart.start(label: label, minutes: minutes, area: area)
        }
    }

    /// Puts the rows into the results: right under the top result, or first when that's switched
    /// on (or when the top result is only "Ask Joey"). Anything else already in the list with the
    /// same id is left out.
    static func place(_ recent: [PaletteCommand], into found: [PaletteCommand], askID: String) -> [PaletteCommand] {
        guard !recent.isEmpty else { return found }
        let ids = Set(recent.map(\.id))
        let rest = found.filter { !ids.contains($0.id) }
        guard let top = rest.first, !first, top.id != askID else { return recent + rest }
        return [top] + recent + Array(rest.dropFirst())
    }
}

/// The switches in Settings, Search, under "Focus from the search box".
struct FocusRecentPaletteSettings: View {
    @AppStorage(FocusRecentPalette.key) private var isOn = true
    @AppStorage(FocusRecentPalette.countKey) private var count = 5
    @AppStorage(FocusRecentPalette.lengthKey) private var useLast = true
    @AppStorage(FocusRecentPalette.firstKey) private var first = false

    var body: some View {
        Toggle("Recent block names when you type \u{201C}focus\u{201D}", isOn: $isOn)
        Text("Type \u{201C}focus\u{201D} on its own to see the blocks you did lately; Return on one starts it again with the same name and area. Keep typing (\u{201C}focus ess\u{201D}) to narrow them. ⌘K on a row picks your usual length or another area. Hidden while a block is running.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if isOn {
            Picker("How many", selection: $count) {
                ForEach([3, 4, 5, 6, 8], id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            Toggle("Use the length from last time", isOn: $useLast)
            Toggle("Put them first, so Return starts the newest", isOn: $first)
            Text(first
                 ? "Return after \u{201C}focus\u{201D} starts your newest block. The Focus screen is just below."
                 : "They go right under the top result, so \u{201C}focus\u{201D} then Return still opens the Focus screen.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
