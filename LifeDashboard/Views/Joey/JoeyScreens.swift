import SwiftUI
import Combine

// Full-screen Joey: every screen from the classic Life Dashboard inside the full-screen interface,
// all of Settings, past chats, and the choice of which window Life Dashboard uses.

/// One screen of the classic Life Dashboard, wherever it's shown.
struct PaneScreen: View {
    var pane: Pane

    var body: some View {
        switch pane {
        case .home: HomeView()
        case .today: TodayView()
        case .habits: HabitsView()
        case .goals: GoalsView()
        case .tasks: TasksView()
        case .journal: JournalView()
        case .metrics: MetricsView()
        case .focus: FocusView()
        case .review: ReviewView()
        case .joey: JoeyView()
        case .mail: MailView()
        case .music: MusicView()
        case .control: ControlView()
        case .handMouse: HandMouseView()
        case .securityCam: SecurityCamView()
        case .projects: ProjectsView()
        case .apps: MyAppsView()
        case .tapIn: TapInView()
        case .notes: NotesView()
        case .calendar: CalendarView()
        case .reminders: RemindersView()
        case .contacts: ContactsView()
        case .messages: MessagesView()
        case .shortcuts: ShortcutsView()
        case .homeControl: HomeControlView()
        case .whatsapp: WhatsAppView()
        case .findMy: FindMyView()
        case .iPhone: IPhoneMirrorView()
        case .printer: PrinterView()
        case .browser: BrowserView()
        case .sound: SoundView()
        case .cleaner: CleanerView()
        case .deck: DeckView()
        case .canva: CanvaView()
        case .flick: FlickView()
        case .wingman: WingmanView()
        case .translate: TranslateView()
        case .parcels: ParcelsView()
        case .weather: WeatherView()
        case .designs: DesignsView()
        case .finds: FindsView()
        case .toolbox: ToolboxView()
        case .aboutMe: AboutMeView()
        case .morning: MorningView()
        case .gymQuest: GymQuestView()
        case .settings: SettingsPane()
        }
    }
}

/// "All screens": every classic screen, opened inside full-screen Joey.
/// The screens sorted into folders, so All screens is a handful of folders to click through.
struct ScreenFolder: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let panes: [Pane]

    static let all: [ScreenFolder] = {
        var folders = [
            ScreenFolder(id: "day", title: "My Day", symbol: "sun.max.fill",
                         panes: [.today, .morning, .tasks, .reminders, .calendar, .focus, .journal, .toolbox]),
            ScreenFolder(id: "health", title: "Health & Goals", symbol: "figure.run",
                         panes: [.gymQuest, .habits, .goals, .metrics, .review]),
            ScreenFolder(id: "people", title: "People & Messages", symbol: "bubble.left.and.bubble.right.fill",
                         panes: [.joey, .mail, .messages, .whatsapp, .contacts, .wingman, .translate]),
            ScreenFolder(id: "home", title: "Home & Devices", symbol: "homekit",
                         panes: [.homeControl, .tapIn, .findMy, .iPhone, .printer, .sound, .handMouse]),
            ScreenFolder(id: "create", title: "Create", symbol: "paintpalette.fill",
                         panes: [.canva, .designs, .finds, .flick, .notes, .projects]),
            ScreenFolder(id: "out", title: "Out & About", symbol: "map.fill",
                         panes: [.weather, .parcels, .browser]),
            ScreenFolder(id: "mac", title: "This Mac", symbol: "desktopcomputer",
                         panes: [.home, .apps, .control, .deck, .shortcuts, .cleaner, .aboutMe, .settings]),
        ]
        // Any screen added later and not sorted yet still shows up.
        let sorted = Set(folders.flatMap(\.panes))
        let rest = Pane.allCases.filter { !sorted.contains($0) }
        if !rest.isEmpty { folders.append(ScreenFolder(id: "more", title: "More", symbol: "ellipsis.circle.fill", panes: rest)) }
        return folders
    }()

    static func containing(_ pane: Pane) -> ScreenFolder? { all.first { $0.panes.contains(pane) } }
    static func named(_ id: String?) -> ScreenFolder? { all.first { $0.id == id } }
}

struct ScreensSection: View {
    @ObservedObject private var jarvis = Jarvis.shared

    var body: some View {
        if let pane = jarvis.screen {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    let folder = ScreenFolder.named(jarvis.screenFolder) ?? ScreenFolder.containing(pane)
                    Button { _ = jarvis.screensBack() } label: { Label((folder?.title ?? "All screens").uppercased(), systemImage: "chevron.left") }
                        .buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                        .gestureTarget("screens.back", title: "Back") { _ = jarvis.screensBack() }
                    Image(systemName: pane.symbol).foregroundStyle(JarvisStyle.cyan)
                    Text(pane.title.uppercased()).font(JarvisStyle.label(13)).tracking(3).foregroundStyle(JarvisStyle.text)
                    Spacer()
                }
                PaneScreen(pane: pane)
                    .id(pane)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(JarvisStyle.cyan.opacity(0.35)))
                    .gestureTarget("screen.\(pane.rawValue)", title: pane.title, detail: { pane.blurb }) {}
            }
        } else if let folder = ScreenFolder.named(jarvis.screenFolder) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Button { jarvis.screenFolder = nil } label: { Label("ALL FOLDERS", systemImage: "chevron.left") }
                        .buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                        .gestureTarget("folders.back", title: "All folders") { jarvis.screenFolder = nil }
                    Image(systemName: folder.symbol).foregroundStyle(JarvisStyle.cyan)
                    Text(folder.title.uppercased()).font(JarvisStyle.label(13)).tracking(3).foregroundStyle(JarvisStyle.text)
                    Text("\(folder.panes.count) SCREENS").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                    Spacer()
                }
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                        ForEach(folder.panes) { pane in paneTile(pane) }
                    }
                    .padding(.bottom, 30)
                }
                .jarvisScrollable()
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                    ForEach(ScreenFolder.all) { folder in folderTile(folder) }
                }
                .padding(.bottom, 30)
            }
            .jarvisScrollable()
        }
    }

    private func folderTile(_ folder: ScreenFolder) -> some View {
        Button { jarvis.screenFolder = folder.id } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: folder.symbol).font(.system(size: 22))
                    Spacer()
                    Text("\(folder.panes.count)").font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.dim)
                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(JarvisStyle.dim)
                }
                .foregroundStyle(JarvisStyle.cyan)
                Text(folder.title.uppercased()).font(JarvisStyle.label(14)).tracking(2).foregroundStyle(JarvisStyle.text)
                // A peek at what's inside, like a folder on the iPhone.
                HStack(spacing: 10) {
                    ForEach(folder.panes.prefix(7)) { pane in
                        Image(systemName: pane.symbol).font(.system(size: 13)).foregroundStyle(JarvisStyle.cyan.opacity(0.75))
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 5).fill(JarvisStyle.cyan.opacity(0.08)))
                    }
                }
                Text(folder.panes.map(\.title).joined(separator: " · ")).font(.system(size: 11, weight: .light))
                    .foregroundStyle(JarvisStyle.dim).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(minHeight: 150, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.03, green: 0.09, blue: 0.14).opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(JarvisStyle.cyan.opacity(0.3)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .gestureTarget("folder.\(folder.id)", title: folder.title, detail: { folder.panes.map(\.title).joined(separator: ", ") }) { jarvis.screenFolder = folder.id }
    }

    private func paneTile(_ pane: Pane) -> some View {
        Button { jarvis.screen = pane } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: pane.symbol).font(.system(size: 18))
                    Spacer()
                    Rectangle().fill(JarvisStyle.cyan.opacity(0.5)).frame(width: 14, height: 1)
                }
                .foregroundStyle(JarvisStyle.cyan)
                Text(pane.title.uppercased()).font(JarvisStyle.label(12)).tracking(1.5).foregroundStyle(JarvisStyle.text)
                Text(pane.blurb).font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(minHeight: 96, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.03, green: 0.09, blue: 0.14).opacity(0.62)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(JarvisStyle.cyan.opacity(0.25)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .gestureTarget("pane.\(pane.rawValue)", title: pane.title, detail: { pane.blurb }) { jarvis.screen = pane }
    }
}

// MARK: - Chats

/// Past conversations with Joey: "New chat" keeps the current one here and starts fresh.
struct SavedChat: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var title: String
    var lines: [ChatLine]
}

@MainActor
final class ChatArchive: ObservableObject {
    static let shared = ChatArchive()
    @Published private(set) var chats: [SavedChat] = []

    private var url: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("chats.json")
    }

    private init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([SavedChat].self, from: data) { chats = saved }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(chats) { try? data.write(to: url, options: .atomic) }
    }

    /// Keeps the current conversation and starts an empty one.
    func newChat() {
        let lines = AppStore.shared.data.chat
        if lines.contains(where: { $0.role == .user }) {
            let first = lines.first(where: { $0.role == .user })?.text ?? "Chat"
            let title = first.count > 60 ? String(first.prefix(57)) + "…" : first
            chats.insert(SavedChat(date: lines.last?.date ?? Date(), title: title, lines: lines), at: 0)
            if chats.count > 200 { chats.removeLast(chats.count - 200) }
            save()
        }
        Assistant.shared.clearConversation()
    }

    /// Picks up an old conversation where it left off (the current one is kept first).
    func resume(_ chat: SavedChat) {
        newChat()
        chats.removeAll { $0.id == chat.id }
        save()
        Assistant.shared.restore(chat.lines)
    }

    func delete(_ chat: SavedChat) {
        chats.removeAll { $0.id == chat.id }
        save()
    }
}

/// New chat and past chats, for the classic Joey screen's menu.
struct ChatMenuItems: View {
    @ObservedObject private var archive = ChatArchive.shared
    var body: some View {
        Button("New chat (keep this one)") { archive.newChat() }
        if !archive.chats.isEmpty {
            Menu("Past chats") {
                ForEach(archive.chats.prefix(30)) { chat in
                    Button("\(chat.date.formatted(date: .abbreviated, time: .shortened))  \(chat.title)") { archive.resume(chat) }
                }
            }
        }
    }
}

// MARK: - Which window

@MainActor
enum JoeyInterface {
    /// "full" (full-screen Joey) or "classic" (the Life Dashboard window). One or the other, never both.
    static var choice: String {
        get { UserDefaults.standard.string(forKey: "interface") ?? "full" }
        set { UserDefaults.standard.set(newValue, forKey: "interface") }
    }
    static var fullScreen: Bool { choice == "full" }

    /// The classic window, if SwiftUI has made it.
    static func classicWindows() -> [NSWindow] {
        NSApp.windows.filter { window in
            !(window is JarvisWindow) && !(window is NSPanel) && !(window is KeyableWindow)
                && (window.identifier?.rawValue.hasPrefix("main") == true || window.title == "Life Dashboard")
        }
    }

    static func hideClassic() {
        classicWindows().forEach { $0.orderOut(nil) }
    }

    /// Switches to the other window now.
    @MainActor
    static func use(_ choice: String) {
        self.choice = choice
        if choice == "full" {
            Jarvis.shared.open()
        } else {
            Jarvis.shared.shutDown()
        }
    }
}

/// The "Window" choice, for Settings.
struct InterfaceSetting: View {
    @AppStorage("interface") private var choice = "full"
    var body: some View {
        Picker("Life Dashboard opens as", selection: Binding(get: { choice }, set: { JoeyInterface.use($0) })) {
            Text("Full-screen \(Jarvis.displayName) (recommended)").tag("full")
            Text("The classic window").tag("classic")
        }
        Text("One or the other, never both. Every screen and setting is in both.").font(.callout).foregroundStyle(.secondary)
    }
}
