import SwiftUI
import AVFoundation
import Speech

/// Reads the assistant's replies aloud on the phone: in the Fish Audio voice when the Mac has
/// one set up, otherwise in the iPhone's own British voice.
@MainActor
final class Speaker: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    @Published private(set) var isSpeaking = false
    @Published var speakReplies: Bool {
        didSet { UserDefaults.standard.set(speakReplies, forKey: "speakReplies") }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?
    /// Goes up whenever speech is stopped or restarted, so audio that arrives late is dropped.
    private var generation = 0

    private override init() {
        speakReplies = UserDefaults.standard.object(forKey: "speakReplies") as? Bool ?? true
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, inMacVoice: Bool) async {
        stop()
        let mine = generation
        let cleaned = text
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        if inMacVoice {
            let speech: SpeechDTO? = try? await LinkClient.shared.call("voice.speak", ["text": .string(cleaned)], timeout: 75)
            guard mine == generation else { return }
            if let speech, let audio = Data(base64Encoded: speech.audio), let player = try? AVAudioPlayer(data: audio) {
                prepareForPlayback()
                self.player = player
                player.delegate = self
                isSpeaking = true
                player.play()
                return
            }
        }
        prepareForPlayback()
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
        self.utterance = utterance
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        generation += 1
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        player?.stop()
        player = nil
        utterance = nil
        if isSpeaking { isSpeaking = false }
    }

    private func prepareForPlayback() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audio.setActive(true)
    }

    private func wrapUp() {
        isSpeaking = false
        player = nil
        utterance = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // These arrive from AVFoundation; a late one about an earlier line is ignored.

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player, ObjectIdentifier(current) == finished else { return }
            self.wrapUp()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finished = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current = self.utterance, ObjectIdentifier(current) == finished else { return }
            self.wrapUp()
        }
    }
}

/// Push-to-talk: the microphone is open only while the button is held. What's said is turned
/// into text on the phone, then sent to the Mac like anything typed.
@MainActor
final class Dictation: ObservableObject {
    /// One microphone for the whole app, so Joey's core everywhere knows when it's listening.
    static let shared = Dictation()

    @Published private(set) var isListening = false
    @Published private(set) var transcript = ""
    @Published var problem: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-AU"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// True from the moment the button goes down until it comes up.
    private var wanted = false

    func start() {
        guard !wanted else { return }
        wanted = true
        problem = nil
        transcript = ""
        Task {
            let speechAllowed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            let micAllowed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
            // The button may have been let go while the permission questions were up.
            guard wanted else { return }
            guard speechAllowed, micAllowed else {
                problem = "Talking needs the microphone and speech recognition. Switch them on for Life Dashboard in Settings."
                wanted = false
                return
            }
            begin()
        }
    }

    private func begin() {
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            wanted = false
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try audio.setActive(true, options: .notifyOthersOnDeactivation)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                problem = "No microphone is available."
                wanted = false
                return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            // Heard on this iPhone when it can be, so what you say doesn't go to Apple's servers.
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            // Joey's words and common app names, so commands come out right.
            request.contextualStrings = ["Joey", "Hey Joey", "Life Dashboard", "split screen", "side by side", "full screen",
                                         "Flick", "Tap In", "Spotify", "Xcode", "VS Code", "WhatsApp", "ChatGPT", "Claude",
                                         "Canva", "Figma", "Bambu Studio", "P2S", "Mission Control", "Chrome", "Terminal"]
            self.request = request
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            isListening = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
                guard let text = result?.bestTranscription.formattedString else { return }
                Task { @MainActor in
                    guard let self, self.request === request else { return }
                    self.transcript = text
                }
            }
        } catch {
            problem = "Couldn't start listening: \(error.localizedDescription)"
            teardown()
        }
    }

    /// Tap to talk (the core, the widget, the Action Button): listens until you stop talking for a
    /// moment (or 10 seconds of nothing), then hands over what was heard.
    func startHandsFree(_ done: @escaping @MainActor (String) -> Void) {
        start()
        Task { @MainActor in
            var last = ""
            var quietSince = Date()
            let began = Date()
            while wanted || isListening {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if transcript != last { last = transcript; quietSince = Date() }
                let quiet = Date().timeIntervalSince(quietSince)
                if (!last.isEmpty && quiet > 1.6) || (last.isEmpty && Date().timeIntervalSince(began) > 10) { break }
            }
            guard isListening else { return }
            let heard = await finish()
            if !heard.isEmpty { done(heard) }
        }
    }

    /// Stops listening and returns what was heard.
    func finish() async -> String {
        wanted = false
        guard isListening else { return "" }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        // The recogniser needs a moment to hand over its final words.
        try? await Task.sleep(nanoseconds: 600_000_000)
        let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        teardown()
        return heard
    }

    func cancel() {
        wanted = false
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        teardown()
        transcript = ""
    }

    private func teardown() {
        task?.cancel()
        task = nil
        request = nil
        isListening = false
        wanted = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
