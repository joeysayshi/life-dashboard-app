import SwiftUI
import CoreGraphics

/// Keeps Life Dashboard in step with its own code.
///
/// Every 20 seconds it looks at the project folder. When a source file is newer than the app
/// that's running, and nothing has changed for 45 seconds (so it doesn't build halfway through
/// an edit), it runs "Update Life Dashboard.sh" from that folder. The script builds with
/// Xcode's command-line tools and installs the new app over this one. Once you've left the
/// keyboard alone for a moment, the new copy opens and this one quits.
/// Nothing is rebuilt while Tap In's Away mode is on.
@MainActor
final class SelfUpdate: ObservableObject {
    static let shared = SelfUpdate()

    enum Status: Equatable {
        case idle
        case noFolder
        case waiting
        case building
        case restarting
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var errors: [String] = []
    @Published private(set) var lastUpdate: Date?

    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: K.on)
            if isOn { start() } else { stop() }
        }
    }

    /// The project folder. Empty means look in the usual places.
    @Published var folderPath: String {
        didSet {
            UserDefaults.standard.set(folderPath, forKey: K.folder)
            failedSource = nil
        }
    }

    private enum K {
        static let on = "selfUpdate.on"
        static let folder = "selfUpdate.folder"
        static let lastUpdate = "selfUpdate.lastUpdate"
    }

    private var loop: Task<Void, Never>?
    /// The newest source change a build has already failed on; not tried again until something changes.
    private var failedSource: Date?
    private var forced = false

    static let scriptName = "Update Life Dashboard.sh"

    private init() {
        let d = UserDefaults.standard
        isOn = d.object(forKey: K.on) as? Bool ?? true
        folderPath = d.string(forKey: K.folder) ?? ""
        let last = d.double(forKey: K.lastUpdate)
        lastUpdate = last > 0 ? Date(timeIntervalSince1970: last) : nil
    }

    func start() {
        guard isOn, loop == nil else { return }
        loop = Task { @MainActor in
            // A short pause after launch, so a fresh copy settles first.
            try? await Task.sleep(for: .seconds(15))
            while !Task.isCancelled {
                await SelfUpdate.shared.check()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if status != .building && status != .restarting { status = .idle }
    }

    /// From Settings: build now, without waiting.
    func updateNow() {
        forced = true
        failedSource = nil
        Task { await check() }
    }

    // MARK: Looking for changes

    /// The project folder, if one can be found: the one chosen in Settings, or the usual places.
    var folder: URL? {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        var candidates: [URL] = []
        if !folderPath.isEmpty { candidates.append(URL(fileURLWithPath: folderPath)) }
        for name in ["Downloads/FINAL Life Dashboard", "Downloads/LifeDashboard", "Desktop/LifeDashboard",
                     "Documents/LifeDashboard", "Desktop/FINAL Life Dashboard", "Documents/FINAL Life Dashboard"] {
            candidates.append(home.appendingPathComponent(name))
        }
        return candidates.first { url in
            manager.fileExists(atPath: url.appendingPathComponent("LifeDashboard.xcodeproj").path)
                && manager.fileExists(atPath: url.appendingPathComponent(SelfUpdate.scriptName).path)
        }
    }

    /// When this copy of the app was built.
    private var appBuilt: Date {
        let url = Bundle.main.executableURL ?? Bundle.main.bundleURL
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// The newest change to the app's code or project file.
    nonisolated static func newestChange(in folder: URL) -> Date {
        let manager = FileManager.default
        var newest = Date.distantPast
        let project = folder.appendingPathComponent("LifeDashboard.xcodeproj/project.pbxproj")
        if let date = try? project.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            newest = date
        }
        let source = folder.appendingPathComponent("LifeDashboard", isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        if let walker = manager.enumerator(at: source, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let date = values.contentModificationDate else { continue }
                if date > newest { newest = date }
            }
        }
        return newest
    }

    private func check() async {
        guard status != .building, status != .restarting else { return }
        guard isOn || forced else { return }
        guard let folder else {
            status = .noFolder
            forced = false
            return
        }
        // Never while you're away: the lock must stay up.
        guard TapIn.shared.state == .home else { return }

        let newest = await Task.detached(priority: .utility) { SelfUpdate.newestChange(in: folder) }.value
        if !forced {
            guard newest > appBuilt else {
                if case .failed = status {} else { status = .idle }
                return
            }
            if let failedSource, newest <= failedSource { return }
            // Wait until the code has been left alone for 45 seconds.
            guard Date().timeIntervalSince(newest) > 45 else {
                status = .waiting
                return
            }
        }
        forced = false
        await build(folder, newest: newest)
    }

    // MARK: Building

    private func build(_ folder: URL, newest: Date) async {
        status = .building
        errors = []
        let script = folder.appendingPathComponent(SelfUpdate.scriptName).path
        let result = await Shell.run("/bin/bash", [script, Bundle.main.bundleURL.path], timeout: 1200)
        if result.ok {
            failedSource = nil
            let now = Date()
            lastUpdate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: K.lastUpdate)
            status = .restarting
            await restartWhenIdle()
        } else {
            failedSource = newest
            let file = folder.appendingPathComponent(".buildlogs/update-errors.txt")
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            errors = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            status = .failed(errors.isEmpty ? "The build didn't finish." : "The new code didn't build, so this copy keeps running.")
        }
    }

    /// Waits until nobody has touched the keyboard or mouse for 20 seconds (at most ten
    /// minutes), then opens the new copy. The new copy closes this one as it starts.
    private func restartWhenIdle() async {
        let started = Date()
        while Date().timeIntervalSince(started) < 600 {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            if idle >= 20 || TapIn.shared.state == .away { break }
            try? await Task.sleep(for: .seconds(5))
        }
        guard TapIn.shared.state == .home else {
            // Went away while waiting: the new copy opens next time you're back and it checks.
            status = .idle
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                Task { @MainActor in
                    SelfUpdate.shared.status = .failed("Built, but couldn't open the new copy: \(error.localizedDescription)")
                }
            }
        }
    }

    var statusText: String {
        switch status {
        case .idle: return "Up to date."
        case .noFolder: return "Can't find the project folder. Choose it below."
        case .waiting: return "New code found. Building once it's been left alone for a moment."
        case .building: return "Building the new version… this takes a minute or two."
        case .restarting: return "Built. Restarting once you've left the keyboard for a moment."
        case .failed(let message): return message
        }
    }
}

// MARK: - Settings

struct UpdateSettings: View {
    @ObservedObject private var updates = SelfUpdate.shared

    var body: some View {
        Form {
            Section("Keep Life Dashboard up to date") {
                Toggle("Rebuild and restart by itself when its code changes", isOn: $updates.isOn)
                // The "waiting to build" line at the top of Settings (Services/WaitingToBuildLine.swift).
                WaitingToBuildSettings()
                Text("When the code in the project folder changes, Life Dashboard rebuilds itself in the background and restarts once you've left the keyboard alone. You don't need to open Xcode, but it does need to be installed. It never restarts while Tap In's Away mode is on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Status") {
                HStack {
                    if updates.status == .building {
                        ProgressView().controlSize(.small)
                    }
                    Text(updates.statusText)
                }
                if let last = updates.lastUpdate {
                    LabeledContent("Last updated", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                if !updates.errors.isEmpty {
                    ScrollView {
                        Text(updates.errors.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)
                }
                Button("Update now") { updates.updateNow() }
                    .disabled(updates.status == .building || updates.status == .restarting)
            }
            PhoneUpdateSection()
            Section("Project folder") {
                Text(updates.folder?.path ?? "Not found")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("Choose…") { choose() }
                    if !updates.folderPath.isEmpty {
                        Button("Look in the usual places") { updates.folderPath = "" }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the Life Dashboard project folder (the one with LifeDashboard.xcodeproj in it)."
        if panel.runModal() == .OK, let url = panel.url {
            updates.folderPath = url.path
        }
    }
}
