import BackgroundTasks
import SwiftUI
import UserNotifications

/// Notifications from this app (not ntfy) when the Mac's security camera sees movement.
///
/// This app can't be pushed to (that needs Apple's push service, which a free developer
/// account can't use), so it asks the Mac for new events ("camera.events" with "since")
/// whenever it gets the chance: every 20 seconds while it's open, when it comes to the front,
/// each time iOS wakes it in the background (the room beacon's nudges near the Mac, location
/// updates for Find My, and background refresh), and then posts a notification here with the
/// photo. Away from the Mac with the app closed, a notice can come late.
@MainActor
final class CameraAlerts: NSObject, ObservableObject {
    static let shared = CameraAlerts()
    static let refreshID = "com.example.LifeDashboardPhone.camera"

    @Published private(set) var permission: UNAuthorizationStatus = .notDetermined

    private let defaults = UserDefaults.standard
    private var checking = false
    private var lastCheck = Date.distantPast
    private var loop: Task<Void, Never>?

    /// On by default; turned off from the Security camera screen.
    var isOn: Bool {
        get { defaults.object(forKey: "camera.notify") as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: "camera.notify")
            objectWillChange.send()
            if newValue { Task { await self.askPermission() } }
        }
    }

    /// The newest event already noticed (seconds since 1970). 0 = not started yet, so the
    /// first check only notes the time instead of announcing old events.
    private var lastSeen: Double {
        get { defaults.double(forKey: "camera.lastSeen") }
        set { defaults.set(newValue, forKey: "camera.lastSeen") }
    }

    /// Called once at launch, before the app finishes starting (iOS requires the background
    /// task to be registered then).
    func setUp() {
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: nil) { task in
            Self.runRefresh(task)
        }
        Task { await refreshPermission() }
    }

    private nonisolated static func runRefresh(_ task: BGTask) {
        let work = Task { @MainActor in
            CameraAlerts.shared.scheduleRefresh()
            await CameraAlerts.shared.check(force: true)
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }

    /// Asks iOS to wake the app in the background now and then to check (iOS picks when).
    func scheduleRefresh() {
        guard isOn, LinkClient.shared.isPaired else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func refreshPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func askPermission() async {
        await refreshPermission()
        guard permission == .notDetermined else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refreshPermission()
    }

    /// While the app is open: check every 20 seconds.
    func foreground(_ active: Bool) {
        loop?.cancel()
        loop = nil
        guard active else {
            scheduleRefresh()
            return
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check(force: true)
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    /// Asks the Mac for events since the last one seen and notifies about new ones. Without
    /// `force`, at most once every 20 seconds (for the frequent background nudges).
    func check(force: Bool = false) async {
        guard isOn, LinkClient.shared.isPaired, !checking else { return }
        guard force || Date().timeIntervalSince(lastCheck) >= 20 else { return }
        checking = true
        defer { checking = false }
        lastCheck = Date()
        if lastSeen == 0 {
            lastSeen = Date().timeIntervalSince1970
            return
        }
        guard let list: CameraEventsDTO = try? await LinkClient.shared.call(
            "camera.events", ["since": .number(lastSeen)], timeout: 15) else { return }
        let fresh = list.events.filter { $0.at > lastSeen }.sorted { $0.at > $1.at }
        guard let newest = fresh.first else { return }
        lastSeen = newest.at
        await notify(newest, count: fresh.count)
    }

    private func notify(_ event: CameraEventDTO, count: Int) async {
        await refreshPermission()
        guard permission == .authorized || permission == .provisional || permission == .ephemeral else { return }
        let content = UNMutableNotificationContent()
        content.title = "Movement on the security camera"
        let when = Date(timeIntervalSince1970: event.at).formatted(date: .omitted, time: .shortened)
        content.body = count > 1
            ? "\(count) times, most recently at \(when). Open the app to watch or play the clips."
            : "Something moved in view at \(when). Open the app to watch or play the clip."
        content.sound = .default
        content.threadIdentifier = "security-camera"
        content.userInfo = ["camera": event.id]
        if let data = Data(base64Encoded: event.thumb) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("camera-\(event.id).jpg")
            if (try? data.write(to: file)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "photo", url: file) {
                content.attachments = [attachment]
            }
        }
        let request = UNNotificationRequest(identifier: "camera-\(event.id)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

extension CameraAlerts: UNUserNotificationCenterDelegate {
    /// Shows the banner even while the app is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
