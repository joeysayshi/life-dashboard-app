import SwiftUI
import AppKit

// The sections of JARVIS mode, each built on the app's real data and services.

struct JarvisSectionView: View {
    var section: Jarvis.Section

    @ViewBuilder
    var body: some View {
        if section == .screens {
            ScreensSection()
        } else if section == .settings {
            JarvisSettingsSection()
        } else {
            scrolling
        }
    }

    private var scrolling: some View {
        ScrollView(.vertical, showsIndicators: false) {
            Group {
                switch section {
                case .mission, .screens: EmptyView()
                case .conversation: ConversationSection()
                case .briefing: BriefingSection()
                case .calendar: CalendarSection()
                case .home: HomeSection()
                case .diagnostics: DiagnosticsSection()
                case .memory: MemorySection()
                case .actions: ActionsSection()
                case .models: ModelsSection()
                case .gestures: GesturesSection()
                case .settings: EmptyView()
                }
            }
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 30)
        }
        .jarvisScrollable()
    }
}

private let light = Font.system(size: 14, weight: .light)

// MARK: Conversation

struct ConversationSection: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        JarvisPanel(title: "Conversation", symbol: "waveform") {
            // Newest first, so the latest reply is always in view.
            let lines = store.data.chat.suffix(60).reversed()
            if lines.isEmpty { Text("No conversation yet. Say \u{201C}Hey Joey\u{201D}.").font(light).foregroundStyle(JarvisStyle.dim) }
            ForEach(Array(lines)) { line in
                HStack(alignment: .top, spacing: 12) {
                    Text(line.role == .user ? "YOU" : line.role == .joey ? Jarvis.displayName.uppercased() : "NOTE")
                        .font(JarvisStyle.label(10)).foregroundStyle(line.role == .user ? JarvisStyle.dim : JarvisStyle.cyan).frame(width: 60, alignment: .leading)
                    Text(line.text).font(.system(size: 15, weight: .light)).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Text(line.date.formatted(date: .omitted, time: .shortened)).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.dim)
                }
                .padding(.vertical, 3)
                .gestureTarget("chat.\(line.id)", title: "Message", detail: { line.text }) {}
                // "Copy list" under his answers with a list in them (Views/Joey/ChatCopy.swift).
                if line.role == .joey {
                    ChatCopyButtons(text: line.text, look: .jarvis)
                        .padding(.leading, 72)
                }
            }
            HStack(spacing: 18) {
                Spacer()
                Button("NEW CHAT") { ChatArchive.shared.newChat() }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                    .gestureTarget("chat.new", title: "New chat") { ChatArchive.shared.newChat() }
                Button("CLEAR CONVERSATION") { Assistant.shared.clearConversation() }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.amber)
            }
        }
        PastChats()
    }
}

// MARK: Briefing and notifications

struct BriefingSection: View {
    @ObservedObject private var jarvis = Jarvis.shared
    var body: some View {
        let briefing = JarvisBriefing.make()
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: briefing.title, symbol: "text.alignleft") {
                ForEach(briefing.lines) { line in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: line.symbol).foregroundStyle(line.important ? JarvisStyle.amber : JarvisStyle.cyan).frame(width: 18)
                        Text(line.text).font(light)
                    }
                    .gestureTarget("brief.\(line.text)", title: "Briefing item", detail: { line.text }) {}
                }
                if briefing.lines.isEmpty { Text("Nothing needs your attention.").font(light).foregroundStyle(JarvisStyle.dim) }
                Button { Task { await jarvis.speakBriefing() } } label: { Label("READ IT TO ME", systemImage: "speaker.wave.2") }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan).padding(.top, 6)
                    .gestureTarget("brief.read", title: "Read briefing") { Task { await jarvis.speakBriefing() } }
            }
            JarvisPanel(title: "Notifications", symbol: "bell") {
                if jarvis.notes.isEmpty {
                    Text("Nothing has changed since \(Jarvis.displayName) opened. Parcel moves, events about to start, low storage and connection drops appear here.")
                        .font(light).foregroundStyle(JarvisStyle.dim)
                }
                ForEach(jarvis.notes) { note in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: note.symbol).foregroundStyle(note.important ? JarvisStyle.amber : JarvisStyle.cyan).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.text).font(light)
                            Text(note.date.formatted(date: .omitted, time: .shortened)).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.dim)
                        }
                    }
                }
            }
            .frame(width: 380)
        }
    }
}

// MARK: Calendar

struct CalendarSection: View {
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var reminders = RemindersStore.shared
    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: "Next 7 days", symbol: "calendar") {
                let events = calendar.upcoming(days: 7).filter { $0.end > Date() }
                if calendar.eventAccess != .granted { Text("Calendar access is off. Allow it in Life Dashboard's Calendar screen.").font(light).foregroundStyle(JarvisStyle.dim) }
                else if events.isEmpty { Text("Nothing on the calendar this week.").font(light).foregroundStyle(JarvisStyle.dim) }
                ForEach(events) { event in
                    HStack(spacing: 12) {
                        Rectangle().fill(event.color).frame(width: 3, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title).font(.system(size: 15, weight: .light))
                            Text((event.isAllDay ? "All day" : event.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())) + (event.location.isEmpty ? "" : "  ·  \(event.location)"))
                                .font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                        }
                    }
                    .gestureTarget("event.\(event.id)", title: event.title, detail: { "\(event.title), \(event.start.formatted()), \(event.location), calendar \(event.calendarName)" }) {}
                }
            }
            JarvisPanel(title: "Reminders", symbol: "checklist") {
                if reminders.pending.isEmpty { Text("No open reminders.").font(light).foregroundStyle(JarvisStyle.dim) }
                ForEach(reminders.pending.prefix(14)) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Button { reminders.setDone(item, true) } label: { Image(systemName: "circle") }.buttonStyle(.plain).foregroundStyle(JarvisStyle.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(light)
                            if let due = item.due { Text(due.formatted(date: .abbreviated, time: item.hasTime ? .shortened : .omitted)).font(JarvisStyle.label(9)).foregroundStyle(due < Date() ? JarvisStyle.amber : JarvisStyle.dim) }
                        }
                    }
                    .gestureTarget("rem.\(item.id)", title: item.title, detail: { item.title + " " + item.notes }) { reminders.setDone(item, true) }
                }
            }
            .frame(width: 420)
        }
        .task { calendar.refresh(); reminders.refresh() }
    }
}

// MARK: Home (Google Home and Home Control)

struct HomeSection: View {
    @ObservedObject private var google = GoogleHome.shared
    @ObservedObject private var home = HomeControl.shared
    @State private var ask = ""
    @State private var newRoom = ""

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: "Google Home", symbol: "house") {
                switch google.state {
                case .notConnected:
                    Text("Connect your Google account so \(Jarvis.displayName) can send commands to Google Home (\u{201C}turn off the bedroom lights\u{201D}) through Google Assistant. You'll sign in once in your browser.")
                        .font(light).foregroundStyle(JarvisStyle.dim)
                    Button("CONNECT GOOGLE HOME") { google.connect() }.buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                    Text(GoogleHome.setupNote).font(.system(size: 12, weight: .light)).foregroundStyle(JarvisStyle.dim)
                    Divider().overlay(JarvisStyle.cyan.opacity(0.2))
                    // Set the board up (add, remove, change types) before connecting; buttons work once connected.
                    GoogleHomeBoard()
                case .connecting:
                    Text("Waiting for you to sign in to Google in the browser…").font(light)
                case .ready, .working:
                    GoogleHomeBoard()
                    Divider().overlay(JarvisStyle.cyan.opacity(0.2))
                    HStack {
                        TextField("", text: $ask, prompt: Text("Tell Google Home… (e.g. set the lounge lights to 30%)").foregroundColor(JarvisStyle.dim))
                            .textFieldStyle(.plain).font(.system(size: 14, design: .monospaced))
                            .onSubmit { google.send(ask); ask = "" }
                        if google.state == .working { ProgressView().controlSize(.small) }
                    }
                    .padding(8).overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.35)))
                    ForEach(google.log.prefix(6)) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("› " + entry.asked).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                            Text(entry.answer).font(light).foregroundStyle(entry.failed ? JarvisStyle.amber : JarvisStyle.text)
                        }
                    }
                    Text("Google doesn't let other apps read device states directly, so what each tile shows is Google Assistant's own reply to the last command or Check. Unlocking doors, opening garages and disarming alarms are blocked here: do those in the Google Home app.")
                        .font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                case .failed(let why):
                    Text(why).font(light).foregroundStyle(JarvisStyle.amber)
                    Button("TRY AGAIN") { google.connect() }.buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                }
            }
            JarvisPanel(title: "Scenes and switches", symbol: "lightswitch.on") {
                if home.tiles.isEmpty {
                    Text("Home Control (shortcuts in your \u{201C}Home\u{201D} Shortcuts folder) has nothing yet.").font(light).foregroundStyle(JarvisStyle.dim)
                }
                ForEach(home.tiles) { tile in
                    Button { home.tap(tile) } label: {
                        HStack {
                            Image(systemName: tile.off == nil ? "sparkles" : ((home.isOn(tile) ?? false) ? "lightswitch.on" : "lightswitch.off"))
                            Text(tile.title).font(light)
                            Spacer()
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .gestureTarget("tile.\(tile.id)", title: tile.title) { home.tap(tile) }
                }
            }
            .frame(width: 360)
        }
    }

    private func miniButton(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
    }
}

// MARK: Diagnostics

struct DiagnosticsSection: View {
    @ObservedObject private var stats = SystemStats.shared
    @ObservedObject private var network = NetworkWatch.shared
    @ObservedObject private var jarvis = Jarvis.shared
    @ObservedObject private var hey = HeyJoey.shared
    @ObservedObject private var kokoro = KokoroVoice.shared
    @ObservedObject private var hands = DeskGestures.shared
    @ObservedObject private var update = SelfUpdate.shared
    @ObservedObject private var link = PhoneLink.shared
    @ObservedObject private var google = GoogleHome.shared
    @ObservedObject private var gmail = GmailService.shared

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: "This Mac", symbol: "desktopcomputer") {
                Gauge2(label: "CPU", value: stats.cpu)
                Sparkline(values: stats.cpuHistory).frame(height: 60)
                Gauge2(label: "MEMORY", value: stats.memory, detail: String(format: "%.1f of %.0f GB", stats.memoryUsedGB, stats.memoryTotalGB))
                Gauge2(label: "STORAGE", value: stats.disk, detail: "\(Int(stats.diskFreeGB)) GB free of \(Int(stats.diskTotalGB))")
                row("UPTIME", stats.uptimeText)
                row("NETWORK", network.online ? network.kind : "Offline", ok: network.online)
                row("ACTIVE APP", jarvis.frontApp.isEmpty ? "—" : jarvis.frontApp)
            }
            .gestureTarget("diag.mac", title: "This Mac", detail: { stats.summary }) {}
            JarvisPanel(title: "Systems", symbol: "server.rack") {
                row("AI", ClaudeAPI.hasKey ? (Assistant.shared.phase == .failed ? "Last request failed" : "Connected") : "Not signed in", ok: ClaudeAPI.hasKey && Assistant.shared.phase != .failed)
                row("LAST REPLY", jarvis.lastReplySeconds.map { String(format: "%.1f s", $0) } ?? "—")
                row("WAKE WORD", hey.isOn ? hey.status : "Off", ok: hey.isOn)
                row("VOICE", AppStore.shared.data.settings.voiceEngine == "kokoro" ? (kokoro.isReady ? "Kokoro, on this Mac" : "Kokoro not downloaded") : AppStore.shared.data.settings.voiceEngine.capitalized,
                    ok: AppStore.shared.data.settings.voiceEngine != "kokoro" || kokoro.isReady)
                row("CAMERA", hands.cameraText, ok: hands.running)
                row("GESTURES", hands.running ? (hands.engaged ? "Active" : "Waiting for an open palm") : "Off")
                row("IPHONE LINK", link.devices.isEmpty ? "No iPhone paired" : "\(link.devices.count) paired", ok: !link.devices.isEmpty)
                row("GMAIL", gmail.isConnected ? "Connected" : "Not connected", ok: gmail.isConnected)
                row("GOOGLE HOME", google.state == .ready || google.state == .working ? "Connected" : "Not connected", ok: google.state == .ready || google.state == .working)
                row("SELF-UPDATE", update.statusText)
            }
            .frame(width: 440)
        }
        .onAppear { SystemStats.shared.attach() }
        .onDisappear { SystemStats.shared.detach() }
    }

    private func row(_ label: String, _ value: String, ok: Bool? = nil) -> some View {
        HStack {
            if let ok { Circle().fill(ok ? JarvisStyle.cyan : JarvisStyle.amber).frame(width: 6, height: 6) }
            Text(label).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
            Spacer()
            Text(value).font(.system(size: 13, weight: .light)).lineLimit(1)
        }
    }
}

// MARK: Memory

struct MemorySection: View {
    @EnvironmentObject var store: AppStore
    @State private var confirmClear = false

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: "What \(Jarvis.displayName) remembers", symbol: "brain") {
                if store.data.memory.isEmpty { Text("Nothing stored. Say \u{201C}remember that…\u{201D} to add something.").font(light).foregroundStyle(JarvisStyle.dim) }
                ForEach(store.data.memory.sorted { $0.updatedAt > $1.updatedAt }) { fact in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fact.key.uppercased()).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                            Text(fact.value).font(light).textSelection(.enabled)
                        }
                        Spacer()
                        Button { store.data.memory.removeAll { $0.id == fact.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(JarvisStyle.amber).help("Forget this")
                    }
                    .gestureTarget("fact.\(fact.id)", title: "Memory: \(fact.key)", detail: { fact.value }) {}
                }
            }
            VStack(spacing: 18) {
                JarvisPanel(title: "Conversation memory", symbol: "text.bubble") {
                    Text("\(store.data.chat.count) lines of conversation are kept so \(Jarvis.displayName) can follow what you were talking about.").font(light)
                    Button(confirmClear ? "PRESS AGAIN TO FORGET THE CONVERSATION" : "FORGET THE CONVERSATION") {
                        if confirmClear { Assistant.shared.clearConversation(); confirmClear = false } else { confirmClear = true }
                    }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.amber)
                }
                JarvisPanel(title: "About you", symbol: "person.text.rectangle") {
                    Text("What \(Jarvis.displayName) has learned about you, with how sure it is and where it came from, is on the About You screen, where you can confirm, fix or delete each item.").font(light)
                    Button("OPEN ABOUT YOU") {
                        Jarvis.shared.screen = .aboutMe
                        Jarvis.shared.section = .screens
                    }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                }
            }
            .frame(width: 400)
        }
    }
}

// MARK: Actions

struct ActionsSection: View {
    @ObservedObject private var protocols = Protocols.shared
    @State private var report = ""

    private let quick: [(String, String, String)] = [
        ("Split Chrome and Terminal", "rectangle.split.2x1", "split screen chrome and terminal"),
        ("Hide everything", "eye.slash", "hide everything"),
        ("Screenshot", "camera.viewfinder", "take a screenshot"),
        ("Dark mode", "moon", "dark mode"),
        ("Volume 30", "speaker.wave.1", "volume 30"),
        ("Play / pause music", "playpause", "play pause"),
        ("Open Downloads", "folder", "open downloads"),
        ("Lock the Mac", "lock", "lock the mac"),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            JarvisPanel(title: "Protocols", symbol: "bolt") {
                ForEach(protocols.list) { item in
                    Button {
                        Task { report = await protocols.run(named: item.name) }
                    } label: {
                        HStack(alignment: .top) {
                            Text(item.name.uppercased() + " PROTOCOL").font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                            Spacer()
                            Text(item.steps.joined(separator: " · ")).font(.system(size: 12, weight: .light)).foregroundStyle(JarvisStyle.dim).lineLimit(1)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .gestureTarget("proto.\(item.id)", title: "\(item.name) Protocol", detail: { item.steps.joined(separator: ", ") }) {
                        Task { report = await protocols.run(named: item.name) }
                    }
                }
                Text("Edit protocols in Settings, under Joey.").font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
            }
            JarvisPanel(title: "Quick actions", symbol: "command") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(quick, id: \.0) { item in
                        Button {
                            Task { report = await JoeyFast.handle(item.2) ?? "That one needs Joey's AI: say it out loud instead." }
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: item.1).font(.system(size: 18))
                                Text(item.0.uppercased()).font(JarvisStyle.label(9)).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.3)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(JarvisStyle.cyan)
                        .gestureTarget("quick.\(item.0)", title: item.0) {
                            Task { report = await JoeyFast.handle(item.2) ?? "" }
                        }
                    }
                }
                Text("Locking asks nothing; anything destructive (restart, shut down, empty Trash, deleting files) goes through Joey's AI, which asks you first.")
                    .font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
            }
            .frame(width: 420)
        }
        .overlay(alignment: .bottom) {
            if !report.isEmpty { Text(report).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan).padding(.top, 12).offset(y: 30) }
        }
    }
}

// MARK: Models (3D)

struct ModelsSection: View {
    @ObservedObject private var scene = JarvisScene.shared
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                ForEach(JarvisScene.Model.allCases) { model in
                    Button(model.title.uppercased()) { scene.show(model) }
                        .buttonStyle(.plain).font(JarvisStyle.label(11))
                        .foregroundStyle(scene.model == model ? JarvisStyle.cyan : JarvisStyle.dim)
                        .gestureTarget("model.\(model.rawValue)", title: model.title) { scene.show(model) }
                }
                Spacer()
                Button("RESET VIEW") { scene.reset() }.buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.dim)
            }
            JarvisSceneView()
                .frame(height: 620)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(JarvisStyle.cyan.opacity(0.25)))
                .gestureTarget("model.view", title: scene.model.title, detail: { scene.model.detail }, grabbable: true) {}
            if scene.model == .custom { ModelHandsBar(jarvisLook: true) }
            Text("Drag to turn it, scroll or pinch the trackpad to zoom. With desk gestures: pinch and move to turn, pinch with both hands and pull apart to resize, twist both hands to rotate. For Joey's own models, say \u{201C}let me hold it\u{201D} to handle it in the air.")
                .font(.system(size: 12, weight: .light)).foregroundStyle(JarvisStyle.dim)
        }
    }
}

// MARK: Settings

struct JarvisSettingsSection: View {
    @ObservedObject private var jarvis = Jarvis.shared
    @ObservedObject private var hands = DeskGestures.shared
    @EnvironmentObject var store: AppStore
    @AppStorage("jarvis.name") private var name = "Joey"

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                JarvisPanel(title: "You and \(Jarvis.displayName)", symbol: "person.crop.circle") {
                    HStack {
                        Text("Name on screen").font(.system(size: 13, weight: .light))
                        TextField("Joey", text: $name).textFieldStyle(.plain).font(.system(size: 14, design: .monospaced))
                            .padding(6).overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.35)))
                            .onSubmit { jarvis.refreshPersona() }
                    }
                    Picker("Called", selection: Binding(get: { JoeyWords.pronoun }, set: { JoeyWords.pronoun = $0 })) {
                        Text("He").tag("he"); Text("She").tag("she"); Text("They").tag("they")
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 14) {
                        Button("CALM BUTLER PERSONALITY") { store.data.settings.persona = Jarvis.persona }
                        Button("JOEY'S ORIGINAL") { store.data.settings.persona = "" }
                    }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                }
                JarvisPanel(title: "Window", symbol: "macwindow") {
                    InterfaceSetting()
                    Toggle("Greet me when it opens", isOn: $jarvis.greet)
                    HStack {
                        Text("Standby after").font(.system(size: 13, weight: .light))
                        Picker("", selection: $jarvis.standbyMinutes) {
                            ForEach([2.0, 5, 10, 20, 60], id: \.self) { Text("\(Int($0)) min").tag($0) }
                        }
                        .labelsHidden().frame(width: 110)
                    }
                }
                JarvisPanel(title: "Voice and hands", symbol: "waveform") {
                    Toggle("Wake on \u{201C}Jarvis\u{201D} too", isOn: $jarvis.jarvisWakeWord)
                    Toggle("Mirror gestures", isOn: $hands.mirror)
                    Text("Interrupt any time: say \u{201C}Hey Joey\u{201D}, \u{201C}stop\u{201D} or \u{201C}wait\u{201D}, press Space or Esc, click the core, or start talking with the mic.")
                        .font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
            }
            .toggleStyle(.switch)
            .tint(JarvisStyle.cyan)
            .fixedSize(horizontal: false, vertical: true)
            // Every setting from the classic window.
            SettingsPane()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(JarvisStyle.cyan.opacity(0.35)))
        }
    }
}

/// Past conversations under the current one.
struct PastChats: View {
    @ObservedObject private var archive = ChatArchive.shared
    @State private var open: UUID?
    var body: some View {
        if !archive.chats.isEmpty {
            JarvisPanel(title: "Past chats", symbol: "clock.arrow.circlepath") {
                ForEach(archive.chats.prefix(40)) { chat in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button { open = open == chat.id ? nil : chat.id } label: {
                                HStack {
                                    Text(chat.date.formatted(date: .abbreviated, time: .shortened)).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim).frame(width: 150, alignment: .leading)
                                    Text(chat.title).font(.system(size: 14, weight: .light)).lineLimit(1)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button("CONTINUE") { archive.resume(chat) }.buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                            Button { archive.delete(chat) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(JarvisStyle.amber)
                        }
                        .gestureTarget("past.\(chat.id)", title: chat.title, detail: { chat.lines.map(\.text).joined(separator: " / ") }) { archive.resume(chat) }
                        if open == chat.id {
                            ForEach(chat.lines) { line in
                                Text((line.role == .user ? "YOU  " : "\(Jarvis.displayName.uppercased())  ") + line.text)
                                    .font(.system(size: 13, weight: .light)).foregroundStyle(line.role == .user ? JarvisStyle.dim : JarvisStyle.text)
                            }
                        }
                    }
                }
            }
        }
    }
}

extension View {
    /// Lets desk gestures scroll this view (two fingers forward or back).
    func jarvisScrollable() -> some View { modifier(GestureScroll()) }
}
