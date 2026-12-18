import SwiftUI
import AppKit

// The JARVIS screen: near-black, electric blue and cyan, thin technical lines, glass panels and a
// reactor core in the middle that shows what Joey is doing (idle, listening, thinking, speaking).
// Animations are drawn with Canvas and TimelineView and flattened on the GPU (drawingGroup); they
// slow right down in standby.

enum JarvisStyle {
    static let ink = Color(red: 0.012, green: 0.024, blue: 0.040)
    static let cyan = Color(red: 0.25, green: 0.86, blue: 1.0)
    static let blue = Color(red: 0.12, green: 0.48, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.30)
    static let red = Color(red: 1.0, green: 0.36, blue: 0.36)
    static let text = Color(red: 0.82, green: 0.93, blue: 1.0)
    static let dim = Color(red: 0.45, green: 0.62, blue: 0.75)

    static func label(_ size: CGFloat = 10) -> Font { .system(size: size * 1.2, weight: .medium, design: .monospaced) }
    static func title(_ size: CGFloat = 22) -> Font { .system(size: size, weight: .light) }
}

/// What the core shows.
enum JarvisMood: Equatable {
    case idle, listening, thinking, speaking, gesture

    var tint: Color {
        switch self {
        case .idle, .gesture: return JoeyPersona.isCoach ? JoeyPersona.coachTint : JarvisStyle.cyan
        case .listening: return Color(red: 0.45, green: 0.95, blue: 1.0)
        case .thinking: return JarvisStyle.amber
        case .speaking: return JoeyPersona.isCoach ? JoeyPersona.coachTint : JarvisStyle.cyan
        }
    }
    var label: String {
        switch self {
        case .idle: return "STANDING BY FOR INSTRUCTIONS"
        case .listening: return "LISTENING"
        case .thinking: return "PROCESSING"
        case .speaking: return "SPEAKING"
        case .gesture: return "GESTURE CONTROL ACTIVE"
        }
    }
    /// How fast the rings turn.
    var spin: Double {
        switch self {
        case .idle: return 1
        case .listening: return 1.6
        case .thinking: return 4.5
        case .speaking: return 2
        case .gesture: return 1.3
        }
    }
}

/// A frosted, outlined panel in the JARVIS style.
struct JarvisPanel<Content: View>: View {
    var title: String
    var symbol: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(title.uppercased()).font(JarvisStyle.label(10)).tracking(2)
                Spacer(minLength: 0)
                Rectangle().fill(JarvisStyle.cyan.opacity(0.5)).frame(width: 18, height: 1)
            }
            .foregroundStyle(JarvisStyle.cyan)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(red: 0.03, green: 0.09, blue: 0.14).opacity(0.62))
                RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(JarvisStyle.cyan.opacity(0.28), lineWidth: 1)
                CornerTicks().stroke(JarvisStyle.cyan.opacity(0.9), lineWidth: 1.5)
            }
        )
        .foregroundStyle(JarvisStyle.text)
    }
}

/// Small bright corner brackets on panels.
struct CornerTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let l: CGFloat = 10
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0), (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
            p.move(to: CGPoint(x: x, y: y + dy * l)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + dx * l, y: y))
        }
        return p
    }
}

struct JarvisView: View {
    @ObservedObject private var jarvis = Jarvis.shared
    @ObservedObject private var joey = Assistant.shared
    @ObservedObject private var ears = VoiceInput.shared
    @ObservedObject private var voice = VoiceOutput.shared
    @ObservedObject private var hey = HeyJoey.shared
    @ObservedObject private var kokoro = KokoroVoice.shared
    @ObservedObject private var hands = DeskStatus.shared
    /// The map Joey is showing, if any (Views/Joey/JarvisStage.swift).
    @ObservedObject private var map = JarvisMap.shared
    /// The screen Joey drew for his answer, if any (Views/Joey/JarvisCards.swift).
    @ObservedObject private var cards = JarvisCards.shared
    /// The live desk camera, if it's up (Views/Joey/JarvisDesk.swift).
    @ObservedObject private var desk = JarvisDesk.shared
    @AppStorage(JarvisStageSettings.clockKey) private var standbyClock = true
    @AppStorage(JarvisStageSettings.glowKey) private var edgeGlow = true
    @EnvironmentObject var store: AppStore
    @State private var bootStart = Date()
    @State private var shutStart: Date?
    @State private var typed = ""
    /// "Copy list" beside his latest answer in the reply line (Views/Joey/ChatCopy.swift).
    @AppStorage(ChatCopy.replyLineKey) private var replyCopy = true
    @State private var talking = false
    /// The type box takes the keyboard whenever the screen is up, so you can just start typing.
    @FocusState private var typing: Bool

    private var mood: JarvisMood {
        if ears.isListening || hey.listeningNow { return .listening }
        if joey.isBusy { return .thinking }
        if voice.isSpeaking { return .speaking }
        if hands.engaged { return .gesture }
        return .idle
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                JarvisStyle.ink.ignoresSafeArea()
                JarvisGrid().opacity(jarvis.stage == .standby ? 0.25 : 0.6)
                JarvisParticles(slow: jarvis.stage == .standby, tint: mood.tint)
                    .opacity(jarvis.stage == .standby ? 0.3 : 0.8)
                RadialGradient(colors: [.clear, .black.opacity(0.7)], center: .center, startRadius: geo.size.height * 0.35, endRadius: geo.size.width * 0.75)
                    .allowsHitTesting(false)

                if jarvis.stage == .standby {
                    if standbyClock { JarvisStandbyClock() } else { standby(geo.size) }
                } else {
                    live(geo.size)
                }

                // The live desk view: the desk camera fills the screen, the core in the corner.
                if desk.shown, jarvis.stage == .live {
                    JarvisDeskOverlay(mood: mood)
                        .transition(.opacity.combined(with: .scale(scale: 1.03)))
                }

                // "Show me a map of …": the map fills the screen and the core moves to the corner.
                if let shown = map.shown, jarvis.stage == .live {
                    JarvisMapOverlay(shown: shown, mood: mood)
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                }

                // Joey's own screen for an answer: cards he lays out, core in the corner.
                if let card = cards.shown, jarvis.stage == .live {
                    JarvisCardOverlay(card: card, mood: mood)
                        .transition(.opacity.combined(with: .scale(scale: 1.03)))
                }

                // "Joey, watch this": a red WATCHING light at the top (Services/JoeyWatch.swift).
                if jarvis.stage == .live {
                    VStack { JoeyWatchBadge().padding(.top, 38); Spacer() }
                }

                // A soft light round the edge while Joey listens, thinks or talks.
                if edgeGlow, jarvis.stage == .live {
                    JarvisEdgeGlow(mood: mood)
                }

                // Desk gestures: the cursor and what each hand is doing.
                // (Not over the desk view, which draws its own rings on your fingertips.)
                if hands.running, !(desk.shown && jarvis.stage == .live) {
                    GestureOverlay(size: geo.size)
                }

                // Power down: everything collapses to a line, then a point.
                if jarvis.stage == .shuttingDown {
                    ShutdownSweep(start: shutStart ?? Date())
                }
                // Power up: a scan sweeps down the screen.
                if jarvis.stage == .waking {
                    BootSweep(start: bootStart)
                }
            }
            .preferredColorScheme(.dark)
            .onChange(of: jarvis.stage) { _, stage in
                if stage == .waking { bootStart = Date() }
                if stage == .shuttingDown { shutStart = Date() }
            }
            .onAppear { bootStart = Date() }
            .onChange(of: jarvis.section) { _, _ in typing = true }
            .onChange(of: jarvis.typedAhead) { _, ahead in
                guard !ahead.isEmpty else { return }
                jarvis.typedAhead = ""
                typing = true
                if ahead.hasSuffix("\n") {
                    typed += String(ahead.dropLast())
                    submitTyped()
                } else {
                    typed += ahead
                }
            }
            .task(id: jarvis.stage) { if jarvis.stage == .live { try? await Task.sleep(nanoseconds: 200_000_000); typing = true } }
            .onContinuousHover { phase in
                if case .active = phase { jarvis.touched(by: hands.engaged ? "Gestures" : "Mouse") }
            }
            .onTapGesture { if jarvis.stage == .standby { jarvis.wake() } }
        }
    }

    // MARK: The live interface

    private func appear(_ order: Double) -> Double {
        guard jarvis.stage == .waking else { return jarvis.stage == .shuttingDown ? 0 : 1 }
        let t = Date().timeIntervalSince(bootStart)
        return min(1, max(0, (t - 0.6 - order * 0.18) / 0.5))
    }

    @ViewBuilder
    private func live(_ size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: jarvis.stage == .waking || jarvis.stage == .shuttingDown ? 1.0 / 60 : 1.0)) { _ in
            let small = jarvis.section != .mission
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    topBar.opacity(appear(0)).offset(y: (1 - appear(0)) * -30)
                    HStack(alignment: .top, spacing: 18) {
                        rail.frame(width: size.width < 1100 ? 180 : 230).opacity(appear(1)).offset(x: (1 - appear(1)) * -40)
                        ZStack(alignment: .top) {
                            if small {
                                JarvisSectionView(section: jarvis.section)
                                    .padding(.top, jarvis.section == .screens || jarvis.section == .settings ? 120 : 150)
                                    .opacity(appear(3))
                                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))
                                    .id(jarvis.section)
                            } else {
                                // Narrower windows (28 Nov): slimmer side panels, then just the core.
                                MissionControl(coreSize: min(size.width, size.height) * 0.42,
                                               panelWidth: size.width < 1400 ? 260 : 330,
                                               showPanels: size.width >= 1150)
                                    .opacity(appear(2))
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .animation(.easeInOut(duration: 0.45), value: jarvis.section)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 10)
                    bottomBar.opacity(appear(4)).offset(y: (1 - appear(4)) * 40)
                }
                // The core: big in Mission Control, small at the top elsewhere.
                Reactor(mood: mood, boot: jarvis.stage == .waking ? Date().timeIntervalSince(bootStart) : 99,
                        size: small ? 120 : min(size.width, size.height) * 0.42)
                    .padding(.top, small ? 64 : (size.height - min(size.width, size.height) * 0.42) / 2 - 20)
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: small)
                    .contentShape(Circle())
                    .onTapGesture { jarvis.interrupt() }
                    .help("Click to stop \(Jarvis.displayName)")
                // "Photos to check" in full-screen Joey (TapIn/JarvisPhotosChip.swift): just under the big
                // orb in Mission Control, or beside the small one at the top of the other sections.
                let core = small ? 120 : min(size.width, size.height) * 0.42
                let coreTop = small ? 64 : (size.height - min(size.width, size.height) * 0.42) / 2 - 20
                JarvisPhotosChipView()
                    .frame(height: 36)
                    .offset(x: small ? core / 2 + 24 + 110 : 0,
                            y: small ? coreTop + core / 2 - 18 : coreTop + core + 12)
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: small)
            }
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 18) {
            HStack(spacing: 10) {
                Circle().fill(mood.tint).frame(width: 7, height: 7).shadow(color: mood.tint, radius: 5)
                Text(Jarvis.dottedName).font(.system(size: 17, weight: .semibold, design: .monospaced)).tracking(5)
                Text(mood.label).font(JarvisStyle.label(10)).tracking(2).foregroundStyle(JarvisStyle.dim)
            }
            Spacer()
            Text(jarvis.section.title.uppercased()).font(JarvisStyle.label(12)).tracking(4).foregroundStyle(JarvisStyle.cyan)
            Spacer()
            HStack(spacing: 16) {
                if !jarvis.frontApp.isEmpty { chip("app.dashed", jarvis.frontApp) }
                chip(inputSymbol, jarvis.inputMode.uppercased())
                chip(NetworkWatch.shared.online ? "wifi" : "wifi.slash", NetworkWatch.shared.kind.uppercased())
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(context.date.formatted(date: .omitted, time: .standard)).font(.system(size: 15, weight: .light, design: .monospaced))
                        Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased()).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.dim)
                    }
                }
                Button { jarvis.shutDown() } label: { Image(systemName: "power").font(.system(size: 14, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(JarvisStyle.cyan).help("Power down (Esc)")
            }
        }
        .foregroundStyle(JarvisStyle.text)
        .padding(.horizontal, 26)
        .padding(.top, 18)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(LinearGradient(colors: [.clear, JarvisStyle.cyan.opacity(0.5), .clear], startPoint: .leading, endPoint: .trailing)).frame(height: 1)
        }
    }

    private var inputSymbol: String {
        switch jarvis.inputMode {
        case "Voice": return "mic"
        case "Keyboard": return "keyboard"
        case "Gestures": return "hand.point.up.left"
        default: return "cursorarrow"
        }
    }

    private func chip(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(text).font(JarvisStyle.label(10)).lineLimit(1)
        }
        .foregroundStyle(JarvisStyle.dim)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Jarvis.Section.allCases) { section in
                let on = jarvis.section == section
                Button {
                    jarvis.touched(by: "Mouse")
                    // Clicking All screens again goes back to all the folders.
                    if section == .screens, jarvis.section == .screens { jarvis.screen = nil; jarvis.screenFolder = nil }
                    jarvis.section = section
                } label: {
                    HStack(spacing: 10) {
                        Rectangle().fill(on ? JarvisStyle.cyan : .clear).frame(width: 2, height: 22).shadow(color: JarvisStyle.cyan, radius: on ? 4 : 0)
                        Image(systemName: section.symbol).frame(width: 18)
                        Text(section.title.uppercased()).font(JarvisStyle.label(11)).tracking(1.5)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    .foregroundStyle(on ? JarvisStyle.cyan : JarvisStyle.dim)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .gestureTarget("rail.\(section.rawValue)", title: section.title) { jarvis.section = section }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                Text("ESC  BACK / POWER DOWN").font(JarvisStyle.label(9))
                Text("← →  PANELS").font(JarvisStyle.label(9))
                Text("“HEY JOEY, …”  VOICE").font(JarvisStyle.label(9))
            }
            .foregroundStyle(JarvisStyle.dim.opacity(0.7))
            .padding(.bottom, 10)
        }
        .padding(.top, 8)
    }

    // MARK: Voice strip

    private var heardLine: String {
        if ears.isListening { return ears.transcript }
        if hey.listeningNow { return hey.lastHeard }
        // 28 Nov: your question stays up while he works on it and answers (it used to vanish,
        // leaving his previous answer on screen).
        if joey.isBusy || voice.isSpeaking, let asked = latestExchange.asked {
            return asked.components(separatedBy: "\n\n(In full-screen mode").first ?? asked
        }
        return ""
    }

    private var replyLine: String {
        let answer = latestExchange.answer
        // Word by word as he says it, with any voice.
        if let answer, let live = voice.liveText(for: answer) { return live }
        // Something he says that isn't in the chat (the greeting, the briefing): his words as he says them.
        if voice.captioning { return voice.caption }
        return answer ?? ""
    }

    /// The last thing you asked and his answer to it (nil while he hasn't answered that one yet).
    private var latestExchange: (asked: String?, answer: String?) {
        let chat = store.data.chat
        let lastUser = chat.lastIndex(where: { $0.role == .user })
        let lastJoey = chat.lastIndex(where: { $0.role == .joey })
        let answer = lastJoey.flatMap { joeyAt in (lastUser.map { joeyAt > $0 } ?? true) ? chat[joeyAt].text : nil }
        return (lastUser.map { chat[$0].text }, answer)
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 18) {
            // Hold to talk (the same as the talk button elsewhere).
            ZStack {
                Circle().stroke(mood.tint.opacity(0.6), lineWidth: 1).frame(width: 54, height: 54)
                Circle().fill(talking ? mood.tint.opacity(0.35) : Color.clear).frame(width: 46, height: 46)
                Image(systemName: talking ? "mic.fill" : "mic").font(.system(size: 18)).foregroundStyle(mood.tint)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !talking else { return }
                    talking = true
                    jarvis.touched(by: "Voice")
                    jarvis.interrupt()
                    ears.start()
                }
                .onEnded { _ in
                    talking = false
                    Task {
                        let text = await ears.finish()
                        if let quick = await jarvis.command(text) { await VoiceOutput.shared.speak(quick); return }
                        if !text.isEmpty { jarvis.ask(text, speak: true) }
                    }
                })
            .help("Hold to talk")
            .gestureTarget("talk", title: "Talk") {}

            Waveform(mood: mood).frame(width: 220, height: 44)

            VStack(alignment: .leading, spacing: 4) {
                if !heardLine.isEmpty {
                    Text(heardLine).font(.system(size: 20, weight: .light)).foregroundStyle(JarvisStyle.text).lineLimit(2)
                        .animation(.easeOut(duration: 0.1), value: heardLine)
                }
                if !replyLine.isEmpty {
                    Text(replyLine).font(.system(size: heardLine.isEmpty ? 18 : 14, weight: .light))
                        .foregroundStyle(heardLine.isEmpty ? JarvisStyle.text : JarvisStyle.dim).lineLimit(3)
                }
                // 29 Nov: "COPY LIST" for his latest answer, once he has finished saying it, so a list cut
                // short by the three lines above can still be copied whole without opening Conversation.
                if replyCopy, heardLine.isEmpty, !joey.isBusy, !voice.isSpeaking, !voice.captioning,
                   let answer = latestExchange.answer, replyLine == answer {
                    ChatCopyButtons(text: answer, look: .jarvis, listOnly: true, targetID: "reply.copy")
                }
                if heardLine.isEmpty && replyLine.isEmpty {
                    Text("Say \u{201C}Hey Joey\u{201D}\(Jarvis.shared.jarvisWakeWord ? " or \u{201C}Jarvis\u{201D}" : ""), hold the mic, or type below.")
                        .font(.system(size: 15, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            TextField("", text: $typed, prompt: Text("Type to \(Jarvis.displayName)").foregroundColor(JarvisStyle.dim))
                .textFieldStyle(.plain)
                .font(.system(size: 14, design: .monospaced))
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(minWidth: 200, idealWidth: 380, maxWidth: 380)
                .focused($typing)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(typing ? 0.8 : 0.35)))
                .onSubmit { submitTyped() }
            if joey.isBusy || voice.isSpeaking {
                Button("STOP") { joey.stop() }.buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.red)
            }
        }
        .foregroundStyle(JarvisStyle.text)
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
        .overlay(alignment: .top) {
            Rectangle().fill(LinearGradient(colors: [.clear, JarvisStyle.cyan.opacity(0.4), .clear], startPoint: .leading, endPoint: .trailing)).frame(height: 1)
        }
    }

    private func submitTyped() {
        let text = typed.trimmingCharacters(in: .whitespaces)
        typed = ""
        guard !text.isEmpty else { return }
        jarvis.touched(by: "Keyboard")
        Task {
            if let quick = await jarvis.command(text) { store.data.chat.append(ChatLine(role: .joey, text: quick)); return }
            jarvis.ask(text, speak: false, byText: true)
        }
    }

    // MARK: Standby

    private func standby(_ size: CGSize) -> some View {
        VStack(spacing: 22) {
            Reactor(mood: .idle, boot: 99, size: 160, quiet: true)
            Text("STANDBY").font(JarvisStyle.label(13)).tracking(8).foregroundStyle(JarvisStyle.cyan.opacity(0.7))
            Text("Say \u{201C}Hey Joey\u{201D}, click, press a key, or open your palm over the desk.")
                .font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

// MARK: - Mission Control (the centre screen)

struct MissionControl: View {
    var coreSize: CGFloat
    var panelWidth: CGFloat = 330
    var showPanels = true
    @ObservedObject private var stats = SystemStats.shared
    @ObservedObject private var jarvis = Jarvis.shared
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var parcels = Parcels.shared

    var body: some View {
        if showPanels { panels } else { Spacer().frame(maxWidth: .infinity, minHeight: coreSize + 40) }
    }

    private var panels: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(spacing: 14) {
                JarvisPanel(title: "Systems", symbol: "cpu") {
                    Gauge2(label: "CPU", value: stats.cpu)
                    Gauge2(label: "MEMORY", value: stats.memory, detail: String(format: "%.1f / %.0f GB", stats.memoryUsedGB, stats.memoryTotalGB))
                    Gauge2(label: "STORAGE", value: stats.disk, detail: "\(Int(stats.diskFreeGB)) GB FREE")
                    Sparkline(values: stats.cpuHistory).frame(height: 30)
                }
                .gestureTarget("m.systems", title: "System diagnostics", detail: { stats.summary }) { jarvis.section = .diagnostics }
                JarvisPanel(title: "Next", symbol: "calendar") {
                    let next = calendar.upcoming(days: 2).filter { $0.end > Date() }.prefix(4)
                    if next.isEmpty { Text("Nothing in the next two days.").font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim) }
                    ForEach(Array(next)) { event in
                        HStack {
                            Text(event.isAllDay ? "ALL DAY" : event.start.formatted(date: .omitted, time: .shortened)).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan).frame(width: 64, alignment: .leading)
                            Text(event.title).font(.system(size: 13, weight: .light)).lineLimit(1)
                        }
                    }
                }
                .gestureTarget("m.calendar", title: "Upcoming events", detail: { calendar.upcoming(days: 2).map { "\($0.title) at \($0.start)" }.joined(separator: "; ") }) { jarvis.section = .calendar }
            }
            .frame(width: panelWidth)
            Spacer(minLength: coreSize + 40)
            VStack(spacing: 14) {
                JarvisPanel(title: "Feed", symbol: "dot.radiowaves.left.and.right") {
                    let briefing = JarvisBriefing.make()
                    let items = jarvis.notes.prefix(3).map { ($0.symbol, $0.text, $0.important) } + briefing.lines.prefix(5).map { ($0.symbol, $0.text, $0.important) }
                    if items.isEmpty { Text("All quiet.").font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim) }
                    ForEach(Array(items.prefix(7).enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: item.0).font(.system(size: 11)).foregroundStyle(item.2 ? JarvisStyle.amber : JarvisStyle.cyan).frame(width: 16)
                            Text(item.1).font(.system(size: 12.5, weight: .light)).lineLimit(2)
                        }
                    }
                }
                .gestureTarget("m.feed", title: "Briefing feed", detail: { JarvisBriefing.make().spoken }) { jarvis.section = .briefing }
                JarvisPanel(title: "Deliveries", symbol: "shippingbox") {
                    let active = parcels.active.filter { $0.status != .delivered }.prefix(3)
                    if active.isEmpty { Text("Nothing on the way.").font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim) }
                    ForEach(Array(active)) { parcel in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(parcel.title).font(.system(size: 13, weight: .light)).lineLimit(1); Spacer(); Text(parcel.status.title.uppercased()).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.cyan) }
                            ProgressView(value: parcel.status.progress).tint(JarvisStyle.cyan)
                        }
                    }
                }
            }
            .frame(width: panelWidth)
        }
        .padding(.top, 40)
    }
}

// MARK: - Pieces of the HUD

struct Gauge2: View {
    var label: String
    var value: Double
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                Spacer()
                Text(detail ?? "\(Int((value * 100).rounded()))%").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(JarvisStyle.cyan.opacity(0.12))
                    Rectangle().fill(LinearGradient(colors: [JarvisStyle.blue, value > 0.85 ? JarvisStyle.amber : JarvisStyle.cyan], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
                        .shadow(color: JarvisStyle.cyan.opacity(0.6), radius: 3)
                }
            }
            .frame(height: 3)
            .animation(.easeOut(duration: 0.6), value: value)
        }
    }
}

struct Sparkline: View {
    var values: [Double]
    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            var path = Path()
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1), y: size.height * (1 - CGFloat(min(max(v, 0), 1))))
                i == 0 ? path.move(to: point) : path.addLine(to: point)
            }
            context.stroke(path, with: .color(JarvisStyle.cyan), lineWidth: 1.2)
        }
    }
}

/// The faint technical grid behind everything (drawn once).
struct JarvisGrid: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 48
            var minor = Path()
            var x: CGFloat = 0
            while x < size.width { minor.move(to: CGPoint(x: x, y: 0)); minor.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y: CGFloat = 0
            while y < size.height { minor.move(to: CGPoint(x: 0, y: y)); minor.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            context.stroke(minor, with: .color(JarvisStyle.blue.opacity(0.07)), lineWidth: 0.5)
            var dots = Path()
            x = 0
            while x < size.width {
                y = 0
                while y < size.height { dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)); y += step * 4 }
                x += step * 4
            }
            context.fill(dots, with: .color(JarvisStyle.cyan.opacity(0.25)))
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

/// Slow drifting motes of light.
struct JarvisParticles: View {
    var slow: Bool
    var tint: Color
    private static let seeds: [(Double, Double, Double, Double)] = (0..<110).map { _ in
        (Double.random(in: 0...1), Double.random(in: 0...1), Double.random(in: 0.2...1), Double.random(in: 0...6.28))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: slow ? 1.0 / 8 : 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                for (x, y, speed, phase) in JarvisParticles.seeds {
                    let px = (x + sin(t * 0.03 * speed + phase) * 0.02) * size.width
                    let py = (y - (t * 0.004 * speed).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * size.height
                    let r = 0.6 + speed * 1.4
                    let alpha = 0.15 + 0.35 * (0.5 + 0.5 * sin(t * speed + phase))
                    canvas.fill(Path(ellipseIn: CGRect(x: px, y: py, width: r, height: r)), with: .color(tint.opacity(alpha)))
                }
                // A scan line drifting down the screen.
                let scan = (t * 0.05).truncatingRemainder(dividingBy: 1) * size.height
                canvas.fill(Path(CGRect(x: 0, y: scan, width: size.width, height: 1)), with: .linearGradient(
                    Gradient(colors: [.clear, tint.opacity(0.18), .clear]), startPoint: CGPoint(x: 0, y: scan), endPoint: CGPoint(x: size.width, y: scan)))
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

/// The reactor: rotating rings, ticks and a waveform ring that follows your voice and Joey's.
struct Reactor: View {
    var mood: JarvisMood
    var boot: Double
    var size: CGFloat
    var quiet = false
    /// A face of glowing dots instead of the rings (Views/Joey/JarvisDotFace.swift).
    @AppStorage(JarvisDotFaceSettings.key) private var face = false

    var body: some View {
        if face {
            JarvisDotFace(mood: mood, size: size, quiet: quiet)
        } else {
            rings
        }
    }

    private var rings: some View {
        TimelineView(.animation(minimumInterval: quiet ? 1.0 / 12 : 1.0 / 40)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, area in
                let c = CGPoint(x: area.width / 2, y: area.height / 2)
                let R = min(area.width, area.height) / 2
                let tint = mood.tint
                // Boot: rings arrive one by one from the centre.
                func arrive(_ order: Double) -> Double { min(1, max(0, (boot - order * 0.22) / 0.6)) }
                let levels: [Float] = mood == .listening ? AudioLevels.shared.mic : (mood == .speaking ? AudioLevels.shared.speech : [])
                let speed = mood.spin

                // Outer tick ring.
                let a0 = arrive(0)
                if a0 > 0 {
                    let r = R * 0.98 * a0
                    for i in 0..<120 {
                        let ang = Double(i) / 120 * 2 * .pi + t * 0.05 * speed
                        let long = i % 10 == 0
                        let inner = r - (long ? 12 : 5)
                        var p = Path()
                        p.move(to: CGPoint(x: c.x + cos(ang) * inner, y: c.y + sin(ang) * inner))
                        p.addLine(to: CGPoint(x: c.x + cos(ang) * r, y: c.y + sin(ang) * r))
                        canvas.stroke(p, with: .color(tint.opacity(long ? 0.7 : 0.3)), lineWidth: long ? 1.4 : 0.8)
                    }
                }
                // Segmented arcs turning in opposite directions.
                let rings: [(Double, Double, Double, Int, Double)] = [(0.86, 0.18, 3, 6, 1), (0.74, -0.27, 2, 3, 2), (0.62, 0.42, 5, 12, 3), (0.50, -0.6, 1.5, 2, 4)]
                for (frac, turn, width, segments, order) in rings {
                    let a = arrive(order)
                    guard a > 0 else { continue }
                    let r = R * frac * a
                    for s in 0..<segments {
                        let start = Double(s) / Double(segments) * 2 * .pi + t * turn * speed
                        let sweep = (2 * .pi / Double(segments)) * 0.62
                        var p = Path()
                        p.addArc(center: c, radius: r, startAngle: .radians(start), endAngle: .radians(start + sweep), clockwise: false)
                        canvas.stroke(p, with: .color(tint.opacity(0.55 + 0.25 * sin(t + order))), style: StrokeStyle(lineWidth: width, lineCap: .butt))
                    }
                }
                // Voice ring: your voice while listening, Joey's while speaking.
                let a5 = arrive(5)
                if a5 > 0 {
                    let r = R * 0.40
                    var p = Path()
                    let count = 96
                    for i in 0...count {
                        let ang = Double(i) / Double(count) * 2 * .pi
                        var amp: Double = 0.012 * sin(ang * 6 + t * 2)
                        if !levels.isEmpty {
                            let level = Double(levels[(i * levels.count / max(count, 1)) % levels.count])
                            amp += level * 0.22 * (0.6 + 0.4 * sin(ang * 9 + t * 7))
                        } else if mood == .speaking {
                            amp += 0.05 * (0.5 + 0.5 * sin(t * 9 + ang * 5))
                        } else if mood == .thinking {
                            amp += 0.03 * sin(ang * 3 - t * 6)
                        }
                        let rr = r * (1 + amp) * a5
                        let point = CGPoint(x: c.x + cos(ang) * rr, y: c.y + sin(ang) * rr)
                        i == 0 ? p.move(to: point) : p.addLine(to: point)
                    }
                    canvas.stroke(p, with: .color(tint), lineWidth: 1.6)
                }
                // Core glow.
                let a6 = arrive(6)
                if a6 > 0 {
                    let pulse = 1 + 0.05 * sin(t * (mood == .thinking ? 6 : 2))
                    let core = R * 0.26 * pulse * a6
                    canvas.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2)),
                                with: .radialGradient(Gradient(colors: [.white.opacity(0.95), tint.opacity(0.8), tint.opacity(0.05)]), center: c, startRadius: 0, endRadius: core))
                    // Triangle frame, like the arc reactor.
                    var tri = Path()
                    for k in 0..<3 {
                        let ang = Double(k) / 3 * 2 * .pi - .pi / 2 + t * 0.1
                        let point = CGPoint(x: c.x + cos(ang) * core * 1.25, y: c.y + sin(ang) * core * 1.25)
                        k == 0 ? tri.move(to: point) : tri.addLine(to: point)
                    }
                    tri.closeSubpath()
                    canvas.stroke(tri, with: .color(tint.opacity(0.7)), lineWidth: 1)
                }
                // A radar sweep while processing.
                if mood == .thinking {
                    let ang = t * 3
                    var sweep = Path()
                    sweep.move(to: c)
                    sweep.addArc(center: c, radius: R * 0.86, startAngle: .radians(ang), endAngle: .radians(ang + 0.5), clockwise: false)
                    sweep.closeSubpath()
                    canvas.fill(sweep, with: .color(tint.opacity(0.12)))
                }
            }
            .shadow(color: mood.tint.opacity(0.45), radius: 14)
        }
        .frame(width: size, height: size)
        .drawingGroup()
    }
}

/// The bar waveform beside the mic.
struct Waveform: View {
    var mood: JarvisMood
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                let levels: [Float] = mood == .listening ? AudioLevels.shared.mic : AudioLevels.shared.speech
                let bars = 44
                let w = size.width / CGFloat(bars)
                for i in 0..<bars {
                    var level = CGFloat(levels[(levels.count - bars + i + levels.count) % levels.count])
                    if mood != .listening && mood != .speaking { level = 0.04 + 0.03 * CGFloat(sin(t * 2 + Double(i) * 0.4)) }
                    if mood == .speaking && level < 0.02 { level = 0.08 * CGFloat(0.5 + 0.5 * sin(t * 10 + Double(i))) }
                    let h = max(2, min(size.height, level * size.height * 1.4))
                    canvas.fill(Path(roundedRect: CGRect(x: CGFloat(i) * w + 1, y: (size.height - h) / 2, width: w - 2, height: h), cornerRadius: 1),
                                with: .color(mood.tint.opacity(0.4 + Double(level))))
                }
            }
        }
        .drawingGroup()
    }
}

/// Power-up: a bright line sweeps down and the screen fades in behind it.
struct BootSweep: View {
    var start: Date
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    Color.black.opacity(max(0, 1 - t / 0.9))
                    Rectangle().fill(LinearGradient(colors: [.clear, JarvisStyle.cyan, .clear], startPoint: .leading, endPoint: .trailing))
                        .frame(height: 2)
                        .shadow(color: JarvisStyle.cyan, radius: 12)
                        .offset(y: geo.size.height * min(1, t / 1.2))
                        .opacity(t < 1.4 ? 1 : 0)
                    if t < 2.4 {
                        Text("INITIALISING  ·  \(Int(min(100, t / 2.4 * 100)))%")
                            .font(JarvisStyle.label(12)).tracking(4).foregroundStyle(JarvisStyle.cyan)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 120)
                            .opacity(1 - max(0, t - 2) / 0.4)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// Power-down: the picture squeezes into a line, then a point, like an old monitor.
struct ShutdownSweep: View {
    var start: Date
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(min(1, t / 0.5))
                    let squeeze = max(0.002, 1 - t / 0.6)
                    let narrow = t < 0.6 ? 1 : max(0.002, 1 - (t - 0.6) / 0.5)
                    Rectangle().fill(JarvisStyle.cyan)
                        .frame(width: geo.size.width * narrow, height: max(2, geo.size.height * squeeze * 0.02))
                        .shadow(color: JarvisStyle.cyan, radius: 20)
                        .opacity(t < 1.25 ? 1 : 0)
                    Text("POWERING DOWN").font(JarvisStyle.label(12)).tracking(6).foregroundStyle(JarvisStyle.cyan)
                        .offset(y: 60).opacity(max(0, 1 - t / 0.8))
                }
            }
            .allowsHitTesting(false)
        }
    }
}
