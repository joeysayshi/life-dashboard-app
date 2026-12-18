import SwiftUI
import AppKit

// MARK: - Buttons and what they do

/// What a deck button does. Kept as a kind plus one text value so it's easy to edit and save.
struct DeckAction: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, app, website, shortcut, mode, keys, type, media, volume, system, screen, lockKeyboard
        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "Nothing"
            case .app: return "Open an app"
            case .website: return "Open a website"
            case .shortcut: return "Run a Shortcut"
            case .mode: return "Run a mode"
            case .keys: return "Press keys"
            case .type: return "Type text"
            case .media: return "Music control"
            case .volume: return "Volume"
            case .system: return "Mac action"
            case .screen: return "Go to a screen"
            case .lockKeyboard: return "Lock keyboard to clean"
            }
        }
    }

    var kind: Kind = .none
    var value: String = ""

    static let mediaChoices = [("playpause", "Play or pause"), ("next", "Next track"), ("previous", "Previous track")]
    static let volumeChoices = [("up", "Louder"), ("down", "Quieter"), ("mute", "Mute or unmute")]
    static let systemChoices = [("screenshot", "Screenshot"), ("darkMode", "Dark mode on or off"),
                                ("lockScreen", "Lock the screen"), ("sleepDisplay", "Turn the display off"),
                                ("emptyTrash", "Empty the Trash")]
}

struct DeckButton: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var symbol: String
    var color: Int
    var action: DeckAction

    static let palette: [Color] = [
        Color(light: 0x2A78D6, dark: 0x3987E5), Color(light: 0xE8830C, dark: 0xF09A2E),
        Color(light: 0x16996A, dark: 0x2DB884), Color(light: 0xD23F3A, dark: 0xF0706A),
        Color(light: 0x7B4FD6, dark: 0x9A74EB), Color(light: 0xD1408F, dark: 0xE868A9),
        Color(light: 0x1E9AAE, dark: 0x3BB7CB), Color(light: 0x4A4F5A, dark: 0x6B7180),
    ]

    var tint: Color { DeckButton.palette[color % DeckButton.palette.count] }
}

struct DeckPage: Identifiable, Codable, Hashable {
    static let slots = 15   // 5 across, 3 down, like a Stream Deck MK.2

    var id = UUID()
    var name: String
    var buttons: [DeckButton?]

    init(name: String, buttons: [DeckButton?] = []) {
        self.name = name
        self.buttons = buttons + Array(repeating: nil, count: max(0, DeckPage.slots - buttons.count))
    }
}

// MARK: - The store

@MainActor
final class DeckStore: ObservableObject {
    static let shared = DeckStore()

    @Published var pages: [DeckPage] { didSet { save() } }
    @Published var pageIndex = 0
    @Published private(set) var flashing: UUID?
    @Published private(set) var message = ""

    /// The last app in front that wasn't Life Dashboard, so keys and typing land there.
    private var lastOtherApp: NSRunningApplication?
    private var watcher: NSObjectProtocol?
    private var panel: NSPanel?

    private init() {
        if let data = UserDefaults.standard.data(forKey: "deck.pages"),
           let saved = try? JSONDecoder().decode([DeckPage].self, from: data), !saved.isEmpty {
            pages = saved
        } else {
            pages = [DeckStore.starterPage]
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastOtherApp = front
        }
        watcher = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ownPID else { return }
            MainActor.assumeIsolated { DeckStore.shared.lastOtherApp = app }
        }
    }

    static var starterPage: DeckPage {
        func b(_ title: String, _ symbol: String, _ color: Int, _ kind: DeckAction.Kind, _ value: String = "") -> DeckButton {
            DeckButton(title: title, symbol: symbol, color: color, action: DeckAction(kind: kind, value: value))
        }
        return DeckPage(name: "Main", buttons: [
            b("Play / Pause", "playpause.fill", 2, .media, "playpause"),
            b("Previous", "backward.fill", 2, .media, "previous"),
            b("Next", "forward.fill", 2, .media, "next"),
            b("Quieter", "speaker.minus.fill", 7, .volume, "down"),
            b("Louder", "speaker.plus.fill", 7, .volume, "up"),
            b("Joey", "circle.hexagongrid.circle.fill", 0, .screen, Pane.joey.rawValue),
            b("Focus", "timer", 1, .screen, Pane.focus.rawValue),
            b("Browser", "globe", 6, .screen, "browser"),
            b("Screenshot", "camera.viewfinder", 4, .system, "screenshot"),
            b("Mute", "speaker.slash.fill", 7, .volume, "mute"),
            b("Dark mode", "circle.lefthalf.filled", 4, .system, "darkMode"),
            b("Lock screen", "lock.fill", 3, .system, "lockScreen"),
            b("Clean keys", "keyboard", 5, .lockKeyboard),
            b("Printer", "cube.fill", 1, .screen, Pane.printer.rawValue),
            b("Copy", "doc.on.doc", 7, .keys, "cmd+c"),
        ])
    }

    var page: DeckPage {
        pages[min(pageIndex, pages.count - 1)]
    }

    func set(_ button: DeckButton?, at slot: Int) {
        guard pages.indices.contains(pageIndex), slot < DeckPage.slots else { return }
        pages[pageIndex].buttons[slot] = button
    }

    func move(from source: Int, to target: Int) {
        guard pages.indices.contains(pageIndex), source != target else { return }
        pages[pageIndex].buttons.swapAt(source, target)
    }

    func addPage() {
        pages.append(DeckPage(name: "Page \(pages.count + 1)"))
        pageIndex = pages.count - 1
    }

    func removePage() {
        guard pages.count > 1 else { return }
        pages.remove(at: pageIndex)
        pageIndex = max(0, pageIndex - 1)
    }

    func renamePage(_ name: String) {
        guard pages.indices.contains(pageIndex) else { return }
        pages[pageIndex].name = name
    }

    private func save() {
        if let data = try? JSONEncoder().encode(pages) { UserDefaults.standard.set(data, forKey: "deck.pages") }
    }

    // MARK: Pressing

    func press(_ button: DeckButton) {
        Haptic.tap()
        flashing = button.id
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            if flashing == button.id { flashing = nil }
        }
        Task { await run(button.action, title: button.title) }
    }

    func run(_ action: DeckAction, title: String) async {
        let value = action.value
        switch action.kind {
        case .none:
            break
        case .app:
            message = await MacActions.openApp(value)
        case .website:
            guard let url = BrowserStore.url(from: value) else { return }
            BrowserStore.shared.newTab(url)
            show(.browser)
        case .shortcut:
            ShortcutsService.shared.run(value)
            message = "Running \(value)"
        case .mode:
            if let mode = AppStore.shared.data.modes.first(where: { $0.id.uuidString == value || $0.name == value }) {
                message = await MacActions.run(mode)
            }
        case .keys:
            await toOtherApp()
            message = (try? await MacControl.shared.perform("key", ["text": value])) != nil
                ? "Pressed \(value)" : "Couldn't press \(value). Life Dashboard needs Accessibility permission."
        case .type:
            await toOtherApp()
            message = (try? await MacControl.shared.perform("type", ["text": value])) != nil
                ? "Typed it" : "Couldn't type. Life Dashboard needs Accessibility permission."
        case .media:
            let spotify = SpotifyService.shared
            switch value {
            case "next": await spotify.next()
            case "previous": await spotify.previous()
            default: await spotify.toggle()
            }
        case .volume:
            let sound = SoundStore.shared
            sound.refresh()
            switch value {
            case "up": sound.nudge(by: 0.0625)
            case "down": sound.nudge(by: -0.0625)
            default: sound.toggleOutputMute()
            }
        case .system:
            switch value {
            case "screenshot": await toOtherApp(); message = await MacActions.saveScreenshot()
            case "darkMode": message = await MacActions.toggleDarkMode()
            case "lockScreen": message = await MacActions.lockScreen()
            case "sleepDisplay": message = await MacActions.sleepDisplay()
            case "emptyTrash": message = await MacActions.emptyTrash()
            default: break
            }
        case .screen:
            if let pane = Pane(rawValue: value) { show(pane) }
        case .lockKeyboard:
            KeyboardLock.shared.lock()
        }
    }

    /// Brings Life Dashboard forward on a screen.
    private func show(_ pane: Pane) {
        Router.shared.pane = pane
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) }?.makeKeyAndOrderFront(nil)
    }

    /// Keys and typing are meant for the app you were using, not for Life Dashboard.
    private func toOtherApp() async {
        guard NSApp.isActive, let app = lastOtherApp, !app.isTerminated else { return }
        app.activate()
        try? await Task.sleep(for: .milliseconds(250))
    }

    // MARK: Floating deck

    var isFloating: Bool { panel?.isVisible == true }

    /// A small always-on-top deck that doesn't steal focus, so it works like the real thing.
    func toggleFloating() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            objectWillChange.send()
            return
        }
        let panel = self.panel ?? {
            let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 300),
                               styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow, .hudWindow],
                               backing: .buffered, defer: false)
            made.title = "Deck"
            made.level = .floating
            made.isFloatingPanel = true
            made.becomesKeyOnlyIfNeeded = true
            made.hidesOnDeactivate = false
            made.isReleasedWhenClosed = false
            made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            made.contentView = NSHostingView(rootView: DeckGrid(compact: true).padding(10))
            made.center()
            return made
        }()
        self.panel = panel
        panel.orderFrontRegardless()
        objectWillChange.send()
    }
}

// MARK: - The grid

struct DeckGrid: View {
    var compact = false
    var editing = false
    var edit: (Int) -> Void = { _ in }

    @ObservedObject private var deck = DeckStore.shared

    private var size: CGFloat { compact ? 78 : 112 }

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            if compact && deck.pages.count > 1 {
                Picker("", selection: $deck.pageIndex) {
                    ForEach(deck.pages.indices, id: \.self) { i in Text(deck.pages[i].name).tag(i) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: compact ? 8 : 12) {
                    ForEach(0..<5, id: \.self) { column in
                        slot(row * 5 + column)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func slot(_ index: Int) -> some View {
        let button = deck.page.buttons.indices.contains(index) ? deck.page.buttons[index] : nil
        if let button {
            Button {
                if editing { edit(index) } else { deck.press(button) }
            } label: {
                DeckKey(button: button, size: size, lit: deck.flashing == button.id, editing: editing)
            }
            .buttonStyle(DeckPressStyle())
            .help(button.action.kind.title)
            .contextMenu {
                Button("Edit") { edit(index) }
                Button("Remove", role: .destructive) { deck.set(nil, at: index) }
            }
            .draggable(String(index))
            .dropDestination(for: String.self) { items, _ in
                guard let from = items.first.flatMap(Int.init) else { return false }
                deck.move(from: from, to: index)
                return true
            }
        } else {
            Button {
                edit(index)
            } label: {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(Theme.track)
                    .overlay {
                        Image(systemName: "plus")
                            .foregroundStyle(.tertiary)
                            .opacity(editing || !compact ? 1 : 0)
                    }
                    .frame(width: size, height: size)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(compact)
            .dropDestination(for: String.self) { items, _ in
                guard let from = items.first.flatMap(Int.init) else { return false }
                deck.move(from: from, to: index)
                return true
            }
        }
    }
}

private struct DeckKey: View {
    let button: DeckButton
    let size: CGFloat
    let lit: Bool
    let editing: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .fill(LinearGradient(colors: [button.tint.opacity(0.95), button.tint.opacity(0.7)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: button.tint.opacity(lit ? 0.7 : 0.25), radius: lit ? 14 : 6, y: 3)
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .strokeBorder(.white.opacity(lit ? 0.9 : 0.15), lineWidth: lit ? 2 : 1)
            VStack(spacing: size * 0.08) {
                Image(systemName: button.symbol)
                    .font(.system(size: size * 0.3, weight: .semibold))
                Text(button.title)
                    .font(.system(size: max(9, size * 0.115), weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 6)
            }
            .foregroundStyle(.white)
            if editing {
                Image(systemName: "pencil.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white, .black.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(6)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct DeckPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Screen

struct DeckView: View {
    @ObservedObject private var deck = DeckStore.shared
    @State private var editing = false
    @State private var editingSlot: EditSlot?
    @State private var pageName = ""

    struct EditSlot: Identifiable {
        let id: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Deck", subtitle: deck.message.isEmpty ? "Your buttons for anything on this Mac. Drag to rearrange." : deck.message) {
                    HStack(spacing: 8) {
                        Button {
                            deck.toggleFloating()
                        } label: {
                            Label(deck.isFloating ? "Hide floating deck" : "Float on top", systemImage: "macwindow.on.rectangle")
                        }
                        Toggle(isOn: $editing) {
                            Label("Edit", systemImage: "pencil")
                        }
                        .toggleStyle(.button)
                    }
                }

                HStack(spacing: 8) {
                    Picker("", selection: $deck.pageIndex) {
                        ForEach(deck.pages.indices, id: \.self) { i in Text(deck.pages[i].name).tag(i) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 420)
                    if editing {
                        TextField("Page name", text: $pageName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 150)
                            .onSubmit { deck.renamePage(pageName) }
                        Button { deck.addPage() } label: { Image(systemName: "plus") }
                            .help("Add a page")
                        Button { deck.removePage() } label: { Image(systemName: "minus") }
                            .disabled(deck.pages.count < 2)
                            .help("Remove this page")
                    }
                }
                .onChange(of: deck.pageIndex) { _, _ in pageName = deck.page.name }
                .onAppear { pageName = deck.page.name }

                Surface(padding: 24) {
                    DeckGrid(editing: editing, edit: { slot in editingSlot = EditSlot(id: slot) })
                        .frame(maxWidth: .infinity)
                }
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Color(light: 0x1C1E22, dark: 0x0E0F12))
                )

                Text(editing ? "Click a button to change it, or an empty square to add one." :
                     "Turn on Edit to change buttons. Right-click any button for more.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $editingSlot) { slot in
            DeckButtonEditor(slot: slot.id, original: deck.page.buttons[slot.id])
        }
    }
}

// MARK: - Editing a button

private struct DeckButtonEditor: View {
    let slot: Int
    let original: DeckButton?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var deck = DeckStore.shared
    @ObservedObject private var shortcuts = ShortcutsService.shared
    @State private var button: DeckButton

    static let symbols = [
        "playpause.fill", "forward.fill", "backward.fill", "speaker.plus.fill", "speaker.minus.fill",
        "speaker.slash.fill", "mic.slash.fill", "camera.viewfinder", "lock.fill", "moon.fill",
        "sun.max.fill", "globe", "safari", "message.fill", "envelope.fill", "music.note",
        "video.fill", "phone.fill", "house.fill", "lightbulb.fill", "bolt.fill", "star.fill",
        "heart.fill", "folder.fill", "doc.on.doc", "doc.on.clipboard", "terminal.fill", "hammer.fill",
        "gamecontroller.fill", "cube.fill", "printer.fill", "keyboard", "timer", "bell.fill",
        "wand.and.stars", "sparkles", "paintbrush.fill", "photo.fill", "cart.fill", "airplane",
    ]

    init(slot: Int, original: DeckButton?) {
        self.slot = slot
        self.original = original
        _button = State(initialValue: original ?? DeckButton(title: "New button", symbol: "star.fill",
                                                              color: 0, action: DeckAction()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 18) {
                DeckKey(button: button, size: 104, lit: false, editing: false)
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Title", text: $button.title)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 6) {
                        ForEach(DeckButton.palette.indices, id: \.self) { i in
                            Circle()
                                .fill(DeckButton.palette[i])
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(button.color == i ? 0.8 : 0), lineWidth: 2))
                                .onTapGesture { button.color = i }
                        }
                    }
                    TextField("SF Symbol name", text: $button.symbol)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                }
            }

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 12), spacing: 6) {
                    ForEach(Self.symbols, id: \.self) { name in
                        Image(systemName: name)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(button.symbol == name ? Theme.accent.opacity(0.2) : Theme.track.opacity(0.4)))
                            .onTapGesture { button.symbol = name }
                    }
                }
            }
            .frame(height: 110)

            Divider()

            Picker("When pressed", selection: $button.action.kind) {
                ForEach(DeckAction.Kind.allCases) { kind in Text(kind.title).tag(kind) }
            }
            actionDetail

            HStack {
                if original != nil {
                    Button("Remove", role: .destructive) {
                        deck.set(nil, at: slot)
                        dismiss()
                    }
                }
                Spacer()
                Button("Try it") { Task { await deck.run(button.action, title: button.title) } }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    deck.set(button, at: slot)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 520)
        .task { await shortcuts.refresh() }
    }

    @ViewBuilder
    private var actionDetail: some View {
        switch button.action.kind {
        case .none, .lockKeyboard:
            EmptyView()
        case .app:
            HStack {
                TextField("App name, e.g. Spotify", text: $button.action.value)
                    .textFieldStyle(.roundedBorder)
                Menu("Pick") {
                    ForEach(runningApps, id: \.self) { name in
                        Button(name) { button.action.value = name; adoptTitle(name) }
                    }
                }
                .frame(width: 70)
            }
        case .website:
            TextField("Web address, e.g. youtube.com", text: $button.action.value)
                .textFieldStyle(.roundedBorder)
        case .shortcut:
            Picker("Shortcut", selection: $button.action.value) {
                Text("Choose…").tag("")
                ForEach(shortcuts.names, id: \.self) { Text($0).tag($0) }
            }
        case .mode:
            Picker("Mode", selection: $button.action.value) {
                Text("Choose…").tag("")
                ForEach(AppStore.shared.data.modes) { mode in Text(mode.name).tag(mode.id.uuidString) }
            }
        case .keys:
            VStack(alignment: .leading, spacing: 4) {
                TextField("Keys, e.g. cmd+shift+4", text: $button.action.value)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                Text("Pressed in the app you were last using. Modifiers: cmd, shift, option, ctrl.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .type:
            VStack(alignment: .leading, spacing: 4) {
                TextEditor(text: $button.action.value)
                    .font(.body)
                    .frame(height: 70)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline))
                Text("Typed into the app you were last using.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .media:
            choicePicker("Control", DeckAction.mediaChoices)
        case .volume:
            choicePicker("Volume", DeckAction.volumeChoices)
        case .system:
            choicePicker("Action", DeckAction.systemChoices)
        case .screen:
            Picker("Screen", selection: $button.action.value) {
                Text("Choose…").tag("")
                ForEach(Pane.allCases) { pane in Text(pane.title).tag(pane.rawValue) }
            }
        }
    }

    private func choicePicker(_ label: String, _ choices: [(String, String)]) -> some View {
        Picker(label, selection: $button.action.value) {
            Text("Choose…").tag("")
            ForEach(choices.indices, id: \.self) { i in Text(choices[i].1).tag(choices[i].0) }
        }
    }

    private var runningApps: [String] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
            .sorted()
    }

    private func adoptTitle(_ name: String) {
        if button.title == "New button" || button.title.isEmpty { button.title = name }
    }
}
