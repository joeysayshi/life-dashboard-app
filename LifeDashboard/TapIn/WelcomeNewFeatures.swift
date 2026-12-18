import SwiftUI
import AppKit
import Combine

// MARK: - "New features since you left" on the welcome screen

/// A quiet line on the welcome screen, under "You were out for…": how many new features were added
/// to Life Dashboard while you were out (the daily task often adds them while Tap In is Away), with a
/// "What's new" link that opens their headlines from FEATURES-LOG.md (daily feature, 12 Dec).
///
/// How it knows: when you tap out it counts the entries in FEATURES-LOG.md in the project folder and
/// remembers that number. When the welcome shows after you were out, it counts again; any entries
/// past the remembered number are new. It also says whether they're already installed or still
/// waiting to build (Life Dashboard only rebuilds itself while you're home, Services/SelfUpdate.swift).
///
/// Only reads FEATURES-LOG.md and file dates in the project folder. Stores one number and its own
/// checkbox, sends nothing anywhere, never starts a build. Tap In's lock, checks and alerts are untouched;
/// it only listens for Tap In's home/away state.
///
/// Off at first. Mac-only settings in UserDefaults: welcome.newFeatures (the checkbox, on the Tap In
/// screen, "Customise the welcome screen", "Under the greeting") and welcome.newFeatures.atLeave
/// (the entry count when you last tapped out).
@MainActor
final class WelcomeNewFeatures: ObservableObject {
    static let shared = WelcomeNewFeatures()
    nonisolated static let key = "welcome.newFeatures"
    nonisolated static let atLeaveKey = "welcome.newFeatures.atLeave"

    /// One FEATURES-LOG.md entry: its headline and, if it has one, the start of its "Where:" line.
    struct Entry: Identifiable, Equatable, Sendable {
        let id: Int
        let headline: String
        let place: String?
    }

    /// What the welcome shows: the new entries (newest first) and whether they're installed yet.
    struct Found: Equatable, Sendable {
        let entries: [Entry]
        let installed: Bool
    }

    @Published private(set) var found: Found?

    var isOn: Bool { UserDefaults.standard.bool(forKey: WelcomeNewFeatures.key) }

    private var watching: AnyCancellable?

    private init() {
        // Counts the log the moment you tap out. dropFirst: the state Tap In starts in isn't a change.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                guard state == .away else { return }
                Task { @MainActor in await self?.noteLeaving() }
            }
    }

    /// Remembers how many entries FEATURES-LOG.md has right now (only while the checkbox is on).
    func noteLeaving() async {
        guard isOn, let log = WelcomeNewFeatures.logURL else { return }
        let count = await Task.detached(priority: .utility) {
            WelcomeNewFeatures.entries(in: log).count
        }.value
        UserDefaults.standard.set(count, forKey: WelcomeNewFeatures.atLeaveKey)
    }

    /// Works out what's new since you tapped out. Called when the welcome shows after being Away.
    func prepare() async {
        found = nil
        let defaults = UserDefaults.standard
        guard isOn,
              defaults.object(forKey: WelcomeNewFeatures.atLeaveKey) != nil,
              let folder = SelfUpdate.shared.folder,
              let log = WelcomeNewFeatures.logURL else { return }
        let before = defaults.integer(forKey: WelcomeNewFeatures.atLeaveKey)
        let built = WaitingToBuild.appBuilt
        let result = await Task.detached(priority: .userInitiated) { () -> Found? in
            let all = WelcomeNewFeatures.entries(in: log)
            // A shorter log than before (edited by hand) can't be compared, so say nothing.
            guard before >= 0, all.count > before else { return nil }
            let new = Array(all[before...].reversed())
            let installed = WaitingToBuild.scan(folder, since: built) == nil
            return Found(entries: new, installed: installed)
        }.value
        found = result
    }

    /// FEATURES-LOG.md in the project folder Life Dashboard updates itself from.
    static var logURL: URL? {
        SelfUpdate.shared.folder?.appendingPathComponent("FEATURES-LOG.md")
    }

    /// Every entry in the log, oldest first. An entry is a line starting with "- " (not indented);
    /// its headline is the text before the first " (" or ": ", and its place comes from the
    /// indented "  - Where:" line under it.
    nonisolated static func entries(in log: URL) -> [Entry] {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return [] }
        var result: [Entry] = []
        var headline: String?
        var place: String?

        func finish() {
            if let headline {
                result.append(Entry(id: result.count, headline: headline, place: place))
            }
            headline = nil
            place = nil
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("- ") {
                finish()
                headline = Self.headline(of: String(line.dropFirst(2)))
            } else if line.hasPrefix("#") {
                finish()
            } else if headline != nil, place == nil {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("- Where:") {
                    place = Self.clip(String(trimmed.dropFirst("- Where:".count)).trimmingCharacters(in: .whitespaces), to: 170)
                }
            }
        }
        finish()
        return result
    }

    /// "“Build Now” in the ⌘K box (daily feature…): when…" becomes "“Build Now” in the ⌘K box".
    nonisolated static func headline(of text: String) -> String {
        var cut = text.endIndex
        for marker in [" (", ": "] {
            if let range = text.range(of: marker), range.lowerBound < cut { cut = range.lowerBound }
        }
        let short = String(text[..<cut]).trimmingCharacters(in: .whitespaces)
        return clip(short.isEmpty ? text : short, to: 110)
    }

    nonisolated static func clip(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        return String(text.prefix(length - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}

/// The line itself, in the welcome's header under "You were out for…" (TapIn/WelcomeView.swift).
/// Shows nothing unless its checkbox is on, you were out, and something new was added meanwhile.
struct WelcomeNewFeaturesLine: View {
    let awayFor: TimeInterval?

    @AppStorage(WelcomeNewFeatures.key) private var isOn = false
    @ObservedObject private var model = WelcomeNewFeatures.shared
    @ObservedObject private var updates = SelfUpdate.shared
    @State private var showing = false

    var body: some View {
        Group {
            if isOn, let found = model.found, !found.entries.isEmpty {
                HStack(spacing: 8) {
                    Label(headline(found), systemImage: "sparkles")
                        .foregroundStyle(.tertiary)
                    Button("What's new") { showing.toggle() }
                        .buttonStyle(.link)
                        .help("The headlines of what was added while you were out, from FEATURES-LOG.md.")
                        .popover(isPresented: $showing, arrowEdge: .bottom) {
                            WelcomeNewFeaturesList(found: found, status: status(found))
                        }
                }
                .font(.callout)
                .transition(.opacity)
            }
        }
        .task(id: awayFor) {
            guard isOn, let awayFor, awayFor >= 60 else { return }
            await model.prepare()
        }
    }

    private func headline(_ found: WelcomeNewFeatures.Found) -> String {
        let count = found.entries.count
        let what = count == 1 ? "1 new feature" : "\(count) new features"
        return "\(what) since you left \u{00B7} \(status(found))"
    }

    /// "installed", or why it isn't yet.
    private func status(_ found: WelcomeNewFeatures.Found) -> String {
        if found.installed { return "installed" }
        switch updates.status {
        case .building: return "installing now"
        case .restarting: return "built, restarting soon"
        case .failed: return "didn't build yet"
        default: return updates.isOn ? "installing in a moment" : "waiting to build"
        }
    }
}

/// The "What's new" popover: newest first, at most ten, with where to find each one.
private struct WelcomeNewFeaturesList: View {
    let found: WelcomeNewFeatures.Found
    let status: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What's new")
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(found.entries.prefix(10)) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "sparkle")
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.headline)
                                    .font(.callout.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let place = entry.place {
                                    Text(place)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                // "Turn It On" for features that start off (Services/Launcher/WhatsNewListTurnOn.swift).
                                WhatsNewListTurnOnButton(entry: entry)
                            }
                        }
                    }
                    if found.entries.count > 10 {
                        Text("and \(found.entries.count - 10) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 340)
            if let log = WelcomeNewFeatures.logURL {
                Button("Open the full log") { NSWorkspace.shared.open(log) }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("Opens FEATURES-LOG.md from the project folder.")
            }
        }
        .padding(16)
        .frame(width: 400)
    }

    private var subtitle: String {
        let count = found.entries.count
        return (count == 1 ? "1 feature" : "\(count) features") + " added while you were out, \(status)."
    }
}

// MARK: - Settings

/// The checkbox, on the Tap In screen, "Customise the welcome screen", "Under the greeting",
/// under "While you were out".
struct WelcomeNewFeaturesSettings: View {
    @AppStorage(WelcomeNewFeatures.key) private var isOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("New features added while you were out, with \u{201C}What's new\u{201D}", systemImage: "sparkles")
        }
        .help("When Life Dashboard got new features while you were out, the welcome says how many and whether they're installed yet. \u{201C}What's new\u{201D} lists their headlines from FEATURES-LOG.md. Starts counting the next time you tap out.")
        .onChange(of: isOn) { _, on in
            // Switched on: start counting from what's in the log now (tapping out counts again).
            if on {
                Task { await WelcomeNewFeatures.shared.noteLeaving() }
            }
        }
    }
}
