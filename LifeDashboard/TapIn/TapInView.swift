import SwiftUI
import AVFoundation

/// Setting up Tap In: the iPhone Shortcut, the welcome, Away mode, your face and alerts.
struct TapInView: View {
    @EnvironmentObject var secrets: Secrets
    @EnvironmentObject var texts: TextLink
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var faces = TapIn.shared.faces

    @AppStorage("tapIn.host") private var host = ""
    @AppStorage(TapInMenuBar.showKey) private var inMenuBar = true
    @State private var copied: String? = nil
    @State private var checkResult = ""
    @State private var alertResult = ""
    @State private var cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var confirmNewToken = false
    @State private var confirmClear = false
    @State private var showingHistory = false
    // Which filter Visitor history opens on ("3 photos to check" opens it on Not checked).
    @State private var historyFilter: VisitorHistorySheet.Filter = .all
    @ObservedObject private var visitors = VisitorHistory.shared
    // "Not me" labels on the photos (TapIn/VisitorNotMe.swift).
    @ObservedObject private var seenAnswers = SeenPhotoAnswers.shared
    @AppStorage(VisitorNotMe.key) private var visitorNotMeOn = false
    // "3 photos to check" in the menu bar panel asks for Visitor history (TapIn/MenuBarUnchecked.swift).
    @ObservedObject private var menuBarUnchecked = MenuBarUnchecked.shared
    @State private var bluetoothDevices: [PhoneNearby.Device] = []
    @State private var phoneResult = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Tap In", subtitle: subtitle) {
                    if tapIn.isOn {
                        Button("Preview welcome") {
                            WelcomeWindow.shared.show(awayFor: nil)
                        }
                        Button {
                            tapIn.leave()
                        } label: {
                            Label("Leave now", systemImage: "lock.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                HStack(alignment: .top, spacing: Theme.gap) {
                    statusPanel
                    welcomePanel
                }
                WelcomeLayoutPanel()
                PinnedAppsPanel()
                ArrivalMusicPanel()
                SpokenGreetingPanel()
                LeavingChecklistPanel()
                LockDuePanel()
                BedtimeAwayPanel()
                LeaveShortcutPanel()
                shortcutPanel
                LocationTapInPanel()
                RoomPresencePanel()
                HStack(alignment: .top, spacing: Theme.gap) {
                    awayPanel
                    facePanel
                }
                alertsPanel
                HStack(alignment: .top, spacing: Theme.gap) {
                    alarmPanel
                    phonePanel
                }
                sightingsPanel
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onAppear {
            if host.isEmpty || !hosts.contains(host) { host = hosts.first ?? "" }
            cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
            tapIn.loadSightings()
            bluetoothDevices = PhoneNearby.pairedDevices()
        }
        .confirmationDialog("Make a new token?", isPresented: $confirmNewToken) {
            Button("New Token", role: .destructive) { tapIn.newToken() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The Shortcut on your iPhone stops working until you paste the new token into it.")
        }
        .sheet(isPresented: $showingHistory) {
            VisitorHistorySheet(startFilter: historyFilter)
        }
        // Opened from the menu bar's "3 photos to check": go straight to Visitor history on Not checked.
        .onAppear { openFromMenuBar() }
        .onChange(of: menuBarUnchecked.openRequested) { _, _ in openFromMenuBar() }
        .confirmationDialog("Move every photo to the Trash?", isPresented: $confirmClear) {
            Button("Move to Trash", role: .destructive) { tapIn.clearSightings() }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Opens Visitor history on "Not checked" when the menu bar panel's line was clicked.
    /// If it's already open on another filter, it's closed and opened again on Not checked.
    private func openFromMenuBar() {
        guard menuBarUnchecked.takeRequest() else { return }
        let reopen = showingHistory
        showingHistory = false
        DispatchQueue.main.asyncAfter(deadline: .now() + (reopen ? 0.4 : 0.15)) {
            historyFilter = .unchecked
            showingHistory = true
        }
    }

    private var subtitle: String {
        guard tapIn.isOn else { return "Tap an NFC tag with your iPhone to come home or leave." }
        switch tapIn.serverStatus {
        case .failed(let problem): return problem
        case .starting: return "Starting…"
        default: return tapIn.state == .home ? "You're home. Tap your tag to leave." : "Away."
        }
    }

    /// Addresses the iPhone can reach this Mac on at home: its Bonjour name first.
    private var hosts: [String] {
        PhoneLink.hostChoices()
            .filter { $0.kind == .name || $0.kind == .home }
            .map { $0.host }
    }

    // MARK: Status

    private var statusPanel: some View {
        Panel("Status") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Listen for the tag", isOn: $tapIn.isOn)
                    .toggleStyle(.switch)
                Toggle("Show in the menu bar panel, with Leave now", isOn: $inMenuBar)
                    .toggleStyle(.switch)
                    .help("Home or away, how long you've been in, and Leave now or Leave in a few minutes, from the Life Dashboard menu bar icon")
                if inMenuBar {
                    // The "Goodnight" moon beside Leave in the evening (TapIn/MenuBarGoodnight.swift).
                    MenuBarGoodnightSettings()
                    // "Hear the greeting again" on the Tap In row after Joey says hello (TapIn/MenuBarGreetingReplay.swift).
                    MenuBarGreetingReplaySettings()
                }
                // "Goodnight" from Shortcuts and Siri: lifedashboard://goodnight (TapIn/ShortcutGoodnight.swift).
                ShortcutGoodnightSettings()
                // "Photos to check" from Shortcuts and Siri: lifedashboard://photos-to-check (TapIn/ShortcutPhotosToCheck.swift).
                ShortcutPhotosToCheckSettings()
                // Ask Joey "any photos to check?" (TapIn/JoeyPhotosToCheck.swift).
                JoeyPhotosToCheckSettings()
                // "Hey Joey, say that again" repeats the spoken greeting (TapIn/GreetingAgain.swift).
                GreetingAgainVoiceSettings()
                // "Goodnight" key on the Stream Deck, next to Hey Joey (TapIn/StreamDeckGoodnight.swift).
                StreamDeckGoodnightSettings()
                // "Leave" key on the Stream Deck, beside Goodnight (TapIn/StreamDeckLeave.swift).
                StreamDeckLeaveSettings()
                // "Away" light on the Stream Deck, beside Leave: read-only (TapIn/StreamDeckAway.swift).
                StreamDeckAwaySettings()
                // "Hear the greeting again" key on the Stream Deck, beside Away (TapIn/StreamDeckGreeting.swift).
                StreamDeckGreetingSettings()
                // Orange dot on the Hey Joey key while photos are waiting (TapIn/StreamDeckHeyJoeyDot.swift).
                StreamDeckHeyJoeyDotSettings()
                // "Photos to check" in the Hey Joey banner (TapIn/HeyJoeyPhotosChip.swift).
                HeyJoeyPhotosChipSettings()
                // "Photos to check" in full-screen Joey (TapIn/JarvisPhotosChip.swift).
                JarvisPhotosChipSettings()
                // "Photos to check" badge on the desktop buddy (TapIn/BuddyPhotosBadge.swift).
                BuddyPhotosBadgeSettings()
                // "Photos to check" in the buddy's bubble when it wakes or is petted (TapIn/BuddyPhotosLine.swift).
                BuddyPhotosLineSettings()
                // "Photos to check" when the buddy is clicked while Hey Joey is off (TapIn/BuddyOffPhotos.swift).
                BuddyOffPhotosSettings()
                // "Photos to check" as a quiet Mac notification after tapping in (TapIn/NotifyPhotosToCheck.swift).
                NotifyPhotosToCheckSettings()
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(statusText)
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                if let lastTap = tapIn.lastTap {
                    Text("Last tap \(lastTap.formatted(.relative(presentation: .named)))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let way = tapIn.lastWay, tapIn.state == .home {
                    Text("Last came in with: \(way.rawValue)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var statusText: String {
        switch tapIn.serverStatus {
        case .off: return "Not listening"
        case .starting: return "Starting…"
        case .listening: return "Listening on port \(TapIn.port)"
        case .failed(let problem): return problem
        }
    }

    private var statusColor: Color {
        switch tapIn.serverStatus {
        case .listening: return Theme.good
        case .failed: return Theme.warn
        default: return .secondary
        }
    }

    // MARK: Welcome

    private var welcomePanel: some View {
        Panel("Welcome") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Show the welcome and launchpad when you tap in", isOn: $tapIn.showWelcome)
                HStack {
                    Toggle("Play a sound when you tap in and when you leave", isOn: $tapIn.playSounds)
                    Spacer()
                    Button { TapInChime.playOn() } label: { Label("On", systemImage: "speaker.wave.2") }
                        .help("Hear the tap-in sound")
                    Button { TapInChime.playOff() } label: { Label("Off", systemImage: "speaker.wave.1") }
                        .help("Hear the leaving sound")
                }
                HStack(spacing: 10) {
                    Text("Say \"Welcome home\" from")
                    DatePicker("From", selection: timeBinding($tapIn.homeFrom), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text("to")
                    DatePicker("Until", selection: timeBinding($tapIn.homeUntil), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                Text("Other times it says \"Welcome back, \(tapIn.firstName)\". Right now it would say \"\(tapIn.greeting)\".")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minutes.wrappedValue * 60))
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    // MARK: The iPhone Shortcut

    private var shortcutPanel: some View {
        Panel("Set up the tag on your iPhone") {
            if !checkResult.isEmpty {
                Text(checkResult)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Check it's listening") { check() }
                .disabled(!tapIn.isOn)
        } content: {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "Open Shortcuts on your iPhone, go to Automation, tap + and choose NFC.")
                    step(2, "Tap Scan, hold the top of the iPhone to your sticker, and name it \"Desk\".")
                    step(3, "Choose Run Immediately, and turn off Notify When Run if you'd rather not see it.")
                    step(4, "Make a new blank automation and add the action Get Contents of URL.")
                    step(5, "Paste the address on the right. Open the action's options: set Method to POST and add a header called X-TapIn-Token with the token as its value.")
                    step(6, "Tap the sticker. The first time, your iPhone asks to find devices on your local network: allow it. The iPhone needs to be on the same Wi-Fi as this Mac.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 12) {
                    if hosts.count > 1 {
                        Picker("Mac's address", selection: $host) {
                            ForEach(hosts, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    copyRow(label: "Address", value: tapIn.shortcutURL(host: host.isEmpty ? "your-mac.local" : host), key: "url")
                    copyRow(label: "Header", value: "X-TapIn-Token", key: "header")
                    copyRow(label: "Token", value: tapIn.token, key: "token", secret: true)
                    HStack {
                        Text("Paths: /tap toggles, /arrive and /leave always do that one thing.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("New token…") { confirmNewToken = true }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                .frame(width: 430)
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.ember.opacity(0.15)))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyRow(label: String, value: String, key: String, secret: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Text(secret ? String(repeating: "•", count: 16) : value)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == key ? "Copied" : "Copy") {
                MacActions.copyToClipboard(value)
                copied = key
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if copied == key { copied = nil }
                }
            }
            .disabled(value.isEmpty)
        }
    }

    /// Asks the listener for its status from this Mac, the way the Shortcut would.
    private func check() {
        checkResult = "Checking…"
        let token = tapIn.token
        Task {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(TapIn.port)/status")!)
            request.timeoutInterval = 5
            request.setValue(token, forHTTPHeaderField: "X-TapIn-Token")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if status == 200 {
                    checkResult = "Working. It answered \"\(json?["said"] as? String ?? "OK")\"."
                } else {
                    checkResult = json?["error"] as? String ?? "It answered with error \(status)."
                }
            } catch {
                checkResult = "No answer: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Away mode

    private var awayPanel: some View {
        Panel("Away mode") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Let the display sleep when you leave", isOn: $tapIn.sleepDisplay)
                Toggle("Watch the camera while you're away", isOn: $tapIn.watchWhileAway)
                Picker("Hot corner to leave", selection: $tapIn.hotCorner) {
                    ForEach(HotCorner.allCases) { corner in
                        Text(corner.title).tag(corner)
                    }
                }
                .frame(maxWidth: 320)
                Text("Push the pointer into that corner and hold it there for a moment, and the Mac goes into Away mode, like tapping your tag. Pick a corner macOS isn't already using (System Settings, Desktop & Dock, Hot Corners).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                cameraRow
                Divider()
                Text("Two Mac settings make this work properly")
                    .font(.callout.weight(.semibold))
                Text("In System Settings, Lock Screen, set \"Require password after screen saver begins or display is turned off\" to Never. Otherwise macOS puts up its own password screen when the display sleeps, and the tag can't get you past it. Tap In's lock covers the screen instead, and a restart still goes to the normal login window.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("In System Settings, Energy, turn on \"Prevent automatic sleeping when the display is off\" and \"Wake for network access\", so the Mac is awake to hear the tag. While you're away Tap In also keeps it from sleeping.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open Lock Screen settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")!)
                    }
                    Button("Open Energy settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Energy-Settings.extension")!)
                    }
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
    }

    @ViewBuilder
    private var cameraRow: some View {
        switch cameraAccess {
        case .authorized:
            Label("Camera allowed", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(Theme.good)
        case .notDetermined:
            Button("Allow the camera") {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
                }
            }
        default:
            HStack {
                Label("Camera is turned off for Life Dashboard", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warn)
                Button("Open Camera settings") {
                    MacControl.openPrivacySettings("Privacy_Camera")
                }
                .buttonStyle(.link)
            }
            .font(.callout)
        }
    }

    // MARK: Your face

    private var facePanel: some View {
        Panel("Your face") {
            Text(faces.isEnrolled ? "\(faces.prints.count) looks learned" : "Not learned yet")
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Text("When the camera sees you while you're away, it won't send an alert. Teach it your face in the light you usually sit in.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if faces.isBusy {
                        ProgressView(value: Double(faces.progress), total: Double(faces.wanted))
                            .frame(width: 140)
                        Button("Stop") { faces.cancel() }
                    } else {
                        Button(faces.isEnrolled ? "Learn again" : "Teach it my face") { faces.learn() }
                            .buttonStyle(.borderedProminent)
                        Button("Test") { faces.test() }
                            .disabled(!faces.isEnrolled)
                        Button("Forget") { faces.forget() }
                            .disabled(!faces.isEnrolled)
                    }
                }
                if !faces.hint.isEmpty {
                    Text(faces.hint)
                        .font(.callout)
                }
                if !faces.message.isEmpty {
                    Text(faces.message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if faces.isEnrolled {
                    HStack {
                        Text("Stricter")
                            .font(.caption)
                        Slider(value: $faces.looseness, in: 0.7...1.5)
                        Text("Looser")
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)

                    Toggle("Let me in when it recognises my face", isOn: $tapIn.unlockOnFace)
                    if tapIn.unlockOnFace && !tapIn.watchWhileAway {
                        Label("Face unlock needs \"Watch the camera while you're away\" switched on in Away mode.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Off is safer. This is a rough match, not Face ID: a photo of you, or someone who looks like you, could get in.")
                        .font(.caption)
                        .foregroundStyle(tapIn.unlockOnFace ? Theme.warn : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Alerts

    private var alertsPanel: some View {
        Panel("Alerts on your phone") {
            if !alertResult.isEmpty {
                Text(alertResult)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Send a test alert") {
                alertResult = "Sending…"
                Task { alertResult = await tapIn.sendTestAlert() }
            }
        } content: {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "Install ntfy from the App Store on your iPhone. It's free and needs no account.")
                    step(2, "In ntfy, tap + and subscribe to the topic on the right. Leave the server as ntfy.sh.")
                    step(3, "Allow its notifications. When someone who isn't you is seen, you get an alert with their photo.")
                    Text("The photo goes through ntfy.sh to reach your phone. The topic is long and random, which is what keeps it to you; anyone who had it could read the alerts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 12) {
                    copyRow(label: "Topic", value: tapIn.alertTopic, key: "topic")
                    HStack {
                        Spacer()
                        Button("New topic") { tapIn.newAlertTopic() }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                    Picker("Alert style", selection: $tapIn.alertStyle) {
                        ForEach(AlertStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(tapIn.alertStyle.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Buttons on the alert: Sound alarm, Show warning, Stop", isOn: $tapIn.alertButtons)
                    if texts.isReady {
                        Toggle("Also send me a text", isOn: $tapIn.textToo)
                    }
                    if let problem = tapIn.alertProblem {
                        Text("Last alert didn't go: \(problem)")
                            .font(.callout)
                            .foregroundStyle(Theme.warn)
                    }
                }
                .frame(width: 430)
            }
        }
    }

    // MARK: Alarm and messages

    private var alarmPanel: some View {
        Panel("Alarm and messages on the Mac") {
            Button("Test the alarm") {
                MacAlarm.shared.ring(for: 3)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Text("While you're away, the alert's buttons can sound a siren on the Mac at full volume, or put a warning on its screen. They work from anywhere, not just at home: the Mac checks for them every ten seconds.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("The warning says")
                        .font(.callout.weight(.semibold))
                    TextField("Warning", text: $tapIn.warningText, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                    if tapIn.warningText != TapIn.defaultWarning {
                        Button("Use the original words") { tapIn.warningText = TapIn.defaultWarning }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                Divider()
                Text("Send your own words to the Mac's screen")
                    .font(.callout.weight(.semibold))
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "In Shortcuts, make a new shortcut called \"Tell my Mac\". Add Ask for Input, then Get Contents of URL.")
                    step(2, "Paste the address below. Set Method to POST and Request Body to JSON.")
                    step(3, "Add three text fields: cmd with the value say, token with your token, and text with Provided Input.")
                    step(4, "Run it while you're away, type a message, and it appears on the lock screen within ten seconds.")
                }
                copyRow(label: "Address", value: tapIn.commandTopic.isEmpty ? "" : PushAlert.server.appendingPathComponent(tapIn.commandTopic).absoluteString, key: "relay")
                copyRow(label: "Token", value: tapIn.token, key: "token2", secret: true)
            }
        }
    }

    // MARK: Phone nearby

    private var phonePanel: some View {
        Panel("When your phone is nearby") {
            if !phoneResult.isEmpty {
                Text(phoneResult)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Check now") { checkPhone() }
                .disabled(tapIn.phoneAddress.isEmpty)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("No photos or alerts while my phone is nearby", isOn: $tapIn.quietWhenPhoneNear)
                if !tapIn.phoneAddress.isEmpty {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(tapIn.phoneNearby == true ? Theme.good : (tapIn.phoneNearby == false ? Theme.warn : Color.secondary))
                            .frame(width: 8, height: 8)
                        Text(phoneStatus)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Picker("Your phone", selection: $tapIn.phoneAddress) {
                        Text("Choose…").tag("")
                        ForEach(bluetoothDevices) { device in
                            Text(device.name).tag(device.id)
                        }
                    }
                    Button {
                        bluetoothDevices = PhoneNearby.pairedDevices()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Look for paired devices again")
                }
                Text("While Tap In is on, the Mac checks for your phone over Bluetooth every 30 seconds. If your phone was there on the last check, or answers when the camera sees someone, nobody is photographed or reported.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your phone has to be paired with this Mac. If it isn't in the list: open Settings, Bluetooth on the iPhone, then on the Mac open System Settings, Bluetooth and click Connect next to it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func checkPhone() {
        phoneResult = "Calling your phone…"
        Task {
            let near = await tapIn.checkPhone()
            phoneResult = near ? "Your phone answered: it's nearby." : "No answer. It's out of range, Bluetooth is off, or it isn't paired."
        }
    }

    private var phoneStatus: String {
        guard let near = tapIn.phoneNearby, let checked = tapIn.phoneCheckedAt else {
            return tapIn.isOn ? "Checking…" : "Checks start when Tap In is listening."
        }
        let when = checked.formatted(date: .omitted, time: .standard)
        return near ? "Nearby (checked at \(when))" : "Not found (checked at \(when))"
    }

    // MARK: Sightings

    private var sightingsPanel: some View {
        Panel("Seen while you were away") {
            // "3 photos to check" (TapIn/VisitorUnchecked.swift), off at first.
            VisitorUncheckedLink(sightings: tapIn.sightings) {
                historyFilter = .unchecked
                showingHistory = true
            }
            Button("Visitor history") {
                historyFilter = .all
                showingHistory = true
            }
                .buttonStyle(.link)
                .disabled(tapIn.sightings.isEmpty)
            Button("Show in Finder") {
                NSWorkspace.shared.open(tapIn.sightingsFolder)
            }
            .buttonStyle(.link)
            Button("Clear…") { confirmClear = true }
                .buttonStyle(.link)
                .disabled(tapIn.sightings.isEmpty)
        } content: {
            if tapIn.sightings.isEmpty {
                EmptyHint(symbol: "eye", title: "No one so far", message: "Photos of anyone the camera sees while you're away show up here.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                    ForEach(tapIn.sightings.prefix(24)) { sighting in
                        SightingTile(sighting: sighting, isMine: visitors.isMine(sighting),
                                     isNotMe: visitorNotMeOn && seenAnswers.answer(for: sighting) == .notMe)
                    }
                }
            }
        }
    }
}

private struct SightingTile: View {
    let sighting: TapIn.Sighting
    var isMine = false
    /// Said "Not me" (TapIn/VisitorNotMe.swift).
    var isNotMe = false
    @State private var image: NSImage? = nil

    var body: some View {
        Button {
            NSWorkspace.shared.open(sighting.url)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    // Marked "It was me" in Visitor history.
                    if isMine {
                        Label("You", systemImage: "person.fill.checkmark")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                            .padding(6)
                    } else if isNotMe {
                        VisitorNotMeBadge()
                    }
                }
                Text(sighting.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .task(id: sighting.url) {
            image = NSImage(contentsOf: sighting.url)
        }
    }
}
