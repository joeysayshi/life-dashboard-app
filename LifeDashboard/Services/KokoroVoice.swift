import SwiftUI
import AVFoundation
import CryptoKit
import MLX
import KokoroSwift
import MLXUtilsLibrary

// Joey's on-device voice: Kokoro, an open-source voice model (github.com/hexgrad/kokoro), run on
// this Mac with the open-source KokoroSwift package (github.com/mlalma/kokoro-ios, MIT) on Apple's
// MLX. Natural-sounding and quick, with nothing sent anywhere when he speaks. The model (about
// 330 MB) and the voices are downloaded once, when you press Download in Settings, Joey, Voice,
// and checked against a known fingerprint before they're used. Joey approved adding this outside
// package on 16 Nov 2026 (the only one in the app).

final class KokoroVoice: ObservableObject {
    static let shared = KokoroVoice()

    enum State: Equatable {
        case missing
        case downloading(Double)
        case ready
        case failed(String)
    }

    /// The British men, closest to a film butler-AI first.
    static let voices: [(id: String, name: String)] = [
        ("af_heart", "Heart (American woman) · the most natural"),
        ("af_bella", "Bella (American woman, warm)"),
        ("bf_emma", "Emma (British woman)"),
        ("bf_isabella", "Isabella (British woman)"),
        ("bm_george", "George (British man, calm) · closest to Jarvis"),
        ("bm_fable", "Fable (British man, storyteller)"),
        ("bm_lewis", "Lewis (British man, deeper)"),
        ("am_michael", "Michael (American man)"),
        ("am_fenrir", "Fenrir (American man, deep)"),
    ]

    @Published private(set) var state: State = .missing
    /// What he has said so far in the sentence being spoken, a word at a time, for the on-screen card.
    @Published private(set) var caption = ""
    private var captionRun = 0
    @Published var voice: String = UserDefaults.standard.string(forKey: "kokoro.voice") ?? "bm_george" {
        didSet { UserDefaults.standard.set(voice, forKey: "kokoro.voice") }
    }
    @Published var speed: Double = UserDefaults.standard.object(forKey: "kokoro.speed") as? Double ?? 1.0 {
        didSet { UserDefaults.standard.set(speed, forKey: "kokoro.speed") }
    }

    private static let modelSource = URL(string: "https://media.githubusercontent.com/media/mlalma/KokoroTestApp/main/Resources/kokoro-v1_0.safetensors")!
    private static let voicesSource = URL(string: "https://raw.githubusercontent.com/mlalma/KokoroTestApp/main/Resources/voices.npz")!
    private static let modelPrint = "4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8"
    private static let voicesPrint = "56dbfa2f2970af2e395397020393d368c5f441d09b3de4e9b77f6222e790f10f"

    private let work = DispatchQueue(label: "kokoro.voice", qos: .userInitiated)
    private var tts: KokoroTTS?
    private var styles: [String: MLXArray] = [:]
    private var watching: NSKeyValueObservation?
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(KokoroTTS.Constants.samplingRate), channels: 1)!
    private var wired = false

    private var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard/Kokoro", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private var modelFile: URL { folder.appendingPathComponent("kokoro-v1_0.safetensors") }
    private var voicesFile: URL { folder.appendingPathComponent("voices.npz") }

    private init() {
        if FileManager.default.fileExists(atPath: modelFile.path), FileManager.default.fileExists(atPath: voicesFile.path),
           UserDefaults.standard.bool(forKey: "kokoro.checked") {
            state = .ready
        }
    }

    var isReady: Bool { state == .ready }

    // MARK: Getting the model (once)

    func download() {
        if case .downloading = state { return }
        state = .downloading(0)
        Task {
            do {
                try await fetch(Self.voicesSource, to: voicesFile) { _ in }
                guard Self.fingerprint(of: voicesFile) == Self.voicesPrint else { throw Problem("The voices file didn't arrive intact. Try again.") }
                try await fetch(Self.modelSource, to: modelFile) { part in
                    DispatchQueue.main.async { if case .downloading = self.state { self.state = .downloading(part) } }
                }
                let ok = await Task.detached { Self.fingerprint(of: self.modelFile) == Self.modelPrint }.value
                guard ok else {
                    try? FileManager.default.removeItem(at: modelFile)
                    throw Problem("The voice model didn't arrive intact. Try again.")
                }
                UserDefaults.standard.set(true, forKey: "kokoro.checked")
                await MainActor.run { self.state = .ready }
                warmUp()
            } catch {
                await MainActor.run { self.state = .failed(error.localizedDescription) }
            }
        }
    }

    func remove() {
        work.async { self.tts = nil; self.styles = [:] }
        try? FileManager.default.removeItem(at: modelFile)
        try? FileManager.default.removeItem(at: voicesFile)
        UserDefaults.standard.set(false, forKey: "kokoro.checked")
        state = .missing
    }

    struct Problem: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private func fetch(_ url: URL, to destination: URL, progress: @escaping (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: url) { temporary, response, error in
                if let error { continuation.resume(throwing: error); return }
                guard let temporary, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    continuation.resume(throwing: Problem("The download was refused (\((response as? HTTPURLResponse)?.statusCode ?? 0)). Try again later."))
                    return
                }
                do {
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.moveItem(at: temporary, to: destination)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            watching = task.progress.observe(\.fractionCompleted) { value, _ in progress(value.fractionCompleted) }
            task.resume()
        }
    }

    private static func fingerprint(of file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Speaking

    /// Loads the model ahead of time so the first sentence isn't slow.
    func warmUp() {
        guard isReady else { return }
        work.async { _ = self.loaded() }
    }

    /// On the work queue.
    private func loaded() -> KokoroTTS? {
        if let tts { return tts }
        guard FileManager.default.fileExists(atPath: modelFile.path) else { return nil }
        styles = NpyzReader.read(fileFromPath: voicesFile) ?? [:]
        guard !styles.isEmpty else { return nil }
        let made = KokoroTTS(modelPath: modelFile)
        tts = made
        return made
    }

    /// The sound, and each word with the moment (in seconds) it's said.
    private func samples(for text: String, voice: String, speed: Float) async throws -> (audio: [Float], words: [(String, Double?)]) {
        try await withCheckedThrowingContinuation { continuation in
            work.async {
                guard let tts = self.loaded() else {
                    continuation.resume(throwing: Problem("The Kokoro voice couldn't be loaded. Download it again in Settings, Joey, Voice."))
                    return
                }
                guard let style = self.styles[voice + ".npy"] ?? self.styles["bm_george.npy"] else {
                    continuation.resume(throwing: Problem("That Kokoro voice isn't in the voices file."))
                    return
                }
                do {
                    let (audio, tokens) = try tts.generateAudio(voice: style, language: voice.hasPrefix("a") ? .enUS : .enGB, text: text, speed: speed)
                    let words = (tokens ?? []).map { ($0.text + $0.whitespace, $0.start_ts) }
                    continuation.resume(returning: (audio, words))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Short pieces, so the first one starts playing while the rest are still being made.
    static func pieces(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            if current.count + sentence.count > 220, !current.isEmpty {
                out.append(current)
                current = ""
            }
            current += sentence
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(current) }
        // A single very long sentence: cut at commas or spaces.
        return out.flatMap { piece -> [String] in
            guard piece.count > 380 else { return [piece] }
            var parts: [String] = []
            var rest = Substring(piece)
            while rest.count > 300 {
                let limit = rest.index(rest.startIndex, offsetBy: 300)
                let cut = rest[..<limit].lastIndex(of: ",") ?? rest[..<limit].lastIndex(of: " ") ?? limit
                parts.append(String(rest[...cut]))
                rest = rest[rest.index(after: cut)...]
            }
            parts.append(String(rest))
            return parts
        }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Says the text and returns when it has finished (or was stopped). `wanted` goes false when something newer started.
    @MainActor
    func speak(_ text: String, wanted: @escaping () -> Bool) async throws {
        let voice = self.voice
        let speed = Float(self.speed)
        let pieces = Self.pieces(text)
        guard !pieces.isEmpty else { return }
        if !wired {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            wired = true
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in AudioLevels.shared.pushSpeech(buffer.rmsLevel) }
        }
        if !engine.isRunning { try engine.start() }
        player.play()
        var last: AVAudioPCMBuffer?
        caption = ""
        captionRun += 1
        let run = captionRun
        // When the sound queued so far will have finished playing: the next piece starts then.
        var playsFrom = Date()
        for (index, piece) in pieces.enumerated() {
            guard wanted() else { return }
            let made = try await samples(for: piece, voice: voice, speed: speed)
            let audio = made.audio
            if wanted(), !audio.isEmpty {
                let start = max(Date(), playsFrom)
                let length = Double(audio.count) / format.sampleRate
                playsFrom = start.addingTimeInterval(length)
                // Each word appears on screen as it's said (evenly spread if the model gave no timings).
                let words = made.words.isEmpty ? piece.split(separator: " ").map { (String($0) + " ", Double?.none) } : made.words
                for (position, word) in words.enumerated() {
                    let at = word.1 ?? length * Double(position) / Double(max(words.count, 1))
                    let delay = max(0, start.timeIntervalSinceNow + at)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        guard run == self.captionRun, wanted() else { return }
                        self.caption += word.0
                    }
                }
            }
            guard wanted(), !audio.isEmpty,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.count)) else { continue }
            buffer.frameLength = buffer.frameCapacity
            audio.withUnsafeBufferPointer { source in
                buffer.floatChannelData![0].update(from: source.baseAddress!, count: audio.count)
            }
            if index == pieces.count - 1 {
                last = buffer
            } else {
                player.scheduleBuffer(buffer, completionHandler: nil)
            }
        }
        guard let last, wanted() else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            player.scheduleBuffer(last, completionCallbackType: .dataPlayedBack) { _ in continuation.resume() }
        }
    }

    /// Cuts him off mid-sentence.
    func stopPlaying() {
        captionRun += 1
        if wired { player.stop() }
    }
}

/// Settings, Joey, Voice: the Kokoro rows (shown when it's the chosen voice).
struct KokoroSetting: View {
    @ObservedObject private var kokoro = KokoroVoice.shared

    var body: some View {
        switch kokoro.state {
        case .missing:
            HStack {
                Button("Download the Kokoro voice (330 MB)") { kokoro.download() }
                Text("Once, from GitHub. After that Joey speaks on this Mac with nothing sent anywhere.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        case .downloading(let part):
            ProgressView(value: part) { Text("Downloading the Kokoro voice… \(Int(part * 100))%") }
        case .failed(let why):
            Text(why).font(.callout).foregroundStyle(Theme.warn)
            Button("Try the download again") { kokoro.download() }
        case .ready:
            Picker("Kokoro voice", selection: $kokoro.voice) {
                ForEach(KokoroVoice.voices, id: \.id) { Text($0.name).tag($0.id) }
            }
            Slider(value: $kokoro.speed, in: 0.8...1.3, step: 0.05) { Text("Speed") }
            HStack {
                Button("Hear it") {
                    Task { await VoiceOutput.shared.speak("Good evening. All systems are running, and I'm ready when you are.") }
                }
                Button("Remove the download", role: .destructive) { kokoro.remove() }
            }
        }
    }
}
