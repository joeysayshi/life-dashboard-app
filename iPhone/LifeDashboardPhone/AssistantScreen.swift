import SwiftUI

/// One conversation with Joey on the Mac (opened from the chat grid, JoeyChatGrid.swift).
struct MacJoeyChat: View {
    @EnvironmentObject var speaker: Speaker
    @StateObject private var feed = Feed<AssistantDTO>("assistant.get", every: 1.5)
    @ObservedObject private var ears = Dictation.shared

    @State private var draft = ""
    @State private var lastSpokenID: String?
    @State private var primed = false
    @State private var confirmClear = false
    @FocusState private var typing: Bool
    @EnvironmentObject var client: LinkClient
    @ObservedObject private var nav = JoeyNav.shared

    var body: some View {
        Group {
            VStack(spacing: 0) {
                if let state = feed.value {
                    AnsweringFrom(place: client.macName, symbol: Words.isPC ? "pc" : "desktopcomputer")
                    transcript(state)
                    if let id = state.approvalID, let message = state.approvalMessage {
                        approval(id: id, message: message)
                    }
                    statusLine(state)
                    composer(state)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            ConnectionStrip()
                            Loading(problem: feed.hasLoaded ? feed.problem : nil)
                        }
                        .padding(16)
                    }
                }
            }
            .pageWash()
            .navigationTitle(Words.assistant)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Read replies aloud", isOn: $speaker.speakReplies)
                        if let state = feed.value {
                            Toggle("Let \(Words.assistant) control the \(Words.computer)", isOn: Binding(
                                get: { state.computerUse },
                                set: { on in
                                    feed.adjust { $0.computerUse = on }
                                    Task { await feed.send("assistant.computerUse", ["on": .bool(on)]) }
                                }
                            ))
                        }
                        Divider()
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Label("Clear the conversation", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("Clear the whole conversation with \(Words.assistant)? This clears it on the \(Words.computer) too.",
                                isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear the conversation", role: .destructive) {
                    speaker.stop()
                    Task { await feed.send("assistant.clear") }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .polling(feed)
        .onChange(of: feed.value?.lines.last?.id) { _, _ in
            speakNewReply()
        }
        .onChange(of: feed.value?.busy) { _, busy in
            PhoneBrain.shared.macBusy = busy ?? false
            // The Mac's Joey on the Lock Screen and in the Dynamic Island too.
            if busy == true {
                let asked = feed.value?.lines.last(where: { $0.role == "user" })?.text ?? "Thinking"
                JoeyLive.shared.update(mode: "thinking", line: asked)
            } else if busy == false {
                JoeyLive.shared.settle()
            }
        }
        .onChange(of: nav.listenRequests) { _, _ in
            listenHandsFree()
        }
        .onAppear {
            if nav.takePendingListen() { listenHandsFree() }
        }
        .onDisappear {
            ears.cancel()
        }
    }

    // MARK: Transcript

    private func transcript(_ state: AssistantDTO) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ConnectionStrip()
                    if !state.hasKey {
                        Hint(symbol: "key.fill", title: "\(Words.assistant) needs a key",
                             message: Words.isPC
                                ? "On your PC, open Life Dashboard, go to Settings, and add an Anthropic API key under \(Words.assistant)."
                                : "On your Mac, open Life Dashboard, go to Home, and add a Claude API key on the Joey card.")
                    } else if state.lines.isEmpty {
                        Hint(symbol: "circle.hexagongrid.circle", title: "Ask \(Words.assistant) anything",
                             message: "Your day, your mail, your music, or something to do on the \(Words.computer). Type below, or hold the microphone and talk.")
                    }
                    ForEach(state.lines) { line in
                        bubble(line)
                            .id(line.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("end")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: state.lines.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func bubble(_ line: ChatLineDTO) -> some View {
        switch line.role {
        case "user":
            HStack {
                Spacer(minLength: 48)
                Text(line.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .foregroundStyle(Color.white)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.accentColor))
                    .textSelection(.enabled)
            }
        case "joey":
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.text)
                        .textSelection(.enabled)
                    if !line.tools.isEmpty {
                        Text(line.tools.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassCard(18)
                Spacer(minLength: 48)
            }
        default:
            Text(line.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
                .padding(.vertical, 2)
        }
    }

    // MARK: Approval

    private func approval(id: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(Words.assistant) is asking first", systemImage: "hand.raised.fill")
                .font(.headline)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Don't allow") {
                    Task { await feed.send("assistant.approve", ["id": .string(id), "allow": .bool(false)]) }
                }
                .buttonStyle(.bordered)
                Button("Allow") {
                    Task { await feed.send("assistant.approve", ["id": .string(id), "allow": .bool(true)]) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(16)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.ember.opacity(0.6), lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    // MARK: Status and composer

    @ViewBuilder
    private func statusLine(_ state: AssistantDTO) -> some View {
        if ears.isListening {
            status(ears.transcript.isEmpty ? "Listening" : ears.transcript, symbol: "waveform", busy: false)
        } else if state.busy {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(state.activity.isEmpty ? "Thinking" : state.activity)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Stop") {
                    Task { await feed.send("assistant.stop") }
                }
                .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        } else if let problem = ears.problem {
            status(problem, symbol: "mic.slash.fill", busy: false)
        } else if speaker.isSpeaking {
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.secondary)
                Text("Speaking")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Stop") {
                    speaker.stop()
                }
                .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func status(_ text: String, symbol: String, busy: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func composer(_ state: AssistantDTO) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            Image(systemName: "mic.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(ears.isListening ? Color.white : Color.primary)
                .frame(width: 42, height: 42)
                .background(Circle().fill(ears.isListening ? Palette.warn : Palette.card))
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !ears.isListening { ears.start() }
                        }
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
                .focused($typing)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassCard(21)

            Button {
                send(draft)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(canSend(state) ? Color.accentColor : Color.secondary.opacity(0.4)))
            }
            .disabled(!canSend(state))
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private func canSend(_ state: AssistantDTO) -> Bool {
        !state.busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        speaker.stop()
        if trimmed == draft.trimmingCharacters(in: .whitespacesAndNewlines) { draft = "" }
        Haptics.tap()
        Task { await feed.send("assistant.send", ["text": .string(trimmed)]) }
    }

    /// The core, the widget or the Action Button: listen, then send what was heard to the Mac's Joey.
    private func listenHandsFree() {
        guard !ears.isListening else { return }
        nav.listened()
        speaker.stop()
        Sounds.play(.wake)
        ears.startHandsFree { heard in send(heard) }
    }

    // MARK: Speaking

    /// Reads Joey's newest reply aloud, once. Replies already there when the screen opened are skipped.
    private func speakNewReply() {
        guard let state = feed.value else { return }
        let newest = state.lines.last
        if !primed {
            primed = true
            lastSpokenID = newest?.id
            return
        }
        guard let newest, newest.id != lastSpokenID else { return }
        lastSpokenID = newest.id
        guard newest.role == "joey", speaker.speakReplies else { return }
        Task {
            await speaker.speak(newest.text, inMacVoice: state.voiceReady)
            JoeyLive.shared.talk(newest.text)
        }
    }
}
