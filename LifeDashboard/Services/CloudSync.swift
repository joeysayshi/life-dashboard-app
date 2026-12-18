import AppKit
import Combine

/// Keeps Life Dashboard's data and settings on the Life Dashboard account, so signing in on
/// another Mac brings everything across, and the iPhone app can work with tasks, habits and
/// the journal while the Mac is off.
///
/// With "Join changes from the iPhone" on (UserDefaults sync.merge, on), every sync fetches the
/// account's copy, joins it with this Mac's item by item (SyncMerge, against the copy both last
/// agreed on, kept in sync-base.json) and saves the result back. It runs a little while after each
/// change and once a minute. With it off, the account's copy is only taken at launch, as before.
@MainActor
final class CloudSync: ObservableObject {
    static let shared = CloudSync()

    @Published private(set) var status = ""
    @Published private(set) var lastSynced: Date? = UserDefaults.standard.object(forKey: "sync.lastSynced") as? Date

    private var watcher: AnyCancellable?
    private var ticker: Timer?
    private var busy = false
    private var again = false
    /// With joining off, the account's copy is only taken by the first sync after launch.
    private var launchSynced = false

    private init() {}

    private var signedIn: Bool { Secrets.shared.has(.accountToken) }

    /// Settings, Joey, account: join changes from the iPhone (and other Macs) item by item.
    static var mergeOn: Bool {
        get { UserDefaults.standard.object(forKey: "sync.merge") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sync.merge") }
    }

    /// The time the server gave for the copy this Mac last saved or took.
    private var knownServerTime: String? {
        get { UserDefaults.standard.string(forKey: "sync.serverTime") }
        set { UserDefaults.standard.set(newValue, forKey: "sync.serverTime") }
    }

    /// The copy this Mac and the account last agreed on (the "base" for joining).
    private var baseURL: URL { AppStore.shared.folderURL.appendingPathComponent("sync-base.json") }

    static var deviceName: String {
        Host.current().localizedName ?? "Mac"
    }

    /// Called once at launch.
    func start() {
        watcher = AppStore.shared.$data
            .dropFirst()
            .debounce(for: .seconds(8), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { await self?.sync() }
            }
        ticker = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, CloudSync.mergeOn else { return }
                await self.sync()
            }
        }
        guard signedIn else { return }
        Task {
            await hello()
            await sync()
        }
    }

    /// Right after signing in: take the account's copy if it has one, otherwise save this Mac's.
    func afterSignIn() async {
        await hello()
        await sync(replaceLocal: true)
    }

    /// Tells the account which device this is, for the device list on the website.
    func hello() async {
        _ = try? await Account.shared.call("api/devices", method: "POST",
                                           body: ["action": "hello", "name": Self.deviceName])
    }

    func syncNow() async {
        await sync()
    }

    /// One round: fetch the account's copy, join, take in what changed, save back what's new.
    func sync(replaceLocal: Bool = false) async {
        guard signedIn else { return }
        if busy { again = true; return }
        busy = true
        defer {
            busy = false
            if again { again = false; Task { await self.sync() } }
        }
        do {
            let remote = try await Account.shared.call("api/sync")
            let serverTime = remote["updatedAt"] as? String
            let local = try localPayload()
            guard let remoteData = remote["data"], !(remoteData is NSNull), let serverTime else {
                try await save(local, note: "Saved to your account.")
                return
            }
            if replaceLocal {
                try apply(remoteData, backup: true)
                knownServerTime = serverTime
                saveBase(remoteData)
                markSynced("Brought in from your account (saved on \(remote["device"] as? String ?? "another device")).")
                return
            }
            guard CloudSync.mergeOn else {
                // As before: take a newer account copy once at launch, otherwise just save.
                if !launchSynced, serverTime != knownServerTime {
                    launchSynced = true
                    try apply(remoteData, backup: true)
                    knownServerTime = serverTime
                    markSynced("Brought in from your account.")
                } else if !SyncMerge.same(local, remoteData) {
                    launchSynced = true
                    try await save(local, note: "Saved to your account.")
                }
                launchSynced = true
                return
            }
            // The first time, the account's copy is the base if this Mac saved it last.
            let base = loadBase() ?? (serverTime == knownServerTime ? remoteData : nil)
            guard let merged = SyncMerge.merge(base: base, local: local, remote: remoteData) else { return }
            var tookChanges = false
            if !SyncMerge.same(merged, local) {
                try apply(merged, backup: false)
                tookChanges = true
            }
            if !SyncMerge.same(merged, remoteData) {
                try await save(merged, note: tookChanges ? "Joined changes from your other devices." : "Saved to your account.")
            } else {
                knownServerTime = serverTime
                saveBase(merged)
                if tookChanges { markSynced("Brought in changes from your other devices.") }
            }
        } catch {
            status = "Couldn't sync: \(error.localizedDescription)"
        }
    }

    /// Kept for callers that only want to save.
    func push() async {
        await sync()
    }

    private func save(_ payload: Any, note: String) async throws {
        let settings = (payload as? [String: Any])?["settings"] ?? NSNull()
        let result = try await Account.shared.call("api/sync", method: "POST",
                                                   body: ["data": payload, "settings": settings, "device": Self.deviceName])
        knownServerTime = result["updatedAt"] as? String
        saveBase(payload)
        markSynced(note)
    }

    // MARK: This Mac's copy

    /// Everything synced: the app's data plus the Google Home board (so the iPhone has the same tiles).
    private func localPayload() throws -> Any {
        var payload = try AppStore.shared.syncPayload() as? [String: Any] ?? [:]
        if let raw = try? JSONEncoder().encode(HomeBoard.shared.devices),
           let devices = try? JSONSerialization.jsonObject(with: raw) {
            payload["homeDevices"] = devices
        }
        return SyncMerge.normalized(payload)
    }

    private func apply(_ object: Any, backup: Bool) throws {
        var data = object as? [String: Any] ?? [:]
        if let devices = data.removeValue(forKey: "homeDevices"),
           let raw = try? JSONSerialization.data(withJSONObject: devices),
           let decoded = try? JSONDecoder().decode([HomeDevice].self, from: raw),
           decoded != HomeBoard.shared.devices {
            HomeBoard.shared.devices = decoded
        }
        try AppStore.shared.applySynced(data, backup: backup)
    }

    private func loadBase() -> Any? {
        guard let raw = try? Data(contentsOf: baseURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: raw)
    }

    private func saveBase(_ object: Any) {
        guard let raw = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? raw.write(to: baseURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: baseURL.path)
    }

    /// Forgets the link to the account copy, for signing out.
    func reset() {
        knownServerTime = nil
        try? FileManager.default.removeItem(at: baseURL)
        status = ""
    }

    private func markSynced(_ note: String) {
        status = note
        lastSynced = Date()
        UserDefaults.standard.set(lastSynced, forKey: "sync.lastSynced")
    }
}
