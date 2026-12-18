import SwiftUI
import AppKit

// MARK: - "Waiting to build" in the menu bar

/// The "waiting to build" note in the menu bar (daily feature, 12 Dec; the next step on from the
/// "waiting to build" line at the top of Settings, Services/WaitingToBuildLine.swift). When new code
/// in the project folder hasn't been built and installed yet, a small dot sits beside the menu bar icon
/// and the panel gets one quiet line: "New code waiting to build · 12 files, latest 11:00", with
/// "Build Now" while you're home. Clicking the line opens Settings, Updates. So features added while
/// you're out show without opening Settings.
///
/// It uses the same count as the Settings line (WaitingToBuild.scan: file dates in LifeDashboard/ and
/// project.pbxproj newer than this copy of the app). It looks once a minute and each time the panel
/// opens, only while switched on. It reads file dates and .buildlogs/update.log only: stores nothing
/// beyond its own checkbox, sends nothing anywhere and never builds by itself ("Build Now" is the same
/// as Settings, Updates, "Update now", which still won't build while Away). Tap In is untouched.
///
/// Off at first. Mac-only setting in UserDefaults: menuBar.waitingToBuild (Settings, General,
/// "Menu bar panel"). Independent of the Settings line's own checkbox.
@MainActor
final class MenuBarWaitingToBuild: ObservableObject {
    static let shared = MenuBarWaitingToBuild()
    static let key = "menuBar.waitingToBuild"

    /// The dot and the panel line (off at first).
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.key)
            refresh()
        }
    }
    /// What's waiting, or nil when everything is installed (or this is off).
    @Published private(set) var pending: WaitingToBuild.Pending?

    private var timer: Timer?
    private var looking = false

    private init() {
        UserDefaults.standard.register(defaults: [Self.key: false])
        isOn = UserDefaults.standard.bool(forKey: Self.key)
        let ticker = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in MenuBarWaitingToBuild.shared.refresh() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        refresh()
    }

    /// Looks again, off the main thread (a walk over the source folder's file dates).
    func refresh() {
        guard isOn, let folder = SelfUpdate.shared.folder else {
            if pending != nil { pending = nil }
            return
        }
        guard !looking else { return }
        looking = true
        let built = WaitingToBuild.appBuilt
        Task {
            let found = await Task.detached(priority: .utility) {
                WaitingToBuild.scan(folder, since: built)
            }.value
            looking = false
            let shown = isOn ? found : nil
            if shown != pending { pending = shown }
        }
    }

    /// "12 files, latest 11:00".
    static func summary(_ p: WaitingToBuild.Pending) -> String {
        let files = p.files == 1 ? "1 file" : "\(p.files) files"
        return "\(files), latest \(WaitingToBuild.short(p.newest))"
    }
}

/// The small dot beside the menu bar icon (in MenuBarLabel). Shows nothing unless switched on and
/// something is waiting; steps aside with the icon while a focus block or "Leave in…" has the menu bar.
struct MenuBarWaitingToBuildDot: View {
    @ObservedObject private var model = MenuBarWaitingToBuild.shared

    var body: some View {
        if model.isOn, let pending = model.pending {
            Text("\u{2022}")
                .accessibilityLabel("New code waiting to build, \(MenuBarWaitingToBuild.summary(pending))")
        }
    }
}

/// The one line in the menu bar panel (MenuBarView, just above the mail and texts row).
struct MenuBarWaitingToBuildRow: View {
    /// Opens Settings, Updates in the main window.
    var openUpdates: () -> Void

    @ObservedObject private var model = MenuBarWaitingToBuild.shared
    @ObservedObject private var updates = SelfUpdate.shared
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        if model.isOn, let pending = model.pending {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                Button {
                    openUpdates()
                } label: {
                    Text("\(headline) \u{00B7} \(MenuBarWaitingToBuild.summary(pending))")
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .buttonStyle(.plain)
                .help("\(detail(pending)) Click for Settings, Updates.")
                Spacer(minLength: 4)
                if updates.status == .building {
                    ProgressView().controlSize(.mini)
                } else if tapIn.state == .home, updates.status != .restarting, !failed {
                    Button("Build Now") { updates.updateNow() }
                        .buttonStyle(.link)
                        .help("Builds and installs the waiting code now, the same as \u{201C}Update now\u{201D} in Settings, Updates.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
    }

    private var failed: Bool {
        if case .failed = updates.status { return true }
        return false
    }

    private var tint: Color { failed ? Theme.warn : Theme.ember }

    private var headline: String {
        switch updates.status {
        case .building: return "Building new code"
        case .restarting: return "Built, restarting soon"
        case .failed: return "New code didn't build"
        default: return "New code waiting to build"
        }
    }

    private func detail(_ p: WaitingToBuild.Pending) -> String {
        let installed = "Last installed \(WaitingToBuild.short(p.installed ?? WaitingToBuild.appBuilt))."
        let next: String
        switch updates.status {
        case .building: next = "Building it now."
        case .restarting: next = "Restarting once you've left the keyboard for a moment."
        case .failed: next = "The last try didn't build, so this copy keeps running."
        case .noFolder: next = "Can't find the project folder."
        default:
            if !updates.isOn {
                next = "Rebuilding by itself is switched off."
            } else if tapIn.state != .home {
                next = "It builds by itself once you're home."
            } else {
                next = "It builds by itself once the code has been left alone for a moment."
            }
        }
        return "\(installed) \(next)"
    }
}

// MARK: - Settings

/// The checkbox, in Settings, General, "Menu bar panel".
struct MenuBarWaitingToBuildSettings: View {
    @ObservedObject private var model = MenuBarWaitingToBuild.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("A dot by the menu bar icon and a line in the panel when new code is waiting to build", isOn: $model.isOn)
                .help("The same note as the \u{201C}waiting to build\u{201D} line at the top of Settings: how many files changed since the last install, with \u{201C}Build Now\u{201D} while you're home. Only reads file dates in the project folder.")
            if model.isOn {
                Text(model.pending.map { "Now: \(MenuBarWaitingToBuild.summary($0)) waiting." } ?? "Now: nothing waiting, everything is installed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
        }
    }
}
