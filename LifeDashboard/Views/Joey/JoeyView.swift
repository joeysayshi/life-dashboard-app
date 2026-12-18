import SwiftUI

/// What the orb is doing, in the colours the Joey apps have always used.
enum OrbState: Equatable {
    case idle, listening, thinking, speaking, failed

    var color: Color {
        switch self {
        case .idle, .speaking: return Color(red: 0.31, green: 0.85, blue: 1.0)
        case .listening: return Color(red: 1.0, green: 0.42, blue: 0.37)
        case .thinking: return Color(red: 1.0, green: 0.71, blue: 0.33)
        case .failed: return Color(red: 1.0, green: 0.54, blue: 0.4)
        }
    }

    var label: String {
        switch self {
        case .idle: return "Ready"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .failed: return "Something went wrong"
        }
    }

    /// Seconds per pulse, and how far it swells.
    var rhythm: (period: Double, swell: Double) {
        switch self {
        case .idle: return (4.4, 0.05)
        case .listening: return (1.8, 0.14)
        case .thinking: return (2.8, 0.07)
        case .speaking: return (1.0, 0.10)
        case .failed: return (4.4, 0.03)
        }
    }
}

struct Orb: View {
    var state: OrbState
    var size: CGFloat = 150

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let rhythm = state.rhythm
            let wave = (sin(time * 2 * .pi / rhythm.period) + 1) / 2
            ZStack {
                Circle()
                    .fill(state.color.opacity(0.22))
                    .frame(width: size * 1.5, height: size * 1.5)
                    .scaleEffect(1 + CGFloat(rhythm.swell * wave) * 1.6)
                Circle()
                    .fill(
                        RadialGradient(colors: [Color.white.opacity(0.9), state.color, state.color.opacity(0.75)],
                                       center: UnitPoint(x: 0.38, y: 0.32), startRadius: 2, endRadius: size * 0.62)
                    )
                    .frame(width: size, height: size)
                    .scaleEffect(1 + CGFloat(rhythm.swell * wave) * 0.4)
                    .shadow(color: state.color.opacity(0.55), radius: size * 0.2)
            }
            .frame(width: size * 1.9, height: size * 1.9)
        }
        .animation(.easeInOut(duration: 0.35), value: state)
        .accessibilityLabel("Joey, \(state.label)")
    }
}

struct JoeyView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var joey: Assistant
    @EnvironmentObject var ears: VoiceInput
    @EnvironmentObject var voice: VoiceOutput
    @EnvironmentObject var secrets: Secrets
    @ObservedObject private var hey = HeyJoey.shared

    @State private var draft = ""
    @FocusState private var composerFocused: Bool

    private var orbState: OrbState {
        if ears.isListening { return .listening }
        if joey.phase == .thinking || joey.phase == .acting { return .thinking }
        if voice.isSpeaking { return .speaking }
        if joey.phase == .failed { return .failed }
        return .idle
    }

    private var statusLine: String {
        if ears.isListening { return ears.transcript.isEmpty ? "Go ahead, I'm listening." : ears.transcript }
        // Hey Joey: your words as you say them.
        if hey.listeningNow { return hey.lastHeard.isEmpty ? "Go ahead, I'm listening." : hey.lastHeard }
        if joey.isBusy { return joey.activity.isEmpty ? "One moment" : joey.activity }
        if let problem = ears.problem { return problem }
        if orbState == .idle && !ClaudeAPI.hasKey { return "Sign in to start" }
        return orbState.label
    }

    private let suggestions = [
        "What's on today?", "Any unread email worth knowing about?", "Start a focus block",
        "What's playing?", "How did this week go?"
    ]

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                conversation
                if geo.size.width >= 1000 {
                    Divider()
                    JoeySidePanel()
                        .frame(width: 320)
                }
            }
        }
        .pageBackground()
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Orb(state: orbState, size: 64)
                    .frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Joey")
                        .font(.display(30))
                    Text(statusLine)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                if joey.isBusy {
                    Button("Stop") { joey.stop() }
                } else if voice.isSpeaking {
                    Button("Quiet") { voice.stop() }
                }
                // A .joey file on the Desktop: double-click it to come straight back here.
                Button {
                    JoeyFile.makeOnDesktop()
                } label: {
                    Label("Joey File", systemImage: "doc.badge.plus")
                }
                .controlSize(.large)
                .help("Put a .joey file on the Desktop. Double-click it any time to open your latest Joey conversation.")
                Menu {
                    ChatMenuItems()
                    Button("Clear the conversation") { joey.clearConversation() }
                    Button("Put a Joey File on the Desktop") { JoeyFile.makeOnDesktop() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title2)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 6)
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 14)

            if !secrets.has(.anthropicKey) && !secrets.has(.accountToken) {
                JoeySetupCard()
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.bottom, 12)
            } else if !secrets.has(.anthropicKey) {
                CreditBanner()
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.bottom, 8)
            }

            transcript

            if let approval = joey.approval, !joey.isControllingMac {
                HStack(spacing: 12) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(Theme.ember)
                    Text(approval.message)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Don't allow") { joey.resolveApproval(false) }
                    Button("Allow") { joey.resolveApproval(true) }
                        .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.ember.opacity(0.12)))
                .padding(.horizontal, Theme.pagePadding)
                .padding(.bottom, 8)
            }

            composer
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if store.data.chat.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ask about your day, your mail or your music, or tell \(JoeyWords.him) to do something on the Mac.")
                                .foregroundStyle(.secondary)
                            FlowChips(items: suggestions) { suggestion in
                                joey.send(suggestion)
                            }
                        }
                        .padding(.top, 8)
                    }
                    ForEach(store.data.chat) { line in
                        // The answer he's saying shows word by word as he says it.
                        ChatBubble(line: line, live: line.id == store.data.chat.last(where: { $0.role == .joey })?.id ? voice.liveText(for: line.text) : nil)
                            .id(line.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("end")
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.vertical, 12)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: store.data.chat.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 10) {
            MicButton { heard in
                joey.send(heard, speak: true)
            }
            TextField("Message Joey", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($composerFocused)
                .onSubmit(submit)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 26))
            }
            .buttonStyle(.plain)
            .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty || joey.isBusy ? Color.secondary : Theme.accent)
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || joey.isBusy)
            .help("Send")
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.vertical, 12)
        .frame(maxWidth: 900 + Theme.pagePadding * 2, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { composerFocused = true }
    }

    private func submit() {
        let text = draft
        draft = ""
        joey.send(text)
    }
}

/// Hold to talk, release to send: the mic is only open while the button is down.
struct MicButton: View {
    @EnvironmentObject var ears: VoiceInput
    @EnvironmentObject var joey: Assistant
    var size: CGFloat
    var onHeard: (String) -> Void

    @State private var isHeld = false

    init(size: CGFloat = 38, onHeard: @escaping (String) -> Void) {
        self.size = size
        self.onHeard = onHeard
    }

    var body: some View {
        Circle()
            .fill(ears.isListening ? OrbState.listening.color.opacity(0.2) : Theme.panel)
            .overlay(
                Circle().strokeBorder(ears.isListening ? OrbState.listening.color : Theme.hairline, lineWidth: 1.5)
            )
            .overlay(
                Image(systemName: "mic.fill")
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(ears.isListening ? OrbState.listening.color : Color.primary)
            )
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isHeld, !joey.isBusy else { return }
                        isHeld = true
                        VoiceOutput.shared.stop()
                        ears.start()
                    }
                    .onEnded { _ in
                        guard isHeld else { return }
                        isHeld = false
                        Task { @MainActor in
                            let heard = await ears.finish()
                            if !heard.isEmpty { onHeard(heard) }
                        }
                    }
            )
            .help("Hold to talk")
            .accessibilityLabel("Hold to talk")
    }
}

private struct ChatBubble: View {
    var line: ChatLine
    /// The part said so far while he's saying this line; nil shows it all.
    var live: String? = nil

    var body: some View {
        switch line.role {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(line.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.22)))
            }
        case .joey:
            VStack(alignment: .leading, spacing: 6) {
                Text(live.map { $0.isEmpty ? "\u{2026}" : $0 } ?? line.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.panel))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                if !line.tools.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(line.tools, id: \.self) { tool in
                            Text(Assistant.label(for: tool))
                                .font(.caption)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(tool == "computer" ? Theme.ember.opacity(0.2) : Theme.track))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 4)
                }
                // "Copy list" under answers with a list in them, once he's finished saying it (Views/Joey/ChatCopy.swift).
                if live == nil {
                    ChatCopyButtons(text: line.text)
                        .padding(.leading, 4)
                }
            }
            .padding(.trailing, 60)
        case .note:
            Text(line.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

/// Buttons that wrap onto as many lines as they need.
struct FlowChips: View {
    var items: [String]
    var action: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chips }
            VStack(alignment: .leading, spacing: 8) { chips }
        }
    }

    private var chips: some View {
        ForEach(items, id: \.self) { item in
            Button(item) { action(item) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

/// Shown until there's an API key: brings Joey's key, sign-in, personality and memory across.
struct JoeySetupCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var account: Account
    @State private var report: [String] = []

    var body: some View {
        Surface {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sign in to talk to Joey")
                    .font(.headline)
                Text(account.isSigningIn
                     ? "Finish signing in in your browser. This updates by itself when you're done."
                     : "Joey runs on a shared Claude account. Sign in or create an account in your browser, then add $1 of credit.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = account.problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                }
                HStack {
                    if account.isSigningIn {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { account.cancelSignIn() }
                    } else {
                        Button("Sign in…") { account.signIn() }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Import from joey-server…") {
                        report = JoeyImporter.chooseAndImport()
                    }
                    SettingsLink {
                        Text("Use my own API key")
                    }
                }
                ForEach(report, id: \.self) { line in
                    Label(line, systemImage: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

enum JoeyImporter {
    /// Asks which folder joey-server lives in, then imports from it.
    @MainActor
    static func chooseAndImport() -> [String] {
        let panel = NSOpenPanel()
        panel.title = "Choose your joey-server folder"
        panel.message = "The folder containing config.json and personality.md"
        panel.prompt = "Import"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        let saved = AppStore.shared.data.settings.joeyFolder
        panel.directoryURL = saved.isEmpty ? JoeyBridge.defaultFolder : URL(fileURLWithPath: saved)
        guard panel.runModal() == .OK, let folder = panel.url else { return [] }
        guard JoeyBridge.looksLikeJoeyServer(folder) else {
            return ["That folder doesn't look like joey-server (no config.json or personality.md)."]
        }
        return JoeyBridge.importAll(from: folder)
    }
}

// MARK: - Side panel

private struct JoeySidePanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var secrets: Secrets
    @EnvironmentObject var mail: GmailService
    @EnvironmentObject var spotify: SpotifyService

    @State private var canControl = MacControl.canControl
    @State private var canSee = MacControl.canSeeScreen
    private let poll = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What \(JoeyWords.he) can reach")
                        .font(.headline)
                    reach("Claude API", ok: ClaudeAPI.hasKey, detail: secrets.has(.anthropicKey) ? modelName : (secrets.has(.accountToken) ? "\(modelName), on your credit" : "Not signed in"))
                    reach("Your dashboard", ok: true, detail: "Tasks, habits, goals, journal, metrics")
                    reach("Gmail", ok: mail.isConnected, detail: mail.isConnected ? "Read-only" : "Not connected")
                    reach("Spotify", ok: spotify.isConnected, detail: spotify.isConnected ? "Connected" : "Open Music to connect")
                    reach("Web search", ok: ClaudeAPI.hasKey, detail: "Through the Claude API")
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Controlling the Mac")
                        .font(.headline)
                    Toggle("Let Joey see and control the screen", isOn: $store.data.settings.computerUse)
                    if store.data.settings.computerUse {
                        Toggle("Ask me before every action", isOn: $store.data.settings.approveEveryAction)
                        permission("Accessibility", granted: canControl) {
                            MacControl.askToControl()
                            MacControl.openPrivacySettings("Privacy_Accessibility")
                        }
                        permission("Screen Recording", granted: canSee) {
                            MacControl.askToSeeScreen()
                            MacControl.openPrivacySettings("Privacy_ScreenCapture")
                        }
                        Text("\(JoeyWords.He) asks before anything consequential, never types passwords or pays for things, and stops when you press Esc.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Voice")
                        .font(.headline)
                    Toggle("Read replies aloud", isOn: $store.data.settings.speakReplies)
                    Picker("Voice", selection: $store.data.settings.voiceEngine) {
                        Text("Kokoro").tag("kokoro")
                        Text("Fish Audio").tag("fish")
                        Text("This Mac").tag("mac")
                        Text("joey-server").tag("joey")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    if store.data.settings.voiceEngine == "fish" && !secrets.has(.fishAudioKey) {
                        Text("The Fish Audio voice needs your API key. Add it in Settings, under Joey, Voice. Until then this Mac's voice is used.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("What \(JoeyWords.he) remembers")
                            .font(.headline)
                        Spacer()
                        Text("\(store.data.memory.count)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if store.data.memory.isEmpty {
                        Text("Tell \(JoeyWords.him) to remember something and it shows up here.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(store.data.memory.sorted { $0.updatedAt > $1.updatedAt }) { fact in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(fact.key.replacingOccurrences(of: "_", with: " "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(fact.value)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .contextMenu {
                            Button("Forget this", role: .destructive) {
                                store.data.memory.removeAll { $0.id == fact.id }
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .onReceive(poll) { _ in
            canControl = MacControl.canControl
            canSee = MacControl.canSeeScreen
        }
    }

    private var modelName: String {
        ClaudeAPI.models.first { $0.id == store.data.settings.assistantModel }?.name ?? store.data.settings.assistantModel
    }

    private func reach(_ name: String, ok: Bool, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? Theme.good : Color.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func permission(_ name: String, granted: Bool, fix: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Theme.good : Theme.ember)
            Text(name)
            Spacer()
            if !granted {
                Button("Allow…", action: fix)
                    .controlSize(.small)
            }
        }
    }
}

/// Shown above the chat when Joey runs on the account: the credit left, and a way to add more
/// when it's low or gone.
struct CreditBanner: View {
    @EnvironmentObject var account: Account

    private var isLow: Bool { (account.balanceMicros ?? 1_000_000) < 100_000 }

    var body: some View {
        // A stack rather than a Group, so the refresh runs even while nothing is shown.
        VStack(spacing: 0) {
            if isLow {
                HStack(spacing: 10) {
                    Image(systemName: account.isOutOfCredit ? "exclamationmark.circle.fill" : "creditcard")
                        .foregroundStyle(account.isOutOfCredit ? Theme.warn : Theme.ember)
                    Text(account.isOutOfCredit
                         ? "You're out of Joey credit."
                         : "\(account.balanceText) of Joey credit left.")
                    Spacer()
                    Button("Add $1") { account.buy(dollars: 1) }
                        .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill((account.isOutOfCredit ? Theme.warn : Theme.ember).opacity(0.12)))
            }
        }
        .task { await account.refresh() }
    }
}
