import SwiftUI
import AppKit

// MARK: - "Build Now" in the ⌘K box

/// "Build Now" in the ⌘K box (daily feature, 12 Dec; the next step on from the "waiting to build" line
/// at the top of Settings and the note in the menu bar). When new code in the project folder hasn't been
/// built and installed yet, typing "build" or "update" in the search box offers one row:
/// "Build Now", with the same note as the others ("12 files, latest 11:00"). Return builds and installs
/// it straight away, exactly like Settings, Updates, "Update now". ⌘↩ opens Settings, Updates instead.
///
/// While it's building, restarting, or the last try didn't build, the row says so and Return opens
/// Settings, Updates (for the progress or the errors) rather than starting again.
///
/// It uses the same count as the Settings line (WaitingToBuild.scan: file dates in LifeDashboard/ and
/// project.pbxproj newer than this copy of the app). The box asks for its rows on every key press, so the
/// count is kept here and looked at again off the main thread: once a minute while switched on, and
/// whenever the box asks and the last look is over 15 seconds old. It reads file dates and
/// .buildlogs/update.log only: stores nothing beyond its own checkbox and sends nothing anywhere.
/// The row isn't offered while Tap In is Away (the update never builds then, and the search box
/// refuses anyway). The lock, the password, the face check, the tokens, the alerts and the phone check
/// are untouched.
///
/// Off at first. Mac-only setting in UserDefaults: palette.buildNow (Settings, Search,
/// "Updates from the search box").
@MainActor
final class BuildNowPalette: ObservableObject {
    static let shared = BuildNowPalette()
    nonisolated static let key = "palette.buildNow"

    /// The row (off at first).
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.key)
            if isOn { refresh(force: true) } else { pending = nil }
        }
    }
    /// What's waiting, or nil when everything is installed (or this is off).
    @Published private(set) var pending: WaitingToBuild.Pending?

    private var lastLook = Date.distantPast
    private var looking = false
    private var timer: Timer?

    private init() {
        UserDefaults.standard.register(defaults: [Self.key: false])
        isOn = UserDefaults.standard.bool(forKey: Self.key)
        let ticker = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in BuildNowPalette.shared.refresh(force: true) }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        refresh(force: true)
    }

    /// Looks again, off the main thread (a walk over the source folder's file dates). Without `force`
    /// it only looks when the last look is more than 15 seconds old.
    func refresh(force: Bool = false) {
        guard isOn, let folder = SelfUpdate.shared.folder else {
            if pending != nil { pending = nil }
            return
        }
        guard !looking, force || Date().timeIntervalSince(lastLook) > 15 else { return }
        looking = true
        let built = WaitingToBuild.appBuilt
        Task {
            let found = await Task.detached(priority: .utility) {
                WaitingToBuild.scan(folder, since: built)
            }.value
            looking = false
            lastLook = Date()
            let shown = isOn ? found : nil
            if shown != pending { pending = shown }
        }
    }

    // MARK: The row

    private static let words = "build builds building update updates updating install installs new code waiting queued rebuild restart now features version"

    /// The one row, when it's switched on, Tap In isn't Away and something is waiting to build
    /// (or is building, restarting or didn't build).
    static func paletteCommands() -> [PaletteCommand] {
        let model = shared
        guard model.isOn else { return [] }
        // Asked on every key press: kick off a fresh look in the background if the last one is old.
        // It changes the row on the next key press; the minute timer keeps it close anyway.
        Task { @MainActor in model.refresh() }
        guard TapIn.shared.state != .away else { return [] }

        let updates = SelfUpdate.shared
        let failed: Bool = { if case .failed = updates.status { return true }; return false }()
        let busy = updates.status == .building || updates.status == .restarting
        guard let pending = model.pending else {
            // Nothing waiting. Still say so while a build is under way, so "build" doesn't look broken.
            guard busy else { return [] }
            return [statusRow(building: updates.status == .building)]
        }

        let note = MenuBarWaitingToBuild.summary(pending)
        let details = PaletteAction(title: "Open Settings, Updates", symbol: "gearshape") { openUpdates() }

        if busy {
            return [statusRow(building: updates.status == .building, note: note)]
        }
        if failed {
            return [PaletteCommand(id: "update.buildNow", title: "New Code Didn't Build",
                                   subtitle: "\(note). The last try didn't build, so this copy keeps running. Return shows why",
                                   symbol: "exclamationmark.triangle.fill", group: "Actions", keywords: words,
                                   accessory: "Update", verb: "Show Why") { openUpdates() }]
        }
        let last = "last installed \(WaitingToBuild.short(pending.installed ?? WaitingToBuild.appBuilt))"
        return [PaletteCommand(id: "update.buildNow", title: "Build Now",
                               subtitle: "New code waiting to build \u{00B7} \(note) (\(last))",
                               symbol: "hammer.fill", group: "Actions", keywords: words,
                               accessory: "Update", verb: "Build and Install", actions: [details]) {
            guard TapIn.shared.state != .away else { return }
            SelfUpdate.shared.updateNow()
            LauncherHUD.show("Building new code", symbol: "hammer.fill")
        }]
    }

    /// "Building new code" or "Built, restarting soon": Return opens Settings, Updates to watch it.
    private static func statusRow(building: Bool, note: String? = nil) -> PaletteCommand {
        let title = building ? "Building New Code" : "Built, Restarting Soon"
        var subtitle = building ? "Building it now, this takes a minute or two"
                                : "Restarting once you've left the keyboard for a moment"
        if let note { subtitle = "\(note). " + subtitle }
        return PaletteCommand(id: "update.buildNow", title: title, subtitle: subtitle,
                              symbol: building ? "hammer" : "arrow.clockwise", group: "Actions",
                              keywords: words, accessory: "Update", verb: "Show Progress") { openUpdates() }
    }

    /// Settings, Updates in the main window (the same place the menu bar line goes).
    static func openUpdates() {
        UserDefaults.standard.set(SettingsPane.Section.updates.rawValue, forKey: "settingsPane.section")
        Router.shared.pane = .settings
        TapIn.openMainWindow()
    }
}

// MARK: - Settings

/// The switch, in Settings, Search, "Updates from the search box".
struct BuildNowPaletteSettings: View {
    @ObservedObject private var model = BuildNowPalette.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Type \u{201C}build\u{201D} or \u{201C}update\u{201D} for \u{201C}Build Now\u{201D} when new code is waiting", isOn: $model.isOn)
                .help("One row with the same note as the \u{201C}waiting to build\u{201D} line: how many files changed since the last install. Return builds and installs it now, the same as \u{201C}Update now\u{201D} in Settings, Updates. Only reads file dates in the project folder.")
            if model.isOn {
                Text(model.pending.map { "Now: \(MenuBarWaitingToBuild.summary($0)) waiting. ⌘↩ on the row opens Settings, Updates. Never while Away." }
                     ?? "Now: nothing waiting, everything is installed, so the row stays hidden. Never while Away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}
