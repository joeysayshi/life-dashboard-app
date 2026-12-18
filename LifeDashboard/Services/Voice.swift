import SwiftUI
import Combine
import Speech
import AVFoundation

/// Push-to-talk: the microphone is only open while the button is held, as in the Joey iOS app.
/// Everything is heard on this Mac: macOS 26's on-device speech engine (SpeechAnalyzer), and
/// before that (or if it can't run) Apple's recogniser in on-device mode. Only if this Mac has no
/// on-device speech for your language does it fall back to Apple's servers, and heardOnDevice says so.
/// It's told your app names and Joey's words, so "split screen Chrome and Terminal" comes out right.
final class VoiceInput: ObservableObject {
    static let shared = VoiceInput()

    @Published private(set) var isListening = false
    @Published private(set) var transcript = ""
    @Published var problem: String? = nil
    /// False only when the words had to go to Apple's servers to be turned into text.
    @Published private(set) var heardOnDevice = true

    private let locale = Locale.current
    private lazy var recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-AU"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// The macOS 26 engine for this press (an OnDeviceTranscriber), while it's in use.
    private var modern: AnyObject?
    /// Hands the microphone's audio to whichever engine is listening, holding it until one is ready.
    private let feed = AudioFeed()
    /// False once the button has been let go, so a late permission answer doesn't open the mic.
    private var wanted = false

    private init() {}

    /// Starts listening, asking for microphone and speech permission the first time.
    func start() {
        guard !isListening else { return }
        wanted = true
        problem = nil
        transcript = ""
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] micAllowed in
            guard micAllowed else {
                DispatchQueue.main.async {
                    self?.problem = "Microphone access is off. Allow it in System Settings, Privacy & Security, Microphone."
                }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    guard status == .authorized else {
                        self?.problem = "Speech recognition is off. Allow it in System Settings, Privacy & Security, Speech Recognition."
                        return
                    }
                    self?.begin()
                }
            }
        }
    }

    private func begin() {
        guard wanted, !isListening else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            problem = "No microphone found."
            return
        }
        // The mic starts straight away; what's said before an engine is ready waits in the feed.
        feed.reset()
        let feed = self.feed
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            feed.push(buffer)
            AudioLevels.shared.pushMic(buffer.rmsLevel)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            problem = "Couldn't start the microphone."
            return
        }
        isListening = true
        let words = Self.vocabulary()

        if #available(macOS 26, *), UserDefaults.standard.object(forKey: "voice.newEngine") as? Bool ?? true {
            let modern = OnDeviceTranscriber()
            self.modern = modern
            modern.onText = { [weak self] text in self?.transcript = text }
            Task { @MainActor in
                if await modern.prepare(locale: self.locale) {
                    guard self.isListening, self.modern === modern else { return }
                    self.heardOnDevice = true
                    feed.attach { buffer in modern.append(buffer) }
                } else {
                    // No new engine for this language on this Mac: the older recogniser takes over.
                    guard self.isListening, self.modern === modern else { return }
                    self.modern = nil
                    self.startClassic(words: words)
                }
            }
        } else {
            startClassic(words: words)
        }
    }

    /// Apple's recogniser, on this Mac when it can be.
    private func startClassic(words: [String]) {
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = words
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
            heardOnDevice = true
        } else {
            heardOnDevice = false
        }
        self.request = request
        feed.attach { buffer in request.append(buffer) }
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let result else { return }
            let text = result.bestTranscription.formattedString
            DispatchQueue.main.async {
                self?.transcript = text
            }
        }
    }

    /// Joey's words and this Mac's app names, so they're heard as themselves.
    private static func vocabulary() -> [String] {
        var words = ["Joey", "Hey Joey", "Life Dashboard", "split screen", "side by side", "full screen", "Flick", "Tap In",
                     "Spotify", "Xcode", "VS Code", "WhatsApp", "ChatGPT", "Claude", "Canva", "Figma", "Bambu Studio", "P2S",
                     "Mission Control", "incognito", "Find My", "Stream Deck", "Chrome", "Terminal"]
        let apps = MainActor.assumeIsolated { AppIndex.shared.apps.map(\.name) }
        for name in apps where !words.contains(name) && name.count <= 30 { words.append(name) }
        return Array(words.prefix(100))
    }

    /// Stops listening and hands back what was heard, after a beat for the last words to land.
    @MainActor
    func finish() async -> String {
        wanted = false
        guard isListening else { return "" }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        isListening = false
        if #available(macOS 26, *), let modern = modern as? OnDeviceTranscriber {
            self.modern = nil
            // Still getting ready when the button was let go: give it what was said, then finish.
            if await modern.waitUntilReady() {
                feed.attach { buffer in modern.append(buffer) }
            }
            feed.detach()
            let text = await modern.finish()
            if !text.isEmpty { transcript = text }
            return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        feed.detach()
        request?.endAudio()
        try? await Task.sleep(nanoseconds: 450_000_000)
        task?.finish()
        task = nil
        request = nil
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        wanted = false
        guard isListening else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        feed.detach()
        if #available(macOS 26, *), let modern = modern as? OnDeviceTranscriber { modern.cancel() }
        modern = nil
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isListening = false
        transcript = ""
    }
}

/// Passes microphone buffers (on the audio thread) to whichever engine is listening, keeping up
/// to about half a minute of them while an engine gets ready so no words are lost.
final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var sink: ((AVAudioPCMBuffer) -> Void)?
    private var pending: [AVAudioPCMBuffer] = []

    func reset() {
        lock.lock(); defer { lock.unlock() }
        sink = nil
        pending = []
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        if let sink {
            sink(buffer)
        } else if pending.count < 1500 {
            pending.append(buffer)
        }
    }

    /// Starts sending to this engine, beginning with anything said while it got ready.
    func attach(_ sink: @escaping (AVAudioPCMBuffer) -> Void) {
        lock.lock(); defer { lock.unlock() }
        for buffer in pending { sink(buffer) }
        pending = []
        self.sink = sink
    }

    func detach() {
        lock.lock(); defer { lock.unlock() }
        sink = nil
        pending = []
    }
}

/// macOS 26's on-device speech engine (SpeechAnalyzer with SpeechTranscriber). Downloads the
/// language model once if this Mac doesn't have it yet; after that nothing leaves the Mac.
@available(macOS 26, *)
final class OnDeviceTranscriber {
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var results: Task<Void, Never>?
    private var ready: Bool?
    private var finalized = ""
    private var volatile = ""
    var onText: ((String) -> Void)?

    /// True when it's listening; false if this Mac can't do your language on device.
    @MainActor
    func prepare(locale: Locale) async -> Bool {
        do {
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { ready = false; return false }
            let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                                reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await install.downloadAndInstall()
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                ready = false
                return false
            }
            self.format = format
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            self.continuation = continuation
            self.analyzer = analyzer
            results = Task { @MainActor [weak self] in
                do {
                    for try await result in transcriber.results {
                        guard let self else { return }
                        let text = String(result.text.characters)
                        if result.isFinal {
                            self.finalized += text
                            self.volatile = ""
                        } else {
                            self.volatile = text
                        }
                        self.onText?((self.finalized + self.volatile).trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                } catch {}
            }
            try await analyzer.start(inputSequence: stream)
            ready = true
            return true
        } catch {
            ready = false
            return false
        }
    }

    /// Waits for prepare to finish (at most a few seconds) and says whether it worked.
    @MainActor
    func waitUntilReady() async -> Bool {
        for _ in 0..<60 {
            if let ready { return ready }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return ready ?? false
    }

    /// Called on the audio thread with each microphone buffer.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let format, let continuation else { return }
        if buffer.format == format {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate + 32)
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 {
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }

    /// Ends the audio and waits (briefly) for the last words.
    @MainActor
    func finish() async -> String {
        continuation?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        if let results {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await results.value }
                group.addTask { try? await Task.sleep(nanoseconds: 2_000_000_000) }
                await group.next()
                // Out of time: stop waiting for the last words (this also ends the results task).
                results.cancel()
                group.cancelAll()
            }
        }
        return (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        continuation?.finish()
        results?.cancel()
        let analyzer = self.analyzer
        Task { await analyzer?.cancelAndFinishNow() }
    }
}

/// Speaks Joey's replies: in a Fish Audio voice, with the Mac's own British voice, or with
/// joey-server's cloned voice when that server is running and chosen in Settings.
final class VoiceOutput: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = VoiceOutput()

    @Published private(set) var isSpeaking = false
    /// Why the chosen voice couldn't be used last time, if it couldn't.
    @Published private(set) var lastProblem: String? = nil

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    /// The line being spoken now; late callbacks about earlier lines are ignored.
    private var current: AVSpeechUtterance?
    /// Goes up every time speech is stopped or restarted, so audio that arrives late is dropped.
    private var generation = 0
    /// What he's saying now (lower case), so Hey Joey can tell your "stop" from his own words coming back through the mic.
    private(set) var saying = ""

    // Live words (28 Nov): his answer appears on screen word by word as he says it, with every voice.
    /// The words he has said so far of the line he's on (the spoken form, e.g. "1,999 dollars").
    @Published private(set) var caption = ""
    /// True from speak() until he's finished or stopped: screens show liveText(for:) instead of the whole answer.
    @Published private(set) var captioning = false
    /// The text speak() was handed, so a screen can tell whether its answer is the one being said.
    private var captionSource = ""
    /// How many words the spoken form has, to map how far he's got back onto the written answer.
    private var captionTotal = 1
    /// Fish Audio and joey-server give no word timings: the words follow the player's position instead.
    private var captionTimer: Timer?
    private var followKokoro = false
    private var kokoroCaption: AnyCancellable?

    /// Units and abbreviations as words, so "1TB" is read as "1 terabyte" and "$1,999" as "1,999 dollars".
    static func spoken(_ text: String) -> String {
        var out = text
        func swap(_ pattern: String, _ with: String) {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        // Money first: "A$1,999", "AU$1,999", "$1,999.00", "1,999 AUD", "US$999".
        swap(#"\b(?:A|AU)\$\s?([0-9][0-9,]*(?:\.[0-9]+)?)"#, "$1 Australian dollars")
        swap(#"\bUS\$\s?([0-9][0-9,]*(?:\.[0-9]+)?)"#, "$1 US dollars")
        swap(#"\$\s?([0-9][0-9,]*(?:\.[0-9]+)?)"#, "$1 dollars")
        swap(#"([0-9])\s?AUD\b"#, "$1 Australian dollars")
        swap(#"([0-9])\s?USD\b"#, "$1 US dollars")
        swap(#"\bAUD\b"#, "Australian dollars")
        swap(#"\bUSD\b"#, "US dollars")
        swap(#"\bRRP\b"#, "recommended price")
        // Number + unit. One of something is singular.
        let units: [(String, String)] = [
            ("TB", "terabyte"), ("GB", "gigabyte"), ("MB", "megabyte"), ("KB", "kilobyte"),
            ("GHz", "gigahertz"), ("MHz", "megahertz"), ("Hz", "hertz"), ("mAh", "milliamp hour"),
            ("MP", "megapixel"), ("W", "watt"), ("mm", "millimetre"), ("cm", "centimetre"), ("km", "kilometre"),
            ("kg", "kilogram"), ("g", "gram"), ("ml", "millilitre"), ("mL", "millilitre"), ("hrs", "hour"), ("hr", "hour"),
            ("mins", "minute"), ("min", "minute"), ("Gbps", "gigabits per second"), ("Mbps", "megabits per second"),
            ("km/h", "kilometres per hour"), ("\"", "inch"), ("in", "inch"),
        ]
        for (short, word) in units {
            let escaped = NSRegularExpression.escapedPattern(for: short)
            // "in" and "g" only straight after a number, e.g. "6.9in", or they'd catch real words.
            let gap = (short == "in" || short == "g" || short == "\"") ? "" : #"\s?"#
            let tail = short == "\"" ? "" : #"\b"#
            guard let regex = try? NSRegularExpression(pattern: #"\b([0-9]+(?:\.[0-9]+)?)"# + gap + escaped + tail) else { continue }
            let range = NSRange(out.startIndex..., in: out)
            var result = ""
            var last = out.startIndex
            for match in regex.matches(in: out, range: range) {
                guard let whole = Range(match.range, in: out), let number = Range(match.range(at: 1), in: out) else { continue }
                let n = String(out[number])
                result += out[last..<whole.lowerBound]
                let plural = n == "1" || word.hasSuffix("per second") || word.hasSuffix("per hour") || word.hasSuffix("hertz") ? word
                    : (word == "inch" ? "inches" : word + "s")
                result += "\(n) \(plural)"
                last = whole.upperBound
            }
            result += out[last...]
            out = result
        }
        // Common abbreviations without a number.
        let words: [(String, String)] = [
            (#"\be\.g\.\s?"#, "for example "), (#"\bi\.e\.\s?"#, "that is "), (#"\betc\.?"#, "and so on"),
            (#"\bapprox\.?\s"#, "about "), (#"\bvs\.?\s"#, "versus "), (#"\bw/\s?"#, "with "),
            (#"~\s?([0-9])"#, "about $1"), (#"([0-9])\s?%"#, "$1 percent"), (#"\b5G\b"#, "five G"),
        ]
        for (pattern, with) in words { swap(pattern, with) }
        return out
    }

    private override init() {
        super.init()
        synthesizer.delegate = self
        // Kokoro already times each word as it's made; follow it while it's the voice speaking.
        kokoroCaption = KokoroVoice.shared.$caption.sink { [weak self] text in
            guard let self, self.followKokoro else { return }
            self.caption = text
        }
    }

    /// What to show of `text` right now: the part he has said so far while he's saying it, nil when
    /// `text` isn't what he's saying (then show it all). Keeps the answer as written ("$1,999"), cut
    /// at the same share of words he has said of the spoken form.
    func liveText(for text: String) -> String? {
        guard captioning, !captionSource.isEmpty,
              text.trimmingCharacters(in: .whitespacesAndNewlines) == captionSource else { return nil }
        let said = caption.split(whereSeparator: \.isWhitespace).count
        guard said > 0 else { return "" }
        guard said < captionTotal else { return text }
        let words = text.ranges(of: #/\S+/#)
        let shown = min(words.count, Int((Double(said) / Double(captionTotal) * Double(words.count)).rounded(.up)))
        guard shown > 0 else { return "" }
        return String(text[..<words[shown - 1].upperBound])
    }

    @MainActor
    private func beginCaption(source: String, spoken: String) {
        captionTimer?.invalidate()
        captionTimer = nil
        followKokoro = false
        caption = ""
        captionSource = source
        captionTotal = max(1, spoken.split(whereSeparator: \.isWhitespace).count)
        captioning = !spoken.isEmpty
    }

    private func endCaption() {
        captionTimer?.invalidate()
        captionTimer = nil
        followKokoro = false
        if captioning { captioning = false }
        if !caption.isEmpty { caption = "" }
    }

    /// For voices that come as one audio file: words appear as the player moves through it.
    @MainActor
    private func followPlayer(_ player: AVAudioPlayer, spoken: String) {
        let words = spoken.split(whereSeparator: \.isWhitespace)
        captionTimer?.invalidate()
        captionTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self, weak player] _ in
            guard let self, let player, self.player === player, player.duration > 0 else { return }
            let count = min(words.count, Int((player.currentTime / player.duration * Double(words.count)).rounded(.up)))
            let text = words.prefix(count).joined(separator: " ")
            if text != self.caption { self.caption = text }
        }
    }

    private var britishVoice: AVSpeechSynthesisVoice? {
        // The most natural English voice on this Mac: Premium, then Enhanced, then the basic ones;
        // Australian first, then British. (Download better ones in System Settings, Accessibility,
        // Spoken Content, System voice, Manage Voices: e.g. Karen or Lee, Premium.)
        let order = ["en-AU", "en-GB", "en-US", "en-IE", "en-ZA", "en-IN"]
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && !$0.identifier.contains("eloquence") && !$0.identifier.contains("speech.synthesis.voice.") }
        func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
            voice.quality.rawValue * 10 - (order.firstIndex(of: voice.language) ?? 9)
        }
        let best = voices.max { rank($0) < rank($1) }
        return best ?? AVSpeechSynthesisVoice(language: "en-AU") ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    /// A few lines in the project's .buildlogs/voice.log: which voice spoke and why another was used. Never what was said.
    static func diary(_ line: String) {
        guard let folder = SelfUpdate.shared.folder else { return }
        let url = folder.appendingPathComponent(".buildlogs/voice.log")
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").components(separatedBy: "\n").suffix(100)
        lines.append("\(Date().formatted(date: .omitted, time: .standard))  \(line)")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @MainActor
    func speak(_ text: String) async {
        stop()
        let cleaned = VoiceOutput.spoken(text
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return }
        saying = cleaned.lowercased()
        let mine = generation
        beginCaption(source: text.trimmingCharacters(in: .whitespacesAndNewlines), spoken: cleaned)

        VoiceOutput.diary("Speaking with setting \(AppStore.shared.data.settings.voiceEngine); Kokoro downloaded: \(KokoroVoice.shared.isReady)")
        if AppStore.shared.data.settings.voiceEngine == "kokoro", KokoroVoice.shared.isReady {
            // Made on this Mac (Services/KokoroVoice.swift); the first sentence plays while the rest is made.
            do {
                isSpeaking = true
                followKokoro = true
                try await KokoroVoice.shared.speak(cleaned) { mine == self.generation }
                if mine == generation { isSpeaking = false; endCaption() }
                lastProblem = nil
                return
            } catch {
                lastProblem = error.localizedDescription
                VoiceOutput.diary("Kokoro failed, using another voice: \(error.localizedDescription)")
                guard mine == generation else { return }
                isSpeaking = false
                followKokoro = false
                caption = ""
            }
        }
        if AppStore.shared.data.settings.voiceEngine == "fish" {
            do {
                let audio = try await FishAudio.speech(for: cleaned)
                let player = try AVAudioPlayer(data: audio)
                lastProblem = nil
                // Something newer may have started, or Stop been pressed, while the audio was being made.
                guard mine == generation else { return }
                self.player = player
                player.delegate = self
                isSpeaking = true
                player.play()
                followPlayer(player, spoken: cleaned)
                return
            } catch {
                lastProblem = error.localizedDescription
                guard mine == generation else { return }
            }
        }
        if AppStore.shared.data.settings.voiceEngine == "joey" {
            if let audio = try? await JoeyServer.speak(cleaned), let player = try? AVAudioPlayer(data: audio) {
                guard mine == generation else { return }
                self.player = player
                player.delegate = self
                isSpeaking = true
                player.play()
                followPlayer(player, spoken: cleaned)
                return
            }
            guard mine == generation else { return }
        }
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = britishVoice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        current = utterance
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    /// Call on the main thread.
    func stop() {
        generation += 1
        current = nil
        saying = ""
        endCaption()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        player?.stop()
        player = nil
        KokoroVoice.shared.stopPlaying()
        if isSpeaking { isSpeaking = false }
    }

    private func finished(_ utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            self.current = nil
            self.isSpeaking = false
            self.endCaption()
        }
    }

    /// The Mac's own voice says where it is in the line: everything up to the word it's starting.
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            let line = utterance.speechString as NSString
            let end = min(line.length, characterRange.location + characterRange.length)
            self.caption = line.substring(to: end)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finished(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finished(utterance)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            guard self.player === player else { return }
            self.player = nil
            self.isSpeaking = false
            self.endCaption()
        }
    }
}
