import SwiftUI
import AppKit

// MARK: - "Waiting to build" line at the top of Settings

/// A quiet line at the top of Settings that says when new code has changed in the project folder
/// but hasn't been built and installed yet (daily feature, 12 Dec; the top idea on the list that this
/// task can reach). Life Dashboard only rebuilds itself while Tap In is home (Services/SelfUpdate.swift),
/// so features added while you're out pile up; this makes it clear they're queued, how many files
/// are waiting, and when the last install was.
///
/// It only looks at file dates in the project folder and at .buildlogs/update.log. It reads nothing
/// else, stores nothing beyond its own checkbox, sends nothing anywhere and never starts a build by
/// itself ("Build now" is the same as Settings, Updates, "Update now", which still won't build while Away).
///
/// Off at first. Mac-only setting in UserDefaults: settings.waitingToBuildLine (Settings, Updates,
/// "Keep Life Dashboard up to date").
@MainActor
final class WaitingToBuild: ObservableObject {
    static let shared = WaitingToBuild()
    nonisolated static let key = "settings.waitingToBuildLine"

    /// What's waiting: how many files changed since this copy was built, the newest change,
    /// and the last install time from update.log (nil if it couldn't be read).
    struct Pending: Equatable, Sendable {
        let files: Int
        let newest: Date
        let installed: Date?
    }

    @Published private(set) var pending: Pending?

    var isOn: Bool { UserDefaults.standard.bool(forKey: WaitingToBuild.key) }

    private init() {}

    /// Looks every 20 seconds while Settings is showing (called from SettingsPane's .task).
    func watch() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(20))
        }
    }

    /// Looks once, now.
    func look() async {
        guard isOn, let folder = SelfUpdate.shared.folder else {
            pending = nil
            return
        }
        let built = WaitingToBuild.appBuilt
        let found = await Task.detached(priority: .utility) {
            WaitingToBuild.scan(folder, since: built)
        }.value
        if found != pending { pending = found }
    }

    /// When the running copy of the app was built.
    static var appBuilt: Date {
        let url = Bundle.main.executableURL ?? Bundle.main.bundleURL
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Counts the source files (and the project file) changed since `built`. Nil when nothing has.
    nonisolated static func scan(_ folder: URL, since built: Date) -> Pending? {
        let manager = FileManager.default
        var files = 0
        var newest = Date.distantPast
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]

        let project = folder.appendingPathComponent("LifeDashboard.xcodeproj/project.pbxproj")
        if let date = try? project.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           date > built {
            files += 1
            newest = max(newest, date)
        }
        let source = folder.appendingPathComponent("LifeDashboard", isDirectory: true)
        if let walker = manager.enumerator(at: source, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let date = values.contentModificationDate,
                      date > built else { continue }
                files += 1
                newest = max(newest, date)
            }
        }
        guard files > 0 else { return nil }
        return Pending(files: files, newest: newest, installed: lastInstalled(in: folder))
    }

    /// The time on the last "Installed …" line of .buildlogs/update.log (written by the update script
    /// with `date`, for example "Installed Sat Dec 12 01:05:15 AEDT 2026").
    nonisolated static func lastInstalled(in folder: URL) -> Date? {
        let log = folder.appendingPathComponent(".buildlogs/update.log")
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        guard let line = text.split(separator: "\n").last(where: { $0.hasPrefix("Installed ") }) else { return nil }
        // `date` pads single-digit days with a second space; squeeze runs of spaces first.
        let stamp = line.dropFirst("Installed ".count)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        for format in ["EEE MMM d HH:mm:ss zzz yyyy", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: stamp) { return date }
        }
        // Some time zone names don't parse; drop the zone and read it as local time.
        var parts = stamp.split(separator: " ").map(String.init)
        if parts.count == 6 {
            parts.remove(at: 4)
            formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
            return formatter.date(from: parts.joined(separator: " "))
        }
        return nil
    }

    /// "11:00" today, "Fri 23:40" this week, otherwise "9 Dec, 23:40".
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 6 {
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}

/// The line itself, at the top of Settings (SettingsPane in Views/SettingsView.swift), between the
/// header and the section bar. Shows nothing unless its checkbox is on and something is waiting.
struct WaitingToBuildLine: View {
    /// Opens Settings, Updates (for the full status and any errors).
    var openUpdates: (() -> Void)?

    @AppStorage(WaitingToBuild.key) private var isOn = false
    @ObservedObject private var model = WaitingToBuild.shared
    @ObservedObject private var updates = SelfUpdate.shared
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        if isOn, let pending = model.pending {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolRenderingMode(.hierarchical)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(pending))
                        .font(.callout.weight(.medium))
                    Text(detail(pending))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if updates.status == .building {
                    ProgressView().controlSize(.small)
                } else if tapIn.state == .home, updates.status != .restarting {
                    Button("Build Now") { updates.updateNow() }
                        .buttonStyle(.link)
                        .font(.caption)
                        .help("Builds and installs the waiting code now, the same as \u{201C}Update now\u{201D} in Settings, Updates.")
                }
                if let openUpdates {
                    Button("Details") { openUpdates() }
                        .buttonStyle(.link)
                        .font(.caption)
                        .help("Opens Settings, Updates.")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 820, alignment: .leading)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 0.6))
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }

    private var failed: Bool {
        if case .failed = updates.status { return true }
        return false
    }

    private var symbol: String {
        if failed { return "exclamationmark.triangle" }
        if updates.status == .building || updates.status == .restarting { return "hammer" }
        return "clock.arrow.circlepath"
    }

    private var tint: Color { failed ? Theme.warn : Theme.ember }

    private func headline(_ p: WaitingToBuild.Pending) -> String {
        let files = p.files == 1 ? "1 file" : "\(p.files) files"
        return "New code is waiting to build (\(files) changed, latest \(WaitingToBuild.short(p.newest)))"
    }

    private func detail(_ p: WaitingToBuild.Pending) -> String {
        let installed = "Last installed \(WaitingToBuild.short(p.installed ?? WaitingToBuild.appBuilt))."
        let next: String
        switch updates.status {
        case .building: next = "Building it now\u{2026}"
        case .restarting: next = "Built. Restarting once you've left the keyboard for a moment."
        case .failed: next = "The last try didn't build, so this copy keeps running. Details has the errors."
        case .noFolder: next = "Can't find the project folder. Choose it in Settings, Updates."
        default:
            if !updates.isOn {
                next = "Rebuilding by itself is switched off in Settings, Updates."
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

/// The checkbox, in Settings, Updates, "Keep Life Dashboard up to date", under the rebuild switch.
struct WaitingToBuildSettings: View {
    @AppStorage(WaitingToBuild.key) private var isOn = false

    var body: some View {
        Toggle("A quiet \u{201C}waiting to build\u{201D} line at the top of Settings when new code hasn't been installed yet", isOn: $isOn)
            .help("Shows how many files have changed since the last install and when it'll build (for example, once you're home). Only reads file dates in the project folder.")
            .onChange(of: isOn) { _, _ in
                Task { await WaitingToBuild.shared.look() }
            }
    }
}
