import SwiftUI
import AVFoundation

// Clap twice to wake Joey (29 Nov, Joey's ask): two sharp claps and Joey says "Daddy's home",
// opens (full-screen Joey or the classic window, whichever Life Dashboard opens as), then runs the
// "I'm home" scene: the arrival shortcut (lights) and the arrival music. Without music he listens
// for a few seconds without "Hey Joey", like the Stream Deck key. Off unless switched on
// (Settings, Joey, Voice, under Hey Joey). It uses Hey Joey's microphone, so it only works while
// Hey Joey is listening. The sound is checked here on the Mac sample by sample and never kept or
// sent anywhere. Nothing happens while Tap In is Away, while you hold the talk button, while Joey is
// talking or working, or while Spotify or Apple Music plays (drums sound like claps).

/// Finds "clap clap" in the microphone's sound. Called on the audio thread only (Hey Joey's tap),
/// so its counters need no lock; it reports to the main thread.
final class ClapDetector: @unchecked Sendable {
    static let key = "heyjoey.clap"
    static let sensitivityKey = "heyjoey.clapSensitivity"
    /// Read on the audio thread, so a plain flag rather than UserDefaults every buffer.
    nonisolated(unsafe) static var isOn = UserDefaults.standard.bool(forKey: key)
    nonisolated(unsafe) static var sensitivity = UserDefaults.standard.object(forKey: sensitivityKey) as? Int ?? 1

    var onDoubleClap: (() -> Void)?

    private var frameLength = 480
    private var frameSamples = 0
    private var framePeak: Float = 0
    private var frameSquares: Float = 0
    private var clock = 0.0                // seconds of sound seen
    private var background: Float = 0.003  // the room's usual loudness (RMS)
    // A loud onset being checked: a clap is over in well under a tenth of a second.
    private var onsetAt: Double?
    private var onsetLevel: Float = 0
    private var lastClap = -10.0
    private var claps: [Double] = []
    private var quietUntil = 0.0
    private var confirmAt: Double?
    private var lastRMS: Float = 0

    func push(_ buffer: AVAudioPCMBuffer) {
        guard ClapDetector.isOn, let samples = buffer.floatChannelData?[0] else {
            if !claps.isEmpty { claps = [] }
            return
        }
        let rate = buffer.format.sampleRate
        frameLength = max(64, Int(rate / 100))     // 10 ms frames
        for i in 0..<Int(buffer.frameLength) {
            let s = samples[i]
            framePeak = max(framePeak, abs(s))
            frameSquares += s * s
            frameSamples += 1
            if frameSamples == frameLength {
                frame(rms: (frameSquares / Float(frameLength)).squareRoot(), peak: framePeak)
                frameSamples = 0
                framePeak = 0
                frameSquares = 0
            }
        }
    }

    private func frame(rms: Float, peak: Float) {
        clock += 0.01
        if let due = confirmAt, clock >= due {
            confirmAt = nil
            if claps.count == 2 {
                claps = []
                quietUntil = clock + 3
                let report = onDoubleClap
                DispatchQueue.main.async { report?() }
            }
        }
        // Low = only loud claps near the Mac, high = softer or further away.
        let before = lastRMS
        lastRMS = rms
        let (floor, ratio): (Float, Float) = [(0.35, 14), (0.2, 10), (0.1, 7)][min(2, max(0, ClapDetector.sensitivity))]
        if let start = onsetAt {
            let age = clock - start
            // The clap may start part-way through a frame: its loudest moment sets the bar.
            if age < 0.04 { onsetLevel = max(onsetLevel, rms) }
            // Still loud after 60 ms: a voice, a thump or music, not a clap.
            if age >= 0.06 && age <= 0.08 && rms > onsetLevel * 0.3 { onsetAt = nil; return }
            if age > 0.08 {
                onsetAt = nil
                clap(at: start)
            }
            return
        }
        // A clap comes out of quiet: the frame before must be near the room's usual level (so the end of a word or a note doesn't count).
        let room = max(background, 0.002)
        if clock >= quietUntil, clock - lastClap > 0.12, before < room * 3, peak > floor, rms > room * ratio {
            onsetAt = clock
            onsetLevel = rms
            return
        }
        // Follow the room slowly, so a fan or the hum of the display doesn't count.
        background += (min(rms, background * 3) - background) * 0.02
    }

    private func clap(at time: Double) {
        lastClap = time
        claps = claps.filter { time - $0 < 1.6 } + [time]
        guard claps.count == 2 else {
            // Three or more close together is clapping along, applause or a beat: start again.
            if claps.count > 2 { claps = []; confirmAt = nil; quietUntil = clock + 1.5 }
            return
        }
        let gap = claps[1] - claps[0]
        guard gap >= 0.15, gap <= 0.8 else { claps = [time]; return }
        // Wait a moment: a third clap means it wasn't "clap clap" (checked in frame()).
        confirmAt = clock + 0.6
    }
}

/// What Joey does after "clap clap".
@MainActor
enum ClapWake {
    /// What Joey says back (29 Nov: Joey says "Daddy's home" himself, so Joey answers him).
    static let greeting = "Welcome home."
    static let phraseKey = "heyjoey.daddysHome"
    static var phraseOn: Bool { UserDefaults.standard.object(forKey: phraseKey) as? Bool ?? true }
    /// Strict, like the wake word: "Daddy's home" with at most "I'm" / "hey" / "honey" around it, nothing else.
    private static let phrase = try! NSRegularExpression(
        pattern: #"^(?:(?:hey|hi|ok|okay|honey|joey|jarvis)[ ,.!]+)*dadd(?:y|ie|ys)(?:'s| is|s)? home[ ,.!]*(?:(?:joey|jarvis)[ ,.!]*)?$"#,
        options: [.caseInsensitive])
    static func saidPhrase(_ text: String) -> Bool {
        // Only the last sentence: the recogniser keeps earlier talk in the same text.
        let sentences = text.replacingOccurrences(of: "\u{2019}", with: "'").split(whereSeparator: { ".?!".contains($0) })
        let said = (sentences.last.map(String.init) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return phrase.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)) != nil
    }
    /// The rest of the "I'm home" scene, each its own switch (both on once clapping is on).
    static let musicKey = "heyjoey.clapMusic"
    static let homeKey = "heyjoey.clapHome"
    static var playsMusic: Bool { UserDefaults.standard.object(forKey: musicKey) as? Bool ?? true }
    static var runsHome: Bool { UserDefaults.standard.object(forKey: homeKey) as? Bool ?? true }

    /// After the greeting: the arrival shortcut (lights and so on, from Home Control's "When you
    /// come and go") and the arrival music (the song or playlist picked on the Tap In screen).
    /// (The shortcut now runs at the start of greet(), so only the music is left here.)
    /// Returns true when music was started, so Hey Joey doesn't take the song as you talking.
    static func scene() async -> Bool {
        guard playsMusic else { return false }
        await ArrivalMusic.shared.start(byHand: true)
        return ArrivalMusic.shared.lastResult?.hasPrefix("Started") == true
    }

    /// The display "powers up": dips to its dimmest, then rises back to where it was over about
    /// two seconds. Ends exactly at the level it started at, so nothing is left changed.
    static func powerUpScreen() {
        let display = DisplayBrightness.shared
        guard display.available else { return }
        let target = display.level
        display.set(0.02)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            let steps = 40
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                let eased = t * t * (3 - 2 * t)
                display.set(0.02 + (target - 0.02) * eased)
                try? await Task.sleep(nanoseconds: 45_000_000)
            }
            display.set(target)
        }
    }

    static let screenKey = "heyjoey.clapScreen"
    static var raisesScreen: Bool { UserDefaults.standard.object(forKey: screenKey) as? Bool ?? true }

    /// What Joey says, in the spirit of the Iron Man 2 workshop arrival (4 Dec, Joey's ask): a dry
    /// "welcome home" and a quick rundown, from real data only (the same facts as full-screen
    /// Joey's own greeting: weather, what's next, reminders, parcels), never made up.
    static func line() -> String {
        let name = AppStore.shared.data.settings.name.trimmingCharacters(in: .whitespaces)
        var parts = [name.isEmpty ? "Welcome home." : "Welcome home, \(name)."]
        // Jarvis.greetingText's first sentence is its own hello; keep the rest.
        let rundown = Jarvis.shared.greetingText()
        if let end = rundown.range(of: ". ") { parts.append(String(rundown[end.upperBound...])) }
        return parts.joined(separator: " ")
    }

    /// The scene, in order: the room and the screen come up, Joey welcomes you, then the music.
    static func greet() async {
        // Lights first, like walking into the workshop.
        let home = HomeControl.shared
        if runsHome, !home.onArrive.isEmpty { home.run(home.onArrive) }
        if raisesScreen { powerUpScreen() }
        let greeting = line()
        // Full-screen Joey says it as he opens, in place of his usual greeting.
        if JoeyInterface.fullScreen && !Jarvis.shared.isOpen {
            Jarvis.shared.open(greeting: greeting)
            // Open takes a moment (and speaks), then wait for him to finish.
            for _ in 0..<40 where !VoiceOutput.shared.isSpeaking { try? await Task.sleep(nanoseconds: 100_000_000) }
        } else {
            TapIn.openMainWindow()
            await VoiceOutput.shared.speak(greeting)
        }
        for _ in 0..<100 where VoiceOutput.shared.isSpeaking { try? await Task.sleep(nanoseconds: 100_000_000) }
    }
}

/// The switches, in Settings, Joey, Voice (under Hey Joey).
struct ClapWakeSetting: View {
    @AppStorage(ClapDetector.key) private var on = false
    @AppStorage(ClapDetector.sensitivityKey) private var sensitivity = 1
    @AppStorage(ClapWake.musicKey) private var music = true
    @AppStorage(ClapWake.phraseKey) private var phrase = true
    @AppStorage(ClapWake.homeKey) private var home = true
    @AppStorage(ClapWake.screenKey) private var screen = true
    @ObservedObject private var arrival = ArrivalMusic.shared
    @ObservedObject private var homeControl = HomeControl.shared
    let heyJoeyOn: Bool

    var body: some View {
        Toggle("Say \u{201C}Daddy's home\u{201D} and Joey answers \u{201C}\(ClapWake.greeting)\u{201D} (no \u{201C}Hey Joey\u{201D} needed)", isOn: $phrase)
            .disabled(!heyJoeyOn)
        Toggle("Clap twice to do the same", isOn: $on)
            .disabled(!heyJoeyOn)
            .onChange(of: on) { _, value in ClapDetector.isOn = value }
        if on && heyJoeyOn {
            Picker("Clap sensitivity", selection: $sensitivity) {
                Text("Low").tag(0)
                Text("Medium").tag(1)
                Text("High").tag(2)
            }
            .onChange(of: sensitivity) { _, value in ClapDetector.sensitivity = value }
        }
        if (on || phrase) && heyJoeyOn {
            Toggle("Run the arrival shortcut first, for the lights (" + (homeControl.onArrive.isEmpty ? "none yet; pick one in Home Control, When you come and go" : homeControl.onArrive) + ")", isOn: $home)
            Toggle("Bring the display up from dark as Joey wakes", isOn: $screen)
            Toggle("Then play music once Joey has spoken (" + (arrival.name.isEmpty ? "what Spotify last played; pick a song under Arrival music on the Tap In screen" : arrival.name) + ")", isOn: $music)
        }
    }
}
