import SwiftUI

/// Keeps the iPhone app up to date, the way SelfUpdate keeps the Mac app up to date.
///
/// Every 30 seconds it looks at the iPhone project (~/Applications/LifeDashboardPhone). When its
/// code has changed since the last install and has been left alone for 45 seconds, it runs
/// "Update iPhone App.sh" from that folder: Xcode's command-line tools build the app and
/// `devicectl` installs it on the iPhone paired with Xcode, over the network or a cable.
/// If the phone can't be reached (locked, away, asleep) it tries the install again every
/// 5 minutes. Nothing runs while Tap In is in Away mode or while the Mac app is rebuilding.
@MainActor
final class PhoneUpdate: ObservableObject {
    static let shared = PhoneUpdate()

    enum Status: Equatable {
        case idle
        case noFolder
        case waiting
        case building
        case waitingForPhone(String)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var errors: [String] = []
    @Published private(set) var lastInstall: Date?
    /// When the installed build's signature runs out. A free Apple account signs for 7 days,
    /// so this rebuilds and reinstalls by itself before then (see renewIfNeeded).
    @Published private(set) var signatureExpires: Date?

    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: K.on)
            if isOn { start() } else { stop() }
        }
    }

    private enum K {
        static let on = "phoneUpdate.on"
        static let installedSource = "phoneUpdate.installedSource"
        static let lastInstall = "phoneUpdate.lastInstall"
    }

    static let scriptName = "Update iPhone App.sh"

    private var loop: Task<Void, Never>?
    /// The newest code change that's been built and installed.
    private var installedSource: Date
    /// The newest change a build failed on; not tried again until something changes.
    private var failedSource: Date?
    /// Built, but the phone wasn't reachable: when to try installing again.
    private var retryInstallAt: Date?
    private var forced = false
    /// The last time a build was made just to renew the signature.
    private var lastRenewal = Date.distantPast

    private init() {
        let d = UserDefaults.standard
        isOn = d.object(forKey: K.on) as? Bool ?? true
        let installed = d.double(forKey: K.installedSource)
        installedSource = installed > 0 ? Date(timeIntervalSince1970: installed) : .distantPast
        let last = d.double(forKey: K.lastInstall)
        lastInstall = last > 0 ? Date(timeIntervalSince1970: last) : nil
    }

    func start() {
        guard isOn, loop == nil else { return }
        loop = Task { @MainActor in
            try? await Task.sleep(for: .seconds(40))
            while !Task.isCancelled {
                await PhoneUpdate.shared.check()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if status != .building { status = .idle }
    }

    func updateNow() {
        forced = true
        failedSource = nil
        Task { await check() }
    }

    /// The iPhone project folder, if it's where it usually is.
    var folder: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let custom = UserDefaults.standard.string(forKey: "phoneUpdate.folder") ?? ""
        let candidates = (custom.isEmpty ? [] : [URL(fileURLWithPath: custom)])
            + ["Applications/LifeDashboardPhone", "Downloads/LifeDashboardPhone", "Desktop/LifeDashboardPhone"]
                .map { home.appendingPathComponent($0) }
        return candidates.first { url in
            FileManager.default.fileExists(atPath: url.appendingPathComponent("LifeDashboardPhone.xcodeproj").path)
                && FileManager.default.fileExists(atPath: url.appendingPathComponent(PhoneUpdate.scriptName).path)
        }
    }

    nonisolated static func newestChange(in folder: URL) -> Date {
        var newest = Date.distantPast
        let project = folder.appendingPathComponent("LifeDashboardPhone.xcodeproj/project.pbxproj")
        if let date = try? project.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            newest = date
        }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        // The app's code, and the Share-menu extension's (FlickShare).
        for name in ["LifeDashboardPhone", "FlickShare"] {
            let source = folder.appendingPathComponent(name, isDirectory: true)
            guard let walker = FileManager.default.enumerator(at: source, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      let date = values.contentModificationDate else { continue }
                if date > newest { newest = date }
            }
        }
        return newest
    }

    private func check() async {
        guard status != .building else { return }
        guard isOn || forced else { return }
        guard TapIn.shared.state == .home else { return }
        // One build at a time: let the Mac app finish its own first.
        guard SelfUpdate.shared.status != .building else { return }
        guard let folder else {
            status = .noFolder
            forced = false
            return
        }
        let newest = await Task.detached(priority: .utility) { PhoneUpdate.newestChange(in: folder) }.value

        if !forced {
            if newest <= installedSource {
                // Nothing new: renew the signing before it runs out, so the app never stops opening.
                if retryInstallAt == nil, await renewIfNeeded(folder, newest: newest) { return }
                // Nothing new; maybe an install is still owed from a build the phone missed.
                if let retry = retryInstallAt {
                    if Date() >= retry { await run(folder, newest: newest, installOnly: true) }
                } else if case .failed = status {
                    // Keep showing why the last build failed.
                } else {
                    status = .idle
                }
                return
            }
            if let failedSource, newest <= failedSource { return }
            guard Date().timeIntervalSince(newest) > 45 else {
                status = .waiting
                return
            }
        }
        forced = false
        await run(folder, newest: newest, installOnly: false)
    }

    /// The expiry date in the built app's provisioning profile (its embedded plist).
    nonisolated static func profileExpiry(in folder: URL) -> Date? {
        let products = folder.appendingPathComponent("build/dd/Build/Products/Debug-iphoneos")
        guard let app = (try? FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: nil))?
                .first(where: { $0.pathExtension == "app" }),
              let data = try? Data(contentsOf: app.appendingPathComponent("embedded.mobileprovision")),
              let text = String(data: data, encoding: .isoLatin1),
              let key = text.range(of: "<key>ExpirationDate</key>"),
              let open = text.range(of: "<date>", range: key.upperBound..<text.endIndex),
              let close = text.range(of: "</date>", range: open.upperBound..<text.endIndex) else { return nil }
        return ISO8601DateFormatter().date(from: String(text[open.upperBound..<close.lowerBound]))
    }

    /// Rebuilds (which gets a fresh profile from Apple) and reinstalls when the signature has under
    /// two days left: every 6 hours until a fresh one arrives, every hour in the last 12 hours.
    /// Returns true if it ran a build.
    private func renewIfNeeded(_ folder: URL, newest: Date) async -> Bool {
        let expiry = await Task.detached(priority: .utility) { PhoneUpdate.profileExpiry(in: folder) }.value
        signatureExpires = expiry
        guard let expiry else { return false }
        let left = expiry.timeIntervalSinceNow
        guard left < 2 * 86_400 else { return false }
        let gap: TimeInterval = left < 12 * 3600 ? 3600 : 6 * 3600
        guard Date().timeIntervalSince(lastRenewal) > gap else { return false }
        lastRenewal = Date()
        await run(folder, newest: newest, installOnly: false)
        signatureExpires = PhoneUpdate.profileExpiry(in: folder)
        return true
    }

    private func run(_ folder: URL, newest: Date, installOnly: Bool) async {
        status = .building
        errors = []
        let script = folder.appendingPathComponent(PhoneUpdate.scriptName).path
        let result = await Shell.run("/bin/bash", installOnly ? [script, "install"] : [script], timeout: 1500)
        let errorFile = folder.appendingPathComponent(".buildlogs/phone-update-errors.txt")
        let text = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
        errors = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        switch result.status {
        case 0:
            installedSource = newest
            retryInstallAt = nil
            failedSource = nil
            let now = Date()
            lastInstall = now
            UserDefaults.standard.set(newest.timeIntervalSince1970, forKey: K.installedSource)
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: K.lastInstall)
            status = .idle
        case 2:
            // Built fine; the phone just wasn't there. The build counts, the install is owed.
            installedSource = newest
            UserDefaults.standard.set(newest.timeIntervalSince1970, forKey: K.installedSource)
            retryInstallAt = Date().addingTimeInterval(300)
            status = .waitingForPhone(errors.first ?? "Couldn't reach the iPhone. Trying again in 5 minutes.")
        default:
            failedSource = newest
            status = .failed(errors.isEmpty ? "The iPhone app didn't build." : "The new iPhone code didn't build, so the phone keeps the last version.")
        }
    }

    var statusText: String {
        switch status {
        case .idle: return lastInstall == nil ? "Waiting for the first change." : "The iPhone has the latest version."
        case .noFolder: return "Can't find the iPhone project (~/Applications/LifeDashboardPhone with \(PhoneUpdate.scriptName) in it)."
        case .waiting: return "New iPhone code found. Building once it's been left alone for a moment."
        case .building: return "Building and installing on the iPhone… this takes a minute or two."
        case .waitingForPhone(let message): return message
        case .failed(let message): return message
        }
    }
}

/// The iPhone half of Settings, Updates.
struct PhoneUpdateSection: View {
    @ObservedObject private var updates = PhoneUpdate.shared

    var body: some View {
        Section("Keep the iPhone app up to date") {
            Toggle("Build and install on the iPhone when its code changes", isOn: $updates.isOn)
            Text("Like pressing Run in Xcode, by itself: the iPhone needs to be paired with Xcode on this Mac once (plug it in, trust this Mac, then in Xcode's Window, Devices and Simulators, tick Connect via network). After that it updates over Wi-Fi whenever it's unlocked nearby.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if updates.status == .building { ProgressView().controlSize(.small) }
                Text(updates.statusText)
            }
            if let last = updates.lastInstall {
                LabeledContent("Last installed", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if let expires = updates.signatureExpires {
                LabeledContent("Signature runs out", value: expires.formatted(date: .abbreviated, time: .shortened))
                Text("A free Apple account signs apps for 7 days. Life Dashboard rebuilds and reinstalls the iPhone app by itself in the last two days, so it keeps opening, as long as the iPhone is unlocked near this Mac now and then. With a paid Apple Developer account it would last a year.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !updates.errors.isEmpty {
                ScrollView {
                    Text(updates.errors.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 90)
            }
            Button("Update the iPhone now") { updates.updateNow() }
                .disabled(updates.status == .building)
        }
    }
}
