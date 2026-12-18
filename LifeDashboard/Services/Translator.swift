import SwiftUI
import Translation
import NaturalLanguage
import AVFoundation
import Speech
import Vision
import PDFKit
import CoreServices

// Translate: everything on this Mac, offline once a language is downloaded (Apple's Translation
// framework, on-device speech, Vision text recognition and the Mac's own dictionary). Only the
// optional "Explain" button uses Joey's AI online, and only when you press it.

/// A translation you made: history, and the phrasebook when starred.
struct TranslationEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var source: String
    var result: String
    var from: String
    var to: String
    var date = Date()
    var saved = false
    var folder: String?
}

enum TranslateLanguages {
    /// "Japanese" for "ja".
    static func name(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier)?.capitalized ?? identifier
    }

    /// The language a piece of text is in, guessed on this Mac.
    static func detect(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }

    /// Latin letters for scripts that aren't ("konnichiha" for こんにちは).
    static func romanized(_ text: String) -> String? {
        guard text.unicodeScalars.contains(where: { $0.value > 0x24F }) else { return nil }
        let latin = text.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false)
        return latin == text ? nil : latin
    }

    /// The Mac's own dictionary entry, for a single word or short phrase.
    static func definition(_ text: String) -> String? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, word.split(separator: " ").count <= 3 else { return nil }
        let range = CFRange(location: 0, length: word.utf16.count)
        guard let found = DCSCopyTextDefinition(nil, word as CFString, range)?.takeRetainedValue() else { return nil }
        return String(found)
    }
}

@available(macOS 15, *)
@MainActor
final class Translator: ObservableObject {
    static let shared = Translator()

    /// Drives the hidden TranslationHost view, which hands back a session for these languages.
    @Published var configuration: TranslationSession.Configuration?
    @Published private(set) var history: [TranslationEntry] = []
    @Published private(set) var supported: [String] = []
    @Published private(set) var installed: Set<String> = []

    private struct Job {
        let id = UUID()
        var texts: [String]
        var source: Locale.Language?
        var target: Locale.Language
        var continuation: CheckedContinuation<[String], Error>
    }
    private var jobs: [Job] = []
    private var serving = false
    private let speaker = AVSpeechSynthesizer()

    private var historyURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("translations.json")
    }

    private init() {
        if let data = try? Data(contentsOf: historyURL), let saved = try? JSONDecoder().decode([TranslationEntry].self, from: data) {
            history = saved
        }
    }

    // MARK: Translating

    /// Translates several pieces at once (nil source: worked out from the text).
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        let wanted = texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let real = wanted.enumerated().filter { !$0.element.isEmpty }
        guard !real.isEmpty else { return texts.map { _ in "" } }
        let from = source ?? TranslateLanguages.detect(real.map(\.element).joined(separator: "\n"))
        if let from, Locale.Language(identifier: from).languageCode == Locale.Language(identifier: target).languageCode {
            return wanted
        }
        if await Translator.needsOnline(from: from, to: target) {
            let done = try await online(real.map(\.element), from: from, to: target)
            var out = Array(repeating: "", count: texts.count)
            for (position, item) in real.enumerated() where position < done.count { out[item.offset] = done[position] }
            return out
        }
        let done = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String], Error>) in
            jobs.append(Job(texts: real.map(\.element), source: from.map { Locale.Language(identifier: $0) },
                            target: Locale.Language(identifier: target), continuation: continuation))
            kick()
        }
        var out = Array(repeating: "", count: texts.count)
        for (position, item) in real.enumerated() where position < done.count { out[item.offset] = done[position] }
        return out
    }

    func translate(_ text: String, from source: String?, to target: String) async throws -> String {
        try await translate([text], from: source, to: target).first ?? ""
    }

    /// Hebrew (and any language Apple can't do on this Mac yet) when it's one side of the pair.
    static func needsOnline(from: String?, to: String) async -> Bool {
        let codes = [from, to].compactMap { $0 }.map { Locale.Language(identifier: $0).languageCode?.identifier ?? $0 }
        guard codes.contains("he") || codes.contains("iw") else { return false }
        let availability = LanguageAvailability()
        let status = await availability.status(from: Locale.Language(identifier: from ?? "en"), to: Locale.Language(identifier: to))
        return status == .unsupported
    }

    /// Translation by Joey's AI, for languages this Mac can't translate offline yet.
    func online(_ texts: [String], from: String?, to: String) async throws -> [String] {
        guard ClaudeAPI.hasKey else {
            throw ClaudeAPI.APIError(message: "Hebrew isn't offline on this Mac yet (it is from macOS 27). Set up Joey in Settings to translate it online.")
        }
        let source = from.map(TranslateLanguages.name) ?? "the language it's written in"
        let payload = (try? String(data: JSONSerialization.data(withJSONObject: texts), encoding: .utf8)) ?? "[]"
        let instruction = """
        Translate each string in this JSON array from \(source) into \(TranslateLanguages.name(to)). Natural, everyday wording; keep names, numbers and line breaks.
        Answer with only a JSON array of the translations, same order and length.

        \(payload)
        """
        let response = try await ClaudeAPI.send(model: "claude-haiku-5-5", system: "You are a precise translator. Answer with JSON only.",
                                                 messages: [["role": "user", "content": instruction]], tools: [], maxTokens: 4000)
        let answer = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
        guard let start = answer.firstIndex(of: "["), let end = answer.lastIndex(of: "]"),
              let data = String(answer[start...end]).data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            throw ClaudeAPI.APIError(message: "Couldn't translate that online. Try again.")
        }
        return texts.indices.map { $0 < list.count ? list[$0] : "" }
    }

    private func kick() {
        guard !serving, let job = jobs.first else { return }
        serving = true
        let wanted = TranslationSession.Configuration(source: job.source, target: job.target)
        if configuration?.source == wanted.source && configuration?.target == wanted.target {
            configuration?.invalidate()
        } else {
            configuration = wanted
        }
        // If no screen is showing the host view, don't wait forever.
        let waiting = job.id
        Task {
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            if self.serving, let stuck = self.jobs.first, stuck.id == waiting {
                self.jobs.removeFirst()
                stuck.continuation.resume(throwing: NSError(domain: "Translate", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Translation didn't start. Open Life Dashboard's window and try again."]))
                self.serving = false
                self.kick()
            }
        }
    }

    /// Called by TranslationHost with a session for the current languages.
    func serve(_ session: TranslationSession) async {
        while let job = jobs.first, job.source == configuration?.source, job.target == configuration?.target {
            jobs.removeFirst()
            do {
                // Downloads the languages the first time (macOS asks), then it's all offline.
                try await session.prepareTranslation()
                let requests = job.texts.enumerated().map {
                    TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                }
                var out = Array(repeating: "", count: job.texts.count)
                // Big documents go in pieces so nothing times out.
                for start in stride(from: 0, to: requests.count, by: 40) {
                    let slice = Array(requests[start..<min(start + 40, requests.count)])
                    for response in try await session.translations(from: slice) {
                        if let index = Int(response.clientIdentifier ?? ""), index < out.count { out[index] = response.targetText }
                    }
                }
                job.continuation.resume(returning: out)
            } catch {
                job.continuation.resume(throwing: error)
            }
        }
        serving = false
        kick()
    }

    // MARK: Languages

    func loadLanguages(target: String) async {
        let availability = LanguageAvailability()
        let languages = await availability.supportedLanguages
        var codes: [String] = []
        for language in languages {
            let code = language.minimalIdentifier
            if !codes.contains(code) { codes.append(code) }
        }
        // Hebrew: offline from macOS 27; before that it's translated online by Joey's AI.
        if !codes.contains("he") { codes.append("he") }
        supported = codes.sorted { TranslateLanguages.name($0) < TranslateLanguages.name($1) }
        var ready = Set<String>()
        for code in supported where code != target {
            let status = await availability.status(from: Locale.Language(identifier: code), to: Locale.Language(identifier: target))
            if status == .installed { ready.insert(code) }
        }
        installed = ready
    }

    /// Downloads a language pair now (macOS shows its own download sheet).
    func download(_ code: String, target: String) async throws {
        _ = try await translate("Hello", from: code == target ? "en" : code, to: code == target ? (target == "en" ? "fr" : "en") : target)
        await loadLanguages(target: target)
    }

    // MARK: History and phrasebook

    func record(_ source: String, _ result: String, from: String, to: String) {
        guard !source.isEmpty, !result.isEmpty else { return }
        if let first = history.first, first.source == source, first.to == to { return }
        history.insert(TranslationEntry(source: source, result: result, from: from, to: to), at: 0)
        trim()
    }

    func toggleSaved(_ entry: TranslationEntry) {
        if let index = history.firstIndex(where: { $0.id == entry.id }) {
            history[index].saved.toggle()
        } else {
            var copy = entry
            copy.saved = true
            history.insert(copy, at: 0)
        }
        trim()
    }

    func setFolder(_ entry: TranslationEntry, _ folder: String?) {
        guard let index = history.firstIndex(where: { $0.id == entry.id }) else { return }
        history[index].folder = folder
        trim()
    }

    func remove(_ entry: TranslationEntry) {
        history.removeAll { $0.id == entry.id }
        trim()
    }

    func clearHistory() {
        history.removeAll { !$0.saved }
        trim()
    }

    private func trim() {
        var kept = history.filter(\.saved)
        kept += history.filter { !$0.saved }.prefix(300)
        history = kept.sorted { $0.date > $1.date }
        if let data = try? JSONEncoder().encode(history) { try? data.write(to: historyURL, options: .atomic) }
    }

    // MARK: Speaking

    func speak(_ text: String, language: String, slow: Bool = false) {
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(language) }
        utterance.rate = slow ? AVSpeechUtteranceDefaultSpeechRate * 0.65 : AVSpeechUtteranceDefaultSpeechRate
        speaker.speak(utterance)
    }

    func stopSpeaking() { speaker.stopSpeaking(at: .immediate) }

    // MARK: Text in pictures

    struct SeenText: Identifiable {
        let id = UUID()
        var text: String
        /// Normalised, origin bottom-left (Vision's).
        var box: CGRect
        var translated = ""
    }

    /// Reads the text in a picture, on this Mac.
    nonisolated static func read(_ image: CGImage) throws -> [SeenText] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string,
                  !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return SeenText(text: text, box: observation.boundingBox)
        }
    }

    // MARK: Documents

    /// The text of a document: plain text, Markdown, RTF, Word, web pages or PDF.
    nonisolated static func text(of url: URL) throws -> String {
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let document = PDFDocument(url: url), let text = document.string else {
                throw NSError(domain: "Translate", code: 2, userInfo: [NSLocalizedDescriptionKey: "That PDF has no text to translate (it may be scanned: use Photo instead)."])
            }
            return text
        case "rtf", "rtfd", "doc", "docx", "html", "htm", "odt", "webarchive":
            return try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        default:
            return try String(contentsOf: url, encoding: .utf8)
        }
    }
}

/// Keeps the Translation framework's session going. Lives in the main window (RootView), so
/// Joey and every screen can translate.
@available(macOS 15, *)
struct TranslationHost: View {
    @ObservedObject private var translator = Translator.shared

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(translator.configuration) { session in
                await translator.serve(session)
            }
    }
}

/// Listens in one language (for conversation mode), on this Mac when it can.
final class TranslateListener: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var heard = ""
    @Published var problem: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start(language: String) {
        guard !listening else { return }
        problem = nil
        heard = ""
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.problem = "Speech recognition is off. Allow it in System Settings, Privacy & Security, Speech Recognition."
                    return
                }
                self.begin(language)
            }
        }
    }

    private func begin(_ language: String) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            problem = "Listening in \(TranslateLanguages.name(language)) isn't available on this Mac."
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { problem = "No microphone found."; return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() } catch { problem = "Couldn't start the microphone."; return }
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString else { return }
            DispatchQueue.main.async { self?.heard = text }
        }
    }

    @MainActor
    func stop() async -> String {
        guard listening else { return heard }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        listening = false
        try? await Task.sleep(nanoseconds: 450_000_000)
        task?.finish()
        task = nil
        request = nil
        return heard.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
