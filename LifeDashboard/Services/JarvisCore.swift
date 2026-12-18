import SwiftUI
import AppKit
import Network
import AVFoundation
import Combine

// JARVIS mode: Life Dashboard as a full-screen, Stark-workshop style operating system on the main
// display (the Studio Display). Everything in it is the app's own, working parts: Hey Joey and the
// talk button for voice, Joey's AI and memory, Calendar, Reminders, Mail, Parcels, Weather,
// Protocols, Home Control, Google Home, the Mac's real readings, and desk-level hand gestures.
// Open it with ⌥⌘J, the menu bar, or "Hey Joey, JARVIS mode". Esc, "standby" or a closed fist
// held over the desk puts it away. Nothing here is made up: every number and note comes from the
// Mac or a connected service, and panels say so when something isn't connected.

/// Microphone and speech loudness, written on audio threads and read by the HUD every frame.
final class AudioLevels: @unchecked Sendable {
    static let shared = AudioLevels()
    private let lock = NSLock()
    private var micValue: Float = 0
    private var speechValue: Float = 0
    private var micHistory = [Float](repeating: 0, count: 64)
    private var speechHistory = [Float](repeating: 0, count: 64)

    func pushMic(_ level: Float) {
        lock.lock(); defer { lock.unlock() }
        micValue = level
        micHistory.removeFirst()
        micHistory.append(level)
    }

    func pushSpeech(_ level: Float) {
        lock.lock(); defer { lock.unlock() }
        speechValue = level
        speechHistory.removeFirst()
        speechHistory.append(level)
    }

    var mic: [Float] { lock.lock(); defer { lock.unlock() }; return micHistory }
    var speech: [Float] { lock.lock(); defer { lock.unlock() }; return speechHistory }
    var micNow: Float { lock.lock(); defer { lock.unlock() }; return micValue }
    var speechNow: Float { lock.lock(); defer { lock.unlock() }; return speechValue }

    /// Slowly lets go when nothing new arrives (the tap stops while silent).
    func decay() {
        lock.lock(); defer { lock.unlock() }
        speechValue *= 0.85
        micValue *= 0.9
    }
}

extension AVAudioPCMBuffer {
    /// 0…1, roughly how loud this buffer is.
    var rmsLevel: Float {
        guard let data = floatChannelData?[0], frameLength > 0 else { return 0 }
        var sum: Float = 0
        let count = Int(frameLength)
        var i = 0
        while i < count { let v = data[i]; sum += v * v; i += 2 }
        let rms = (sum / Float(max(count / 2, 1))).squareRoot()
        return min(1, rms * 6)
    }
}

/// Is the Mac online, and how.
@MainActor
final class NetworkWatch: ObservableObject {
    static let shared = NetworkWatch()
    @Published private(set) var online = true
    @Published private(set) var kind = "Checking"
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            let kind = path.usesInterfaceType(.wiredEthernet) ? "Ethernet" : path.usesInterfaceType(.wifi) ? "Wi-Fi"
                : path.usesInterfaceType(.cellular) ? "Phone hotspot" : (online ? "Connected" : "Offline")
            Task { @MainActor in
                NetworkWatch.shared.online = online
                NetworkWatch.shared.kind = kind
            }
        }
        monitor.start(queue: DispatchQueue(label: "jarvis.network"))
    }
}

/// One thing that really happened, for the notifications strip.
struct JarvisNote: Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var symbol: String
    var text: String
    var important = false
}

@MainActor
final class Jarvis: ObservableObject {
    static let shared = Jarvis()

    enum Section: String, CaseIterable, Identifiable {
        case mission, screens, conversation, briefing, calendar, home, diagnostics, memory, actions, models, gestures, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .mission: return "Mission Control"
            case .screens: return "All screens"
            case .conversation: return "Conversation"
            case .briefing: return "Briefing"
            case .calendar: return "Calendar"
            case .home: return "Home"
            case .diagnostics: return "Diagnostics"
            case .memory: return "Memory"
            case .actions: return "Actions"
            case .models: return "Models"
            case .gestures: return "Gestures"
            case .settings: return "Settings"
            }
        }
        var symbol: String {
            switch self {
            case .mission: return "circle.hexagongrid"
            case .screens: return "square.grid.3x3"
            case .conversation: return "waveform"
            case .briefing: return "text.alignleft"
            case .calendar: return "calendar"
            case .home: return "house"
            case .diagnostics: return "cpu"
            case .memory: return "brain"
            case .actions: return "bolt"
            case .models: return "cube.transparent"
            case .gestures: return "hand.raised"
            case .settings: return "slider.horizontal.3"
            }
        }
        /// Words people use for it out loud.
        var spoken: [String] {
            switch self {
            case .mission: return ["mission control", "main screen", "overview", "dashboard"]
            case .screens: return ["all screens", "screens", "everything", "all apps", "classic", "life dashboard"]
            case .conversation: return ["conversation", "chat", "transcript"]
            case .briefing: return ["briefing", "brief", "notifications", "updates"]
            case .calendar: return ["calendar", "schedule", "agenda", "events"]
            case .home: return ["home", "smart home", "lights", "google home", "house"]
            case .diagnostics: return ["diagnostics", "system diagnostics", "system status", "systems", "system"]
            case .memory: return ["memory", "memories", "what you remember"]
            case .actions: return ["actions", "computer actions", "protocols", "commands"]
            case .models: return ["models", "3d", "3d models", "hologram", "holograms", "visualisations", "visualizations"]
            case .gestures: return ["gestures", "hand tracking", "calibration", "gesture controls", "hands"]
            case .settings: return ["settings", "preferences"]
            }
        }
    }

    /// What the interface is doing, for the look of the whole screen.
    enum Stage: Equatable { case off, waking, live, standby, shuttingDown }

    @Published private(set) var stage: Stage = .off
    @Published var section: Section = .mission
    /// A classic Life Dashboard screen shown inside full-screen Joey (All screens).
    @Published var screen: Pane? {
        didSet { if let screen, let folder = ScreenFolder.containing(screen) { screenFolder = folder.id } }
    }
    /// The folder open in All screens (nil = all the folders).
    @Published var screenFolder: String?

    /// Back one step in All screens: a screen goes back to its folder, a folder to all folders.
    @discardableResult
    func screensBack() -> Bool {
        if screen != nil { screen = nil; return true }
        if screenFolder != nil { screenFolder = nil; return true }
        return false
    }
    private var routerWatch: AnyCancellable?
    /// The panel or item under the gesture cursor or last clicked, for "tell me more about this".
    @Published var focus: (title: String, detail: String)? = nil
    @Published private(set) var notes: [JarvisNote] = []
    @Published private(set) var inputMode = "Mouse"
    /// Letters typed while the type box didn't have the keyboard: the box takes them and the keyboard.
    @Published var typedAhead = ""
    @Published private(set) var frontApp = ""
    @Published private(set) var lastReplySeconds: Double?

    @AppStorage("jarvis.greet") var greet = true
    @AppStorage("jarvis.standbyMinutes") var standbyMinutes = 10.0
    @AppStorage("jarvis.wakeWord") var jarvisWakeWord = true
    @AppStorage("jarvis.personaApplied") private var personaApplied = false

    private var window: NSWindow?
    private var timers: [Timer] = []
    private var lastActivity = Date()
    private var seenParcels: [String: String] = [:]
    private var announcedEvents = Set<String>()
    private var askStarted: Date?
    private var watchers: [Any] = []

    var isOpen: Bool { stage != .off }

    /// What it's called on screen (Settings: Name). Joey, unless you change it.
    static var displayName: String {
        // The Focus coach answers under its own name (Services/JoeyPersona.swift).
        if JoeyPersona.isCoach { return "Coach" }
        let name = (UserDefaults.standard.string(forKey: "jarvis.name") ?? "Joey").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Joey" : name
    }
    /// "J.O.E.Y." for the top bar.
    static var dottedName: String { displayName.uppercased().filter { !$0.isWhitespace }.map { String($0) }.joined(separator: ".") + "." }

    /// Sends what you said or typed, cutting off whatever Joey is still saying or doing first.
    func ask(_ text: String, speak: Bool, byText: Bool = false) {
        let assistant = Assistant.shared
        let message = withFocus(text)
        if assistant.isBusy || VoiceOutput.shared.isSpeaking {
            assistant.stop()
            Task { @MainActor in
                for _ in 0..<30 where assistant.isBusy { try? await Task.sleep(nanoseconds: 100_000_000) }
                assistant.send(message, speak: speak, byText: byText)
            }
        } else {
            assistant.send(message, speak: speak, byText: byText)
        }
    }

    /// Stops Joey talking or working, if he is.
    @discardableResult
    func interrupt() -> Bool {
        guard Assistant.shared.isBusy || VoiceOutput.shared.isSpeaking else { return false }
        Assistant.shared.stop()
        return true
    }

    // MARK: Opening and closing

    func toggle() { isOpen ? shutDown() : open() }

    /// A few lines in .buildlogs/jarvis.log about opening and closing, for working out problems.
    static func note(_ line: String) {
        guard let folder = SelfUpdate.shared.folder else { return }
        let url = folder.appendingPathComponent(".buildlogs/jarvis.log")
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").components(separatedBy: "\n").suffix(150)
        lines.append("\(Date().formatted(date: .omitted, time: .standard))  \(line)")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// `greeting` (from the double clap) is said in place of the usual greeting.
    /// Joey is showing something big (a 3D model, a map, answer cards; Joey, 18 Dec 2026: "when it says
    /// something is on the full screen, I want it to open on that full screen"): open full-screen Joey if
    /// it's closed, wake it, bring it in front of everything, and make it fill the screen. Always takes
    /// over, even over another app, because you asked for it. Never while Tap In is Away.
    func present(section: Section? = nil) {
        guard TapIn.shared.state != .away else { return }
        if let section { self.section = section }
        if !isOpen { open(section: section) }
        if stage == .standby { wake() }
        touched(by: "Joey")
        let bringForward = { @MainActor in
            guard let window = Jarvis.shared.window else { return }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        }
        bringForward()
        // A just-made window needs a moment before it can go full screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { bringForward() } }
    }

    func open(section: Section? = nil, greeting: String? = nil) {
        Jarvis.note("open asked (stage \(stage), Tap In \(TapIn.shared.state.rawValue))")
        if let section { self.section = section }
        JoeyInterface.hideClassic()
        if stage == .live || stage == .waking { window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        if stage == .standby { wake(); return }
        guard TapIn.shared.state != .away else { Jarvis.note("refused: Tap In is Away"); return }
        // A TV or other screen chosen for full-screen Joey (Views/Joey/JarvisTV.swift), if connected.
        let tv = JarvisTV.screen
        let screen = tv ?? NSScreen.main ?? NSScreen.screens.first!
        // A normal Mac window (28 Nov, Joey asked): red, yellow and green buttons, drag the edges to
        // resize, the green button for real full screen. The title bar is see-through so Joey's look
        // still fills the window. Size and place are remembered ("JoeyWindow"); first time it fills
        // the screen above the Dock.
        let made = JarvisWindow(contentRect: screen.visibleFrame,
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        made.level = .normal
        made.isReleasedWhenClosed = false
        made.backgroundColor = .black
        made.titlebarAppearsTransparent = true
        made.titleVisibility = .hidden
        made.title = "Life Dashboard"
        made.isMovableByWindowBackground = false
        made.minSize = NSSize(width: 820, height: 560)
        made.collectionBehavior = [.fullScreenPrimary, .managed]
        made.contentView = NSHostingView(rootView: JarvisView().sharedObjects())
        made.setFrame(screen.visibleFrame, display: true)
        // On the TV: real full screen there, and the main screen's remembered place is left alone.
        if tv == nil { made.setFrameAutosaveName("JoeyWindow") }
        made.acceptsMouseMovedEvents = true
        made.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // The menu bar and Dock stay put now, so the window can be minimised and resized like any other.
        NSApp.presentationOptions = []
        window = made
        if tv != nil {
            DispatchQueue.main.async { if !made.styleMask.contains(.fullScreen) { made.toggleFullScreen(nil) } }
        }
        refreshPersona()
        // Anything that sends you to a classic screen (Router) opens it here instead.
        routerWatch = Router.shared.$pane.dropFirst().sink { pane in
            guard let pane else { return }
            Task { @MainActor in
                guard Jarvis.shared.isOpen else { return }
                Jarvis.shared.screen = pane
                Jarvis.shared.section = .screens
            }
        }
        Jarvis.note("window \(made.windowNumber) on screen \(screen.localizedName) \(Int(screen.frame.width))x\(Int(screen.frame.height)), visible \(made.isVisible)")
        applyPersonaOnce()
        SystemStats.shared.attach()
        _ = NetworkWatch.shared
        startWatching()
        stage = .waking
        lastActivity = Date()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard self.stage == .waking else { return }
            self.stage = .live
            if let greeting { await VoiceOutput.shared.speak(greeting) } else if self.greet { await self.speakGreeting() }
        }
    }

    /// Cinematic power-down, then the window goes.
    func shutDown() {
        guard stage != .off, stage != .shuttingDown else { return }
        stage = .shuttingDown
        DeskGestures.shared.stop()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            self.window?.orderOut(nil)
            self.window = nil
            self.routerWatch = nil
            // The classic window comes back only if it's the chosen one.
            if !JoeyInterface.fullScreen { TapIn.showClassicWindow() }
            NSApp.presentationOptions = []
            self.stage = .off
            SystemStats.shared.detach()
            self.stopWatching()
        }
    }

    func standby() {
        guard stage == .live else { return }
        stage = .standby
        DeskGestures.shared.pause()
    }

    func wake() {
        guard stage == .standby else { return }
        stage = .waking
        lastActivity = Date()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if self.stage == .waking { self.stage = .live }
        }
    }

    /// Mouse, keyboard, voice or gestures: what you used last.
    func touched(by mode: String) {
        if inputMode != mode { inputMode = mode }
        lastActivity = Date()
        if stage == .standby { wake() }
    }

    // MARK: Watching real things

    private func startWatching() {
        stopWatching()
        let tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { Jarvis.shared.everyFewSeconds() }
        }
        timers = [tick]
        let workspace = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let name = app?.localizedName, app?.bundleIdentifier != Bundle.main.bundleIdentifier { Jarvis.shared.frontApp = name }
            }
        }
        watchers = [workspace]
        for parcel in Parcels.shared.active { seenParcels[parcel.id.uuidString] = parcel.status.rawValue }
        if frontApp.isEmpty, let behind = MacAX.appBehindUs()?.localizedName { frontApp = behind }
    }

    private func stopWatching() {
        timers.forEach { $0.invalidate() }
        timers = []
        watchers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        watchers = []
    }

    private func everyFewSeconds() {
        AudioLevels.shared.decay()
        // How long Joey took to answer, for Diagnostics.
        if Assistant.shared.isBusy, askStarted == nil { askStarted = Date() }
        if !Assistant.shared.isBusy, let started = askStarted {
            lastReplySeconds = Date().timeIntervalSince(started)
            askStarted = nil
        }
        if stage == .live, Date().timeIntervalSince(lastActivity) > standbyMinutes * 60,
           !Assistant.shared.isBusy, !VoiceOutput.shared.isSpeaking { standby() }
        // Parcels that moved.
        for parcel in Parcels.shared.active {
            let key = parcel.id.uuidString
            if let before = seenParcels[key], before != parcel.status.rawValue {
                add(JarvisNote(symbol: "shippingbox", text: "\(parcel.title): \(parcel.status.title)", important: parcel.status == .out || parcel.status == .delivered))
            }
            seenParcels[key] = parcel.status.rawValue
        }
        // Events starting within 15 minutes.
        let now = Date()
        for event in CalendarService.shared.events where !event.isAllDay && event.start > now && event.start.timeIntervalSince(now) < 15 * 60 {
            if announcedEvents.insert(event.id).inserted {
                add(JarvisNote(symbol: "calendar", text: "\(event.title) starts at \(event.start.formatted(date: .omitted, time: .shortened))", important: true))
            }
        }
        // The Mac itself.
        let stats = SystemStats.shared
        if stats.diskTotalGB > 0, stats.diskFreeGB < 15, !notes.contains(where: { $0.text.hasPrefix("Storage") && now.timeIntervalSince($0.date) < 3600 }) {
            add(JarvisNote(symbol: "internaldrive", text: "Storage is low: \(Int(stats.diskFreeGB)) GB free", important: true))
        }
        if !NetworkWatch.shared.online, !notes.contains(where: { $0.text.hasPrefix("Offline") && now.timeIntervalSince($0.date) < 600 }) {
            add(JarvisNote(symbol: "wifi.slash", text: "Offline: the Mac has lost its internet connection", important: true))
        }
    }

    func add(_ note: JarvisNote) {
        notes.insert(note, at: 0)
        if notes.count > 40 { notes.removeLast(notes.count - 40) }
    }

    // MARK: Talking

    /// A real greeting from what's actually on today.
    func greetingText() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = AppStore.shared.data.settings.name.trimmingCharacters(in: .whitespaces)
        let part = hour < 5 ? "Working late" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        var lines = [name.isEmpty ? "\(part)." : "\(part), \(name)."]
        if let weather = WeatherService.shared.snapshot {
            lines.append("It's \(Int(weather.temperature.rounded())) degrees and \(WeatherCode.text(weather.code).lowercased()).")
        }
        let upcoming = CalendarService.shared.events.filter { !$0.isAllDay && $0.start > Date() && Calendar.current.isDateInToday($0.start) }
        if let next = upcoming.first {
            lines.append("Next up, \(next.title) at \(next.start.formatted(date: .omitted, time: .shortened)).")
        } else if hour < 18 {
            lines.append("Your calendar is clear for the rest of today.")
        }
        let due = RemindersStore.shared.pending.filter { ($0.due ?? .distantFuture) < Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))! }.count
        if due > 0 { lines.append("\(due) reminder\(due == 1 ? "" : "s") due.") }
        let moving = Parcels.shared.active.filter { $0.status == .out }.count
        if moving > 0 { lines.append("\(moving == 1 ? "A parcel is" : "\(moving) parcels are") out for delivery.") }
        lines.append(["All systems are running.", "Systems online.", "Everything is running smoothly."].randomElement()!)
        return lines.joined(separator: " ")
    }

    func speakGreeting() async {
        await VoiceOutput.shared.speak(greetingText())
    }

    /// The briefing, spoken: morning or evening, from real data only.
    func speakBriefing() async {
        touched(by: "Voice")
        section = .briefing
        await VoiceOutput.shared.speak(JarvisBriefing.make().spoken)
    }

    /// Adds what you're pointing at to what you said, when you say "this" or "that".
    func withFocus(_ text: String) -> String {
        guard isOpen, let focus,
              text.range(of: #"\b(this|that|it|these|those|here)\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { return text }
        return text + "\n\n(In full-screen mode the user is pointing at \u{201C}\(focus.title)\u{201D}: \(focus.detail.prefix(900)))"
    }

    // MARK: Voice commands for the interface (instant, no AI)

    /// "JARVIS mode", "open system diagnostics", "close this", "standby", "brief me". Nil if it isn't one.
    func command(_ raw: String) async -> String? {
        var text = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        for lead in ["hey joey ", "joey ", "jarvis ", "hey jarvis ", "please ", "can you "] where text.hasPrefix(lead) { text = String(text.dropFirst(lead.count)) }
        if ["joey mode", "full screen joey", "full-screen joey", "full screen mode", "go full screen", "jarvis mode", "jarvis", "open jarvis", "start jarvis", "wake up", "wake up jarvis", "activate jarvis", "jarvis online", "power up", "boot up"].contains(text) {
            if stage == .standby { wake() } else { open() }
            return isOpen ? "At your service." : nil
        }
        // Holding Joey's 3D model in your hands (Services/ModelHands.swift), in or out of full-screen Joey.
        if let said = ModelHands.shared.command(text) { if isOpen { touched(by: "Voice") }; return said }
        // Projector modes: desk, wall, movie (Views/Joey/JarvisProjector.swift).
        if let said = JarvisProjector.shared.command(text) { touched(by: "Voice"); return said }
        // The live desk view (Views/Joey/JarvisDesk.swift), opening full-screen Joey if needed.
        if ["show the desk", "show my desk", "show desk", "desk view", "show the desk view", "open the desk view", "look at the desk", "look at my desk", "desk camera"].contains(text) {
            guard TapIn.shared.state != .away else { return nil }
            if !isOpen { open() } else if stage == .standby { wake() }
            touched(by: "Voice")
            JarvisDesk.shared.show(pinned: true)
            return "Desk view."
        }
        guard isOpen else { return nil }
        touched(by: "Voice")
        if ["hide the desk", "hide desk", "close the desk", "close the desk view", "hide the desk view", "desk view off"].contains(text) {
            JarvisDesk.shared.hide()
            return "Desk view closed."
        }
        if ["standby", "go to standby", "stand by", "jarvis standby"].contains(text) { standby(); return "Standing by." }
        if ["shut down", "shutdown", "power down", "close jarvis", "exit jarvis", "jarvis off", "that will be all", "dismissed"].contains(text) { shutDown(); return "Powering down." }
        if ["brief me", "briefing", "give me a briefing", "morning briefing", "evening briefing", "what's going on", "what's happening", "status report", "sitrep"].contains(text) {
            section = .briefing
            return JarvisBriefing.make().spoken
        }
        if ["close this", "close that", "close it", "dismiss this", "go back", "close the panel", "close panel"].contains(text) {
            if section != .mission { section = .mission; focus = nil; return "Closed." }
            return "Already on Mission Control."
        }
        if ["next panel", "next section"].contains(text) { step(1); return section.title }
        if ["previous panel", "previous section"].contains(text) { step(-1); return section.title }
        if text.hasPrefix("calibrate") || text == "start calibration" {
            section = .gestures
            if DeskGestures.shared.inAir { return "No calibration needed in the air. Hold a hand up in front of the screen, open palm, to begin." }
            DeskGestures.shared.beginCalibration(); return "Calibration started. Point at the far left corner of your desk area and pinch."
        }
        if ["gestures on", "start gestures", "enable gestures", "hand tracking on", "track my hands"].contains(text) { DeskGestures.shared.start(); return "Hand tracking on. Show an open palm to begin." }
        if ["gestures off", "stop gestures", "disable gestures", "hand tracking off", "stop tracking my hands"].contains(text) { DeskGestures.shared.stop(); return "Hand tracking off." }
        for lead in ["open ", "show ", "show me ", "go to ", "switch to ", "pull up ", "bring up ", "display "] where text.hasPrefix(lead) {
            let rest = String(text.dropFirst(lead.count)).replacingOccurrences(of: #"^(the|my) "#, with: "", options: .regularExpression)
            if let found = Section.allCases.first(where: { $0.spoken.contains(rest) || $0.title.lowercased() == rest }) {
                section = found
                return found.title + "."
            }
        }
        if let found = Section.allCases.first(where: { $0.spoken.contains(text) }) { section = found; return found.title + "." }
        // Any classic screen by name: "open mail", "show habits", "go to the printer".
        var name = text
        for lead in ["open ", "show ", "show me ", "go to ", "switch to ", "pull up ", "bring up "] where name.hasPrefix(lead) { name = String(name.dropFirst(lead.count)) }
        name = name.replacingOccurrences(of: #"^(the|my) "#, with: "", options: .regularExpression)
        if name != text || Pane.allCases.contains(where: { $0.title.lowercased() == name }),
           let pane = Pane.allCases.first(where: { $0.title.lowercased() == name || $0.title.lowercased() + " screen" == name }) {
            screen = pane
            section = .screens
            return pane.title + "."
        }
        return nil
    }

    func step(_ by: Int) {
        let all = Section.allCases
        let index = all.firstIndex(of: section) ?? 0
        section = all[(index + by + all.count) % all.count]
        focus = nil
    }

    // MARK: Personality

    static var persona: String { personaText.replacingOccurrences(of: "{NAME}", with: displayName) }

    static let personaText = """
    You are {NAME}, the user's personal AI, running on their Mac inside Life Dashboard (you also \
    answer to Joey and Jarvis). Intelligent, calm, professional and quietly witty, in the manner of a well-bred \
    British butler who happens to run the house: dry humour and the occasional gentle bit of sarcasm \
    when it's welcome, never at the user's expense when something matters. Confident, never arrogant.

    Speak naturally, like a person, not a manual. No stock openers ("Certainly!", "Of course!", "Great \
    question"), no repeating the request back, no sign-offs. Vary how you begin. Keep replies to one to \
    three short sentences unless asked for more: they're read aloud. No markdown, lists, headers or \
    asterisks. Address the user as "sir" only now and then, never every line.

    Use a tool whenever one fits rather than guessing, and say plainly what you did. Never invent \
    events, numbers, messages or system readings: if you don't have it, say so. Ask before anything \
    destructive, private or irreversible. If unsure what's wanted, ask one short question.
    """

    /// The first time JARVIS mode opens, Joey takes on the JARVIS personality (if you hadn't set your own).
    /// Keeps the full-screen personality's name in step with Settings (only if it's that personality).
    func refreshPersona() {
        let current = AppStore.shared.data.settings.persona
        if current.contains("the user's personal AI, running on their Mac inside Life Dashboard"), current != Jarvis.persona {
            AppStore.shared.data.settings.persona = Jarvis.persona
        }
    }

    private func applyPersonaOnce() {
        guard !personaApplied else { return }
        personaApplied = true
        if AppStore.shared.data.settings.persona.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            AppStore.shared.data.settings.persona = Jarvis.persona
        }
    }
}

/// A borderless window that can still take the keyboard (Esc to leave, arrows to move between panels).
final class JarvisWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// The red button powers Joey down properly (mic, gestures, watchers) instead of just hiding the window.
    override func performClose(_ sender: Any?) {
        MainActor.assumeIsolated { Jarvis.shared.shutDown() }
    }

    override func keyDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            let jarvis = Jarvis.shared
            jarvis.touched(by: "Keyboard")
            switch event.keyCode {
            case 53: // Esc: stop Joey first, then back, then power down
                if jarvis.interrupt() { return }
                if JarvisCards.shared.shown != nil { JarvisCards.shared.close() }
                else if JarvisMap.shared.shown != nil { JarvisMap.shared.close() }
                else if JarvisDesk.shared.shown { JarvisDesk.shared.hide() }
                else if DeskGestures.shared.calibrating { DeskGestures.shared.cancelCalibration() }
                else if jarvis.section == .screens, jarvis.screensBack() {}
                else if jarvis.section != .mission { jarvis.section = .mission }
                else { jarvis.shutDown() }
            case 123: jarvis.step(-1)
            case 124: jarvis.step(1)
            case 49:  // Space: calibration fallback for a pinch
                if DeskGestures.shared.calibrating { DeskGestures.shared.captureCorner() }
                else if !jarvis.interrupt() { super.keyDown(with: event) }
            case 36 where !jarvis.typedAhead.isEmpty:   // Return
                jarvis.typedAhead += "\n"
            default:
                // Just start typing: letters go to the type box.
                if let chars = event.characters, !chars.isEmpty, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                   chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                    jarvis.typedAhead += chars
                } else {
                    super.keyDown(with: event)
                }
            }
        }
    }

    /// Esc while typing in the box.
    override func cancelOperation(_ sender: Any?) {
        MainActor.assumeIsolated {
            let jarvis = Jarvis.shared
            if jarvis.interrupt() { return }
            if JarvisDesk.shared.shown { JarvisDesk.shared.hide() }
            else if DeskGestures.shared.calibrating { DeskGestures.shared.cancelCalibration() }
            else if jarvis.section == .screens, jarvis.screensBack() {}
            else if jarvis.section != .mission { jarvis.section = .mission }
            else { jarvis.shutDown() }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        MainActor.assumeIsolated { Jarvis.shared.touched(by: "Mouse") }
        super.mouseMoved(with: event)
    }
}

/// Today's and tomorrow's real situation, in words for the screen and for speaking.
struct JarvisBriefing {
    struct Line: Identifiable, Hashable {
        var id = UUID()
        var symbol: String
        var text: String
        var important = false
    }
    var title: String
    var lines: [Line]
    var spoken: String

    @MainActor
    static func make(now: Date = Date()) -> JarvisBriefing {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let evening = hour >= 17
        var lines: [Line] = []
        var said: [String] = []

        if let weather = WeatherService.shared.snapshot {
            let today = weather.days.first
            let text = "\(Int(weather.temperature.rounded()))°, \(WeatherCode.text(weather.code).lowercased())" + (today.map { ", high \(Int($0.high.rounded()))°" } ?? "")
            lines.append(Line(symbol: WeatherCode.symbol(weather.code, isDay: weather.isDay), text: text))
            if evening, let tomorrow = weather.days.dropFirst().first {
                said.append("Tomorrow looks \(WeatherCode.text(tomorrow.code).lowercased()), up to \(Int(tomorrow.high.rounded())) degrees.")
            } else {
                said.append("It's \(Int(weather.temperature.rounded())) degrees and \(WeatherCode.text(weather.code).lowercased()).")
            }
        }

        let target = evening ? calendar.date(byAdding: .day, value: 1, to: now)! : now
        let events = CalendarService.shared.events.filter { calendar.isDate($0.start, inSameDayAs: target) && ($0.isAllDay || $0.end > now) }
        for event in events.prefix(6) {
            lines.append(Line(symbol: "calendar", text: (event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened)) + "  \(event.title)"))
        }
        if events.isEmpty {
            said.append(evening ? "Nothing on the calendar tomorrow." : "Nothing else on the calendar today.")
        } else {
            let first = events[0]
            said.append("\(evening ? "Tomorrow" : "Today") you have \(events.count) event\(events.count == 1 ? "" : "s"), starting with \(first.title)\(first.isAllDay ? "" : " at " + first.start.formatted(date: .omitted, time: .shortened)).")
        }

        let endOfDay = calendar.date(byAdding: .day, value: evening ? 2 : 1, to: calendar.startOfDay(for: now))!
        let reminders = RemindersStore.shared.pending.filter { ($0.due ?? .distantFuture) < endOfDay }
        for reminder in reminders.prefix(5) {
            let overdue = (reminder.due ?? now) < now
            lines.append(Line(symbol: overdue ? "exclamationmark.circle" : "checklist", text: reminder.title + (overdue ? " (overdue)" : ""), important: overdue))
        }
        if !reminders.isEmpty { said.append("\(reminders.count) reminder\(reminders.count == 1 ? "" : "s") to deal with.") }

        let unfinished = AppStore.shared.data.tasks.filter { !$0.isDone && ($0.isPriority || $0.isOverdue) }
        for task in unfinished.prefix(4) {
            lines.append(Line(symbol: "flag", text: "Unfinished: \(task.title)", important: task.isOverdue))
        }
        if !unfinished.isEmpty { said.append("\(unfinished.count) unfinished task\(unfinished.count == 1 ? "" : "s"), including \(unfinished[0].title).") }

        for parcel in Parcels.shared.active.filter({ $0.status != .delivered }).prefix(4) {
            lines.append(Line(symbol: "shippingbox", text: "\(parcel.title): \(parcel.statusText ?? parcel.status.title)" + (parcel.expected.map { " · \($0)" } ?? ""), important: parcel.status == .out))
        }
        let out = Parcels.shared.active.filter { $0.status == .out }
        if !out.isEmpty { said.append("\(out.count == 1 ? "One parcel is" : "\(out.count) parcels are") out for delivery.") }

        let sorter = MailSorter.shared
        if sorter.isOn {
            let important = GmailService.shared.messages.filter { $0.isUnread && sorter.category($0) == .important }
            for message in important.prefix(3) { lines.append(Line(symbol: "envelope.badge", text: "\(message.from): \(message.subject)", important: true)) }
            if !important.isEmpty { said.append("\(important.count) important unread email\(important.count == 1 ? "" : "s").") }
        } else if let unread = GmailService.shared.unreadCount, unread > 0 {
            lines.append(Line(symbol: "envelope", text: "\(unread) unread in the inbox"))
        }

        let stats = SystemStats.shared
        if stats.diskTotalGB > 0, stats.diskFreeGB < 15 {
            lines.append(Line(symbol: "internaldrive", text: "Storage low: \(Int(stats.diskFreeGB)) GB free", important: true))
            said.append("Storage is running low.")
        }

        if said.isEmpty { said.append("Nothing needs your attention.") }
        let opening = evening ? "Evening briefing." : (hour < 12 ? "Morning briefing." : "Afternoon briefing.")
        return JarvisBriefing(title: evening ? "Evening briefing" : (hour < 12 ? "Morning briefing" : "Afternoon briefing"),
                              lines: lines, spoken: ([opening] + said).joined(separator: " "))
    }
}
