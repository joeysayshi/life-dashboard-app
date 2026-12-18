import SwiftUI
import AppKit
import Combine

// MARK: - "What's New" in the ⌘K box

/// "What's New" in the ⌘K box (daily feature, 12 Dec; the search box version of the welcome's and
/// the menu bar's "new features since you left" lines, TapIn/WelcomeNewFeatures.swift and
/// Services/MenuBarNewFeatures.swift). Typing "what's new" (or "new features", "changelog") offers one
/// row: "What's New", with how many features were added since you last tapped out and whether they're
/// installed yet. Return opens a list of them, newest first, under "Since you left", followed by the
/// few before them under "Earlier", so the list is never empty. Typing in the list narrows it.
///
/// Each row opens the screen the feature lives on where its "Where:" line in FEATURES-LOG.md makes
/// that clear: a sidebar screen ("Tap In screen, …", "Today screen, …"), a part of Settings
/// ("Settings, Search, …") or the welcome screen. Rows for places that can't be opened from here
/// (the menu bar panel, the ⌘K box itself) open FEATURES-LOG.md instead. ⌘↩ on any row opens the log.
///
/// How it knows: when you tap out it counts the entries in FEATURES-LOG.md and remembers that number
/// (its own number, separate from the welcome's and the menu bar's). Entries past it are new. The
/// log is read off the main thread, at most every 15 seconds while the box is being used, and again when
/// you come home. "Installed" uses the same file-date check as the "waiting to build" line
/// (WaitingToBuild.scan).
///
/// Only reads FEATURES-LOG.md and file dates in the project folder. Stores one number and its own
/// checkbox, sends nothing anywhere, never starts a build. Tap In's lock, checks and alerts are
/// untouched; it only listens for Tap In's home/away state.
///
/// Off at first. Mac-only settings in UserDefaults: palette.whatsNew (Settings, Search, "Updates from
/// the search box") and palette.whatsNew.atLeave (the entry count when you last tapped out).
@MainActor
final class WhatsNewPalette: ObservableObject {
    static let shared = WhatsNewPalette()
    nonisolated static let key = "palette.whatsNew"
    nonisolated static let atLeaveKey = "palette.whatsNew.atLeave"

    /// How many earlier entries to show under "Earlier".
    private static let earlierCount = 5

    /// The row (off at first). Switching it on starts counting from what's in the log now.
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.key)
            if isOn {
                Task { await self.noteLeaving() }
            } else {
                entries = []
            }
        }
    }

    /// Every entry in the log, oldest first (empty while switched off or before the first look).
    @Published private(set) var entries: [WelcomeNewFeatures.Entry] = []
    /// Nothing is waiting to build, so the new entries are in this copy of the app.
    @Published private(set) var installed = true

    private var watching: AnyCancellable?
    private var lastLook = Date.distantPast
    private var looking = false

    private init() {
        UserDefaults.standard.register(defaults: [Self.key: false])
        isOn = UserDefaults.standard.bool(forKey: Self.key)
        // Counts the log the moment you tap out, and looks again when you're back.
        // dropFirst: the state Tap In starts in isn't a change.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in
                    if state == .away {
                        await self?.noteLeaving()
                    } else {
                        self?.refresh(force: true)
                    }
                }
            }
        refresh(force: true)
    }

    /// Remembers how many entries FEATURES-LOG.md has right now (only while switched on).
    func noteLeaving() async {
        guard isOn, let log = WelcomeNewFeatures.logURL else { return }
        let all = await Task.detached(priority: .utility) {
            WelcomeNewFeatures.entries(in: log)
        }.value
        UserDefaults.standard.set(all.count, forKey: Self.atLeaveKey)
        entries = all
        lastLook = Date()
    }

    /// Reads the log and the file dates again, off the main thread. Without `force` it only looks
    /// when the last look is more than 15 seconds old.
    func refresh(force: Bool = false) {
        guard isOn, let folder = SelfUpdate.shared.folder, let log = WelcomeNewFeatures.logURL else { return }
        guard !looking, force || Date().timeIntervalSince(lastLook) > 15 else { return }
        looking = true
        let built = WaitingToBuild.appBuilt
        Task {
            let (all, waiting) = await Task.detached(priority: .utility) {
                (WelcomeNewFeatures.entries(in: log), WaitingToBuild.scan(folder, since: built) != nil)
            }.value
            looking = false
            lastLook = Date()
            guard isOn else { return }
            if all != entries { entries = all }
            if installed == waiting { installed = !waiting }
        }
    }

    /// The entries added since you last tapped out (newest first), and the few before them.
    var split: (new: [WelcomeNewFeatures.Entry], earlier: [WelcomeNewFeatures.Entry]) {
        let defaults = UserDefaults.standard
        var before = defaults.object(forKey: Self.atLeaveKey) == nil ? entries.count : defaults.integer(forKey: Self.atLeaveKey)
        // A shorter log than before (edited by hand) can't be compared, so nothing counts as new.
        if before > entries.count || before < 0 { before = entries.count }
        let new = Array(entries[before...].reversed())
        let earlier = Array(entries[..<before].suffix(Self.earlierCount).reversed())
        return (new, earlier)
    }

    /// "installed", or why it isn't yet (the same words as the welcome's line).
    var status: String {
        if installed { return "installed" }
        switch SelfUpdate.shared.status {
        case .building: return "installing now"
        case .restarting: return "built, restarting soon"
        case .failed: return "didn't build yet"
        default: return SelfUpdate.shared.isOn ? "installing once you're home" : "waiting to build"
        }
    }

    // MARK: Where each feature lives

    /// Somewhere a row can take you.
    enum Destination: Equatable {
        case pane(Pane)
        case settings(SettingsPane.Section)
        case welcome

        var label: String {
            switch self {
            case .pane(let pane): return pane.title
            case .settings(let section): return "Settings, \(section.title)"
            case .welcome: return "Welcome"
            }
        }
    }

    /// Works out the screen from the start of an entry's "Where:" line, or nil when it can't be told
    /// (the menu bar panel, the ⌘K box) or the entry has no "Where:" line.
    static func destination(for place: String?) -> Destination? {
        guard let place else { return nil }
        let lower = place.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespaces)

        // "Settings, Search, …" and "Settings screen …".
        if lower.hasPrefix("settings") {
            return settingsSection(in: lower, at: lower.startIndex) ?? .pane(.settings)
        }
        // "welcome screen, …" or "welcome's Keys card".
        if lower.hasPrefix("welcome") || lower.hasPrefix("the welcome") {
            return .welcome
        }
        // The first part names a sidebar screen: "Tap In screen, …", "Today's Keys card", "Focus, …".
        let panes = Pane.allCases.filter { $0 != .home }.sorted { $0.title.count > $1.title.count }
        for pane in panes {
            let title = pane.title.lowercased()
            guard lower.hasPrefix(title) else { continue }
            let rest = lower.dropFirst(title.count)
            if rest.isEmpty || rest.hasPrefix(" screen") || rest.hasPrefix(" tab") || rest.hasPrefix(",")
                || rest.hasPrefix(":") || rest.hasPrefix("'s") || rest.hasPrefix(" (") {
                return .pane(pane)
            }
        }
        // Places this can't open (menu bar panel, the ⌘K box): leave them to the log.
        if lower.hasPrefix("menu bar") || lower.hasPrefix("\u{2318}k") || lower.hasPrefix("cmd") {
            return nil
        }
        // Otherwise the first "<Screen> screen" mentioned, then the first "Settings, <part>".
        var best: (Pane, String.Index)?
        for pane in panes {
            if let range = lower.range(of: pane.title.lowercased() + " screen"),
               best.map({ range.lowerBound < $0.1 }) ?? true {
                best = (pane, range.lowerBound)
            }
        }
        if let best { return .pane(best.0) }
        if let range = lower.range(of: "settings, ") {
            return settingsSection(in: lower, at: range.lowerBound)
        }
        return nil
    }

    /// "settings, search…" at `start` becomes Settings' Search part.
    private static func settingsSection(in lower: String, at start: String.Index) -> Destination? {
        let from = lower[start...]
        for section in SettingsPane.Section.allCases where from.hasPrefix("settings, \(section.title.lowercased())") {
            return .settings(section)
        }
        return nil
    }

    /// Goes there in the main window (or shows the welcome).
    static func go(to destination: Destination) {
        switch destination {
        case .pane(let pane):
            Router.shared.pane = pane
            TapIn.openMainWindow()
        case .settings(let section):
            UserDefaults.standard.set(section.rawValue, forKey: "settingsPane.section")
            Router.shared.pane = .settings
            TapIn.openMainWindow()
        case .welcome:
            WelcomeWindow.shared.show(awayFor: nil)
        }
    }

    static func openLog() {
        if let log = WelcomeNewFeatures.logURL { NSWorkspace.shared.open(log) }
    }

    // MARK: The row

    private static let words = "what's what\u{2019}s whats new features feature added changes changelog log since left recent updates update release notes"

    /// The one row, while switched on and the log has been read.
    static func paletteCommands() -> [PaletteCommand] {
        let model = shared
        guard model.isOn else { return [] }
        // Asked on every key press: look again in the background if the last look is old.
        Task { @MainActor in model.refresh() }
        guard !model.entries.isEmpty else { return [] }

        let (new, earlier) = model.split
        let subtitle: String
        if new.isEmpty {
            subtitle = "Nothing new since you left \u{00B7} the latest \(earlier.count) features"
        } else {
            let what = new.count == 1 ? "1 feature" : "\(new.count) features"
            subtitle = "\(what) added since you left \u{00B7} \(model.status)"
        }
        let log = PaletteAction(title: "Open the Full Log", symbol: "doc.text") { openLog() }
        return [PaletteCommand(id: "update.whatsNew", title: "What's New", subtitle: subtitle,
                               symbol: "sparkles", group: "Actions", keywords: words,
                               accessory: "Update", verb: "Show Them", actions: [log],
                               opens: list()) {}]
    }

    /// The list Return opens: "Since you left", then "Earlier".
    static func list() -> PaletteList {
        PaletteList(id: "whatsNew", title: "What's New", symbol: "sparkles",
                    placeholder: "Search what's new\u{2026}") { query in
            let model = shared
            let (new, earlier) = model.split
            let words = PaletteView.words(query)
            func keep(_ entry: WelcomeNewFeatures.Entry) -> Bool {
                let haystack = (entry.headline + " " + (entry.place ?? "")).lowercased()
                return words.isEmpty || words.allSatisfy { haystack.contains($0) }
            }
            let sinceGroup = "Since you left \u{00B7} \(model.status)"
            var rows = new.filter(keep).prefix(30).map { row($0, group: sinceGroup) }
            rows += earlier.filter(keep).map { row($0, group: new.isEmpty ? "Nothing new since you left \u{00B7} the latest" : "Earlier") }
            // "Turn On All" at the top when several of the new features start switched off
            // (WhatsNewTurnOnAll.swift; nothing while that's off).
            let pool = new.isEmpty ? earlier.filter(keep) : Array(new.filter(keep).prefix(30))
            if let all = WhatsNewTurnOnAll.row(for: pool, sinceYouLeft: !new.isEmpty) { rows.insert(all, at: 0) }
            if rows.isEmpty {
                return [PaletteCommand(id: "whatsNew.empty", title: "Nothing matches",
                                       subtitle: "Try other words, or open the full log",
                                       symbol: "sparkles", group: "What's New", verb: "Open the Log",
                                       remember: false) { openLog() }]
            }
            return rows
        }
    }

    /// One feature: its headline, where it lives, and Return goes there (or opens the log).
    private static func row(_ entry: WelcomeNewFeatures.Entry, group: String) -> PaletteCommand {
        let place = destination(for: entry.place)
        let log = PaletteAction(title: "Open the Full Log", symbol: "doc.text") { openLog() }
        // "Turn It On" first (⌘↩) while the feature's own switch is off, "Turn It Off" after the log
        // while it's on, and "On"/"Off" beside the place (WhatsNewTurnOn.swift; nothing while that's off).
        let turn = WhatsNewTurnOn.shared.actions(for: entry, going: place)
        return PaletteCommand(id: "whatsNew.\(entry.id)", title: entry.headline,
                              subtitle: entry.place ?? "No \u{201C}Where\u{201D} line in the log",
                              symbol: "sparkle", group: group,
                              accessory: WhatsNewTurnOn.shared.accessory(place?.label ?? "Log", for: entry),
                              verb: place.map { "Go to \($0.label)" } ?? "Open the Log",
                              actions: turn.first + [log] + turn.last, remember: false) {
            if let place { go(to: place) } else { openLog() }
        }
    }
}

// MARK: - Settings

/// The switch, in Settings, Search, "Updates from the search box".
struct WhatsNewPaletteSettings: View {
    @ObservedObject private var model = WhatsNewPalette.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Type \u{201C}what's new\u{201D} for the features added since you last tapped out", isOn: $model.isOn)
                .help("One row, \u{201C}What's New\u{201D}: how many features were added since you last tapped out and whether they're installed. Return lists them, newest first, and each opens the screen it lives on. Only reads FEATURES-LOG.md and file dates in the project folder.")
            if model.isOn {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
                // ⌘↩ "Turn It On" for features that start switched off (WhatsNewTurnOn.swift).
                WhatsNewTurnOnSettings()
            }
        }
    }

    private var note: String {
        guard !model.entries.isEmpty else { return "Reading FEATURES-LOG.md\u{2026}" }
        let count = model.split.new.count
        let now = count == 0 ? "nothing new since you last tapped out"
                             : (count == 1 ? "1 feature" : "\(count) features") + " since you last tapped out, \(model.status)"
        return "Now: \(now). Counting starts again each time you tap out. \u{2318}\u{21A9} on a row opens the full log."
    }
}
