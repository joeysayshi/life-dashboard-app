import SwiftUI
import IOKit.pwr_mgt
import OpenDirectory
import Security

/// Tap In: an NFC tag on the wall that the iPhone reads. One tap and the Mac wakes with a
/// welcome and a launchpad; the next tap puts it in Away mode, which covers the screen, lets
/// the display sleep and watches the camera for anyone who isn't you.
///
/// The iPhone side is a Shortcuts automation that sends one request to `TapInServer`.
/// Away mode is Life Dashboard's own lock over everything, not the macOS login window:
/// no app may unlock that, so the Mac stays logged in with only the display asleep.
@MainActor
final class TapIn: ObservableObject {
    static let shared = TapIn()
    static let port: UInt16 = 47827

    enum State: String {
        case home, away
    }

    /// How you came back in, for the status line.
    enum Way: String {
        case tag = "tag"
        case password = "password"
        case face = "face"
        case button = "button"
        /// Your iPhone said you were home, and then answered over Bluetooth.
        case location = "location"
        /// Your phone came back into your room after the room had put the Mac into Away mode.
        case room = "room"
    }

    @Published private(set) var state: State = .home
    @Published var serverStatus: TapInServer.Status = .off
    @Published private(set) var lastTap: Date? = nil
    @Published private(set) var leftAt: Date? = nil
    @Published private(set) var lastWay: Way? = nil
    /// What the camera is doing while you're away, in a few words.
    @Published private(set) var watchStatus: String = ""
    @Published private(set) var sightings: [Sighting] = []
    @Published private(set) var alertProblem: String? = nil
    /// Words on the lock screen, sent from your phone or by the alert's buttons.
    @Published private(set) var screenMessage: String? = nil
    @Published var alarmRinging = false
    /// Whether your phone answered the last Bluetooth check, and when that was.
    @Published private(set) var phoneNearby: Bool? = nil
    @Published private(set) var phoneCheckedAt: Date? = nil

    // Settings. They belong to this Mac, so they live in UserDefaults, not the synced data file.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); applyOn() } }
    @Published var showWelcome: Bool { didSet { defaults.set(showWelcome, forKey: K.welcome) } }
    /// A little chime when you tap in (rising) and when you leave (falling).
    @Published var playSounds: Bool { didSet { defaults.set(playSounds, forKey: K.sounds) } }
    /// "Welcome home" from this minute of the day until `homeUntil`; "Welcome back" otherwise.
    @Published var homeFrom: Int { didSet { defaults.set(homeFrom, forKey: K.homeFrom) } }
    @Published var homeUntil: Int { didSet { defaults.set(homeUntil, forKey: K.homeUntil) } }
    @Published var sleepDisplay: Bool { didSet { defaults.set(sleepDisplay, forKey: K.sleep) } }
    @Published var watchWhileAway: Bool { didSet { defaults.set(watchWhileAway, forKey: K.watch) } }
    /// Off unless switched on: a face match lets you straight in. It is far weaker than Face ID.
    @Published var unlockOnFace: Bool { didSet { defaults.set(unlockOnFace, forKey: K.faceUnlock) } }
    @Published var textToo: Bool { didSet { defaults.set(textToo, forKey: K.textToo) } }
    /// How loud the phone alert is.
    @Published var alertStyle: AlertStyle { didSet { defaults.set(alertStyle.rawValue, forKey: K.alertStyle) } }
    /// Buttons on the alert: sound the alarm, show the warning, stop.
    @Published var alertButtons: Bool { didSet { defaults.set(alertButtons, forKey: K.alertButtons) } }
    /// What the Mac's screen says when you press Show warning or Sound alarm.
    @Published var warningText: String { didSet { defaults.set(warningText, forKey: K.warningText) } }
    /// The Bluetooth address of your phone, from the Mac's paired devices.
    @Published var phoneAddress: String {
        didSet {
            defaults.set(phoneAddress, forKey: K.phoneAddress)
            phoneNearby = nil
            startPhoneChecks()
        }
    }
    /// Push the pointer into this corner and hold it there to leave, like tapping the tag.
    @Published var hotCorner: HotCorner {
        didSet {
            defaults.set(hotCorner.rawValue, forKey: K.hotCorner)
            startHotCorner()
        }
    }
    /// While your phone is nearby, nobody is photographed or reported.
    @Published var quietWhenPhoneNear: Bool { didSet { defaults.set(quietWhenPhoneNear, forKey: K.quietPhone) } }

    let server = TapInServer(port: TapIn.port)
    let watcher = PresenceWatcher()
    let faces = FaceBook()

    /// Set when macOS is shutting down or restarting, so Away mode doesn't stand in its way.
    private(set) var poweringOff = false

    private let defaults = UserDefaults.standard
    private var awayTasks: [Task<Void, Never>] = []
    private var phoneLoop: Task<Void, Never>?
    private var cornerTimer: Timer?
    private var cornerSince: Date?
    private var sleepAssertion: IOPMAssertionID = 0
    private var lastAlertAt: Date = .distantPast
    private var started = false

    private enum K {
        static let on = "tapIn.on"
        static let welcome = "tapIn.welcome"
        static let sounds = "tapIn.sounds"
        static let homeFrom = "tapIn.homeFrom"
        static let homeUntil = "tapIn.homeUntil"
        static let sleep = "tapIn.sleepDisplay"
        static let watch = "tapIn.watch"
        static let faceUnlock = "tapIn.faceUnlock"
        static let textToo = "tapIn.textToo"
        static let alertStyle = "tapIn.alertStyle"
        static let alertButtons = "tapIn.alertButtons"
        static let warningText = "tapIn.warningText"
        static let phoneAddress = "tapIn.phoneAddress"
        static let quietPhone = "tapIn.quietPhone"
        static let hotCorner = "tapIn.hotCorner"
        static let away = "tapIn.away"
        static let leftAt = "tapIn.leftAt"
    }

    private init() {
        let d = UserDefaults.standard
        isOn = d.bool(forKey: K.on)
        showWelcome = d.object(forKey: K.welcome) as? Bool ?? true
        playSounds = d.object(forKey: K.sounds) as? Bool ?? true
        homeFrom = d.object(forKey: K.homeFrom) as? Int ?? 15 * 60
        homeUntil = d.object(forKey: K.homeUntil) as? Int ?? 23 * 60
        sleepDisplay = d.object(forKey: K.sleep) as? Bool ?? true
        watchWhileAway = d.object(forKey: K.watch) as? Bool ?? true
        unlockOnFace = d.bool(forKey: K.faceUnlock)
        textToo = d.bool(forKey: K.textToo)
        alertStyle = AlertStyle(rawValue: d.string(forKey: K.alertStyle) ?? "") ?? .alarm
        alertButtons = d.object(forKey: K.alertButtons) as? Bool ?? true
        warningText = d.string(forKey: K.warningText) ?? TapIn.defaultWarning
        phoneAddress = d.string(forKey: K.phoneAddress) ?? ""
        quietWhenPhoneNear = d.object(forKey: K.quietPhone) as? Bool ?? true
        hotCorner = HotCorner(rawValue: d.string(forKey: K.hotCorner) ?? "") ?? .off
        let left = d.double(forKey: K.leftAt)
        leftAt = left > 0 ? Date(timeIntervalSince1970: left) : nil
    }

    // MARK: Starting

    /// Called once at launch.
    func start() {
        guard !started else { return }
        started = true
        ensureSecrets()
        server.setToken(token)
        watcher.onEvent = { event in
            Task { @MainActor in TapIn.shared.watcherSaid(event) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { TapIn.shared.poweringOff = true }
        }
        loadSightings()
        applyOn()
        startPhoneChecks()
        // If the app quit or crashed while you were away, it locks again straight away.
        if isOn, defaults.bool(forKey: K.away) {
            state = .away
            enterAway(resuming: true)
        }
    }

    private func applyOn() {
        guard started else { return }
        if isOn {
            server.start()
        } else {
            server.stop()
            serverStatus = .off
            if state == .away { arrive(.button) }
        }
        // Arrive and leave by location may need the command topic checked while you're home.
        LocationTapIn.shared.keepRelay()
        startPhoneChecks()
        startHotCorner()
    }

    // MARK: The hot corner

    /// Looks where the pointer is five times a second. Nothing needs permission for this.
    func startHotCorner() {
        cornerTimer?.invalidate()
        cornerTimer = nil
        cornerSince = nil
        guard started, hotCorner != .off else { return }
        cornerTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated { TapIn.shared.checkCorner() }
        }
    }

    private func checkCorner() {
        guard isOn, state == .home else {
            cornerSince = nil
            return
        }
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else {
            cornerSince = nil
            return
        }
        let frame = screen.frame
        let edge: CGFloat = 3
        let left = point.x <= frame.minX + edge
        let right = point.x >= frame.maxX - edge
        let top = point.y >= frame.maxY - edge
        let bottom = point.y <= frame.minY + edge
        let inCorner: Bool
        switch hotCorner {
        case .off: inCorner = false
        case .topLeft: inCorner = left && top
        case .topRight: inCorner = right && top
        case .bottomLeft: inCorner = left && bottom
        case .bottomRight: inCorner = right && bottom
        }
        guard inCorner else {
            cornerSince = nil
            return
        }
        // Held there for a moment, so brushing past the corner doesn't lock the Mac.
        if let since = cornerSince {
            if Date().timeIntervalSince(since) >= 0.6 {
                cornerSince = nil
                leave()
            }
        } else {
            cornerSince = Date()
        }
    }

    // MARK: Your phone

    /// While Tap In is on and a phone is chosen, it's checked over Bluetooth every 30 seconds.
    func startPhoneChecks() {
        phoneLoop?.cancel()
        phoneLoop = nil
        guard started, isOn, !phoneAddress.isEmpty else { return }
        phoneLoop = Task { @MainActor in
            while !Task.isCancelled {
                await TapIn.shared.checkPhone()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Calls the phone now and remembers the answer.
    @discardableResult
    func checkPhone() async -> Bool {
        let address = phoneAddress
        guard !address.isEmpty else { return false }
        let near = await PhoneNearby.isNearby(address: address)
        guard address == phoneAddress else { return near }
        phoneNearby = near
        phoneCheckedAt = Date()
        return near
    }

    // MARK: Secrets

    /// The secret the iPhone Shortcut sends. Anyone on your Wi-Fi without it gets a 401.
    var token: String { Secrets.shared.get(.tapInToken) ?? "" }

    /// The private ntfy topic your phone subscribes to for alerts.
    var alertTopic: String { Secrets.shared.get(.ntfyTopic) ?? "" }

    /// The second private ntfy topic, which carries commands from your phone to the Mac.
    var commandTopic: String { Secrets.shared.get(.tapInCommandTopic) ?? "" }

    static let defaultWarning = "You're on camera. Joey has been sent your photo."

    private func ensureSecrets() {
        if Secrets.shared.get(.tapInToken) == nil {
            Secrets.shared.set(.tapInToken, TapIn.randomToken())
        }
        if Secrets.shared.get(.ntfyTopic) == nil {
            Secrets.shared.set(.ntfyTopic, TapIn.randomTopic())
        }
        if Secrets.shared.get(.tapInCommandTopic) == nil {
            Secrets.shared.set(.tapInCommandTopic, TapIn.randomTopic())
        }
    }

    /// A new token. The old Shortcut stops working until it is given this one.
    func newToken() {
        Secrets.shared.set(.tapInToken, TapIn.randomToken())
        server.setToken(token)
        objectWillChange.send()
    }

    func newAlertTopic() {
        Secrets.shared.set(.ntfyTopic, TapIn.randomTopic())
        objectWillChange.send()
    }

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    static func randomToken() -> String {
        Base64URL.encode(randomBytes(24))
    }

    static func randomTopic() -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyz23456789")
        let picks = randomBytes(22).map { letters[Int($0) % letters.count] }
        return "ld-" + String(picks)
    }

    // MARK: What the tag does

    /// A request from the iPhone Shortcut. Returns the line sent back to it.
    func handle(_ command: TapInServer.Command, text: String = "") -> String {
        switch command {
        case .status: return state == .home ? "Home" : "Away"
        case .alarm: return perform(.alarm, text: text)
        case .stop: return perform(.stop, text: text)
        case .warn: return perform(.warn, text: text)
        case .say: return perform(.say, text: text)
        case .tap, .arrive, .leave: break
        }
        // One tap can be read twice by the phone; the second read within a few seconds is ignored.
        if let lastTap, Date().timeIntervalSince(lastTap) < 3 {
            return state == .home ? greeting : "Away"
        }
        lastTap = Date()
        switch command {
        case .tap:
            if state == .home { leave() } else { arrive(.tag) }
        case .arrive:
            arrive(.tag)
        case .leave:
            leave()
        default:
            break
        }
        return state == .home ? greeting : "See you later, \(firstName)."
    }

    /// A command that came through the relay topic, from the alert's buttons or the Shortcut.
    func remote(_ command: RemoteCommand) {
        guard TapInServer.same(command.token, token) else { return }
        perform(command.kind, text: command.text)
    }

    /// The alarm and messages on the Mac's screen. They only work while you're away.
    @discardableResult
    func perform(_ kind: RemoteCommand.Kind, text: String) -> String {
        guard state == .away else { return "You're home, so nothing was shown." }
        switch kind {
        case .alarm:
            screenMessage = warningText
            TapIn.wakeDisplay()
            MacAlarm.shared.ring()
            return "The alarm is sounding on the Mac."
        case .stop:
            MacAlarm.shared.stop()
            screenMessage = nil
            return "Stopped, and the screen is clear."
        case .warn:
            screenMessage = warningText
            TapIn.wakeDisplay()
            return "The warning is on the Mac's screen."
        case .say:
            let words = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(280))
            guard !words.isEmpty else { return "There was no message to show." }
            screenMessage = words
            TapIn.wakeDisplay()
            return "Shown on the Mac's screen."
        }
    }

    /// Back in: the lock goes, the display wakes and the welcome appears.
    func arrive(_ way: Way) {
        let wasAway = state == .away
        let awayFor = wasAway ? leftAt.map { Date().timeIntervalSince($0) } : nil
        cancelAwayTasks()
        state = .home
        lastWay = way
        defaults.set(false, forKey: K.away)
        watcher.stop()
        watchStatus = ""
        CommandRelay.shared.stop()
        // Keeps listening for "left" from your iPhone, if leaving by location is on.
        LocationTapIn.shared.keepRelay()
        MacAlarm.shared.stop()
        screenMessage = nil
        releaseSleepAssertion()
        AwayLock.shared.hide()
        TapIn.wakeDisplay()
        if playSounds { TapInChime.playOn() }
        if showWelcome {
            WelcomeWindow.shared.show(awayFor: awayFor)
        }
    }

    /// Off out: the lock goes up, the display sleeps and the camera starts watching.
    func leave() {
        if playSounds { TapInChime.playOff() }
        WelcomeWindow.shared.hide()
        faces.cancel()
        state = .away
        let now = Date()
        leftAt = now
        defaults.set(true, forKey: K.away)
        defaults.set(now.timeIntervalSince1970, forKey: K.leftAt)
        enterAway(resuming: false)
    }

    private func enterAway(resuming: Bool) {
        cancelAwayTasks()
        AwayLock.shared.show()
        holdSleepAssertion()
        CommandRelay.shared.start()
        if sleepDisplay {
            // On a fresh leave the display stays awake while the Leaving checklist is showing.
            later(resuming ? 1 : max(4, LeavingChecklist.shared.holdSeconds)) {
                await MacActions.sleepDisplay()
            }
        }
        if watchWhileAway {
            watchStatus = "Starting the camera soon"
            // A moment to walk away before the camera starts looking.
            later(resuming ? 2 : 12) {
                TapIn.shared.startWatching()
            }
        }
    }

    private func later(_ seconds: Double, _ work: @escaping @MainActor () async -> Void) {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, TapIn.shared.state == .away else { return }
            await work()
        }
        awayTasks.append(task)
    }

    private func cancelAwayTasks() {
        awayTasks.forEach { $0.cancel() }
        awayTasks = []
    }

    private func startWatching() {
        watcher.start(mode: .watch, reference: faces.reference)
    }

    // MARK: The camera

    private func watcherSaid(_ event: PresenceWatcher.Event) {
        switch event {
        case .status(let text):
            if state == .away { watchStatus = text }
        case .failed(let text):
            if state == .away { watchStatus = text }
        case .owner(let distance):
            guard state == .away else { return }
            if unlockOnFace {
                arrive(.face)
            } else {
                watchStatus = String(format: "Saw you (match %.2f). Face unlock is off, so it stays locked.", distance)
            }
        case .stranger(let jpeg):
            guard state == .away else { return }
            record(jpeg)
        case .faceSample:
            break
        }
    }

    // MARK: Sightings

    struct Sighting: Identifiable, Hashable {
        var url: URL
        var date: Date
        var id: URL { url }
    }

    var sightingsFolder: URL {
        let folder = AppStore.shared.folderURL
            .appendingPathComponent("TapIn", isDirectory: true)
            .appendingPathComponent("Sightings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static let fileStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter
    }()

    func loadSightings() {
        let manager = FileManager.default
        let files = (try? manager.contentsOfDirectory(at: sightingsFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        sightings = files
            .filter { $0.pathExtension.lowercased() == "jpg" }
            .map { url in
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return Sighting(url: url, date: date)
            }
            .sorted { $0.date > $1.date }
    }

    /// Someone who isn't you was seen while you're away: keep the photo and tell your phone.
    private func record(_ jpeg: Data) {
        let address = phoneAddress
        guard quietWhenPhoneNear, !address.isEmpty else {
            keep(jpeg)
            return
        }
        // A check from the last 40 seconds that found the phone is good enough; otherwise call it now.
        if phoneNearby == true, let checked = phoneCheckedAt, Date().timeIntervalSince(checked) < 40 {
            watchStatus = "Someone is in view, but your phone is nearby, so no photo or alert."
            return
        }
        watchStatus = "Someone is in view. Checking for your phone…"
        Task { @MainActor in
            if await TapIn.shared.checkPhone() {
                TapIn.shared.watchStatus = "Someone is in view, but your phone is nearby, so no photo or alert."
            } else {
                TapIn.shared.keep(jpeg)
            }
        }
    }

    private func keep(_ jpeg: Data) {
        guard state == .away else { return }
        let now = Date()
        let url = sightingsFolder.appendingPathComponent(TapIn.fileStamp.string(from: now) + ".jpg")
        try? jpeg.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        loadSightings()
        // Older photos beyond 300 go to the Trash.
        if sightings.count > 300 {
            for old in sightings.dropFirst(300) {
                try? FileManager.default.trashItem(at: old.url, resultingItemURL: nil)
            }
            loadSightings()
        }
        watchStatus = "Someone was seen at \(now.formatted(date: .omitted, time: .shortened))."
        // At most one alert a minute, however long they stay.
        guard now.timeIntervalSince(lastAlertAt) > 60 else { return }
        lastAlertAt = now
        sendAlert(jpeg: jpeg, at: now)
    }

    func clearSightings() {
        for sighting in sightings {
            try? FileManager.default.trashItem(at: sighting.url, resultingItemURL: nil)
        }
        loadSightings()
    }

    private func sendAlert(jpeg: Data?, at date: Date) {
        let when = date.formatted(date: .omitted, time: .shortened)
        let topic = alertTopic
        let alsoText = textToo
        Task { @MainActor in
            if !topic.isEmpty {
                TapIn.shared.alertProblem = await PushAlert.send(
                    topic: topic,
                    title: "Someone is at your Mac",
                    message: "Seen at \(when) while you're away. Tap In didn't recognise them.",
                    jpeg: jpeg,
                    style: TapIn.shared.alertStyle,
                    actions: TapIn.shared.alertActions
                )
            }
            if alsoText {
                await TextLink.shared.send("Tap In: someone is at your Mac (\(when)) while you're away.", kind: .reply)
            }
        }
    }

    /// From the settings pane, so you can check alerts reach your phone.
    func sendTestAlert() async -> String {
        let topic = alertTopic
        guard !topic.isEmpty else { return "There's no alert topic yet." }
        let problem = await PushAlert.send(
            topic: topic,
            title: "Tap In test",
            message: "This is what an alert from Life Dashboard looks like. The buttons only do something while you're away.",
            jpeg: nil,
            style: alertStyle,
            actions: alertActions
        )
        alertProblem = problem
        return problem ?? "Sent. It should appear in ntfy on your phone in a few seconds."
    }

    /// The buttons on an alert. Each one posts a command to the relay topic, which the Mac
    /// picks up within ten seconds, wherever your phone is.
    var alertActions: String? {
        let relay = commandTopic
        guard alertButtons, !relay.isEmpty, !token.isEmpty else { return nil }
        let url = PushAlert.server.appendingPathComponent(relay).absoluteString
        return [
            "http, Sound alarm, \(url), body=tapin alarm \(token)",
            "http, Show warning, \(url), body=tapin warn \(token)",
            "http, Stop, \(url), body=tapin stop \(token), clear=true"
        ].joined(separator: "; ")
    }

    // MARK: Words

    var firstName: String {
        let set = AppStore.shared.data.settings.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = set.isEmpty ? NSFullUserName() : set
        return full.split(separator: " ").first.map(String.init) ?? "there"
    }

    func isHomeTime(_ date: Date = Date()) -> Bool {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if homeFrom == homeUntil { return true }
        return homeFrom < homeUntil ? (now >= homeFrom && now < homeUntil) : (now >= homeFrom || now < homeUntil)
    }

    var greeting: String {
        "\(isHomeTime() ? "Welcome home" : "Welcome back"), \(firstName)"
    }

    /// A few words for the Home screen's tile.
    var homeDetail: String {
        guard isOn else { return "Off" }
        if case .failed = serverStatus { return "Not listening" }
        return state == .away ? "Away" : "Home"
    }

    func shortcutURL(host: String) -> String {
        "http://\(host):\(TapIn.port)/tap"
    }

    // MARK: Power

    static func wakeDisplay() {
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionDeclareUserActivity("Tap In" as CFString, kIOPMUserActiveLocal, &id)
        if result == kIOReturnSuccess {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                IOPMAssertionRelease(id)
            }
        }
    }

    /// While you're away the Mac must stay awake to hear the tag and keep watching.
    private func holdSleepAssertion() {
        guard sleepAssertion == 0 else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Tap In is waiting for you to come back" as CFString,
            &id
        )
        if result == kIOReturnSuccess { sleepAssertion = id }
    }

    private func releaseSleepAssertion() {
        guard sleepAssertion != 0 else { return }
        IOPMAssertionRelease(sleepAssertion)
        sleepAssertion = 0
    }

    // MARK: The main window

    /// Brings Life Dashboard's main window forward, reopening it if it was closed.
    static func openMainWindow() {
        if JoeyInterface.fullScreen { Jarvis.shared.open(); return }
        showClassicWindow()
    }

    /// The classic Life Dashboard window, whatever the choice.
    static func showClassicWindow() {
        NSApp.activate(ignoringOtherApps: true)
        let main = NSApp.windows.first { window in
            !(window is KeyableWindow) && !(window is NSPanel)
                && (window.identifier?.rawValue.hasPrefix("main") == true || window.title == "Life Dashboard")
        }
        if let main {
            main.makeKeyAndOrderFront(nil)
        } else {
            // Opening the running app again brings its window back, like clicking the Dock icon.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

// MARK: - The Mac password

enum MacPassword {
    /// Checks a password against this Mac account through Open Directory, inside the app, so it
    /// never appears in a process list. Slow on purpose when wrong, so run it off the main thread.
    static func check(_ password: String) async -> Bool {
        await Task.detached(priority: .userInitiated) { () -> Bool in
            do {
                let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
                let record = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
                try record.verifyPassword(password)
                return true
            } catch {
                return false
            }
        }.value
    }
}

// MARK: - Hot corner

enum HotCorner: String, CaseIterable, Identifiable {
    case off, topLeft, topRight, bottomLeft, bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}

// MARK: - Alerts to the phone

/// How the alert arrives on your phone. ntfy turns the priority into how insistent it is.
enum AlertStyle: String, CaseIterable, Identifiable {
    case alarm, normal, quiet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .alarm: return "Alarm"
        case .normal: return "Normal"
        case .quiet: return "Quiet"
        }
    }

    var detail: String {
        switch self {
        case .alarm: return "Urgent priority, the most insistent ntfy allows."
        case .normal: return "A regular notification with a sound."
        case .quiet: return "Just the text on your screen, no sound."
        }
    }

    var priority: String {
        switch self {
        case .alarm: return "5"
        case .normal: return "4"
        case .quiet: return "2"
        }
    }

    var tags: String {
        switch self {
        case .alarm: return "rotating_light,loud_sound"
        case .normal: return "rotating_light"
        case .quiet: return "eyes"
        }
    }
}

/// Push alerts through ntfy (ntfy.sh): install the free ntfy app and subscribe to the topic
/// shown in Tap In. The topic is long and random, which is what keeps it private.
enum PushAlert {
    static let server = URL(string: "https://ntfy.sh")!

    /// Returns nil when it went, or what went wrong.
    static func send(topic: String, title: String, message: String, jpeg: Data?,
                     style: AlertStyle = .alarm, actions: String? = nil) async -> String? {
        var request = URLRequest(url: server.appendingPathComponent(topic))
        request.timeoutInterval = 20
        request.setValue(title, forHTTPHeaderField: "Title")
        request.setValue(style.priority, forHTTPHeaderField: "Priority")
        request.setValue(style.tags, forHTTPHeaderField: "Tags")
        if let actions { request.setValue(actions, forHTTPHeaderField: "Actions") }
        if let jpeg {
            request.httpMethod = "PUT"
            request.setValue("desk.jpg", forHTTPHeaderField: "Filename")
            request.setValue(message, forHTTPHeaderField: "Message")
            request.httpBody = jpeg
        } else {
            request.httpMethod = "POST"
            request.httpBody = Data(message.utf8)
        }
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(status) ? nil : "ntfy answered with error \(status)."
        } catch {
            return "Couldn't reach ntfy: \(error.localizedDescription)"
        }
    }
}
