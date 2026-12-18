import SwiftUI

// MARK: - "Hear the greeting again" in Joey and the ⌘K box

/// "Hear the greeting again" in Joey and ⌘K (daily feature, 5 Dec, third; the top idea on the list).
/// The welcome screen's "Hear the greeting again" button (TapIn/WelcomeGreetingReplay.swift) is gone
/// once the welcome screen closes. This lets you ask for the same thing from anywhere afterwards:
///
/// - Say "Hey Joey, say the greeting again" (or "repeat the greeting", "greeting again") any time
///   in the 30 minutes after Joey said hello, or just "Hey Joey, say that again" / "repeat that" /
///   "what did you say" if he hasn't answered anything else since the greeting.
/// - Type "greeting" (or "hello", "again", "repeat") in the ⌘K box: a "Hear the Greeting Again" row,
///   and "Stop the Greeting" while he's saying it.
///
/// Both say exactly the words Joey said when you tapped in, through WelcomeGreetingReplay, so
/// nothing is worked out or fetched again. The voice one is an instant command, like "Hey Joey,
/// goodnight": what you said and the greeting never go to Joey's AI. Anything that isn't clearly
/// about the greeting goes to Joey as usual.
///
/// Read only: the lock, the password, the face check, the tokens, the alerts and the phone check
/// are untouched. Nothing while Tap In is Away (Hey Joey already ignores everything then, and the
/// ⌘K row isn't offered), and leaving while it's talking stops it straight away. The words stay
/// in memory only, as before.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.greetingAgain.voice (Tap In screen,
/// Status panel, under "Joey can tell me about photos to check"), palette.greetingAgain
/// (Settings, Search, "Tap In from the search box"), tapIn.greetingAgain.last (when it was last used).
@MainActor
enum GreetingAgain {
    nonisolated static let voiceKey = "tapIn.greetingAgain.voice"
    nonisolated static let paletteKey = "palette.greetingAgain"
    nonisolated static let lastKey = "tapIn.greetingAgain.last"

    nonisolated static var voiceOn: Bool { UserDefaults.standard.object(forKey: voiceKey) as? Bool ?? false }
    nonisolated static var paletteOn: Bool { UserDefaults.standard.object(forKey: paletteKey) as? Bool ?? false }
    /// Either switch on, so the greeting's words are kept even with the welcome button off.
    nonisolated static var isOn: Bool { voiceOn || paletteOn }

    /// How long "say that again" (without the word "greeting") still means the greeting.
    private static let thatAgainFor: TimeInterval = 10 * 60

    /// Lower case, letters only, without "hey joey", "please" and the like.
    private static func plain(_ said: String) -> String {
        var plain = " " + said.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z' ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces) + " "
        for word in [" hey ", " joey ", " please ", " can you ", " could you ", " ok ", " okay ", " sorry ", " mate "] {
            while plain.contains(word) { plain = plain.replacingOccurrences(of: word, with: " ") }
        }
        return plain.trimmingCharacters(in: .whitespaces)
    }

    /// Clearly about the greeting: "say the greeting again", "repeat the greeting", "greeting again".
    private static func aboutGreeting(_ plain: String) -> Bool {
        guard plain.contains("greeting") else { return false }
        if plain == "greeting" || plain == "the greeting" { return true }
        return ["again", "repeat", "replay", "one more time", "say the", "say your", "hear the", "what was"].contains { plain.contains($0) }
    }

    /// Only counts straight after the greeting, before Joey has answered anything else.
    private static let thatAgain: Set<String> = [
        "say that again", "say it again", "say that one more time", "repeat that", "repeat it",
        "what did you say", "what was that", "come again", "pardon", "again", "one more time",
        "say again", "say all that again", "repeat all that", "what did you just say"
    ]

    /// True when what was said after "Hey Joey" is asking for the greeting again and it can be said.
    static func voiceMatches(_ said: String) -> Bool {
        guard voiceOn, TapIn.shared.state == .home else { return false }
        let replay = WelcomeGreetingReplay.shared
        guard replay.isCurrent(), let saidAt = replay.saidAt else { return false }
        let words = plain(said)
        if aboutGreeting(words) { return true }
        guard thatAgain.contains(words), Date().timeIntervalSince(saidAt) < thatAgainFor else { return false }
        // "That" is the greeting only if Joey hasn't replied to anything since.
        return !AppStore.shared.data.chat.contains { $0.role == .joey && $0.date > saidAt }
    }

    /// Joey says the whole greeting once more, after anything still talking has finished.
    static func play() {
        guard TapIn.shared.state == .home, WelcomeGreetingReplay.shared.isCurrent() else { return }
        UserDefaults.standard.set(Date(), forKey: lastKey)
        Task { @MainActor in
            // Up to 4 seconds for a reply or the photos line to finish.
            for _ in 0..<16 {
                if !VoiceOutput.shared.isSpeaking, !SpokenGreeting.shared.isGreeting,
                   !WelcomeSpokenPhotos.shared.isRepeating { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard TapIn.shared.state == .home else { return }
            WelcomeGreetingReplay.shared.replay()
        }
    }

    /// The ⌘K row, while it's switched on, Tap In is home and Joey said hello this time.
    static func paletteCommands() -> [PaletteCommand] {
        guard paletteOn, TapIn.shared.state == .home else { return [] }
        let replay = WelcomeGreetingReplay.shared
        guard replay.isCurrent(), let saidAt = replay.saidAt else { return [] }
        let keywords = "greeting greet hello welcome again repeat replay hear say joey tap in morning"
        if replay.isReplaying {
            return [
                PaletteCommand(id: "tapin.greetingAgain", title: "Stop the Greeting",
                               subtitle: "Joey is saying the greeting again",
                               symbol: "stop.fill", group: "Actions", keywords: keywords,
                               accessory: "Tap In", verb: "Stop") {
                    Task { @MainActor in WelcomeGreetingReplay.shared.stop() }
                }
            ]
        }
        let when = saidAt.formatted(date: .omitted, time: .shortened)
        return [
            PaletteCommand(id: "tapin.greetingAgain", title: "Hear the Greeting Again",
                           subtitle: "What Joey said when you tapped in at \(when), word for word",
                           symbol: "speaker.wave.2.fill", group: "Actions", keywords: keywords,
                           accessory: "Tap In", verb: "Hear It") {
                // Let the box close first.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    GreetingAgain.play()
                }
            }
        ]
    }
}

// MARK: - Settings

/// The voice switch, on the Tap In screen's Status panel, under "Joey can tell me about photos to check".
struct GreetingAgainVoiceSettings: View {
    @AppStorage(GreetingAgain.voiceKey) private var isOn = false
    @ObservedObject private var greeting = SpokenGreeting.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Hey Joey, say that again\u{201D} repeats the greeting", isOn: $isOn)
                .toggleStyle(.switch)
                .help("After Joey's spoken greeting, say \u{201C}Hey Joey, say the greeting again\u{201D} and he says the whole thing once more, word for word.")
                .onChange(of: isOn) { _, on in
                    if !on, !WelcomeGreetingReplay.keepsWords { WelcomeGreetingReplay.shared.stop() }
                }
            if isOn {
                VStack(alignment: .leading, spacing: 4) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(greeting.isOn ? Color.secondary : Theme.ember)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = UserDefaults.standard.object(forKey: GreetingAgain.lastKey) as? Date {
                        Text("Last heard again \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        guard greeting.isOn else {
            return "Needs Joey's Spoken greeting: turn it on in the Spoken greeting panel on this screen."
        }
        return "Say \u{201C}Hey Joey, say the greeting again\u{201D} in the 30 minutes after he says hello, or \u{201C}Hey Joey, say that again\u{201D} before he answers anything else. Said on this Mac, never sent to Joey's AI. Nothing while you're Away."
    }
}

/// The ⌘K switch, in Settings, Search, "Tap In from the search box".
struct GreetingAgainPaletteSettings: View {
    @AppStorage(GreetingAgain.paletteKey) private var isOn = false
    @ObservedObject private var greeting = SpokenGreeting.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Type \u{201C}greeting\u{201D} to hear Joey's greeting again", isOn: $isOn)
                .help("A \u{201C}Hear the Greeting Again\u{201D} row after Joey's spoken greeting. Return has him say it once more, word for word.")
                .onChange(of: isOn) { _, on in
                    if !on, !WelcomeGreetingReplay.keepsWords { WelcomeGreetingReplay.shared.stop() }
                }
            if isOn {
                Text(greeting.isOn
                     ? "Shows for 30 minutes after Joey says hello when you tap in, and never while Away."
                     : "Needs Joey's Spoken greeting, on the Tap In screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}
