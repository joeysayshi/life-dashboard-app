import SwiftUI
import UniformTypeIdentifiers

/// Wingman (sidebar, Connected): reply ideas from a chat screenshot, openers and pick-up lines,
/// polishing your own draft, profile bios, a wingman to ask, and your texting style.
struct WingmanView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case reply, openers, polish, bio, ask, style
        var id: String { rawValue }
        var title: String {
            switch self {
            case .reply: return "Reply"
            case .openers: return "Openers"
            case .polish: return "Polish"
            case .bio: return "My bio"
            case .ask: return "Ask"
            case .style: return "My style"
            }
        }
        var symbol: String {
            switch self {
            case .reply: return "bubble.left.and.text.bubble.right"
            case .openers: return "hand.wave"
            case .polish: return "wand.and.stars"
            case .bio: return "person.text.rectangle"
            case .ask: return "questionmark.bubble"
            case .style: return "signature"
            }
        }
    }

    @ObservedObject private var wingman = Wingman.shared
    @AppStorage("wingman.tab") private var tab: Tab = .reply
    @AppStorage("wingman.mode") private var mode: WingmanMode = .dating
    @AppStorage("wingman.tones") private var tonesRaw = "smooth,funny,flirty"

    @State private var screenshot: Data?
    @State private var bioImage: Data?
    @State private var chatText = ""
    @State private var bio = ""
    @State private var note = ""
    @State private var person = ""
    @State private var moment = ""
    @State private var mood = ""
    @State private var pickup = false
    @State private var draft = ""
    @State private var about = ""
    @State private var platform = "Hinge"
    @State private var samples = ""
    @State private var question = ""
    @State private var askImage: Data?

    @State private var result: WingmanRead?
    @State private var lines: [WingmanLine] = []
    @State private var busy = false
    @State private var problem: String?
    @State private var toast: String?
    @State private var dropping = false

    private var tones: [WingmanTone] {
        tonesRaw.split(separator: ",").compactMap { WingmanTone(rawValue: String($0)) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                PageHeader("Wingman", subtitle: "What to say next: replies from a screenshot, openers, bios and advice, in your own voice.") {
                    Picker("For", selection: $mode) {
                        ForEach(WingmanMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 300)
                }
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 720)

                switch tab {
                case .reply: replyTab
                case .openers: openersTab
                case .polish: polishTab
                case .bio: bioTab
                case .ask: askTab
                case .style: styleTab
                }
                if tab != .ask && tab != .style { results }
                if !wingman.saved.isEmpty && tab != .ask { savedPanel }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 980, alignment: .topLeading)
        }
        .pageBackground()
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassBackground(Capsule())
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: tab) { _, _ in lines = []; result = nil; problem = nil }
    }

    // MARK: Tabs

    private var replyTab: some View {
        Panel("The chat") {
            VStack(alignment: .leading, spacing: 12) {
                imageWell(screenshot, prompt: "Drop or paste (⌘V) a screenshot of the chat", set: { screenshot = $0 })
                TextField("…or paste the messages here", text: $chatText, axis: .vertical)
                    .lineLimit(3...8)
                    .textFieldStyle(.roundedBorder)
                DisclosureGroup("Their bio or profile (optional)") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("What their profile says", text: $bio, axis: .vertical)
                            .lineLimit(2...5)
                            .textFieldStyle(.roundedBorder)
                        imageWell(bioImage, prompt: "Or drop a screenshot of their profile", height: 70, set: { bioImage = $0 })
                    }
                    .padding(.top, 6)
                }
                TextField("Anything to add? (e.g. \u{201C}ask them out for Friday\u{201D}, \u{201C}keep it short\u{201D})", text: $note)
                    .textFieldStyle(.roundedBorder)
                toneChips
                generateButton("Get replies", disabled: screenshot == nil && chatText.trimmingCharacters(in: .whitespaces).isEmpty) {
                    result = try await wingman.replies(screenshot: screenshot, chat: chatText, bio: bio, bioImage: bioImage,
                                                       tones: tones, mode: mode, note: note)
                    lines = result?.lines ?? []
                }
            }
        }
    }

    private var openersTab: some View {
        Panel(pickup ? "Pick-up lines" : "Openers") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $pickup) {
                    Text("Opening message").tag(false)
                    Text("Pick-up lines").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
                TextField("Who are they? (name, what you know)", text: $person).textFieldStyle(.roundedBorder)
                TextField("Their bio or profile", text: $bio, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                imageWell(bioImage, prompt: "Or drop a screenshot of their profile", height: 70, set: { bioImage = $0 })
                HStack {
                    TextField("The moment (matched on Hinge, met at a party…)", text: $moment).textFieldStyle(.roundedBorder)
                    TextField("The mood (playful, cosy, confident…)", text: $mood).textFieldStyle(.roundedBorder)
                }
                toneChips
                generateButton(pickup ? "Get pick-up lines" : "Get openers") {
                    lines = try await wingman.openers(person: person, bio: bio, bioImage: bioImage, moment: moment, mood: mood,
                                                      tones: tones, mode: mode, pickupLines: pickup)
                }
            }
        }
    }

    private var polishTab: some View {
        Panel("Polish your message") {
            VStack(alignment: .leading, spacing: 12) {
                TextField("What you want to say", text: $draft, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder)
                toneChips
                generateButton("Rewrite it", disabled: draft.trimmingCharacters(in: .whitespaces).isEmpty) {
                    lines = try await wingman.polish(draft, tones: tones, mode: mode)
                }
            }
        }
    }

    private var bioTab: some View {
        Panel("Your profile bio") {
            VStack(alignment: .leading, spacing: 12) {
                TextField("About you: what you do, love, are known for, what you're looking for", text: $about, axis: .vertical)
                    .lineLimit(3...7).textFieldStyle(.roundedBorder)
                Picker("For", selection: $platform) {
                    ForEach(["Hinge", "Tinder", "Bumble", "Wizz", "Instagram", "LinkedIn", "Other"], id: \.self) { Text($0) }
                }
                .frame(maxWidth: 260)
                toneChips
                generateButton("Write bios", disabled: about.trimmingCharacters(in: .whitespaces).isEmpty) {
                    lines = try await wingman.bios(about: about, platform: platform, tones: tones)
                }
            }
        }
    }

    private var askTab: some View {
        Panel("Ask your wingman", trailing: {
            if !wingman.chat.isEmpty { Button("New chat") { wingman.chat = [] }.buttonStyle(.borderless) }
        }) {
            VStack(alignment: .leading, spacing: 10) {
                if wingman.chat.isEmpty {
                    Text("Dating and social advice, reading a situation, confidence, what to say. Drop a screenshot in with your question if it helps.")
                        .foregroundStyle(.secondary)
                }
                ForEach(wingman.chat) { turn in
                    HStack {
                        if turn.fromMe { Spacer(minLength: 60) }
                        VStack(alignment: turn.fromMe ? .trailing : .leading, spacing: 6) {
                            if let data = turn.image, let image = NSImage(data: data) {
                                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 160)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            if !turn.text.isEmpty {
                                Text(turn.text)
                                    .textSelection(.enabled)
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(turn.fromMe ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.06)))
                            }
                        }
                        if !turn.fromMe { Spacer(minLength: 60) }
                    }
                }
                if wingman.chatBusy { ProgressView().controlSize(.small) }
                if let problem = wingman.chatProblem { Text(problem).font(.caption).foregroundStyle(Theme.warn) }
                if askImage != nil {
                    imageWell(askImage, prompt: "", height: 60, set: { askImage = $0 })
                }
                HStack {
                    TextField("Ask anything…", text: $question, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(sendQuestion)
                    Button { pickImage { askImage = $0 } } label: { Image(systemName: "photo") }
                        .help("Add a screenshot")
                    Button("Send", action: sendQuestion)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(wingman.chatBusy || (question.trimmingCharacters(in: .whitespaces).isEmpty && askImage == nil))
                }
            }
        }
    }

    private var styleTab: some View {
        Panel("How you text") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Write replies like me", isOn: $wingman.writeLikeMe)
                Text("Wingman matches this, and the replies you copy or type teach it more.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("How you text (learned, or write it yourself)", text: $wingman.style, axis: .vertical)
                    .lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)
                Divider()
                Text("Teach it: paste a few messages you've sent").font(.subheadline.weight(.semibold))
                TextField("Paste some of your own messages", text: $samples, axis: .vertical)
                    .lineLimit(3...8)
                    .textFieldStyle(.roundedBorder)
                generateButton("Learn my style", disabled: samples.trimmingCharacters(in: .whitespaces).count < 20) {
                    try await wingman.learnStyle(from: samples)
                    show("Got it. Replies will sound more like you.")
                }
            }
        }
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        if let problem {
            Text(problem).foregroundStyle(Theme.warn)
        }
        if let result, tab == .reply {
            Surface {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "eye").foregroundStyle(Theme.seriesA)
                        Text(result.read).font(.callout)
                        Spacer()
                        if let interest = result.interest {
                            VStack(spacing: 2) {
                                Text("\(interest)/10").font(.stat(18))
                                Text("interest").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let tip = result.tip, !tip.isEmpty {
                        Label(tip, systemImage: "lightbulb").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if !lines.isEmpty {
            Panel("Ideas", trailing: {
                Button("More") { Task { await regenerate() } }.buttonStyle(.borderless).disabled(busy)
            }) {
                VStack(spacing: 10) {
                    ForEach(lines) { line in lineRow(line) }
                }
            }
        }
    }

    private func lineRow(_ line: WingmanLine) -> some View {
        HStack(alignment: .top, spacing: 12) {
            let tone = WingmanTone(rawValue: line.tone.lowercased())
            Image(systemName: tone?.symbol ?? "text.bubble")
                .foregroundStyle(Theme.ember)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(line.text).textSelection(.enabled)
                HStack(spacing: 6) {
                    Text(line.tone.capitalized).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if let why = line.why, !why.isEmpty { Text("· \(why)").font(.caption).foregroundStyle(.tertiary) }
                }
            }
            Spacer(minLength: 8)
            Button { wingman.copy(line); show("Copied") } label: { Image(systemName: "doc.on.doc") }
                .help("Copy")
            Button {
                Task { if let note = await wingman.typeIt(line) { show(note) } }
            } label: { Image(systemName: "keyboard") }
                .help("Type it into the app you were in")
            Button { wingman.toggleSaved(line) } label: { Image(systemName: wingman.isSaved(line) ? "star.fill" : "star") }
                .help("Keep it")
        }
        .buttonStyle(.borderless)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private var savedPanel: some View {
        Panel("Kept") {
            VStack(spacing: 8) {
                ForEach(wingman.saved) { line in lineRow(line) }
            }
        }
    }

    // MARK: Pieces

    private var toneChips: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tones").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(WingmanTone.allCases) { tone in
                    let on = tones.contains(tone)
                    Button {
                        var set = tones
                        if on { set.removeAll { $0 == tone } } else { set.append(tone) }
                        tonesRaw = set.map(\.rawValue).joined(separator: ",")
                        Haptic.tap()
                    } label: {
                        Label(tone.title, systemImage: tone.symbol)
                            .font(.callout.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(Capsule().fill(on ? Theme.accent.opacity(0.2) : Color.primary.opacity(0.06)))
                            .foregroundStyle(on ? Theme.accent : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func generateButton(_ title: String, disabled: Bool = false, _ work: @escaping () async throws -> Void) -> some View {
        HStack {
            Button {
                Task {
                    busy = true
                    problem = nil
                    lastWork = work
                    do { try await work() } catch { problem = error.localizedDescription }
                    busy = false
                }
            } label: {
                Label(busy ? "Thinking…" : title, systemImage: "sparkles")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(busy || disabled)
            if busy { ProgressView().controlSize(.small) }
        }
    }

    @State private var lastWork: (() async throws -> Void)?

    private func regenerate() async {
        guard let lastWork else { return }
        busy = true
        problem = nil
        do { try await lastWork() } catch { problem = error.localizedDescription }
        busy = false
    }

    private func imageWell(_ data: Data?, prompt: String, height: CGFloat = 130, set: @escaping (Data?) -> Void) -> some View {
        ZStack {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: height * 1.8)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        Button { set(nil) } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                            .buttonStyle(.plain)
                            .padding(6)
                    }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "photo.badge.plus").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text(prompt).font(.callout).foregroundStyle(.secondary)
                    Button("Choose…") { pickImage(set) }.buttonStyle(.borderless)
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(dropping ? Theme.accent : Theme.track, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { providers in
            guard let provider = providers.first else { return false }
            if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage, let tiff = image.tiffRepresentation else { return }
                    Task { @MainActor in set(tiff) }
                }
                return true
            }
            return false
        }
        .onPasteCommand(of: [.image, .png, .tiff, .jpeg]) { providers in
            guard let provider = providers.first else { return }
            _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                guard let image = object as? NSImage, let tiff = image.tiffRepresentation else { return }
                Task { @MainActor in set(tiff) }
            }
        }
    }

    private func pickImage(_ set: @escaping (Data?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) { set(data) }
    }

    private func sendQuestion() {
        let text = question
        let image = askImage
        question = ""
        askImage = nil
        Task { await wingman.sendChat(text, image: image) }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { toast = nil }
        }
    }
}
