import SwiftUI
import AppIntents

/// "Talk to Joey" in the Shortcuts app and for an Action Button shortcut: opens the app on Joey,
/// already listening. (The control's intent opens a link, which Shortcuts doesn't allow.)
struct ListenWithJoeyIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Joey"
    static let description = IntentDescription("Opens Life Dashboard on Joey, already listening.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        JoeyNav.shared.talk()
        return .result()
    }
}

/// Which tab is showing, and requests to start listening (the core on every screen, the widgets,
/// the Control Center control and the Action Button all end up here).
@MainActor
final class JoeyNav: ObservableObject {
    static let shared = JoeyNav()

    @Published var tab = 0
    /// Goes up by one for each "listen now"; the Joey screen showing then starts listening.
    @Published private(set) var listenRequests = 0
    /// Goes up by one for each "Add a task" (control or Action Button); Today then opens its add box.
    @Published private(set) var addRequests = 0
    /// An "Add a task" that came in before Today was on screen.
    var pendingAdd = false

    /// Opens Today with the add box ready to type in.
    func addTask() {
        pendingAdd = true
        tab = 0
        addRequests += 1
    }
    private var pending = false

    static let joeyTab = 1

    /// Opens Joey and listens.
    func talk() {
        pending = true
        tab = Self.joeyTab
        listenRequests += 1
    }

    /// For a Joey screen that's just appeared: was it opened to listen?
    func takePendingListen() -> Bool {
        defer { pending = false }
        return pending
    }

    /// Whether a listen request is waiting, without taking it (the chat grid opens a conversation for it).
    func takePendingListenPeek() -> Bool { pending }

    /// Called when the screen showing has started listening.
    func listened() { pending = false }
}

/// One conversation with Joey on this iPhone, when the Mac isn't there (PhoneBrain), opened from
/// the chat grid: the live core on top, the conversation, hold-to-talk or tap the core to talk hands-free.
struct PhoneJoeyScreen: View {
    @ObservedObject private var brain = PhoneBrain.shared
    @ObservedObject private var ears = Dictation.shared
    @ObservedObject private var speaker = Speaker.shared
    @ObservedObject private var account = PhoneAccount.shared
    @ObservedObject private var nav = JoeyNav.shared
    @State private var draft = ""
    @State private var confirmClear = false

    var body: some View {
        Group {
            VStack(spacing: 0) {
                AnsweringFrom(place: "this iPhone", symbol: "iphone")
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            VStack(spacing: 6) {
                                Button { listen() } label: { LiveJoeyCore(size: 130) }
                                    .buttonStyle(PressScale())
                                    .accessibilityLabel("Talk to \(Words.assistant)")
                                Text("Your \(Words.computer) isn't reachable, so \(Words.assistant) is answering here: your list, habits, journal, calendar, mail, Google Home, weather and the web.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 20)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 8)

                            ForEach(brain.lines) { line in
                                bubble(line).id(line.id)
                            }
                            if brain.busy {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(brain.activity.isEmpty ? "Thinking" : brain.activity)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                    PatientLoading(since: Date().addingTimeInterval(-brain.elapsed), usual: 25, what: "Thinking")
                                        .frame(maxWidth: 220)
                                }
                                .id("busy")
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: brain.lines.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
                    }
                    .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                }
                statusLine
                composer
            }
            .pageWash()
            .navigationTitle(Words.assistant)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Read replies aloud", isOn: $speaker.speakReplies)
                        Toggle("Smart answers (Opus for questions)", isOn: Binding(get: { PhoneBrain.smart }, set: { PhoneBrain.smart = $0 }))
                        if let balance = account.balanceMicros, balance >= 0 {
                            Text("Joey credit: \(account.balanceText)")
                        }
                        Divider()
                        Button(role: .destructive) { confirmClear = true } label: {
                            Label("Clear this conversation", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("Clear the conversation on this iPhone?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { brain.clear() }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task { await account.refresh() }
        .onChange(of: nav.listenRequests) { _, _ in listen() }
        .onAppear { if nav.takePendingListen() { listen() } }
    }

    @ViewBuilder
    private func bubble(_ line: PhoneBrain.Line) -> some View {
        switch line.role {
        case "user":
            HStack {
                Spacer(minLength: 48)
                Text(line.text)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .foregroundStyle(Color.white)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.accentColor))
                    .textSelection(.enabled)
            }
        case "joey":
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.text).textSelection(.enabled)
                    if !line.tools.isEmpty {
                        Text(Array(Set(line.tools.map(PhoneTools.label))).sorted().joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .glassCard(18)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(HUD.cyan.opacity(JoeyLook.isOn ? 0.3 : 0), lineWidth: 1))
                Spacer(minLength: 48)
            }
        default:
            Text(line.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if ears.isListening {
            line(ears.transcript.isEmpty ? "Listening" : ears.transcript, symbol: "waveform") {}
        } else if brain.busy {
            line(brain.activity.isEmpty ? "Thinking" : brain.activity, symbol: "sparkles") { brain.stop() }
        } else if speaker.isSpeaking {
            line("Talking", symbol: "speaker.wave.2.fill") { speaker.stop() }
        } else if let problem = ears.problem {
            line(problem, symbol: "mic.slash.fill") {}
        }
    }

    private func line(_ text: String, symbol: String, stop: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 8)
            if brain.busy || speaker.isSpeaking {
                Button("Stop", action: stop).font(.footnote.weight(.semibold))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Image(systemName: "mic.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(ears.isListening ? Color.white : Color.primary)
                .frame(width: 42, height: 42)
                .background(Circle().fill(ears.isListening ? Palette.warn : Palette.card))
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if !ears.isListening { speaker.stop(); ears.start() } }
                        .onEnded { _ in
                            Task {
                                let heard = await ears.finish()
                                if !heard.isEmpty { send(heard) }
                            }
                        }
                )
                .accessibilityLabel("Hold to talk")
                .accessibilityAddTraits(.isButton)

            TextField("Message \(Words.assistant)", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .glassCard(21)
                .submitLabel(.send)

            Button {
                send(draft)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(canSend ? Color.accentColor : Color.secondary.opacity(0.4)))
            }
            .disabled(!canSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var canSend: Bool { !brain.busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed == draft.trimmingCharacters(in: .whitespacesAndNewlines) { draft = "" }
        Haptics.tap()
        brain.send(trimmed, speak: true)
    }

    /// Tap the core: listen hands-free, then send.
    private func listen() {
        guard !ears.isListening, !brain.busy else { return }
        nav.listened()
        speaker.stop()
        Sounds.play(.wake)
        ears.startHandsFree { heard in brain.send(heard, speak: true) }
    }
}

/// Which Joey is answering on the Joey tab: the Mac's whenever it's reachable, otherwise this
/// phone's (Joey's choice, 18 Dec), so the switch is never a surprise.
struct AnsweringFrom: View {
    var place: String
    var symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text("ANSWERING FROM: \(place.uppercased())")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .foregroundStyle(HUD.cyan)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(HUD.cyan.opacity(0.12)))
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Words.assistant) is answering from \(place)")
    }
}
