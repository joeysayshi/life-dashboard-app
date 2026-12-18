import SwiftUI
import UniformTypeIdentifiers

/// Translate (sidebar, Connected): offline translation for text, conversations, photos and the
/// screen, whole documents, a phrasebook with flashcards, and the downloaded languages.
struct TranslateView: View {
    var body: some View {
        if #available(macOS 15, *) {
            TranslateScreen()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    PageHeader("Translate", subtitle: "Offline translation needs macOS 15 or later.")
                }
                .padding(Theme.pagePadding)
            }
            .pageBackground()
        }
    }
}

@available(macOS 15, *)
private struct TranslateScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case text, talk, photo, document, phrasebook, languages
        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: return "Text"
            case .talk: return "Conversation"
            case .photo: return "Photo & Screen"
            case .document: return "Documents"
            case .phrasebook: return "Phrasebook"
            case .languages: return "Languages"
            }
        }
        var symbol: String {
            switch self {
            case .text: return "character.bubble"
            case .talk: return "person.2.wave.2"
            case .photo: return "text.viewfinder"
            case .document: return "doc.text"
            case .phrasebook: return "star"
            case .languages: return "arrow.down.circle"
            }
        }
    }

    @ObservedObject private var translator = Translator.shared
    @AppStorage("translate.tab") private var tab: Tab = .text
    @AppStorage("translate.from") private var from = "auto"
    @AppStorage("translate.to") private var to = "ja"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                PageHeader("Translate", subtitle: "On this Mac, offline once a language is downloaded. Nothing you translate leaves the Mac.") {
                    languageBar
                }
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch tab {
                case .text: TextTab(from: $from, to: $to)
                case .talk: TalkTab(from: $from, to: $to)
                case .photo: PhotoTab(from: $from, to: $to)
                case .document: DocumentTab(from: $from, to: $to)
                case .phrasebook: PhrasebookTab()
                case .languages: LanguagesTab(to: $to)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1040, alignment: .topLeading)
        }
        .pageBackground()
        .task { await translator.loadLanguages(target: to) }
    }

    private var languageBar: some View {
        HStack(spacing: 8) {
            languagePicker($from, auto: true)
            Button {
                guard from != "auto" else { return }
                let old = from
                from = to
                to = old
                Haptic.tap()
            } label: { Image(systemName: "arrow.left.arrow.right") }
                .buttonStyle(.borderless)
                .disabled(from == "auto")
                .help("Swap languages")
            languagePicker($to, auto: false)
        }
    }

    private func languagePicker(_ value: Binding<String>, auto: Bool) -> some View {
        Picker("", selection: value) {
            if auto { Text("Detect language").tag("auto") }
            ForEach(choices, id: \.self) { code in
                Text(TranslateLanguages.name(code) + (translator.installed.contains(code) ? "" : " ↓")).tag(code)
            }
        }
        .labelsHidden()
        .frame(width: 170)
    }

    private var choices: [String] {
        let list = translator.supported.isEmpty
            ? ["en", "ja", "es", "fr", "de", "it", "zh-Hans", "zh-Hant", "ko", "pt", "ru", "ar", "hi", "id", "th", "vi", "tr", "nl", "pl", "uk"]
            : translator.supported
        var all = list
        for code in [from, to] where code != "auto" && !all.contains(code) { all.append(code) }
        return all
    }
}

// MARK: - Text

@available(macOS 15, *)
private struct TextTab: View {
    @Binding var from: String
    @Binding var to: String
    @ObservedObject private var translator = Translator.shared
    @State private var input = ""
    @State private var output = ""
    @State private var detected: String?
    @State private var busy = false
    @State private var problem: String?
    @State private var explanation: String?
    @State private var explaining = false
    @State private var pending: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(alignment: .top, spacing: Theme.gap) {
                Panel(from == "auto" ? (detected.map { "\(TranslateLanguages.name($0)) (detected)" } ?? "Detect language") : TranslateLanguages.name(from), trailing: {
                    HStack(spacing: 10) {
                        Button { paste() } label: { Image(systemName: "doc.on.clipboard") }.help("Translate what's copied")
                        Button { if !input.isEmpty { translator.speak(input, language: detected ?? from) } } label: { Image(systemName: "speaker.wave.2") }.help("Read it out")
                        Button { input = ""; output = ""; explanation = nil } label: { Image(systemName: "xmark.circle") }.help("Clear")
                    }
                    .buttonStyle(.borderless)
                }) {
                    TextEditor(text: $input)
                        .font(.title3)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 180)
                    Text("\(input.count) characters").font(.caption).foregroundStyle(.tertiary)
                }
                Panel(TranslateLanguages.name(to), trailing: {
                    HStack(spacing: 10) {
                        Button { copy(output) } label: { Image(systemName: "doc.on.doc") }.help("Copy")
                        Button { translator.speak(output, language: to) } label: { Image(systemName: "speaker.wave.2") }.help("Read it out")
                        Button { translator.speak(output, language: to, slow: true) } label: { Image(systemName: "tortoise") }.help("Read it out slowly")
                        Button { save() } label: { Image(systemName: "star") }.help("Add to the phrasebook")
                    }
                    .buttonStyle(.borderless)
                    .disabled(output.isEmpty)
                }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if busy && output.isEmpty { ProgressView().controlSize(.small) }
                            Text(output.isEmpty ? " " : output)
                                .font(.title3)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let latin = TranslateLanguages.romanized(output) {
                                Text(latin).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                    .frame(minHeight: 180)
                }
            }
            if let problem { Text(problem).foregroundStyle(Theme.warn) }
            HStack(spacing: 12) {
                Button {
                    Task { await explain() }
                } label: {
                    Label(explaining ? "Asking Joey…" : "Explain, alternatives and formal/casual", systemImage: "sparkles")
                }
                .disabled(output.isEmpty || explaining)
                .help("Uses Joey's AI online (only when you press it)")
                Text("Online, only when pressed").font(.caption).foregroundStyle(.tertiary)
            }
            if let explanation {
                Surface { Text(explanation).textSelection(.enabled) }
            }
            if let definition = TranslateLanguages.definition(input), !definition.isEmpty {
                Panel("Dictionary") {
                    Text(definition).font(.callout).textSelection(.enabled).lineLimit(8)
                }
            }
        }
        .onChange(of: input) { _, _ in schedule() }
        .onChange(of: to) { _, _ in schedule(now: true) }
        .onChange(of: from) { _, _ in schedule(now: true) }
    }

    /// Translates as you type, a moment after you stop.
    private func schedule(now: Bool = false) {
        pending?.cancel()
        explanation = nil
        let text = input
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { output = ""; detected = nil; return }
        pending = Task {
            if !now { try? await Task.sleep(nanoseconds: 450_000_000) }
            guard !Task.isCancelled else { return }
            busy = true
            problem = nil
            detected = from == "auto" ? TranslateLanguages.detect(text) : nil
            do {
                let result = try await translator.translate(text, from: from == "auto" ? nil : from, to: to)
                guard !Task.isCancelled else { return }
                output = result
                translator.record(text, result, from: detected ?? from, to: to)
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }

    private func paste() {
        if let text = NSPasteboard.general.string(forType: .string) { input = text }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Haptic.tap()
    }

    private func save() {
        if let entry = translator.history.first(where: { $0.source == input && $0.result == output }) {
            if !entry.saved { translator.toggleSaved(entry) }
        } else {
            translator.toggleSaved(TranslationEntry(source: input, result: output, from: detected ?? from, to: to))
        }
        Haptic.done()
    }

    private func explain() async {
        explaining = true
        defer { explaining = false }
        let system = "You're a friendly language teacher. Plain sentences, no markdown, under 160 words."
        let prompt = """
        "\(input)" was translated into \(TranslateLanguages.name(to)) as "\(output)". Say if it's natural, give a more casual \
        and a more formal way to say it, one other common alternative, and any cultural note worth knowing.
        """
        do {
            let response = try await ClaudeAPI.send(model: AppStore.shared.data.settings.assistantModel, system: system,
                                                     messages: [["role": "user", "content": prompt]], tools: [], maxTokens: 500)
            explanation = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
        } catch {
            explanation = error.localizedDescription
        }
    }
}

// MARK: - Conversation

@available(macOS 15, *)
private struct TalkTab: View {
    @Binding var from: String
    @Binding var to: String
    @ObservedObject private var translator = Translator.shared
    @StateObject private var listener = TranslateListener()
    @State private var lines: [(mine: Bool, said: String, translated: String)] = []
    @State private var speaking: Bool?
    @AppStorage("translate.readAloud") private var readAloud = true

    private var mine: String { from == "auto" ? "en" : from }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Panel("Conversation", trailing: {
                HStack {
                    Toggle("Read translations aloud", isOn: $readAloud).toggleStyle(.switch).controlSize(.small)
                    if !lines.isEmpty { Button("Clear") { lines = [] }.buttonStyle(.borderless) }
                }
            }) {
                VStack(spacing: 10) {
                    if lines.isEmpty {
                        Text("Hold your button and speak; let go and it's translated and read out for the other person. They hold theirs to answer.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack {
                            if line.mine { Spacer(minLength: 80) }
                            VStack(alignment: line.mine ? .trailing : .leading, spacing: 4) {
                                Text(line.translated).font(.title3).textSelection(.enabled)
                                Text(line.said).font(.callout).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(line.mine ? Theme.accent.opacity(0.16) : Theme.ember.opacity(0.16)))
                            if !line.mine { Spacer(minLength: 80) }
                        }
                    }
                    if listener.listening {
                        Text(listener.heard.isEmpty ? "Listening…" : listener.heard).foregroundStyle(.secondary)
                    }
                    if let problem = listener.problem { Text(problem).foregroundStyle(Theme.warn) }
                }
            }
            HStack(spacing: Theme.gap) {
                talkButton(mine: true)
                talkButton(mine: false)
            }
        }
    }

    private func talkButton(mine: Bool) -> some View {
        let language = mine ? self.mine : to
        let active = listener.listening && speaking == mine
        return VStack(spacing: 8) {
            Image(systemName: active ? "waveform" : "mic.fill")
                .font(.system(size: 30, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: active)
            Text(mine ? "You · \(TranslateLanguages.name(language))" : "Them · \(TranslateLanguages.name(language))")
                .font(.headline)
            Text("Hold to talk").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill((mine ? Theme.accent : Theme.ember).opacity(active ? 0.3 : 0.12)))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !listener.listening else { return }
                    speaking = mine
                    translator.stopSpeaking()
                    listener.start(language: language)
                }
                .onEnded { _ in
                    Task {
                        let said = await listener.stop()
                        guard !said.isEmpty else { return }
                        let target = mine ? to : self.mine
                        let result = (try? await translator.translate(said, from: language, to: target)) ?? ""
                        lines.append((mine, said, result))
                        translator.record(said, result, from: language, to: target)
                        if readAloud { translator.speak(result, language: target) }
                    }
                }
        )
    }
}

// MARK: - Photo & Screen

@available(macOS 15, *)
private struct PhotoTab: View {
    @Binding var from: String
    @Binding var to: String
    @ObservedObject private var translator = Translator.shared
    @State private var image: CGImage?
    @State private var found: [Translator.SeenText] = []
    @State private var busy = false
    @State private var problem: String?
    @State private var overlay = true
    @State private var dropping = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(spacing: 10) {
                Button { choose() } label: { Label("Choose a picture…", systemImage: "photo") }
                Button { pasteImage() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                Button { Task { await screen() } } label: { Label("Translate my screen", systemImage: "macwindow") }
                    .help("The window behind Life Dashboard")
                Spacer()
                if image != nil {
                    Toggle("Show translations on the picture", isOn: $overlay).toggleStyle(.switch).controlSize(.small)
                    Button("Copy all") { copyAll() }
                }
            }
            if busy { ProgressView("Reading and translating…").controlSize(.small) }
            if let problem { Text(problem).foregroundStyle(Theme.warn) }
            if let image {
                GeometryReader { geo in
                    let size = fit(CGSize(width: image.width, height: image.height), in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                        if overlay {
                            ForEach(found) { item in
                                let rect = CGRect(x: item.box.minX * size.width, y: (1 - item.box.maxY) * size.height,
                                                  width: item.box.width * size.width, height: item.box.height * size.height)
                                Text(item.translated.isEmpty ? item.text : item.translated)
                                    .font(.system(size: max(9, rect.height * 0.72), weight: .medium))
                                    .minimumScaleFactor(0.4)
                                    .lineLimit(1)
                                    .foregroundStyle(.black)
                                    .frame(width: max(rect.width, 20), height: max(rect.height, 12), alignment: .leading)
                                    .background(Color.white.opacity(0.88))
                                    .offset(x: rect.minX, y: rect.minY)
                                    .help(item.text)
                            }
                        }
                    }
                    .frame(width: size.width, height: size.height)
                }
                .frame(height: 460)
                Panel("Line by line") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(found) { item in
                            HStack(alignment: .top) {
                                Text(item.text).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                                Text(item.translated).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "text.viewfinder").font(.system(size: 34)).foregroundStyle(.secondary)
                    Text("Drop a photo, a screenshot or a menu here, paste one, or translate the window you're looking at.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 260)
                .background(RoundedRectangle(cornerRadius: 16).strokeBorder(dropping ? Theme.accent : Theme.track, style: StrokeStyle(lineWidth: 2, dash: [7, 5])))
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { providers in
            guard let provider = providers.first, provider.canLoadObject(ofClass: NSImage.self) else { return false }
            _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                guard let picture = object as? NSImage, let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                Task { @MainActor in await run(cg) }
            }
            return true
        }
        .onChange(of: to) { _, _ in if let image { Task { await run(image) } } }
    }

    private func fit(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func run(_ picture: CGImage) async {
        image = picture
        busy = true
        problem = nil
        defer { busy = false }
        do {
            var seen = try await Task.detached(priority: .userInitiated) { try Translator.read(picture) }.value
            if seen.isEmpty { problem = "No text found in that picture."; found = []; return }
            let translated = try await translator.translate(seen.map(\.text), from: from == "auto" ? nil : from, to: to)
            for index in seen.indices where index < translated.count { seen[index].translated = translated[index] }
            found = seen
        } catch {
            problem = error.localizedDescription
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url, let picture = NSImage(contentsOf: url),
           let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            Task { await run(cg) }
        }
    }

    private func pasteImage() {
        guard let picture = NSImage(pasteboard: .general), let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            problem = "There's no picture on the clipboard."
            return
        }
        Task { await run(cg) }
    }

    /// The window behind Life Dashboard, read and translated.
    private func screen() async {
        guard let app = MacAX.appBehindUs() else { problem = "There's no window to read."; return }
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        guard let number = windows.first(where: {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0
        })?[kCGWindowNumber as String] as? Int else { problem = "There's no window to read."; return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("translate-screen.png")
        let result = await Shell.run("/usr/sbin/screencapture", ["-x", "-o", "-l\(number)", file.path])
        defer { try? FileManager.default.removeItem(at: file) }
        guard result.ok, let picture = NSImage(contentsOf: file), let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            problem = "Couldn't capture the window. Life Dashboard needs Screen Recording (System Settings, Privacy & Security)."
            return
        }
        await run(cg)
    }

    private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(found.map(\.translated).joined(separator: "\n"), forType: .string)
        Haptic.tap()
    }
}

// MARK: - Documents

@available(macOS 15, *)
private struct DocumentTab: View {
    @Binding var from: String
    @Binding var to: String
    @ObservedObject private var translator = Translator.shared
    @State private var name = ""
    @State private var original: [String] = []
    @State private var translated: [String] = []
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack {
                Button { choose() } label: { Label("Choose a document…", systemImage: "doc") }
                Text("Text, Markdown, Word, RTF, web pages or PDF").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !translated.isEmpty {
                    Button { save() } label: { Label("Save translation…", systemImage: "square.and.arrow.down") }
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(translated.joined(separator: "\n\n"), forType: .string)
                    }
                }
            }
            if busy { ProgressView("Translating \(name)…").controlSize(.small) }
            if let problem { Text(problem).foregroundStyle(Theme.warn) }
            if !translated.isEmpty {
                Panel("\(name) · side by side") {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(zip(original, translated).enumerated()), id: \.offset) { _, pair in
                            HStack(alignment: .top, spacing: 16) {
                                Text(pair.0).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                                Text(pair.1).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text, .rtf, .pdf, .html, UTType(filenameExtension: "md") ?? .plainText,
                                     UTType(filenameExtension: "docx") ?? .data, UTType(filenameExtension: "doc") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        name = url.lastPathComponent
        Task {
            busy = true
            problem = nil
            defer { busy = false }
            do {
                let text = try Translator.text(of: url)
                let pieces = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard !pieces.isEmpty else { problem = "That document has no text."; return }
                original = pieces
                translated = try await translator.translate(pieces, from: from == "auto" ? nil : from, to: to)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (name as NSString).deletingPathExtension + " (\(TranslateLanguages.name(to))).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? translated.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - Phrasebook

@available(macOS 15, *)
private struct PhrasebookTab: View {
    @ObservedObject private var translator = Translator.shared
    @State private var search = ""
    @State private var showHistory = false
    @State private var practising = false
    @State private var card = 0
    @State private var revealed = false

    private var saved: [TranslationEntry] { translator.history.filter(\.saved) }

    private var shown: [TranslationEntry] {
        let list = showHistory ? translator.history : saved
        guard !search.isEmpty else { return list }
        return list.filter { $0.source.localizedCaseInsensitiveContains(search) || $0.result.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack {
                Picker("", selection: $showHistory) {
                    Text("Phrasebook (\(saved.count))").tag(false)
                    Text("History").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Spacer()
                if !saved.isEmpty {
                    Button { practising.toggle(); card = 0; revealed = false } label: {
                        Label(practising ? "Done practising" : "Practise with flashcards", systemImage: "rectangle.on.rectangle.angled")
                    }
                }
                if showHistory { Button("Clear history") { translator.clearHistory() } }
            }
            if practising, !saved.isEmpty {
                let entry = saved[card % saved.count]
                VStack(spacing: 14) {
                    Text(entry.source).font(.display(26)).multilineTextAlignment(.center)
                    if revealed {
                        Text(entry.result).font(.title2).multilineTextAlignment(.center)
                        if let latin = TranslateLanguages.romanized(entry.result) { Text(latin).foregroundStyle(.secondary) }
                    }
                    HStack {
                        Button(revealed ? "Hear it" : "Show") {
                            if revealed { translator.speak(entry.result, language: entry.to) } else { revealed = true }
                        }
                        Button("Next") { card += 1; revealed = false }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                    }
                    Text("\(card % saved.count + 1) of \(saved.count)").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(30)
                .cardBackground()
            }
            if shown.isEmpty {
                Text(showHistory ? "Nothing translated yet." : "Star translations to keep them here, grouped by language, ready to say out loud or practise.")
                    .foregroundStyle(.secondary)
            }
            ForEach(shown) { entry in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.result).font(.body.weight(.medium)).textSelection(.enabled)
                        Text(entry.source).font(.callout).foregroundStyle(.secondary)
                        Text("\(TranslateLanguages.name(entry.from)) → \(TranslateLanguages.name(entry.to))").font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button { translator.speak(entry.result, language: entry.to) } label: { Image(systemName: "speaker.wave.2") }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.result, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                    Button { translator.toggleSaved(entry) } label: { Image(systemName: entry.saved ? "star.fill" : "star") }
                    Button { translator.remove(entry) } label: { Image(systemName: "trash") }
                }
                .buttonStyle(.borderless)
                .padding(12)
                .cardBackground()
            }
        }
    }
}

// MARK: - Languages

@available(macOS 15, *)
private struct LanguagesTab: View {
    @Binding var to: String
    @ObservedObject private var translator = Translator.shared
    @State private var working: String?
    @State private var problem: String?

    var body: some View {
        Panel("Languages for translating into \(TranslateLanguages.name(to))") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Downloaded languages translate with no internet at all. Download the ones you'll need before a trip.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let problem { Text(problem).foregroundStyle(Theme.warn) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) {
                    ForEach(translator.supported.filter { $0 != to }, id: \.self) { code in
                        HStack {
                            Text(TranslateLanguages.name(code))
                            Spacer()
                            if translator.installed.contains(code) {
                                Label("Offline", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good).font(.caption)
                            } else if working == code {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Download") {
                                    working = code
                                    Task {
                                        do { try await translator.download(code, target: to) } catch { problem = error.localizedDescription }
                                        working = nil
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                    }
                }
                Button("Check again") { Task { await translator.loadLanguages(target: to) } }.buttonStyle(.borderless)
            }
        }
        .task(id: to) { await translator.loadLanguages(target: to) }
    }
}
