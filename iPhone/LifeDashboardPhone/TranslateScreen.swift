import SwiftUI
import PhotosUI
import Translation
import NaturalLanguage
import AVFoundation
import Speech
import Vision

// More, Translate: on this iPhone, offline once a language is downloaded (iOS 18 or later).
// Text, conversation (each person holds their button), photos and signs, a phrasebook with flashcards.

struct PhoneTranslation: Codable, Identifiable, Equatable {
    var id = UUID()
    var source: String
    var result: String
    var from: String
    var to: String
    var date = Date()
    var saved = false
}

enum PhoneLanguages {
    static let common = ["en", "he", "ja", "es", "fr", "de", "it", "zh-Hans", "zh-Hant", "ko", "pt", "ru", "ar", "hi", "id", "th", "vi", "tr", "nl", "pl", "uk"]

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code)?.capitalized ?? code
    }

    static func detect(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }

    static func romanized(_ text: String) -> String? {
        guard text.unicodeScalars.contains(where: { $0.value > 0x24F }) else { return nil }
        let latin = text.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false)
        return latin == text ? nil : latin
    }
}

@available(iOS 18, *)
@MainActor
final class PhoneTranslator: ObservableObject {
    static let shared = PhoneTranslator()

    @Published var configuration: TranslationSession.Configuration?
    @Published private(set) var history: [PhoneTranslation] = []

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
    private let key = "translate.history"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode([PhoneTranslation].self, from: data) {
            history = saved
        }
    }

    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        let real = texts.enumerated().filter { !$0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !real.isEmpty else { return texts.map { _ in "" } }
        let from = source ?? PhoneLanguages.detect(real.map(\.element).joined(separator: "\n"))
        if await Self.needsMac(from: from, to: target) {
            // Hebrew before iOS 27: the Mac translates it with Joey's AI.
            let answer = try await LinkClient.shared.call("translate.online", [
                "texts": .array(real.map { .string($0.element) }),
                "from": from.map { .string($0) } ?? .null,
                "to": .string(target),
            ], as: JSONValue.self, timeout: 60)
            var done: [String] = []
            if case .array(let items) = answer { done = items.compactMap(\.string) }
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

    static func needsMac(from: String?, to: String) async -> Bool {
        let codes = [from, to].compactMap { $0 }.map { Locale.Language(identifier: $0).languageCode?.identifier ?? $0 }
        guard codes.contains("he") || codes.contains("iw") else { return false }
        let status = await LanguageAvailability().status(from: Locale.Language(identifier: from ?? "en"), to: Locale.Language(identifier: to))
        return status == .unsupported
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
        let waiting = job.id
        Task {
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            if self.serving, let stuck = self.jobs.first, stuck.id == waiting {
                self.jobs.removeFirst()
                stuck.continuation.resume(throwing: NSError(domain: "Translate", code: 1, userInfo: [NSLocalizedDescriptionKey: "Translation didn't start. Try again."]))
                self.serving = false
                self.kick()
            }
        }
    }

    func serve(_ session: TranslationSession) async {
        while let job = jobs.first, job.source == configuration?.source, job.target == configuration?.target {
            jobs.removeFirst()
            do {
                try await session.prepareTranslation()
                let requests = job.texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
                var out = Array(repeating: "", count: job.texts.count)
                for response in try await session.translations(from: requests) {
                    if let index = Int(response.clientIdentifier ?? ""), index < out.count { out[index] = response.targetText }
                }
                job.continuation.resume(returning: out)
            } catch {
                job.continuation.resume(throwing: error)
            }
        }
        serving = false
        kick()
    }

    func record(_ source: String, _ result: String, from: String, to: String) {
        guard !source.isEmpty, !result.isEmpty else { return }
        if let first = history.first, first.source == source, first.to == to { return }
        history.insert(PhoneTranslation(source: source, result: result, from: from, to: to), at: 0)
        save()
    }

    func toggleSaved(_ entry: PhoneTranslation) {
        if let index = history.firstIndex(where: { $0.id == entry.id }) { history[index].saved.toggle() } else {
            var copy = entry
            copy.saved = true
            history.insert(copy, at: 0)
        }
        save()
    }

    func remove(_ entry: PhoneTranslation) {
        history.removeAll { $0.id == entry.id }
        save()
    }

    private func save() {
        history = history.filter(\.saved) + Array(history.filter { !$0.saved }.prefix(200))
        history.sort { $0.date > $1.date }
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: key) }
    }

    func speak(_ text: String, language: String, slow: Bool = false) {
        speaker.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = slow ? AVSpeechUtteranceDefaultSpeechRate * 0.65 : AVSpeechUtteranceDefaultSpeechRate
        speaker.speak(utterance)
    }

    nonisolated static func read(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Listens in one language, on this iPhone when it can.
final class PhoneListener: ObservableObject {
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
                guard status == .authorized else { self.problem = "Allow Speech Recognition in Settings, Life Dashboard."; return }
                self.begin(language)
            }
        }
    }

    private func begin(_ language: String) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            problem = "Listening in \(PhoneLanguages.name(language)) isn't available on this iPhone."
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
        } catch { problem = "Couldn't use the microphone."; return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { problem = "No microphone."; return }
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
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return heard.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - The screen

struct TranslateScreen: View {
    var body: some View {
        if #available(iOS 18, *) {
            PhoneTranslateView()
        } else {
            Hint(symbol: "character.bubble", title: "Needs iOS 18", message: "Offline translation needs iOS 18 or later on this iPhone.")
                .navigationTitle("Translate")
        }
    }
}

@available(iOS 18, *)
private struct PhoneTranslateView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case text, talk, photo, phrasebook
        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: return "Text"
            case .talk: return "Talk"
            case .photo: return "Photo"
            case .phrasebook: return "Saved"
            }
        }
    }

    @ObservedObject private var translator = PhoneTranslator.shared
    @StateObject private var listener = PhoneListener()
    @AppStorage("translate.tab") private var tab: Tab = .text
    @AppStorage("translate.from") private var from = "auto"
    @AppStorage("translate.to") private var to = "ja"

    @State private var input = ""
    @State private var output = ""
    @State private var detected: String?
    @State private var problem: String?
    @State private var pending: Task<Void, Never>?
    @State private var talk: [(mine: Bool, said: String, translated: String)] = []
    @State private var speakingMine: Bool?
    @State private var photo: PhotosPickerItem?
    @State private var photoImage: UIImage?
    @State private var photoLines: [(String, String)] = []
    @State private var busy = false
    @State private var card = 0
    @State private var revealed = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                languageBar
                Picker("", selection: $tab) { ForEach(Tab.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                switch tab {
                case .text: textTab
                case .talk: talkTab
                case .photo: photoTab
                case .phrasebook: savedTab
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(Palette.warn) }
                Text("Translated on this iPhone. Once a language is downloaded it works with no signal at all.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Translate")
        .translationTask(translator.configuration) { session in await translator.serve(session) }
        .onChange(of: photo) { _, item in Task { await readPhoto(item) } }
        .onChange(of: to) { _, _ in schedule(now: true) }
        .onChange(of: from) { _, _ in schedule(now: true) }
    }

    private var languageBar: some View {
        HStack {
            Picker("From", selection: $from) {
                Text("Detect").tag("auto")
                ForEach(choices, id: \.self) { Text(PhoneLanguages.name($0)).tag($0) }
            }
            Button {
                guard from != "auto" else { return }
                (from, to) = (to, from)
                Haptics.select()
            } label: { Image(systemName: "arrow.left.arrow.right") }
            .disabled(from == "auto")
            Picker("To", selection: $to) {
                ForEach(choices, id: \.self) { Text(PhoneLanguages.name($0)).tag($0) }
            }
        }
        .padding(10)
        .glassCard(16)
    }

    private var choices: [String] {
        var list = PhoneLanguages.common
        for code in [from, to] where code != "auto" && !list.contains(code) { list.append(code) }
        return list
    }

    // MARK: Text

    private var textTab: some View {
        VStack(spacing: 12) {
            Card(title: from == "auto" ? (detected.map { PhoneLanguages.name($0) } ?? "Detect language") : PhoneLanguages.name(from)) {
                TextField("Type or paste", text: $input, axis: .vertical)
                    .font(.title3)
                    .lineLimit(3...10)
                    .onChange(of: input) { _, _ in schedule() }
                HStack {
                    Button { if let text = UIPasteboard.general.string { input = text } } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    Spacer()
                    Button { input = ""; output = "" } label: { Image(systemName: "xmark.circle") }
                }
                .font(.subheadline)
            }
            Card(title: PhoneLanguages.name(to)) {
                Text(output.isEmpty ? " " : output).font(.title3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                if let latin = PhoneLanguages.romanized(output) { Text(latin).font(.subheadline).foregroundStyle(.secondary) }
                HStack(spacing: 18) {
                    Button { translator.speak(output, language: to) } label: { Image(systemName: "speaker.wave.2") }
                    Button { translator.speak(output, language: to, slow: true) } label: { Image(systemName: "tortoise") }
                    Button { UIPasteboard.general.string = output; Haptics.success() } label: { Image(systemName: "doc.on.doc") }
                    Button {
                        if let entry = translator.history.first(where: { $0.source == input && $0.result == output }) { translator.toggleSaved(entry) }
                        Haptics.success()
                    } label: { Image(systemName: "star") }
                    Spacer()
                    if !output.isEmpty { ShareLink(item: output) }
                }
                .disabled(output.isEmpty)
            }
        }
    }

    private func schedule(now: Bool = false) {
        pending?.cancel()
        let text = input
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { output = ""; return }
        pending = Task {
            if !now { try? await Task.sleep(nanoseconds: 450_000_000) }
            guard !Task.isCancelled else { return }
            detected = from == "auto" ? PhoneLanguages.detect(text) : nil
            do {
                let result = try await translator.translate(text, from: from == "auto" ? nil : from, to: to)
                guard !Task.isCancelled else { return }
                output = result
                problem = nil
                translator.record(text, result, from: detected ?? from, to: to)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    // MARK: Talk

    private var mine: String { from == "auto" ? "en" : from }

    private var talkTab: some View {
        VStack(spacing: 12) {
            Card {
                VStack(spacing: 10) {
                    if talk.isEmpty {
                        Text("Hold your button and speak. Let go: it's translated and read out. Then they hold theirs.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    ForEach(Array(talk.enumerated()), id: \.offset) { _, line in
                        HStack {
                            if line.mine { Spacer(minLength: 40) }
                            VStack(alignment: line.mine ? .trailing : .leading, spacing: 3) {
                                Text(line.translated).font(.body.weight(.medium))
                                Text(line.said).font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 14).fill(line.mine ? Color.accentColor.opacity(0.16) : Palette.ember.opacity(0.18)))
                            if !line.mine { Spacer(minLength: 40) }
                        }
                    }
                    if listener.listening { Text(listener.heard.isEmpty ? "Listening…" : listener.heard).foregroundStyle(.secondary) }
                    if let problem = listener.problem { Text(problem).font(.footnote).foregroundStyle(Palette.warn) }
                }
            }
            HStack(spacing: 12) {
                talkButton(mine: true)
                talkButton(mine: false)
            }
            .frame(height: 130)
        }
    }

    private func talkButton(mine: Bool) -> some View {
        let language = mine ? self.mine : to
        let active = listener.listening && speakingMine == mine
        return VStack(spacing: 6) {
            Image(systemName: active ? "waveform" : "mic.fill").font(.system(size: 28, weight: .semibold))
            Text(PhoneLanguages.name(language)).font(.headline)
            Text(mine ? "You" : "Them").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 22).fill((mine ? Color.accentColor : Palette.ember).opacity(active ? 0.32 : 0.14)))
        .rotationEffect(.degrees(mine ? 0 : 180), anchor: .center)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !listener.listening else { return }
                    speakingMine = mine
                    Haptics.tap()
                    listener.start(language: language)
                }
                .onEnded { _ in
                    Task {
                        let said = await listener.stop()
                        guard !said.isEmpty else { return }
                        let target = mine ? to : self.mine
                        let result = (try? await translator.translate(said, from: language, to: target)) ?? ""
                        talk.append((mine, said, result))
                        translator.record(said, result, from: language, to: target)
                        translator.speak(result, language: target)
                    }
                }
        )
    }

    // MARK: Photo

    private var photoTab: some View {
        VStack(spacing: 12) {
            PhotosPicker(selection: $photo, matching: .images) {
                Label(photoImage == nil ? "Pick a photo of a sign, menu or page" : "Pick another photo", systemImage: "text.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            if busy { ProgressView("Reading and translating…") }
            if let photoImage {
                Image(uiImage: photoImage).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            if !photoLines.isEmpty {
                Card(title: "Translated") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(photoLines.enumerated()), id: \.offset) { _, pair in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pair.1).font(.body.weight(.medium)).textSelection(.enabled)
                                Text(pair.0).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            UIPasteboard.general.string = photoLines.map(\.1).joined(separator: "\n")
                            Haptics.success()
                        } label: { Label("Copy all", systemImage: "doc.on.doc") }
                    }
                }
            }
        }
    }

    private func readPhoto(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
              let cg = image.cgImage else { return }
        photoImage = image
        busy = true
        defer { busy = false }
        do {
            let lines = try await Task.detached(priority: .userInitiated) { try PhoneTranslator.read(cg) }.value
            guard !lines.isEmpty else { problem = "No text found in that photo."; photoLines = []; return }
            let translated = try await translator.translate(lines, from: from == "auto" ? nil : from, to: to)
            photoLines = Array(zip(lines, translated))
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Saved

    private var savedTab: some View {
        let saved = translator.history.filter(\.saved)
        return VStack(spacing: 12) {
            if !saved.isEmpty {
                let entry = saved[card % saved.count]
                VStack(spacing: 10) {
                    Text("Flashcards").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(entry.source).font(.display(22)).multilineTextAlignment(.center)
                    if revealed {
                        Text(entry.result).font(.title3).multilineTextAlignment(.center)
                        if let latin = PhoneLanguages.romanized(entry.result) { Text(latin).font(.footnote).foregroundStyle(.secondary) }
                    }
                    HStack {
                        Button(revealed ? "Hear it" : "Show") {
                            if revealed { translator.speak(entry.result, language: entry.to) } else { revealed = true }
                        }
                        Button("Next") { card += 1; revealed = false }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .glassCard(20)
            }
            Card(title: "Saved", trailing: "\(saved.count)") {
                if saved.isEmpty { Text("Tap the star on a translation to keep it here.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(saved) { row($0) }
            }
            Card(title: "Recent") {
                ForEach(translator.history.filter { !$0.saved }.prefix(30)) { row($0) }
            }
        }
    }

    private func row(_ entry: PhoneTranslation) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.result).font(.body.weight(.medium))
                Text(entry.source).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Button { translator.speak(entry.result, language: entry.to) } label: { Image(systemName: "speaker.wave.2") }
            Button { translator.toggleSaved(entry) } label: { Image(systemName: entry.saved ? "star.fill" : "star") }
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }
}
