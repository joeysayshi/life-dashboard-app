import SwiftUI

// Your own pages on More: made from buttons that tell Joey to do something on the computer
// ("open YouTube", "lock", "volume 30"), links, and notes. Describe one in words and it's built
// on the phone straight away (no AI): each thing you list becomes a block you can change.

struct MyBlock: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case command, link, note
        var id: String { rawValue }
        var title: String {
            switch self {
            case .command: return "Tell Joey"
            case .link: return "Link"
            case .note: return "Note"
            }
        }
    }
    var id = UUID()
    var kind: Kind
    var title: String
    /// The command for Joey, the web address, or the note's text.
    var value: String
    var symbol: String
}

struct MyPage: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var symbol: String
    var color: UInt32
    var blocks: [MyBlock]
}

@MainActor
final class MyPages: ObservableObject {
    static let shared = MyPages()
    @Published private(set) var pages: [MyPage] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: "mypages"), let saved = try? JSONDecoder().decode([MyPage].self, from: data) {
            pages = saved
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(pages) { UserDefaults.standard.set(data, forKey: "mypages") }
    }

    func page(_ id: UUID) -> MyPage? { pages.first { $0.id == id } }

    func add(_ page: MyPage) { pages.append(page); save() }

    func update(_ page: MyPage) {
        guard let index = pages.firstIndex(where: { $0.id == page.id }) else { return }
        pages[index] = page
        save()
    }

    func remove(at offsets: IndexSet) { pages.remove(atOffsets: offsets); save() }
    func remove(_ id: UUID) { pages.removeAll { $0.id == id }; save() }

    // MARK: Building a page from words

    private static let sites: [(String, String, String)] = [
        ("youtube", "https://www.youtube.com", "play.rectangle.fill"),
        ("netflix", "https://www.netflix.com", "tv.fill"),
        ("prime video", "https://www.primevideo.com", "tv.fill"),
        ("disney", "https://www.disneyplus.com", "tv.fill"),
        ("stan", "https://www.stan.com.au", "tv.fill"),
        ("binge", "https://binge.com.au", "tv.fill"),
        ("spotify", "", "music.note"),
        ("gmail", "https://mail.google.com", "envelope.fill"),
        ("github", "https://github.com", "chevron.left.forwardslash.chevron.right"),
        ("google", "https://www.google.com", "magnifyingglass"),
    ]

    /// "YouTube, Netflix, lock my Mac and volume 30" → blocks. Every piece is kept; nothing is guessed away.
    static func build(from text: String, title: String) -> MyPage {
        let pieces = text
            .replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: "\n", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var blocks: [MyBlock] = []
        for piece in pieces {
            let lower = piece.lowercased()
            if lower.hasPrefix("note:") || lower.hasPrefix("note ") {
                blocks.append(MyBlock(kind: .note, title: "Note", value: String(piece.dropFirst(5)).trimmingCharacters(in: .whitespaces), symbol: "note.text"))
            } else if lower.hasPrefix("http") || (lower.contains(".") && !lower.contains(" ")) {
                let address = lower.hasPrefix("http") ? piece : "https://" + piece
                blocks.append(MyBlock(kind: .link, title: piece.replacingOccurrences(of: "https://", with: ""), value: address, symbol: "link"))
            } else if let site = sites.first(where: { lower.contains($0.0) }) {
                let name = site.0.capitalized
                // Opening a site or app is something Joey does on the computer.
                let command = lower.hasPrefix("open") || lower.hasPrefix("play") || lower.hasPrefix("search") ? piece : "open \(name)"
                blocks.append(MyBlock(kind: .command, title: piece.prefix(1).uppercased() + piece.dropFirst(), value: command, symbol: site.2))
            } else {
                blocks.append(MyBlock(kind: .command, title: piece.prefix(1).uppercased() + piece.dropFirst(), value: piece, symbol: symbol(for: lower)))
            }
        }
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? "My page" : title
        return MyPage(title: name, symbol: blocks.first?.symbol ?? "square.grid.2x2.fill",
                      color: LookColors.accents.randomElement()?.hex ?? 0x7C7CF2, blocks: blocks)
    }

    static func symbol(for lower: String) -> String {
        let table: [(String, String)] = [
            ("lock", "lock.fill"), ("sleep", "moon.fill"), ("volume", "speaker.wave.2.fill"), ("mute", "speaker.slash.fill"),
            ("play", "play.fill"), ("pause", "pause.fill"), ("next", "forward.fill"), ("previous", "backward.fill"),
            ("screenshot", "camera.viewfinder"), ("dark", "moon.circle.fill"), ("light", "sun.max.fill"), ("search", "magnifyingglass"),
            ("full screen", "arrow.up.left.and.arrow.down.right"), ("split", "rectangle.split.2x1.fill"), ("music", "music.note"),
            ("timer", "timer"), ("focus", "scope"), ("email", "envelope.fill"), ("mail", "envelope.fill"), ("open", "app.fill"),
            ("brightness", "sun.max.fill"), ("enter", "return"), ("scroll", "scroll.fill"),
        ]
        return table.first { lower.contains($0.0) }?.1 ?? "sparkle"
    }
}

/// One of your pages, as a grid of big buttons.
struct MyPageScreen: View {
    var pageID: UUID
    @ObservedObject private var pages = MyPages.shared
    @State private var sent: String?
    @State private var problem: String?
    @State private var editing = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ConnectionStrip()
                if let page = pages.page(pageID) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(page.blocks.filter { $0.kind != .note }) { block in
                            Button { run(block) } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    Image(systemName: block.symbol)
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 42, height: 42)
                                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(lookHex: page.color)))
                                    Text(block.title).font(.headline).foregroundStyle(Color.primary).lineLimit(2)
                                    Text(block.kind == .link ? "Opens on this iPhone" : "Joey does it on the \(Words.computer)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    ForEach(page.blocks.filter { $0.kind == .note }) { block in
                        Text(block.value)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
                    }
                    if page.blocks.isEmpty {
                        Text("This page is empty. Tap Edit to add buttons.").foregroundStyle(.secondary).padding(.top, 30)
                    }
                    if let problem { Text(problem).font(.subheadline).foregroundStyle(Palette.warn) }
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle(pages.page(pageID)?.title ?? "Page")
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) { NavigationStack { MyPageEditor(pageID: pageID) } }
        .overlay(alignment: .bottom) {
            if let sent {
                Text(sent)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassCard(22)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func run(_ block: MyBlock) {
        Haptics.tap()
        problem = nil
        switch block.kind {
        case .link:
            if let url = URL(string: block.value) { openURL(url) }
        case .note:
            break
        case .command:
            Task {
                do {
                    _ = try await LinkClient.shared.run("assistant.send", ["text": .string(block.value)], timeout: 20)
                    withAnimation { sent = "Sent: \(block.value)" }
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    withAnimation { sent = nil }
                } catch {
                    problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach the \(Words.computer)."
                }
            }
        }
    }
}

/// Change a page: its name, icon colour and blocks.
struct MyPageEditor: View {
    var pageID: UUID
    @ObservedObject private var pages = MyPages.shared
    @State private var page: MyPage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let binding = Binding($page) {
                Section("Page") {
                    TextField("Name", text: binding.title)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 10) {
                        ForEach(LookColors.accents) { swatch in
                            Circle().fill(Color(lookHex: swatch.hex))
                                .frame(width: 32, height: 32)
                                .overlay(Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                    .opacity(binding.wrappedValue.color == swatch.hex ? 1 : 0))
                                .onTapGesture { binding.wrappedValue.color = swatch.hex }
                        }
                    }
                }
                Section {
                    ForEach(binding.blocks) { $block in
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Kind", selection: $block.kind) {
                                ForEach(MyBlock.Kind.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            if block.kind != .note { TextField("Button name", text: $block.title) }
                            TextField(block.kind == .command ? "What Joey should do (e.g. open YouTube)" : (block.kind == .link ? "Web address" : "Note"),
                                      text: $block.value, axis: .vertical)
                                .textInputAutocapitalization(block.kind == .link ? .never : .sentences)
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { binding.wrappedValue.blocks.remove(atOffsets: $0) }
                    .onMove { binding.wrappedValue.blocks.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        binding.wrappedValue.blocks.append(MyBlock(kind: .command, title: "New button", value: "", symbol: "sparkle"))
                    } label: { Label("Add a button", systemImage: "plus") }
                } header: { Text("Buttons, links and notes") }
                Section {
                    Button("Delete page", role: .destructive) {
                        pages.remove(pageID)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("Edit page")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    if var page {
                        for index in page.blocks.indices {
                            page.blocks[index].symbol = MyPages.symbol(for: (page.blocks[index].title + " " + page.blocks[index].value).lowercased())
                        }
                        pages.update(page)
                    }
                    dismiss()
                }
            }
        }
        .onAppear { if page == nil { page = pages.page(pageID) } }
    }
}

/// Describe a page; it's built on the spot.
struct MakePageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var describe = ""

    private var preview: MyPage { MyPages.build(from: describe, title: title) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Movie night", text: $title)
                }
                Section {
                    TextField("What should be on it?", text: $describe, axis: .vertical)
                        .lineLimit(3...8)
                } header: { Text("Describe it") } footer: {
                    Text("Separate things with commas: \u{201C}YouTube, Netflix, Prime Video, volume 30, lock my Mac, note: popcorn in the pantry\u{201D}. Anything Joey can do from a sentence works as a button.")
                }
                if !preview.blocks.isEmpty {
                    Section("It'll have") {
                        ForEach(preview.blocks) { block in
                            Label(block.kind == .note ? block.value : block.title, systemImage: block.symbol)
                        }
                    }
                }
            }
            .navigationTitle("Make a page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make it") {
                        MyPages.shared.add(preview)
                        dismiss()
                    }
                    .disabled(preview.blocks.isEmpty)
                }
            }
        }
    }
}
