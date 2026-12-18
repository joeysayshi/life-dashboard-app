import SwiftUI

// MARK: - "Hear it again" for the whole spoken greeting

/// "Hear it again" for the whole greeting (daily feature, 5 Dec; the top idea on the list).
/// When Joey's Spoken greeting has said hello (TapIn/SpokenGreeting.swift), a small button sits on
/// the welcome screen's greeting line so you can hear the whole thing once more, for when you came
/// in mid-sentence:
///
///   (speaker) Hear the greeting again
///
/// - It says exactly the words Joey just said (the greeting, how long you were out, who was seen,
///   what's next, what's due, tomorrow, photos to check), so nothing is worked out or fetched again.
/// - While he's saying it, the button becomes "Stop".
/// - It stays hidden while the greeting itself is still being spoken, and never talks over Joey
///   answering, Hey Joey listening, or the photos chip's own "Hear it again".
/// - It only shows for this tap in: once you leave (or 30 minutes after he said it) it's gone, and
///   leaving while it's talking stops it straight away.
///
/// Read only: the lock, the password, the face check, the tokens, the alerts and the phone check
/// are untouched. The words are kept in memory only (never written to disk or sent anywhere new);
/// they go to Joey's voice exactly as his replies already do.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.greetingReplay (on the Tap In
/// screen, "Customise the welcome screen", under the photos to check ones).
@MainActor
final class WelcomeGreetingReplay: ObservableObject {
    static let shared = WelcomeGreetingReplay()
    nonisolated static let key = "tapIn.welcome.greetingReplay"

    /// How long the button stays after Joey said hello, at most.
    private static let keepFor: TimeInterval = 30 * 60

    /// What Joey said when you tapped in, and when (memory only).
    @Published private(set) var saidAt: Date? = nil
    private var words: String? = nil
    /// True while "Hear the greeting again" is speaking.
    @Published private(set) var isReplaying = false
    private var replaying: Task<Void, Never>?
    /// The camera's photos from while you were out, when the greeting said "Someone was seen…"
    /// (memory only; for the Stream Deck greeting key's orange dot, TapIn/StreamDeckGreeting.swift).
    @Published private(set) var seenInGreeting: [TapIn.Sighting] = []

    private init() {}

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Keep the words when the welcome button is on, or "Hear the greeting again" in Joey or the
    /// ⌘K box is (TapIn/GreetingAgain.swift), or on the menu bar panel's Tap In row
    /// (TapIn/MenuBarGreetingReplay.swift), or the Stream Deck's greeting key (TapIn/StreamDeckGreeting.swift).
    static var keepsWords: Bool { isOn || GreetingAgain.isOn || MenuBarGreetingReplay.isOn || StreamDeckGreeting.isOn }

    /// Called by the Spoken greeting just before it says hello on arrival (not for "Hear it" previews).
    func noteSaid(_ words: String) {
        guard Self.keepsWords else { return }
        stop()
        self.words = words
        saidAt = Date()
        // Who was seen, worked out the same way as the greeting's "Someone was seen…" line
        // (only when that line is on and you were out for at least a minute; three days back at most).
        let now = Date()
        if SpokenGreeting.shared.awaySummary, let leftAt = TapIn.shared.leftAt, now.timeIntervalSince(leftAt) >= 60 {
            let from = max(leftAt, now.addingTimeInterval(-3 * 24 * 3600))
            seenInGreeting = TapIn.shared.sightings.filter { $0.date >= from && $0.date <= now }
        } else {
            seenInGreeting = []
        }
    }

    /// Whether the button belongs on screen right now.
    func isCurrent(now: Date = Date()) -> Bool {
        guard Self.keepsWords, words != nil, let saidAt, TapIn.shared.state == .home else { return false }
        // Said after you left last time, and not too long ago.
        if let leftAt = TapIn.shared.leftAt, saidAt < leftAt { return false }
        return now.timeIntervalSince(saidAt) < Self.keepFor
    }

    /// Joey says the whole greeting once more, word for word.
    func replay() {
        guard isCurrent(), !isReplaying, let words else { return }
        // Never talk over Joey answering, the greeting itself, Hey Joey listening or the photos line.
        guard !VoiceOutput.shared.isSpeaking, !VoiceInput.shared.isListening,
              !SpokenGreeting.shared.isGreeting, !WelcomeSpokenPhotos.shared.isRepeating else { return }
        isReplaying = true
        replaying = Task { @MainActor in
            await VoiceOutput.shared.speak(words)
            // Wait for him to finish (a minute at most), and stop at once if you leave.
            for _ in 0..<240 {
                guard VoiceOutput.shared.isSpeaking, !Task.isCancelled else { break }
                if TapIn.shared.state != .home {
                    VoiceOutput.shared.stop()
                    break
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            self.isReplaying = false
        }
    }

    func stop() {
        replaying?.cancel()
        replaying = nil
        if isReplaying { VoiceOutput.shared.stop() }
        isReplaying = false
    }
}

/// The button on the welcome screen's greeting line. Shows nothing when it's switched off, when
/// Joey didn't say hello this time, or while he's still saying it.
struct WelcomeGreetingReplayButton: View {
    @ObservedObject private var replay = WelcomeGreetingReplay.shared
    @ObservedObject private var greeting = SpokenGreeting.shared
    @ObservedObject private var tapIn = TapIn.shared
    @AppStorage(WelcomeGreetingReplay.key) private var isOn = false
    @State private var hovering = false

    var body: some View {
        if isOn, replay.isCurrent(), !greeting.isGreeting || replay.isReplaying {
            Button {
                if replay.isReplaying { replay.stop() } else { replay.replay() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: replay.isReplaying ? "stop.fill" : "speaker.wave.2")
                    Text(replay.isReplaying ? "Stop" : "Hear the greeting again")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(hovering ? 0.12 : 0.06)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
            }
            .help("Joey says the whole greeting once more, word for word.")
            .accessibilityLabel(replay.isReplaying ? "Stop" : "Hear the greeting again")
            .transition(.opacity)
        }
    }
}

/// The switch on the Tap In screen, "Customise the welcome screen", under the photos to check ones.
struct WelcomeGreetingReplaySettings: View {
    @AppStorage(WelcomeGreetingReplay.key) private var isOn = false
    @ObservedObject private var greeting = SpokenGreeting.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Label("\u{201C}Hear the greeting again\u{201D} button after Joey says hello", systemImage: "speaker.wave.2")
            }
            .help("After Joey's spoken greeting, a small button on the greeting line has him say the whole thing once more.")
            .onChange(of: isOn) { _, on in
                if !on, !WelcomeGreetingReplay.keepsWords { WelcomeGreetingReplay.shared.stop() }
            }
            if isOn, !greeting.isOn {
                Text("Shows after Joey says hello: turn on the Spoken greeting panel on this screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
