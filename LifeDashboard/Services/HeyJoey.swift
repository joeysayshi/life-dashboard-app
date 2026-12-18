import SwiftUI
import Speech
import AVFoundation
import IOKit.pwr_mgt
import Combine

// "Hey Joey", hands-free: with this switched on (Settings, Joey, Voice) the Mac listens for
// "Hey Joey" and does what you say next, for when you can't reach the keyboard ("Hey Joey, open
// YouTube", "Hey Joey, search YouTube for lofi", "Hey Joey, press enter", "Hey Joey, type …").
// The words are turned into text on this Mac only (on-device recognition, never Apple's servers:
// if this Mac can't do that for your language, Hey Joey stays off and says so). What you ask goes
// through Joey exactly like a typed message, with all the same checks. It wakes a sleeping
// display; it never unlocks: while Tap In is Away, or at the Mac's own lock screen, nothing happens.

@MainActor
final class HeyJoey: ObservableObject {
    static let shared = HeyJoey()

    @Published var isOn = UserDefaults.standard.bool(forKey: "heyjoey.on") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "heyjoey.on")
            if isOn { start() } else { stop() }
            HeyJoeyStatus.shared.refreshAwake()
        }
    }
    @Published private(set) var status = "Off"
    /// Conversation: after Joey answers, you can just keep talking for a few seconds, no "Hey Joey" needed.
    /// Off unless switched on (22 Nov: Joey found it listening without the wake word; the old "heyjoey.chat" = on is ignored).
    @Published var conversation = UserDefaults.standard.object(forKey: "heyjoey.chat2") as? Bool ?? false {
        didSet { UserDefaults.standard.set(conversation, forKey: "heyjoey.chat2") }
    }
    private var yourTurnUntil = Date.distantPast
    /// The few seconds after the Stream Deck key (or "your turn") when Joey listens without the wake word.
    var waitingForWords: Bool { Date() < yourTurnUntil }
    private var inConversation = false
    private var cutOff = Date.distantPast
    private var wasInterrupting: Bool { Date().timeIntervalSince(cutOff) < 15 }
    @Published private(set) var lastHeard = ""

    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    /// "Clap clap" (Services/ClapWake.swift), listening on the same microphone.
    private let clap = ClapDetector()
    private lazy var recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-AU"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var session = 0
    private var running = false
    private var armed = false
    /// True from "Hey Joey" until what you said is sent (JARVIS mode shows it).
    @Published private(set) var listeningNow = false
    private var command = ""
    private var settle: Task<Void, Never>?
    private var phraseWait: Task<Void, Never>?
    private var rotate: Task<Void, Never>?
    /// The macOS 26 engine for this session (an OnDeviceTranscriber), when it's the one listening.
    private var modern: AnyObject?
    private var engineName = ""

    private var speakingWatch: AnyCancellable?
    /// Spotify or Apple Music playing on this Mac. Their lyrics come out of the speakers, so while music
    /// plays there's no "keep talking" window: only "Hey Joey …" gets through.
    private var musicPlaying = false
    private var musicWatch: [NSObjectProtocol] = []
    /// Words that cut Joey off while he's talking, when they're the first thing you say.
    private static let stopWords = ["stop", "wait", "hold on", "hang on", "joey", "jarvis", "be quiet", "quiet", "shut up", "enough", "cancel", "pause", "never mind", "ok stop", "okay stop"]

    private init() {
        // Each time Joey starts talking, listen afresh, so what you say over him starts the text.
        speakingWatch = VoiceOutput.shared.$isSpeaking.removeDuplicates().sink { speaking in
            guard speaking else { return }
            Task { @MainActor in
                let hey = HeyJoey.shared
                if hey.running && !hey.armed { hey.newSession() }
            }
        }
        // Both apps announce play/pause to everyone (no permission needed); "Player State" is Playing/Paused/Stopped.
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            musicWatch.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
                let playing = (note.userInfo?["Player State"] as? String) == "Playing"
                Task { @MainActor in HeyJoey.shared.musicChanged(playing) }
            })
        }
    }

    private func musicChanged(_ playing: Bool) {
        guard playing != musicPlaying else { return }
        musicPlaying = playing
        guard playing, running else { return }
        // Music just started (often because you asked for it): close the "your turn" window so the song isn't taken as you.
        let wasOpen = Date() < yourTurnUntil || inConversation
        yourTurnUntil = .distantPast
        if inConversation {
            inConversation = false
            newSession()
            HeyJoeyHUD.shared.nothingHeard()
        }
        if wasOpen { note("Music started: stopped listening without \u{201C}Hey Joey\u{201D}") }
    }

    /// Asks Spotify and Music (only if they're open) whether they're playing, for music that was on before
    /// Life Dashboard started or a missed notification.
    private func checkMusic() async {
        var playing = false
        for app in ["Spotify", "Music"] where MacActions.isRunning(app) {
            if await Shell.appleScript("tell application \"\(app)\" to player state as string", timeout: 3).text == "playing" { playing = true }
        }
        musicPlaying = playing
    }

    /// A short diary in the project's .buildlogs/heyjoey.log: what state it's in, and what it heard after
    /// "Hey Joey" (nothing said without the wake word is written down). For working out why it didn't respond.
    private func note(_ text: String) {
        guard let folder = SelfUpdate.shared.folder else { return }
        let url = folder.appendingPathComponent(".buildlogs/heyjoey.log")
        let stamp = Date().formatted(date: .omitted, time: .standard)
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").components(separatedBy: "\n").suffix(200)
        lines.append("\(stamp)  \(text)")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func setStatus(_ text: String) {
        if status != text { note(text) }
        status = text
    }

    /// Called at launch: listens again if it was left on.
    func startIfOn() {
        if isOn { start() }
    }

    private func start() {
        guard !running else { return }
        status = "Starting…"
        AVCaptureDevice.requestAccess(for: .audio) { micAllowed in
            SFSpeechRecognizer.requestAuthorization { speech in
                Task { @MainActor in
                    guard self.isOn else { return }
                    guard micAllowed else { self.status = "Microphone access is off (System Settings, Privacy & Security, Microphone)."; return }
                    guard speech == .authorized else { self.status = "Speech recognition is off (System Settings, Privacy & Security, Speech Recognition)."; return }
                    self.openMicrophone()
                }
            }
        }
    }

    private func openMicrophone() {
        guard !running else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { status = "No microphone found."; return }
        let feed = self.feed
        let clap = self.clap
        clap.onDoubleClap = { Task { @MainActor in HeyJoey.shared.doubleClap() } }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in feed.push(buffer); clap.push(buffer); AudioLevels.shared.pushMic(buffer.rmsLevel) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            status = "Couldn't open the microphone: \(error.localizedDescription)"
            return
        }
        running = true
        note("Microphone open (\(Int(format.sampleRate)) Hz, \(format.channelCount) ch)")
        newSession()
    }

    private func stop() {
        running = false
        settle?.cancel()
        rotate?.cancel()
        task?.cancel()
        task = nil
        request = nil
        cancelModern()
        feed.detach()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        armed = false
        listeningNow = false
        status = "Off"
    }

    private func cancelModern() {
        if #available(macOS 26, *), let old = modern as? OnDeviceTranscriber { old.cancel() }
        modern = nil
    }

    /// After Joey says something by himself: a few seconds to answer without "Hey Joey".
    func openReplyWindow(seconds: Double) {
        guard running, TapIn.shared.state != .away, !Assistant.shared.isBusy else { return }
        newSession()
        yourTurnUntil = Date().addingTimeInterval(seconds)
    }

    /// The Stream Deck "Hey Joey" key (lifedashboard://heyjoey): the same as saying "Hey Joey", so just
    /// talk after the chime. While Joey is talking or still working, it stops him instead.
    func button() {
        if VoiceOutput.shared.isSpeaking || Assistant.shared.isBusy {
            VoiceOutput.shared.stop()
            Assistant.shared.stop()
            cutOff = Date()
            note("Stopped by the Stream Deck key")
            NSSound(named: "Bottle")?.play()
            HeyJoeyHUD.shared.nothingHeard()
            return
        }
        guard TapIn.shared.state != .away else { note("Stream Deck key ignored (Tap In is Away)"); return }
        if !isOn { isOn = true }
        guard running else { note("Stream Deck key: microphone not ready yet"); return }
        newSession()
        yourTurnUntil = Date().addingTimeInterval(8)
        wakeDisplay()
        NSSound(named: "Tink")?.play()
        HeyJoeyHUD.shared.wake()
        setStatus("Listening (Stream Deck)")
        note("Stream Deck key: listening, no Hey Joey needed")
    }

    /// "Clap clap" (ClapWake.swift): Joey says "Daddy's home", opens, and listens for a few seconds without "Hey Joey".
    func doubleClap() {
        guard running, ClapDetector.isOn else { return }
        comeHome(by: "Double clap")
    }

    /// You saying "Daddy's home" (ClapWake.saidPhrase), when that switch is on.
    private func saidDaddysHome() {
        newSession()
        comeHome(by: "Said \u{201C}Daddy's home\u{201D}")
    }

    /// The "I'm home" scene, from a double clap or the phrase: Joey welcomes you, then lights and music.
    private func comeHome(by how: String) {
        guard TapIn.shared.state != .away else { note("\(how) ignored (Tap In is Away)"); return }
        guard !VoiceInput.shared.isListening, !armed, !VoiceOutput.shared.isSpeaking, !Assistant.shared.isBusy else { note("\(how) ignored (Joey is busy)"); return }
        guard !musicPlaying else { note("\(how) ignored (music is playing)"); return }
        note("\(how): waking Joey")
        wakeDisplay()
        NSSound(named: "Tink")?.play()
        Task { @MainActor in
            await ClapWake.greet()
            guard TapIn.shared.state != .away, !Assistant.shared.isBusy else { return }
            // Lights and music, like coming home. With music on, only "Hey Joey" gets through (the song isn't you).
            if await ClapWake.scene() { self.note("\(how): music started"); return }
            self.openReplyWindow(seconds: 8)
            HeyJoeyHUD.shared.wake()
            self.setStatus("Listening (\(how.lowercased()))")
        }
    }

    /// A fresh recognition, starting with a clean slate. macOS 26's on-device engine when this Mac has it
    /// for your language, otherwise Apple's older recogniser in on-device mode. Never Apple's servers.
    private func newSession() {
        guard running else { return }
        task?.cancel()
        task = nil
        cancelModern()
        feed.detach()
        session += 1
        let id = session
        armed = false
        listeningNow = false
        command = ""
        settle?.cancel()
        settle = nil
        if #available(macOS 26, *) {
            let transcriber = OnDeviceTranscriber()
            modern = transcriber
            transcriber.onText = { text in
                Task { @MainActor in self.heard(text, done: false, id: id) }
            }
            let feed = self.feed
            Task { @MainActor in
                if await transcriber.prepare(locale: Locale.current) {
                    guard self.running, id == self.session else { transcriber.cancel(); return }
                    feed.attach { buffer in transcriber.append(buffer) }
                    self.engineName = "new on-device engine"
                    self.setStatus("Listening for \u{201C}Hey Joey\u{201D}")
                } else {
                    guard self.running, id == self.session else { return }
                    self.modern = nil
                    self.startClassic(id)
                }
            }
        } else {
            startClassic(id)
        }
        rotate?.cancel()
        rotate = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled, id == self.session, !self.armed else { return }
            self.newSession()
        }
    }

    private func startClassic(_ id: Int) {
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            setStatus("This Mac can't turn speech into text on-device for your language yet. Turn on Dictation in System Settings, Keyboard, once (it downloads the language), then switch Hey Joey off and on.")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = ["Hey Joey", "Joey", "Jarvis", "YouTube", "Netflix", "Prime Video", "press enter", "full screen", "scroll down"]
        self.request = request
        feed.attach { buffer in request.append(buffer) }
        task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let done = (result?.isFinal ?? false) || error != nil
            Task { @MainActor in self.heard(text, done: done, id: id) }
        }
        engineName = "classic on-device engine"
        setStatus("Listening for \u{201C}Hey Joey\u{201D}")
    }

    /// "Jarvis" on its own, when that's switched on in JARVIS mode's Settings.
    private static let jarvisWake = try! NSRegularExpression(pattern: #"\b(?:(?:hey|ok|okay|hi)[ ,]+)?(?:jarvis|jervis|jarvi)\b[ ,.!?]*"#, options: [.caseInsensitive])
    private static var jarvisOn: Bool { UserDefaults.standard.object(forKey: "jarvis.wakeWord") as? Bool ?? true }

    private static let wake = try! NSRegularExpression(
        // Strict on purpose: "hey/hi/ok" then Joey (loose matches like "a joy", "yo Joe", "Zoe" woke it during normal talk).
        pattern: #"\b(?:hey|hay|hi|ok|okay)[ ,.!]*(?:joey|joie|joe e|joe-y|joey's|jo e|jowy|geoey)\b[ ,.!?]*"#, options: [.caseInsensitive])

    private func heard(_ text: String?, done: Bool, id: Int) {
        guard running, id == session else { return }
        // Not while you're holding the talk button.
        if VoiceInput.shared.isListening {
            if done { newSession() }
            return
        }
        // While Joey is talking, only "Hey Joey" gets through (so he doesn't answer himself): it cuts him off.
        // Also while he's still looking something up: "stop" on its own cancels it.
        if VoiceOutput.shared.isSpeaking || (Assistant.shared.isBusy && !armed) {
            let start = (text ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            // The mic hears his voice too, so your "stop" often comes at the end, after his words
            // (23 Nov: "stop" during the iPhone price answer was missed). The end only counts when
            // the word isn't one he's saying himself.
            let plain = start.replacingOccurrences(of: #"[^a-z' ]+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            let saying = " " + VoiceOutput.shared.saying.replacingOccurrences(of: #"[^a-z' ]+"#, with: " ", options: .regularExpression) + " "
            let stopWord = HeyJoey.stopWords.first { start == $0 || start.hasPrefix($0 + " ") || start.hasPrefix($0 + ",") }
                ?? HeyJoey.stopWords.first { plain.hasSuffix(" " + $0) && !saying.contains(" " + $0 + " ") && !["joey", "jarvis"].contains($0) }
                // 27 Nov: his words keep arriving after yours, so "stop" can be a few words from the end.
                ?? HeyJoey.stopWords.first { word in
                    guard !["joey", "jarvis", "wait", "quiet", "enough", "pause"].contains(word), !saying.contains(" " + word + " ") else { return false }
                    return (" " + plain.split(separator: " ").suffix(6).joined(separator: " ") + " ").contains(" " + word + " ")
                }
            guard let text, stopWord != nil || HeyJoey.wake.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                    || (HeyJoey.jarvisOn && HeyJoey.jarvisWake.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil) else {
                if done { newSession() }
                return
            }
            VoiceOutput.shared.stop()
            cutOff = Date()
            note("Interrupted while speaking")
            let woke = HeyJoey.wake.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                || (HeyJoey.jarvisOn && HeyJoey.jarvisWake.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil)
            if let stopWord, !woke {
                // "Stop" ends it; "wait" or "Joey" stops him and listens for what you say next.
                Assistant.shared.stop()
                newSession()
                if ["wait", "hold on", "hang on", "joey", "jarvis"].contains(stopWord) {
                    // Stops him only; what you say next still needs "Hey Joey" (unless conversation is switched on).
                    if conversation { yourTurnUntil = Date().addingTimeInterval(8); HeyJoeyHUD.shared.wake() }
                }
                return
            }
        }
        // "Daddy's home" on its own (switch in ClapWakeSetting): the arrival scene, no "Hey Joey" needed.
        // Waits a second of quiet first, so "Daddy's home early…" doesn't count.
        phraseWait?.cancel()
        phraseWait = nil
        if let text, !armed, ClapWake.phraseOn, ClapWake.saidPhrase(text) {
            phraseWait = Task { @MainActor in
                try? await Task.sleep(nanoseconds: done ? 0 : 1_000_000_000)
                guard !Task.isCancelled, id == self.session, !self.armed else { return }
                self.saidDaddysHome()
            }
            return
        }
        if let text {
            let range = NSRange(text.startIndex..., in: text)
            if let match = HeyJoey.wake.matches(in: text, range: range).last ?? (HeyJoey.jarvisOn ? HeyJoey.jarvisWake.matches(in: text, range: range).last : nil),
               let after = Range(match.range, in: text) {
                let said = String(text[after.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !armed {
                    armed = true
                    listeningNow = true
                    wakeDisplay()
                    NSSound(named: "Tink")?.play()
                    setStatus("Heard \u{201C}Hey Joey\u{201D}")
                    // Joey's orb at the top of the screen, so you can see he's listening.
                    HeyJoeyHUD.shared.wake()
                }
                if said != command || settle == nil {
                    command = said
                    lastHeard = said
                    HeyJoeyHUD.shared.hearing(said)
                    settle?.cancel()
                    // Done talking once the words stop changing for a moment (longer if nothing's been said yet).
                    // (23 Nov: 0.9 s cut Joey off at "How much…" while he thought of the rest.)
                    let wait: UInt64 = said.isEmpty ? 5_000_000_000 : HeyJoey.settleDelay(for: said)
                    settle = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: wait)
                        guard !Task.isCancelled, id == self.session else { return }
                        self.fire()
                    }
                }
            } else if Date() < yourTurnUntil || (armed && inConversation) {
                // Mid-conversation: whatever you say next is for Joey.
                let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !said.isEmpty, said != command {
                    if !armed {
                        armed = true
                        listeningNow = true
                        inConversation = true
                        HeyJoeyHUD.shared.wake()
                    }
                    command = said
                    lastHeard = said
                    HeyJoeyHUD.shared.hearing(said)
                    settle?.cancel()
                    settle = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: max(1_400_000_000, HeyJoey.settleDelay(for: said)))
                        guard !Task.isCancelled, id == self.session else { return }
                        self.fire()
                    }
                }
            }
        }
        if done {
            if armed && !command.isEmpty { fire() } else {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if id == self.session { self.newSession() }
                }
            }
        }
    }

    private func fire() {
        settle?.cancel()
        settle = nil
        let said = command.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        let wasConversation = inConversation
        inConversation = false
        newSession()
        // Ways to end a conversation without Joey answering.
        if wasConversation, ["that's all", "thats all", "that is all", "stop", "never mind", "nevermind", "goodbye", "bye", "bye joey", "thanks", "thank you",
                             "thanks joey", "thank you joey", "no thanks", "no", "ok", "okay", "that's it", "stop listening", "goodnight", "good night"].contains(said.lowercased()) {
            yourTurnUntil = .distantPast
            note("Conversation ended: \(said)")
            NSSound(named: "Bottle")?.play()
            // "Goodnight" at bedtime (switch in BedtimeGoodnightSettings): tonight's Away countdown starts now.
            let bedtime = BedtimeGoodnight.handle(said)
            if bedtime { note("Goodnight: bedtime countdown started") }
            // "Goodnight" (switch in HeyJoeyGoodnightSettings): the banner shows tomorrow instead of fading.
            if HeyJoeyGoodnight.handle(said) { note("Goodnight: showing tomorrow"); return }
            if bedtime { BedtimeGoodnight.confirm() }
            HeyJoeyHUD.shared.nothingHeard()
            return
        }
        guard !said.isEmpty else { note("Heard Hey Joey, then nothing"); HeyJoeyHUD.shared.nothingHeard(); return }
        // Locked means locked: nothing by voice while Tap In is Away.
        guard TapIn.shared.state != .away else { note("Ignored (Tap In is Away): \(said)"); HeyJoeyHUD.shared.nothingHeard(); return }
        let text = HeyJoey.tidy(said)
        // "Cancel" (28 Nov, Joey's ask): drop the request, whatever state he's in, and never send the word to Joey.
        // Also "open Safari… cancel": changing your mind at the end of a sentence drops all of it.
        if HeyJoey.cancels(said) {
            Assistant.shared.stop()
            VoiceOutput.shared.stop()
            yourTurnUntil = .distantPast
            note("Cancelled: \(said)")
            NSSound(named: "Bottle")?.play()
            HeyJoeyHUD.shared.nothingHeard()
            return
        }
        // "Hey Joey, goodnight" (switch in HeyJoeyGoodnightSettings, off at first): tomorrow in the banner,
        // an instant command that never goes to the AI. Also "goodnight Joey" said mid-conversation.
        // "Goodnight" at bedtime (switch in BedtimeGoodnightSettings, off at first): tonight's Away
        // countdown starts straight away. Checked first so the banner can say when it locks.
        let bedtime = HeyJoeyGoodnight.matches(said) && BedtimeGoodnight.handle(said)
        if bedtime { note("Goodnight: bedtime countdown started") }
        if HeyJoeyGoodnight.matches(said), HeyJoeyGoodnight.handle(said) {
            yourTurnUntil = .distantPast
            note("Goodnight: showing tomorrow")
            NSSound(named: "Bottle")?.play()
            return
        }
        if bedtime {
            yourTurnUntil = .distantPast
            NSSound(named: "Bottle")?.play()
            BedtimeGoodnight.confirm()
            HeyJoeyHUD.shared.nothingHeard()
            return
        }
        // "Hey Joey, say the greeting again" / "say that again" right after tapping in (switch in
        // GreetingAgainVoiceSettings, off at first): the whole spoken greeting once more, word for word.
        // An instant command that never goes to the AI (TapIn/GreetingAgain.swift).
        if GreetingAgain.voiceMatches(said) {
            yourTurnUntil = .distantPast
            note("Greeting again: \(said)")
            NSSound(named: "Bottle")?.play()
            HeyJoeyHUD.shared.nothingHeard()
            GreetingAgain.play()
            return
        }
        // "Hey Joey, stop": cut him off, whatever he's doing.
        if ["stop", "stop it", "stop talking", "be quiet", "quiet", "shut up", "cancel", "cancel that", "never mind", "nevermind", "enough", "that's enough", "pause"].contains(said.lowercased()),
           Assistant.shared.isBusy || VoiceOutput.shared.isSpeaking || wasInterrupting {
            Assistant.shared.stop()
            note("Stopped: \(said)")
            NSSound(named: "Bottle")?.play()
            HeyJoeyHUD.shared.nothingHeard()
            return
        }
        if Assistant.shared.isBusy {
            // Something new while he's still on the last thing: drop that and do this.
            Assistant.shared.stop()
            note("Interrupted the last request")
            Task { @MainActor in
                for _ in 0..<20 where Assistant.shared.isBusy { try? await Task.sleep(nanoseconds: 100_000_000) }
                guard !Assistant.shared.isBusy else {
                    self.note("Joey was busy, dropped: \(text)")
                    NSSound(named: "Basso")?.play()
                    HeyJoeyHUD.shared.dropped()
                    return
                }
                self.deliver(text)
            }
            return
        }
        deliver(text)
    }

    /// How long a pause means you've finished: longer when the sentence plainly isn't done yet.
    /// "Cancel", "cancel that", "never mind", "forget it", on their own or at the end of what you said.
    static func cancels(_ said: String) -> Bool {
        let plain = " " + said.lowercased()
            .replacingOccurrences(of: #"[^a-z' ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return ["cancel", "cancel that", "cancel it", "cancel the request", "cancel request", "cancel please", "never mind", "nevermind", "forget it", "forget that"]
            .contains { plain.hasSuffix(" " + $0) }
    }

    static func settleDelay(for said: String) -> UInt64 {
        let words = said.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
        guard let last = words.last else { return 1_400_000_000 }
        // "…cancel": no need to wait for more.
        if cancels(said) { return 400_000_000 }
        let unfinished: Set<String> = ["how", "much", "many", "what", "what's", "whats", "who", "when", "where", "which", "why", "is", "are",
            "the", "a", "an", "to", "for", "of", "and", "or", "on", "in", "about", "my", "me", "can", "could", "would", "please",
            "find", "search", "look", "up", "tell", "show", "open", "play", "set", "turn", "change", "put", "with", "from", "at", "new"]
        if unfinished.contains(String(last)) { return 2_800_000_000 }
        if words.count < 3 { return 2_000_000_000 }
        return 1_400_000_000
    }

    /// A question to look up online ("how much is the new iPhone 18 Pro Max").
    static func isLookup(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasPrefix("search") || lower.hasPrefix("look up") { return false }   // these already open a search
        return lower.range(of: #"^(?:how (?:much|many|old|tall|far|long)|what(?:'s| is| are| was) the (?:price|cost)|price of|cost of|who (?:is|was|won)|when (?:is|does|did|was)|google )|\b(?:price|cost|costs|how much)\b"#,
                           options: .regularExpression) != nil
    }

    /// A question rather than a command ("what does OLED mean", "which is better", "explain…").
    static func isQuestion(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        if lower.hasSuffix("?") { return true }
        return lower.range(of: #"^(?:what|what's|whats|why|how|who|whose|when|where|which|is|are|was|were|does|do|did|can|could|should|would|will|tell me|explain|describe|compare|define|recommend|give me|help me|teach me)\b|\b(?:mean|means|meaning|difference|better|worth it|vs|versus|3d|model of)\b"#,
                           options: .regularExpression) != nil
            && lower.range(of: #"^(?:can you |could you )?(?:open|close|quit|play|pause|skip|next|turn|set|change|type|press|click|scroll|move|lock|mute|unmute)\b"#, options: .regularExpression) == nil
    }

    /// Settings, Joey, Voice: questions by voice use the smartest model (Opus); commands stay on the quick one.
    static var smartQuestions: Bool { UserDefaults.standard.object(forKey: "heyjoey.smartQuestions") as? Bool ?? true }

    /// Settings, Joey, Voice: lookups by voice also show a Google search on screen.
    static var showLookups: Bool { UserDefaults.standard.object(forKey: "heyjoey.showLookups") as? Bool ?? true }

    private func deliver(_ text: String) {
        note("Sent to Joey: \(text)")
        // From bed: questions like "how much is…" wake the screen and put the search on it,
        // while Joey looks it up and says the answer.
        if HeyJoey.showLookups, HeyJoey.isLookup(text), TapIn.shared.state != .away,
           let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "https://www.google.com/search?q=\(query)") {
            wakeDisplay()
            NSWorkspace.shared.open(url)
            note("Showing a search on screen: \(text)")
        }
        NSSound(named: "Pop")?.play()
        // Commands get the fast model; questions to look up (prices, who, when) get your chosen one, for a better answer.
        // 27 Nov ("make it really smart"): any question goes to the smartest model; only commands stay quick.
        let question = HeyJoey.isLookup(text) || HeyJoey.isQuestion(text)
        Assistant.shared.quickVoice = !question
        Assistant.shared.voiceModel = question && HeyJoey.smartQuestions ? "claude-opus-5-5" : nil
        // Before sending, so the on-screen card can tell this answer from older ones.
        HeyJoeyHUD.shared.sent(text)
        Jarvis.shared.touched(by: "Voice")
        Assistant.shared.send(Jarvis.shared.withFocus(text), speak: true)
        // Only this request: the next typed one uses your chosen model again.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            while Assistant.shared.isBusy { try? await Task.sleep(nanoseconds: 300_000_000) }
            Assistant.shared.quickVoice = false
            Assistant.shared.voiceModel = nil
            // Your turn: once he's finished speaking, keep listening for a reply without "Hey Joey".
            guard self.conversation, self.running else { return }
            while VoiceOutput.shared.isSpeaking { try? await Task.sleep(nanoseconds: 200_000_000) }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Assistant.shared.isBusy, TapIn.shared.state != .away else { return }
            await self.checkMusic()
            guard !self.musicPlaying else { self.note("Music is playing: no reply window, say \u{201C}Hey Joey\u{201D}"); return }
            guard self.running, !Assistant.shared.isBusy else { return }
            self.newSession()
            self.yourTurnUntil = Date().addingTimeInterval(9)
            // Show the card straight away, so your words appear on it as you say them.
            HeyJoeyHUD.shared.wake()
            self.note("Your turn (9 s, no Hey Joey needed)")
        }
    }


    /// The ways people say it out loud, turned into the ways Joey already understands.
    static func tidy(_ said: String) -> String {
        var text = said
        let swaps: [(String, String)] = [
            (#"^(?:can you |could you |please )+"#, ""),
            (#"^go (?:on ?to|onto|on|to) "#, "open "),
            (#"^(?:click|hit|tap) (enter|return|escape|space|tab)\b"#, "press $1"),
            (#"^(?:search up|look up|search for) (.+) on (youtube|netflix|google)$"#, "search $2 for $1"),
            (#"^(?:search up|look up) "#, "search for "),
            (#"^(?:write|say) "#, "type "),
            (#"\bprime video\b"#, "primevideo.com"),
        ]
        for (pattern, replacement) in swaps {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        return text
    }

    /// Lights a sleeping display (like touching the trackpad). It doesn't unlock anything.
    private func wakeDisplay() {
        var assertion: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("Hey Joey" as CFString, kIOPMUserActiveLocal, &assertion)
        if assertion != 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { IOPMAssertionRelease(assertion) }
        }
    }
}

/// The switch, in Settings, Joey, Voice.
struct HeyJoeySetting: View {
    @ObservedObject private var hey = HeyJoey.shared
    @AppStorage(HeyJoeyHUD.key) private var showOnScreen = true

    var body: some View {
        Toggle("Listen for \u{201C}Hey Joey\u{201D}", isOn: $hey.isOn)
        Toggle("Keep the Mac awake so Hey Joey always hears you (the screen still turns off)", isOn: Binding(
            get: { HeyJoeyStatus.keepAwake }, set: { HeyJoeyStatus.keepAwake = $0 }))
        DeskBuddySetting()
        ClapWakeSetting(heyJoeyOn: hey.isOn)
        Toggle("Smartest answers for questions (uses Opus; a little slower)", isOn: Binding(
            get: { HeyJoey.smartQuestions }, set: { UserDefaults.standard.set($0, forKey: "heyjoey.smartQuestions") }))
        Toggle("Show lookups on screen (\u{201C}Hey Joey, how much is…\u{201D} opens a Google search too)", isOn: Binding(
            get: { HeyJoey.showLookups }, set: { UserDefaults.standard.set($0, forKey: "heyjoey.showLookups") }))
        if hey.isOn {
            Toggle("Keep the conversation going (reply without saying \u{201C}Hey Joey\u{201D} again)", isOn: $hey.conversation)
        }
        Toggle("Show Joey on screen while \(JoeyWords.he) listens and answers", isOn: $showOnScreen)
            .disabled(!hey.isOn)
        if hey.isOn && showOnScreen {
            HeyJoeyRecentHintsSettings()
            HeyJoeyGoodnightSettings()
            // "Photos to check" in the Hey Joey banner (TapIn/HeyJoeyPhotosChip.swift).
            HeyJoeyPhotosChipSettings()
            // "Photos to check" in full-screen Joey (TapIn/JarvisPhotosChip.swift).
            JarvisPhotosChipSettings()
        }
        JoeyBuddySetting()
        Text(hey.isOn ? hey.status + (hey.lastHeard.isEmpty ? "" : " · last heard: \u{201C}\(hey.lastHeard)\u{201D}")
             : "Hands-free: say \u{201C}Hey Joey, open YouTube\u{201D}, \u{201C}Hey Joey, search YouTube for…\u{201D}, \u{201C}Hey Joey, press enter\u{201D}, \u{201C}Hey Joey, type…\u{201D}. The microphone stays on, but speech is turned into text on this Mac only. It wakes the screen but never unlocks the Mac, and does nothing while Tap In is Away.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
