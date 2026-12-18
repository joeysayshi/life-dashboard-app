import SwiftUI
import AVFoundation
import Speech

/// The first screen: connect what you use, then pick somewhere to go.
struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var secrets: Secrets
    @EnvironmentObject var agenda: CalendarService
    @EnvironmentObject var mail: GmailService
    @EnvironmentObject var spotify: SpotifyService
    @EnvironmentObject var health: HealthBridge
    @EnvironmentObject var timer: FocusTimer
    @EnvironmentObject var signIn: GoogleSignIn
    @EnvironmentObject var phone: PhoneLink

    @AppStorage("hasSeenHome") private var hasSeenHome = false
    @AppStorage("sampleDataLoaded") private var sampleDataLoaded = false

    @State private var canControl = MacControl.canControl
    @State private var canSee = MacControl.canSeeScreen
    @State private var cameraAllowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @State private var micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @State private var speechAllowed = SFSpeechRecognizer.authorizationStatus() == .authorized
    @State private var importReport: [String] = []
    @State private var showHealth = false
    @State private var showPairing = false
    @State private var showBrowserPairing = false

    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header
                    if sampleDataLoaded {
                        sampleBanner
                    }
                    connectSection(width: geo.size.width)
                    exploreSection(width: geo.size.width)
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1400, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .pageBackground()
        .onReceive(poll) { _ in
            refreshPermissions()
        }
        .task {
            await mail.checkConnection()
        }
        .onDisappear {
            hasSeenHome = true
        }
        .sheet(isPresented: $showHealth) {
            HealthSetupSheet()
                .sharedObjects()
        }
        .sheet(isPresented: $showPairing) {
            PairingSheet()
                .sharedObjects()
        }
        .sheet(isPresented: $showBrowserPairing) {
            BrowserPairingSheet()
                .sharedObjects()
        }
    }

    private func refreshPermissions() {
        let control = MacControl.canControl
        let see = MacControl.canSeeScreen
        let camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let speech = SFSpeechRecognizer.authorizationStatus() == .authorized
        if canControl != control { canControl = control }
        if canSee != see { canSee = see }
        if cameraAllowed != camera { cameraAllowed = camera }
        if micAllowed != mic { micAllowed = mic }
        if speechAllowed != speech { speechAllowed = speech }
    }

    // MARK: Header

    private var name: String {
        store.data.settings.name.trimmingCharacters(in: .whitespaces)
    }

    private var greeting: String {
        let tail = name.isEmpty ? "" : ", \(name)"
        guard hasSeenHome else { return "Welcome\(tail)" }
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 18 ? "Good afternoon" : "Good evening")
        return part + tail
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(greeting)
                    .font(.display(34))
                Text("Connect what you use, then explore. Each connection is optional and can be changed later.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            HStack(spacing: 12) {
                ProgressRing(progress: Double(connectedCount) / Double(max(1, totalConnections)),
                             color: Theme.good, lineWidth: 5)
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(connectedCount) of \(totalConnections)")
                        .font(.stat(20))
                    Text("connected")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Button("Open Today") {
                router.pane = .today
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var sampleBanner: some View {
        Surface(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.ember)
                Text("Sample data is showing so you can see how each screen looks. None of it is yours.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Clear sample data") {
                    if !store.restoreLatestBackup() {
                        store.eraseEverything()
                    }
                }
            }
        }
    }

    // MARK: Connection state

    private var joeyOn: Bool { secrets.has(.anthropicKey) || secrets.has(.accountToken) }
    private var spotifyOn: Bool { spotify.isConnected && spotify.status != .denied && spotify.status != .notConnected }
    private var healthOn: Bool { health.isConnected || health.hasData }
    private var controlAllowed: Bool { canControl && canSee }
    private var controlOn: Bool { controlAllowed && store.data.settings.computerUse }
    private var voiceOn: Bool { micAllowed && speechAllowed }
    private var handMouseOn: Bool { cameraAllowed && canControl }

    private var totalConnections: Int { 10 }

    private var connectedCount: Int {
        [joeyOn, gmailOn, agenda.eventAccess == .granted, agenda.reminderAccess == .granted,
         spotifyOn, healthOn, controlOn, voiceOn, handMouseOn, phoneOn].filter { $0 }.count
    }

    private func importFromJoeyServer() {
        importReport = JoeyImporter.chooseAndImport()
    }

    // MARK: Connect

    private func connectSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Connect", detail: "Nothing is read until you connect it.")
            EqualGrid(columns: width >= 1180 ? 3 : (width >= 760 ? 2 : 1), items: connectionCards)
            if !importReport.isEmpty {
                Surface(padding: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Import from joey-server")
                            .font(.headline)
                        ForEach(importReport, id: \.self) { line in
                            Text(line)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func sectionTitle(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.display(22))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var connectionCards: [AnyView] {
        [
            AnyView(youCard),
            AnyView(joeyCard),
            AnyView(gmailCard),
            AnyView(calendarCard),
            AnyView(remindersCard),
            AnyView(spotifyCard),
            AnyView(healthCard),
            AnyView(controlCard),
            AnyView(voiceCard),
            AnyView(handMouseCard),
            AnyView(phoneCard)
        ]
    }

    private var youCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                SymbolBadge(symbol: "person.fill", color: name.isEmpty ? Theme.accent : Theme.good, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You")
                        .font(.headline)
                    Text("Your name for greetings, and your city for the weather.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                TextField("Your name", text: $store.data.settings.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 160)
                Text(store.data.settings.city.isEmpty ? "No city set" : store.data.settings.city)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                SettingsLink {
                    Text("Settings")
                }
                .controlSize(.small)
            }
        }
        .homeCard()
    }

    private var joeyCard: some View {
        ConnectionCard(
            symbol: Pane.joey.symbol,
            title: "Joey",
            unlocks: "The assistant. Chat or talk, and \(JoeyWords.he) can act across everything here.",
            state: joeyOn ? .on : .off,
            status: joeyOn ? "Claude API key saved" : "Needs your Claude API key"
        ) {
            if joeyOn {
                Button("Talk to Joey") { router.pane = .joey }
            } else {
                SettingsLink {
                    Text("Paste a key…")
                }
                Button("Import from joey-server…") { importFromJoeyServer() }
            }
        }
    }

    private var gmailOn: Bool { mail.isConnected && !mail.needsSignIn }

    private var gmailCard: some View {
        ConnectionCard(
            symbol: Pane.mail.symbol,
            title: "Gmail",
            unlocks: "Your inbox in Mail and on Today, and email search for Joey.",
            state: mail.needsSignIn ? .blocked : (gmailOn ? .on : .off),
            status: gmailStatus
        ) {
            if gmailOn {
                Button("Open Mail") { router.pane = .mail }
            } else if signIn.hasClient {
                GoogleSignInButton(title: mail.needsSignIn ? "Sign in again" : "Sign in with Google")
            } else {
                Button("Import from joey-server…") { importFromJoeyServer() }
            }
        }
    }

    private var gmailStatus: String {
        if case .failed(let why) = signIn.phase, !gmailOn { return why }
        if mail.needsSignIn { return "Sign-in expired" }
        if gmailOn { return "Signed in with Google" }
        return signIn.hasClient ? "Ready to sign in" : "Uses the Google client from joey-server"
    }

    private var calendarCard: some View {
        ConnectionCard(
            symbol: "calendar",
            title: "Calendar",
            unlocks: "Today's events on the day strip and in the agenda.",
            state: linkState(agenda.eventAccess),
            status: accessStatus(agenda.eventAccess)
        ) {
            switch agenda.eventAccess {
            case .notAsked:
                Button("Connect") { Task { await agenda.requestEvents() } }
            case .denied:
                Button("Open Privacy Settings") { MacControl.openPrivacySettings("Privacy_Calendars") }
            case .granted:
                EmptyView()
            }
        }
    }

    private var remindersCard: some View {
        ConnectionCard(
            symbol: "list.bullet.circle.fill",
            title: "Reminders",
            unlocks: "Reminders due today, shown beside your tasks.",
            state: linkState(agenda.reminderAccess),
            status: accessStatus(agenda.reminderAccess)
        ) {
            switch agenda.reminderAccess {
            case .notAsked:
                Button("Connect") { Task { await agenda.requestReminders() } }
            case .denied:
                Button("Open Privacy Settings") { MacControl.openPrivacySettings("Privacy_Reminders") }
            case .granted:
                EmptyView()
            }
        }
    }

    private func linkState(_ access: CalendarService.Access) -> LinkState {
        switch access {
        case .granted: return .on
        case .denied: return .blocked
        case .notAsked: return .off
        }
    }

    private func accessStatus(_ access: CalendarService.Access) -> String {
        switch access {
        case .granted: return "Connected"
        case .denied: return "Turned off in System Settings"
        case .notAsked: return "Not connected"
        }
    }

    private var spotifyCard: some View {
        ConnectionCard(
            symbol: Pane.music.symbol,
            title: "Spotify",
            unlocks: "Now playing, playback controls and what you've listened to.",
            state: spotify.status == .denied ? .blocked : (spotifyOn ? .on : .off),
            status: spotifyStatus
        ) {
            if spotify.status == .denied {
                Button("Open Privacy Settings") { MacControl.openPrivacySettings("Privacy_Automation") }
            } else if spotify.isConnected {
                Button("Open Music") { router.pane = .music }
            } else {
                Button("Connect") { spotify.connect() }
            }
        }
    }

    private var spotifyStatus: String {
        if !spotify.isConnected { return "Uses the Spotify app on this Mac" }
        switch spotify.status {
        case .denied: return "Blocked in System Settings, Automation"
        case .notRunning: return "Connected. Spotify isn't open."
        case .active:
            if let track = spotify.now { return "\(track.name), \(track.artist)" }
            return "Connected"
        default: return "Connected"
        }
    }

    private var healthCard: some View {
        ConnectionCard(
            symbol: "heart.fill",
            title: "Apple Health",
            unlocks: "Steps and sleep from your iPhone, filled in for you each day.",
            state: healthOn ? .on : .off,
            status: healthStatus
        ) {
            Button(healthOn ? "Manage…" : "Set up…") { showHealth = true }
        }
    }

    private var healthStatus: String {
        if healthOn, let steps = health.stepsToday {
            return "\(steps.formatted()) steps today"
        }
        if health.arrivesFromPhone { return "Sent by your iPhone" }
        if health.hasData && !health.isConnected { return "History imported" }
        if health.isConnected {
            return health.watchedFile == nil ? "Waiting for your iPhone" : "Connected"
        }
        return "Sent from your iPhone through iCloud"
    }

    private var controlCard: some View {
        ConnectionCard(
            symbol: "cursorarrow.motionlines",
            title: "Mac control",
            unlocks: "Lets Joey see the screen and use the mouse and keyboard when you ask \(JoeyWords.him) to.",
            state: controlOn ? .on : .off,
            status: controlStatus
        ) {
            if !canControl {
                Button("Allow control") {
                    MacControl.askToControl()
                }
            }
            if !canSee {
                Button("Allow screen") {
                    MacControl.askToSeeScreen()
                }
            }
            if controlAllowed {
                Button(store.data.settings.computerUse ? "Switch off" : "Switch on") {
                    store.data.settings.computerUse.toggle()
                }
            }
        }
    }

    private var controlStatus: String {
        if controlOn { return "On. Press Esc to stop \(JoeyWords.him) at any time." }
        if controlAllowed { return "Allowed, switched off" }
        if !canControl && !canSee { return "Needs Accessibility and Screen Recording" }
        return canControl ? "Needs Screen Recording" : "Needs Accessibility"
    }

    private var voiceCard: some View {
        ConnectionCard(
            symbol: "mic.fill",
            title: "Voice",
            unlocks: "Hold the mic and talk to Joey instead of typing.",
            state: voiceOn ? .on : .off,
            status: voiceOn ? "Microphone and speech allowed" : "Needs the microphone and speech recognition"
        ) {
            if !voiceOn {
                Button("Allow") {
                    let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
                    let speechStatus = SFSpeechRecognizer.authorizationStatus()
                    if micStatus == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in
                            if speechStatus == .notDetermined {
                                SFSpeechRecognizer.requestAuthorization { _ in }
                            }
                        }
                    } else if speechStatus == .notDetermined {
                        SFSpeechRecognizer.requestAuthorization { _ in }
                    } else {
                        MacControl.openPrivacySettings(micStatus == .authorized ? "Privacy_SpeechRecognition" : "Privacy_Microphone")
                    }
                }
            }
        }
    }

    private var handMouseCard: some View {
        ConnectionCard(
            symbol: Pane.handMouse.symbol,
            title: "Hand Mouse",
            unlocks: "Move the pointer and click with hand gestures, seen by the camera.",
            state: handMouseOn ? .on : .off,
            status: handMouseOn ? "Camera and control allowed" : (cameraAllowed ? "Needs Accessibility" : "Needs the camera")
        ) {
            if !cameraAllowed {
                Button("Allow camera") {
                    if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .video) { _ in }
                    } else {
                        MacControl.openPrivacySettings("Privacy_Camera")
                    }
                }
            } else if !canControl {
                Button("Allow control") {
                    MacControl.askToControl()
                }
            } else {
                Button("Open Hand Mouse") { router.pane = .handMouse }
            }
        }
    }

    private var pairedPhones: [PairedDevice] {
        phone.devices.filter { $0.confirmed }
    }

    private var phoneOn: Bool {
        phone.status == .listening && !pairedPhones.isEmpty
    }

    private var phoneCard: some View {
        ConnectionCard(
            symbol: "iphone",
            title: "iPhone and web",
            unlocks: "The iPhone app, and a web page that shows this Mac's screen so you can click and type from any browser.",
            state: phoneBlocked ? .blocked : (phoneOn ? .on : .off),
            status: phoneStatus
        ) {
            if !pairedPhones.isEmpty {
                SettingsLink {
                    Text("Manage")
                }
            }
            Button("Pair an iPhone…") { showPairing = true }
            Button("Pair a browser…") { showBrowserPairing = true }
        }
    }

    private var phoneBlocked: Bool {
        if case .failed = phone.status { return true }
        return false
    }

    private var phoneStatus: String {
        if case .failed(let why) = phone.status { return why }
        guard let first = pairedPhones.first else { return "Not paired" }
        if phone.status == .off { return "Paired, switched off" }
        return pairedPhones.count == 1 ? "Paired with \(first.name)" : "\(pairedPhones.count) devices paired"
    }

    // MARK: Explore

    private func exploreSection(width: CGFloat) -> some View {
        let panes = Pane.allCases.filter { $0 != .home }
        let tiles: [AnyView] = panes.map { pane in
            AnyView(ExploreTile(pane: pane, detail: detail(for: pane)) {
                router.pane = pane
            })
        }
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Explore", detail: "Everything in one place.")
            EqualGrid(columns: width >= 1180 ? 4 : (width >= 860 ? 3 : 2), items: tiles)
        }
    }

    private func detail(for pane: Pane) -> String {
        let today = Date()
        switch pane {
        case .home:
            return ""
        case .today:
            return today.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .joey:
            return joeyOn ? "Ready" : "Needs a key"
        case .habits:
            let scheduled = store.habits(scheduledOn: today)
            if scheduled.isEmpty { return "None scheduled today" }
            let left = scheduled.filter { !$0.isDone(on: today) }.count
            return left == 0 ? "All done today" : "\(left) left today"
        case .goals:
            let active = store.data.goals.filter { !$0.isComplete }.count
            return active == 0 ? "None yet" : "\(active) active"
        case .tasks:
            let due = store.data.tasks.filter { !$0.isDone && ($0.isOverdue || $0.isDueToday) }.count
            return due == 0 ? "Nothing due" : "\(due) due"
        case .focus:
            if timer.isActive { return "\(timer.timeText) running" }
            return "\(store.focusMinutes(on: today)) min today"
        case .journal:
            return store.log(today).note.isEmpty ? "Not written today" : "Written today"
        case .metrics:
            let count = store.data.metrics.count
            return count == 0 ? "None yet" : "\(count) tracked"
        case .review:
            return "Last 4 weeks"
        case .mail:
            guard mail.isConnected else { return "Not connected" }
            if let unread = mail.unreadCount { return "\(unread) unread" }
            return "Connected"
        case .music:
            if let track = spotify.now { return track.name }
            return spotify.isConnected ? "Connected" : "Not connected"
        case .control:
            return "\(store.data.modes.count) modes"
        case .handMouse:
            return handMouseOn ? "Ready" : "Needs permission"
        case .securityCam:
            return SecurityCam.shared.armed ? "Armed" : "Disarmed"
        case .projects:
            let count = store.data.projects.count
            return count == 0 ? "Scans your folders" : "\(count) saved"
        case .apps:
            return AppShelf.shared.homeDetail
        case .tapIn:
            return TapIn.shared.homeDetail
        case .notes:
            let count = NotesService.shared.notes.count
            return count == 0 ? "Apple Notes" : "\(count) notes"
        case .calendar:
            return CalendarStore.shared.homeDetail
        case .reminders:
            return RemindersStore.shared.homeDetail
        case .contacts:
            return ContactsStore.shared.homeDetail
        case .messages:
            return MessagesStore.shared.homeDetail
        case .shortcuts:
            let count = ShortcutsService.shared.names.count
            return count == 0 ? "Run your Shortcuts" : "\(count) shortcuts"
        case .homeControl:
            return HomeControl.shared.homeDetail
        case .whatsapp:
            let store = WhatsAppStore.shared
            guard store.isOn else { return "Chats and sending" }
            return store.totalUnread == 0 ? "All caught up" : "\(store.totalUnread) unread"
        case .findMy:
            return FindMyStore.shared.homeDetail
        case .iPhone:
            return IPhoneMirror.isRunning ? "Open in a window" : "Use your phone from here"
        case .printer:
            return BambuPrinter.shared.homeDetail
        case .browser:
            let count = BrowserStore.shared.tabs.count
            return count == 0 ? "Tabs and bookmarks" : "\(count) tab\(count == 1 ? "" : "s") open"
        case .sound:
            return SoundStore.shared.currentOutput?.name ?? "Outputs and volume"
        case .cleaner:
            return "Free up space"
        case .gymQuest:
            return GymQuest.shared.homeDetail
        case .morning:
            return MorningRoutine.shared.homeDetail
        case .aboutMe:
            return AboutMe.shared.homeDetail
        case .canva:
            return "Design anything"
        case .translate:
            return "Offline, any language"
        case .parcels:
            let moving = Parcels.shared.active.filter { $0.status != .delivered }.count
            return moving == 0 ? "Track deliveries" : "\(moving) on the way"
        case .weather:
            return "Forecast and rain"
        case .designs:
            return DesignFiles.shared.homeDetail
        case .finds:
            return Finds.shared.homeDetail
        case .toolbox:
            return "\(ToolboxTool.allCases.count) handy tools"
        case .wingman:
            return "What to say next"
        case .flick:
            let count = FlickStation.shared.library.count
            return count == 0 ? "iPhone to Mac" : "\(count) arrived"
        case .deck:
            return "\(DeckStore.shared.page.buttons.compactMap { $0 }.count) buttons"
        case .settings:
            return "Your preferences"
        }
    }
}

// MARK: - Pieces

enum LinkState {
    case on, off, blocked
}

private struct HomeCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
            .cardBackground()
    }
}

private extension View {
    func homeCard() -> some View {
        modifier(HomeCard())
    }
}

/// Lays cards out in rows of equal height.
private struct EqualGrid: View {
    var columns: Int
    var items: [AnyView]

    var body: some View {
        let perRow = max(1, columns)
        let starts = Array(stride(from: 0, to: items.count, by: perRow))
        VStack(spacing: Theme.gap) {
            ForEach(starts, id: \.self) { start in
                let end = min(start + perRow, items.count)
                HStack(alignment: .top, spacing: Theme.gap) {
                    ForEach(Array(start..<end), id: \.self) { index in
                        items[index]
                    }
                    ForEach(Array(0..<(perRow - (end - start))), id: \.self) { _ in
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ConnectionCard<Buttons: View>: View {
    var symbol: String
    var title: String
    var unlocks: String
    var state: LinkState
    var status: String
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                SymbolBadge(symbol: symbol, color: state == .on ? Theme.good : Theme.accent, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(unlocks)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    statusLabel(lines: 1)
                    Spacer(minLength: 8)
                    buttonRow
                }
                VStack(alignment: .leading, spacing: 8) {
                    statusLabel(lines: 2)
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        buttonRow
                    }
                }
            }
        }
        .homeCard()
    }

    private func statusLabel(lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: statusSymbol)
                .foregroundStyle(statusColor)
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttonRow: some View {
        HStack(spacing: 8) {
            buttons()
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var statusSymbol: String {
        switch state {
        case .on: return "checkmark.circle.fill"
        case .off: return "circle.dashed"
        case .blocked: return "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch state {
        case .on: return Theme.good
        case .off: return Color.secondary
        case .blocked: return Theme.ember
        }
    }
}

private struct ExploreTile: View {
    var pane: Pane
    var detail: String
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    SymbolBadge(symbol: pane.symbol, color: Theme.accent, size: 30)
                    Text(pane.title)
                        .font(.headline)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(pane.blurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity, alignment: .topLeading)
            .cardBackground()
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.05 : 0))
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(hovering ? Theme.accent.opacity(0.5) : Theme.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(pane.title). \(pane.blurb)")
    }
}
