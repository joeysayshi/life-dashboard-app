import SwiftUI

// MARK: - Notes

struct AppleNote: Identifiable, Hashable {
    var id: String
    var title: String
    var modified: Date?
}

/// Apple Notes, read and written through AppleScript. The first time, macOS asks whether
/// Life Dashboard may control Notes; nothing is read until you open the Notes screen.
@MainActor
final class NotesService: ObservableObject {
    static let shared = NotesService()

    @Published private(set) var notes: [AppleNote] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String? = nil
    @Published private(set) var loadedAt: Date? = nil

    private init() {}

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        // Bulk property reads are fast even with thousands of notes. Fields are split with
        // control characters that can't appear in a note's title.
        let script = """
        set fs to character id 31
        set rs to character id 30
        tell application "Notes"
            set theIDs to id of every note
            set theNames to name of every note
            set theDates to modification date of every note
        end tell
        set out to ""
        repeat with i from 1 to count of theIDs
            set out to out & (item i of theIDs) & fs & (item i of theNames) & fs & ((item i of theDates) as «class isot» as string) & rs
        end repeat
        return out
        """
        let result = await Shell.appleScript(script, timeout: 90)
        guard result.ok else {
            problem = NotesService.explain(result.error)
            return
        }
        problem = nil
        notes = result.text
            .split(separator: "\u{1E}")
            .compactMap { record -> AppleNote? in
                let fields = record.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 3 else { return nil }
                let title = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return AppleNote(id: fields[0], title: title.isEmpty ? "Untitled" : title,
                                 modified: NotesService.stamp.date(from: fields[2]))
            }
            .sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        loadedAt = Date()
    }

    /// The text of one note, without its formatting.
    func text(of note: AppleNote) async -> String {
        let result = await Shell.appleScript("tell application \"Notes\" to get plaintext of note id \(Shell.quoted(note.id))", timeout: 30)
        return result.ok ? result.text : (NotesService.explain(result.error))
    }

    func open(_ note: AppleNote) {
        Task {
            await Shell.appleScript("""
            tell application "Notes"
                show note id \(Shell.quoted(note.id))
                activate
            end tell
            """)
        }
    }

    /// Makes a note in your default Notes folder. The first line becomes its title.
    func create(title: String, text: String) async -> Bool {
        let body = "<h1>\(NotesService.html(title))</h1><div>\(NotesService.html(text).replacingOccurrences(of: "\n", with: "<br>"))</div>"
        let result = await Shell.appleScript("tell application \"Notes\" to make new note with properties {body:\(Shell.quoted(body))}", timeout: 30)
        if result.ok { await refresh() } else { problem = NotesService.explain(result.error) }
        return result.ok
    }

    static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func explain(_ error: String) -> String {
        if error.contains("-1743") || error.lowercased().contains("not authorized") {
            return "Life Dashboard isn't allowed to use Notes yet. Turn it on in System Settings, Privacy & Security, Automation."
        }
        return "Couldn't read Notes. \(error.prefix(160))"
    }
}

// MARK: - Shortcuts

/// Your Shortcuts, listed and run with the Mac's own `shortcuts` tool. Anything Shortcuts can
/// do (Home scenes, Find My, messages, files) can be started from here and from ⌘K.
@MainActor
final class ShortcutsService: ObservableObject {
    static let shared = ShortcutsService()

    @Published private(set) var names: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String? = nil
    @Published private(set) var running: String? = nil
    @Published private(set) var lastResult: String? = nil
    @Published private(set) var pinned: [String] {
        didSet { UserDefaults.standard.set(pinned, forKey: "shortcuts.pinned") }
    }

    private init() {
        pinned = UserDefaults.standard.stringArray(forKey: "shortcuts.pinned") ?? []
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        let result = await Shell.run("/usr/bin/shortcuts", ["list"], timeout: 30)
        guard result.ok else {
            problem = "Couldn't list your Shortcuts. \(result.error.prefix(160))"
            return
        }
        problem = nil
        names = result.text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func refreshIfNeeded() {
        guard names.isEmpty, !isLoading else { return }
        Task { await refresh() }
    }

    func run(_ name: String) {
        guard running == nil else { return }
        running = name
        lastResult = nil
        Task { @MainActor in
            let result = await Shell.run("/usr/bin/shortcuts", ["run", name], timeout: 300)
            let service = ShortcutsService.shared
            service.running = nil
            if result.ok {
                let said = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                service.lastResult = said.isEmpty ? "Ran \(name)." : "Ran \(name): \(said.prefix(240))"
            } else {
                service.lastResult = "\(name) didn't finish. \(result.error.prefix(200))"
            }
        }
    }

    func isPinned(_ name: String) -> Bool { pinned.contains(name) }

    func togglePin(_ name: String) {
        if let index = pinned.firstIndex(of: name) {
            pinned.remove(at: index)
        } else {
            pinned.append(name)
        }
    }

    func openApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
    }
}

// MARK: - Notes screen

struct NotesView: View {
    @ObservedObject private var service = NotesService.shared
    @State private var search = ""
    @State private var selected: AppleNote? = nil
    @State private var selectedText = ""
    @State private var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader("Notes", subtitle: subtitle) {
                TextField("Search notes", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Button {
                    Task { await service.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(service.isLoading)
                Button {
                    writing = true
                } label: {
                    Label("New note", systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
            }

            if let problem = service.problem {
                Surface {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warn)
                }
            }

            HStack(alignment: .top, spacing: Theme.gap) {
                Panel("Recent") {
                    if service.isLoading && service.notes.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(30)
                    } else if filtered.isEmpty {
                        EmptyHint(symbol: "note.text", title: search.isEmpty ? "No notes yet" : "Nothing matches",
                                  message: search.isEmpty ? "Notes you write in Apple Notes show up here." : "Try another word.")
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(filtered.prefix(300)) { note in
                                    noteRow(note)
                                }
                            }
                        }
                        .frame(maxHeight: 620)
                    }
                }
                .frame(width: 360)

                Panel(selected?.title ?? "Note") {
                    if let selected {
                        Button("Open in Notes") { service.open(selected) }
                    }
                } content: {
                    if selected == nil {
                        EmptyHint(symbol: "text.alignleft", title: "Pick a note", message: "Its text shows here. Open it in Notes to edit.")
                    } else {
                        ScrollView {
                            Text(selectedText.isEmpty ? "Loading…" : selectedText)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 620)
                    }
                }
            }
        }
        .padding(Theme.pagePadding)
        .frame(maxWidth: 1500, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .pageBackground()
        .task {
            if service.notes.isEmpty { await service.refresh() }
        }
        .sheet(isPresented: $writing) {
            NewNoteSheet()
        }
    }

    private var subtitle: String {
        if service.isLoading { return "Reading your notes…" }
        return service.notes.isEmpty ? "Your Apple Notes, here." : "\(service.notes.count) notes"
    }

    private var filtered: [AppleNote] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return service.notes }
        return service.notes.filter { note in words.allSatisfy { note.title.lowercased().contains($0) } }
    }

    private func noteRow(_ note: AppleNote) -> some View {
        let isSelected = selected?.id == note.id
        return Button {
            selected = note
            selectedText = ""
            Task { selectedText = await service.text(of: note) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let modified = note.modified {
                    Text(modified.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                }
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? Theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct NewNoteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New note")
                .font(.display(22))
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 180)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline))
            HStack {
                Text("Saved to your default folder in Notes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    saving = true
                    Task {
                        let ok = await NotesService.shared.create(title: title, text: text)
                        saving = false
                        if ok { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}

// MARK: - Shortcuts screen

struct ShortcutsView: View {
    @ObservedObject private var service = ShortcutsService.shared
    @State private var search = ""

    private let columns = [GridItem(.adaptive(minimum: 210), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Shortcuts", subtitle: subtitle) {
                    TextField("Search shortcuts", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                    Button {
                        Task { await service.refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(service.isLoading)
                    Button("Open Shortcuts") { service.openApp() }
                }

                if let problem = service.problem {
                    Surface {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warn)
                    }
                }
                if let result = service.lastResult {
                    Surface {
                        Label(result, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }

                if !pinnedNames.isEmpty && search.isEmpty {
                    Panel("Pinned") {
                        grid(pinnedNames)
                    }
                }
                Panel(search.isEmpty ? "All shortcuts" : "Matches") {
                    if service.isLoading && service.names.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(30)
                    } else if filtered.isEmpty {
                        EmptyHint(symbol: "square.stack.3d.up", title: search.isEmpty ? "No shortcuts yet" : "Nothing matches",
                                  message: search.isEmpty ? "Make one in the Shortcuts app and it shows up here, ready to run." : "Try another word.")
                    } else {
                        grid(filtered)
                    }
                }
                Text("Tip: press ⌘K and type a shortcut's name to run it from anywhere. Pin the ones you use most.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .task {
            if service.names.isEmpty { await service.refresh() }
        }
    }

    private var subtitle: String {
        if let running = service.running { return "Running \(running)…" }
        return service.names.isEmpty ? "Run any of your Shortcuts from here." : "\(service.names.count) shortcuts"
    }

    private var pinnedNames: [String] {
        service.pinned.filter { service.names.contains($0) }
    }

    private var filtered: [String] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return service.names }
        return service.names.filter { name in words.allSatisfy { name.lowercased().contains($0) } }
    }

    private func grid(_ names: [String]) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(names, id: \.self) { name in
                ShortcutTile(name: name, isRunning: service.running == name, isPinned: service.isPinned(name)) {
                    service.run(name)
                } pin: {
                    service.togglePin(name)
                }
            }
        }
    }
}

private struct ShortcutTile: View {
    let name: String
    let isRunning: Bool
    let isPinned: Bool
    let run: () -> Void
    let pin: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            SymbolBadge(symbol: "square.stack.3d.up.fill", color: color, size: 32)
            Text(name)
                .font(.callout.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 4)
            if isRunning {
                ProgressView().controlSize(.small)
            } else {
                Button(action: pin) {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .foregroundStyle(isPinned ? Theme.ember : .secondary)
                }
                .buttonStyle(.plain)
                .opacity(hovering || isPinned ? 1 : 0)
                .help(isPinned ? "Unpin" : "Pin to the top")
                Button(action: run) {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.borderless)
                .help("Run \(name)")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: run)
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
    }

    /// A steady colour per shortcut, picked from its name, like the Shortcuts app does.
    private var color: Color {
        let palette: [Color] = [Theme.seriesA, Theme.seriesB, Theme.good, Theme.ember, .purple, .pink, .teal, .indigo]
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}
