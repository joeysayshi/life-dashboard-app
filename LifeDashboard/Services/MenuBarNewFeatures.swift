import SwiftUI
import AppKit
import Combine

// MARK: - "New features since you left" in the menu bar panel

/// One quiet line in the menu bar panel after you come home: "3 new features since you left · installed",
/// with "What's new" opening their headlines right there in the panel (daily feature, 12 Dec; the
/// menu bar version of the welcome screen's line, TapIn/WelcomeNewFeatures.swift, for when the
/// welcome is switched off or was dismissed quickly).
///
/// How it knows: when you tap out it counts the entries in FEATURES-LOG.md in the project folder and
/// remembers that number (its own number, separate from the welcome's). Back home, any entries past it
/// are new. The line stays until you click its ✕ ("Got it") or tap out again, so it can still be read
/// later in the day. It says whether they're installed yet with the same file-date check as the
/// "waiting to build" line (WaitingToBuild.scan).
///
/// Only reads FEATURES-LOG.md and file dates in the project folder. Stores one number and its own
/// checkbox, sends nothing anywhere, never starts a build. Tap In's lock, checks and alerts are untouched;
/// it only listens for Tap In's home/away state.
///
/// Off at first. Mac-only settings in UserDefaults: menuBar.newFeatures (the checkbox, Settings,
/// General, "Menu bar panel") and menuBar.newFeatures.since (the entry count it counts from).
@MainActor
final class MenuBarNewFeatures: ObservableObject {
    static let shared = MenuBarNewFeatures()
    static let key = "menuBar.newFeatures"
    static let sinceKey = "menuBar.newFeatures.since"

    /// The panel line (off at first). Switching it on starts counting from what's in the log now.
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.key)
            if isOn {
                Task { await self.noteNow() }
            } else {
                found = nil
            }
        }
    }

    /// The new entries (newest first) and whether they're installed, or nil when there's nothing new.
    @Published private(set) var found: WelcomeNewFeatures.Found?

    private var watching: AnyCancellable?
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
                        await self?.noteNow()
                    } else {
                        self?.refresh()
                    }
                }
            }
        refresh()
    }

    /// Remembers how many entries FEATURES-LOG.md has right now, and clears the line.
    /// Used when you tap out, when the checkbox is switched on, and by "Got it".
    func noteNow() async {
        guard isOn, let log = WelcomeNewFeatures.logURL else { return }
        let count = await Task.detached(priority: .utility) {
            WelcomeNewFeatures.entries(in: log).count
        }.value
        UserDefaults.standard.set(count, forKey: Self.sinceKey)
        found = nil
    }

    /// "Got it": hides the line until more features are added.
    func dismiss() {
        found = nil
        Task { await noteNow() }
    }

    /// Looks for new entries again, off the main thread. Called when you arrive home, when the app
    /// starts and each time the menu bar panel opens.
    func refresh() {
        let defaults = UserDefaults.standard
        guard isOn,
              defaults.object(forKey: Self.sinceKey) != nil,
              let folder = SelfUpdate.shared.folder,
              let log = WelcomeNewFeatures.logURL else {
            if found != nil { found = nil }
            return
        }
        guard !looking else { return }
        looking = true
        let before = defaults.integer(forKey: Self.sinceKey)
        let built = WaitingToBuild.appBuilt
        Task {
            let result = await Task.detached(priority: .utility) { () -> WelcomeNewFeatures.Found? in
                let all = WelcomeNewFeatures.entries(in: log)
                // A shorter log than before (edited by hand) can't be compared, so say nothing.
                guard before >= 0, all.count > before else { return nil }
                let new = Array(all[before...].reversed())
                let installed = WaitingToBuild.scan(folder, since: built) == nil
                return WelcomeNewFeatures.Found(entries: new, installed: installed)
            }.value
            looking = false
            let shown = isOn ? result : nil
            if shown != found { found = shown }
        }
    }

    /// "installed", or why it isn't yet (the same words as the welcome's line).
    static func status(_ found: WelcomeNewFeatures.Found, updates: SelfUpdate) -> String {
        if found.installed { return "installed" }
        switch updates.status {
        case .building: return "installing now"
        case .restarting: return "built, restarting soon"
        case .failed: return "didn't build yet"
        default: return updates.isOn ? "installing in a moment" : "waiting to build"
        }
    }
}

/// The line in the menu bar panel (MenuBarView, under the "waiting to build" line). Shows nothing
/// unless switched on, you're home, and something was added since you last tapped out.
struct MenuBarNewFeaturesRow: View {
    @ObservedObject private var model = MenuBarNewFeatures.shared
    @ObservedObject private var updates = SelfUpdate.shared
    @ObservedObject private var tapIn = TapIn.shared
    @State private var open = false

    /// How many headlines the panel lists before "and n more".
    private let shown = 5

    var body: some View {
        if model.isOn, tapIn.state == .home, let found = model.found, !found.entries.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.accent)
                    Text(headline(found))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button(open ? "Hide" : "What's new") {
                        withAnimation(.easeOut(duration: 0.15)) { open.toggle() }
                    }
                    .buttonStyle(.link)
                    .help("The headlines of what was added while you were out, from FEATURES-LOG.md.")
                    Button {
                        open = false
                        model.dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .help("Got it: hides this line until new features are added again.")
                    .accessibilityLabel("Got it")
                }
                if open {
                    list(found)
                        .transition(.opacity)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func headline(_ found: WelcomeNewFeatures.Found) -> String {
        let count = found.entries.count
        let what = count == 1 ? "1 new feature" : "\(count) new features"
        return "\(what) since you left \u{00B7} \(MenuBarNewFeatures.status(found, updates: updates))"
    }

    /// Newest first, at most five, each with where to find it, and "Open the full log".
    private func list(_ found: WelcomeNewFeatures.Found) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(found.entries.prefix(shown)) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "sparkle")
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.headline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let place = entry.place {
                            Text(place)
                                .lineLimit(2)
                        }
                        // "Turn It On" for features that start off (Services/Launcher/WhatsNewListTurnOn.swift).
                        WhatsNewListTurnOnButton(entry: entry, offersGoThere: true)
                    }
                }
            }
            HStack {
                if found.entries.count > shown {
                    Text("and \(found.entries.count - shown) more")
                }
                Spacer()
                if let log = WelcomeNewFeatures.logURL {
                    Button("Open the full log") { NSWorkspace.shared.open(log) }
                        .buttonStyle(.link)
                        .help("Opens FEATURES-LOG.md from the project folder.")
                }
            }
        }
        .padding(.leading, 22)
    }
}

// MARK: - Settings

/// The checkbox, in Settings, General, "Menu bar panel", under the "waiting to build" one.
struct MenuBarNewFeaturesSettings: View {
    @ObservedObject private var model = MenuBarNewFeatures.shared

    var body: some View {
        Toggle("A line in the panel when new features were added while you were out, with \u{201C}What's new\u{201D}", isOn: $model.isOn)
            .help("Back home, the menu bar panel says how many features were added to Life Dashboard while you were out and whether they're installed yet. \u{201C}What's new\u{201D} lists their headlines from FEATURES-LOG.md; \u{2715} hides the line. Starts counting the next time you tap out.")
    }
}
