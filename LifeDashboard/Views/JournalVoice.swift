import SwiftUI
import AVFoundation
import Speech

// MARK: - Voice notes

/// Voice notes for the Journal, like Voice Memos: press record, talk, press stop. The recording is
/// kept on this Mac only (~/Library/Application Support/LifeDashboard/voice-notes/<day>/, never synced),
/// and is turned into text on this Mac (Apple's on-device speech; if this Mac has no on-device speech
/// for your language it simply isn't transcribed, nothing goes to Apple's servers). The text can be
/// added to that day's Journal notes by itself. Refuses to record while Tap In is Away.
@MainActor
final class VoiceNotes: NSObject, ObservableObject {
    static let shared = VoiceNotes()

    /// One recording: the sound file and, once heard, its text beside it (same name, .txt).
    struct Memo: Identifiable, Equatable {
        var id: String { url.path }
        var url: URL
        var recorded: Date
        var duration: TimeInterval
        var transcript: String?
    }

    @Published private(set) var memos: [Memo] = []
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: TimeInterval = 0
    /// How loud the mic is right now, 0 to 1, for the little meter.
    @Published private(set) var level: Double = 0
    @Published private(set) var playingID: String? = nil
    @Published private(set) var transcribing: Set<String> = []
    @Published var problem: String? = nil

    /// Show the Voice notes panel in the Journal. Switch: Settings, General, Journal.
    @Published var isOn: Bool {
        didSet { UserDefaults.standard.set(isOn, forKey: "journal.voice") }
    }
    /// Turn each recording into text on this Mac.
    @Published var transcribe: Bool {
        didSet { UserDefaults.standard.set(transcribe, forKey: "journal.voiceTranscribe") }
    }
    /// Add that text to the day's Journal notes as soon as it's ready.
    @Published var addToNotes: Bool {
        didSet { UserDefaults.standard.set(addToNotes, forKey: "journal.voiceToNotes") }
    }

    /// Longest single recording, so a forgotten one doesn't run all night.
    static let maxLength: TimeInterval = 15 * 60

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private var recordingDay = Date()
    /// Kept while a recording is being heard, so the work isn't let go halfway.
    private var recognizer: SFSpeechRecognizer?
    private var hearing: [String: SFSpeechRecognitionTask] = [:]
    private var shownDay = Date()

    private override init() {
        let defaults = UserDefaults.standard
        isOn = defaults.object(forKey: "journal.voice") as? Bool ?? true
        transcribe = defaults.object(forKey: "journal.voiceTranscribe") as? Bool ?? true
        addToNotes = defaults.object(forKey: "journal.voiceToNotes") as? Bool ?? true
        super.init()
    }

    // MARK: Files

    private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LifeDashboard/voice-notes", isDirectory: true)
    }

    private static func folder(for day: Date) -> URL {
        root.appendingPathComponent(Day.key(day), isDirectory: true)
    }

    private static let fileName: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH-mm-ss"
        return f
    }()

    /// Reads the recordings for a day (the Journal calls this whenever its date changes).
    func load(_ day: Date) {
        shownDay = day
        let folder = Self.folder(for: day)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        memos = files
            .filter { $0.pathExtension == "m4a" }
            .map { url in
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? day
                let length = (try? AVAudioPlayer(contentsOf: url).duration) ?? 0
                let text = try? String(contentsOf: url.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)
                return Memo(url: url, recorded: created, duration: length, transcript: text)
            }
            .sorted { $0.recorded < $1.recorded }
    }

    // MARK: Recording

    func toggleRecording() {
        isRecording ? stop() : start()
    }

    func start() {
        guard !isRecording else { return }
        problem = nil
        guard TapIn.shared.state == .home else {
            problem = "Voice notes are off while Tap In is Away."
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            Task { @MainActor in
                guard allowed else {
                    VoiceNotes.shared.problem = "Microphone access is off. Allow Life Dashboard in System Settings, Privacy & Security, Microphone."
                    return
                }
                VoiceNotes.shared.begin()
            }
        }
    }

    private func begin() {
        guard !isRecording else { return }
        let day = Date()
        let folder = Self.folder(for: day)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let url = folder.appendingPathComponent(Self.fileName.string(from: day)).appendingPathExtension("m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: Self.maxLength) else {
                problem = "The microphone couldn't start recording."
                return
            }
            stopPlaying()
            self.recorder = recorder
            recordingDay = day
            isRecording = true
            elapsed = 0
            level = 0
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                Task { @MainActor in VoiceNotes.shared.tick() }
            }
        } catch {
            problem = "Couldn't start recording: \(error.localizedDescription)"
        }
    }

    private func tick() {
        guard let recorder else { return }
        if !recorder.isRecording {
            // It reached the 15 minute limit by itself.
            stop()
            return
        }
        recorder.updateMeters()
        let power = Double(recorder.averagePower(forChannel: 0))
        level = max(0, min(1, (power + 50) / 50))
        elapsed = recorder.currentTime
    }

    func stop() {
        guard let recorder else { return }
        let length = recorder.currentTime
        recorder.stop()
        ticker?.invalidate()
        ticker = nil
        self.recorder = nil
        isRecording = false
        level = 0
        let url = recorder.url
        // Very short taps are almost always by accident.
        if length < 0.6 {
            try? FileManager.default.removeItem(at: url)
            return
        }
        if Day.isSameDay(recordingDay, shownDay) { load(shownDay) }
        if transcribe { heard(url, day: recordingDay) }
    }

    // MARK: Text

    /// Turns a recording into text on this Mac, then saves it beside the recording.
    func heard(_ url: URL, day: Date) {
        let id = url.path
        guard !transcribing.contains(id) else { return }
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                let notes = VoiceNotes.shared
                guard status == .authorized else {
                    notes.problem = "Speech recognition is off, so voice notes aren't turned into text. Allow it in System Settings, Privacy & Security, Speech Recognition."
                    return
                }
                if notes.recognizer == nil {
                    notes.recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-AU"))
                }
                guard let recognizer = notes.recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
                    notes.problem = "This Mac has no on-device speech for your language, so the note is kept as audio only."
                    return
                }
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.requiresOnDeviceRecognition = true
                request.addsPunctuation = true
                request.shouldReportPartialResults = false
                notes.transcribing.insert(id)
                notes.hearing[id] = recognizer.recognitionTask(with: request) { result, error in
                    let text = result?.bestTranscription.formattedString
                    let finished = result?.isFinal ?? false
                    guard finished || error != nil else { return }
                    Task { @MainActor in
                        VoiceNotes.shared.finishedHearing(url, day: day, text: text)
                    }
                }
            }
        }
    }

    private func finishedHearing(_ url: URL, day: Date, text: String?) {
        guard transcribing.contains(url.path) else { return }
        transcribing.remove(url.path)
        hearing[url.path] = nil
        let words = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // A blank file still marks it as heard, so it isn't tried again.
        let textURL = url.deletingPathExtension().appendingPathExtension("txt")
        try? words.write(to: textURL, atomically: true, encoding: .utf8)
        if let index = memos.firstIndex(where: { $0.url == url }) {
            memos[index].transcript = words
        }
        if addToNotes, !words.isEmpty { addToJournal(words, recorded: recordedDate(url) ?? day, day: day) }
    }

    /// Adds a note's text to the end of that day's Journal notes, with the time it was said.
    func addToJournal(_ words: String, recorded: Date, day: Date) {
        let line = "🎙 \(recorded.formatted(date: .omitted, time: .shortened)): \(words)"
        AppStore.shared.updateLog(day) { log in
            guard !log.note.contains(words) else { return }
            log.note = log.note.isEmpty ? line : log.note + "\n\n" + line
        }
    }

    private func recordedDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
    }

    // MARK: Playing

    func togglePlay(_ memo: Memo) {
        if playingID == memo.id {
            stopPlaying()
            return
        }
        stopPlaying()
        guard !isRecording else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: memo.url)
            player.delegate = self
            player.play()
            self.player = player
            playingID = memo.id
        } catch {
            problem = "Couldn't play that note."
        }
    }

    func stopPlaying() {
        player?.stop()
        player = nil
        playingID = nil
    }

    func showInFinder(_ memo: Memo) {
        NSWorkspace.shared.activateFileViewerSelecting([memo.url])
    }

    /// Moves a note (and its text) to the Trash, so it can still be put back from there.
    func trash(_ memo: Memo) {
        if playingID == memo.id { stopPlaying() }
        let text = memo.url.deletingPathExtension().appendingPathExtension("txt")
        var items = [memo.url]
        if FileManager.default.fileExists(atPath: text.path) { items.append(text) }
        NSWorkspace.shared.recycle(items) { _, _ in
            Task { @MainActor in VoiceNotes.shared.load(VoiceNotes.shared.shownDay) }
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

extension VoiceNotes: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            VoiceNotes.shared.player = nil
            VoiceNotes.shared.playingID = nil
        }
    }
}

// MARK: - Panel

/// The Voice notes panel under Notes in the Journal.
struct JournalVoicePanel: View {
    var date: Date
    @ObservedObject private var notes = VoiceNotes.shared

    private var isToday: Bool { Day.isSameDay(date, Date()) }

    var body: some View {
        Panel("Voice notes") {
            if isToday {
                recordButton
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if notes.isRecording {
                    recordingRow
                }
                if let problem = notes.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if notes.memos.isEmpty && !notes.isRecording {
                    EmptyHint(symbol: "waveform",
                              title: isToday ? "Say it instead" : "No voice notes this day",
                              message: isToday
                                ? "Press Record and talk. It's kept on this Mac\(notes.transcribe ? ", turned into text here" : "")\(notes.transcribe && notes.addToNotes ? " and added to your notes" : "")."
                                : "Voice notes you record on a day show up here.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(notes.memos) { memo in
                            memoRow(memo)
                        }
                    }
                }
            }
        }
        .onAppear { notes.load(date) }
        .onChange(of: Day.key(date)) { _, _ in notes.load(date) }
    }

    private var recordButton: some View {
        Button {
            notes.toggleRecording()
        } label: {
            Label(notes.isRecording ? "Stop" : "Record",
                  systemImage: notes.isRecording ? "stop.circle.fill" : "record.circle")
        }
        .tint(notes.isRecording ? Theme.warn : nil)
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .help(notes.isRecording ? "Stop and save this voice note" : "Record a voice note into today's Journal")
    }

    private var recordingRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Theme.warn)
                .frame(width: 10, height: 10)
            Text(VoiceNotes.clock(notes.elapsed))
                .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
            LevelMeter(level: notes.level)
                .frame(height: 18)
            Text("Recording")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.warn.opacity(0.10))
        )
    }

    private func memoRow(_ memo: VoiceNotes.Memo) -> some View {
        let playing = notes.playingID == memo.id
        return HStack(alignment: .top, spacing: 10) {
            Button {
                notes.togglePlay(memo)
            } label: {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.ember)
            }
            .buttonStyle(.plain)
            .help(playing ? "Stop" : "Play")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(memo.recorded.formatted(date: .omitted, time: .shortened))
                        .font(.callout.weight(.medium))
                    Text(VoiceNotes.clock(memo.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if notes.transcribing.contains(memo.id) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Turning it into text…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let text = memo.transcript, !text.isEmpty {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if memo.transcript != nil {
                    Text("No words heard.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
            Menu {
                if let text = memo.transcript, !text.isEmpty {
                    Button("Add to notes") {
                        notes.addToJournal(text, recorded: memo.recorded, day: date)
                    }
                    Button("Copy text") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
                if memo.transcript == nil || memo.transcript?.isEmpty == true {
                    Button("Turn into text") {
                        notes.heard(memo.url, day: date)
                    }
                }
                Button("Show in Finder") { notes.showInFinder(memo) }
                Divider()
                Button("Move to Trash") { notes.trash(memo) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(playing ? Theme.ember.opacity(0.10) : Color.primary.opacity(0.04))
        )
    }
}

/// A row of small bars that rise with the microphone's level.
private struct LevelMeter: View {
    var level: Double

    var body: some View {
        GeometryReader { geo in
            let count = 24
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<count, id: \.self) { i in
                    let lit = Double(i) / Double(count) < level
                    Capsule()
                        .fill(lit ? Theme.warn : Theme.track)
                        .frame(height: max(3, geo.size.height * (lit ? 0.35 + 0.65 * level : 0.25)))
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.1), value: level)
        }
    }
}
