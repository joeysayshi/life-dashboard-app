import SwiftUI
import AppKit
import SQLite3

// MARK: - The apps

/// Joey's chosen apps, with what Life Dashboard can do in each: open or quit them all, and
/// more where the app allows it (Chrome's tabs through AppleScript, Spotify through the Music
/// screen, WhatsApp chats through its links).
@MainActor
final class AppShelf: ObservableObject {
    static let shared = AppShelf()

    struct App: Identifiable, Hashable {
        let id: String          // bundle identifier
        let name: String
        let blurb: String
        /// Lives in the menu bar rather than the Dock.
        var menuBar = false
        /// Opened instead of the app when it's already running (its own "show window" link).
        var showURL: String? = nil
    }

    struct ChromeTab: Identifiable, Hashable {
        let window: Int
        let index: Int
        let title: String
        let url: String
        var id: String { "\(window)-\(index)" }
        var host: String { URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? url }
    }

    struct Contact: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        /// International format, digits only, e.g. 61412345678.
        var phone: String
    }

    static let apps: [App] = [
        App(id: "com.canva.CanvaDesktop", name: "Canva", blurb: "Quick graphics, posters and social posts"),
        App(id: "app.chenyuhao.CleanMyKeyboard", name: "CleanMyKeyboard", blurb: "Locks the keyboard so you can wipe it"),
        App(id: "com.elgato.StreamDeck", name: "Stream Deck", blurb: "Set up your Stream Deck's buttons", menuBar: true, showURL: "streamdeck://open/mainwindow"),
        App(id: "com.finetuneapp.FineTune", name: "FineTune", blurb: "Sound and volume, app by app", menuBar: true),
        App(id: "com.google.Chrome", name: "Google Chrome", blurb: "Your browser, with its open tabs"),
        App(id: "io.getpurge.app", name: "Purge", blurb: "Clears space on this Mac"),
        App(id: "com.cshariq.sapphire", name: "Sapphire", blurb: "Lives in the menu bar", menuBar: true),
        App(id: "com.mbezruchko.Snowhush", name: "Snowhush", blurb: "Lives in the menu bar", menuBar: true),
        App(id: "com.spotify.client", name: "Spotify", blurb: "Music, with controls right here"),
        App(id: "site.tracepad.osx", name: "Tracepad", blurb: "Your iPhone as a trackpad", menuBar: true),
        App(id: "net.whatsapp.WhatsApp", name: "WhatsApp", blurb: "Messages, and one-click chats"),
    ]

    @Published private(set) var running: Set<String> = []
    @Published private(set) var chromeTabs: [ChromeTab] = []
    @Published private(set) var chromeProblem: String?
    @Published var contacts: [Contact] {
        didSet { if let data = try? JSONEncoder().encode(contacts) { UserDefaults.standard.set(data, forKey: "apps.whatsappContacts") } }
    }

    private var observers: [NSObjectProtocol] = []
    private var icons: [String: NSImage] = [:]

    private init() {
        contacts = (UserDefaults.standard.data(forKey: "apps.whatsappContacts"))
            .flatMap { try? JSONDecoder().decode([Contact].self, from: $0) } ?? []
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppShelf.shared.refreshRunning() }
            })
        }
    }

    func refreshRunning() {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        running = Set(Self.apps.map(\.id).filter { ids.contains($0) })
    }

    func url(for app: App) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) }
    func isInstalled(_ app: App) -> Bool { url(for: app) != nil }

    func icon(for app: App) -> NSImage? {
        if let cached = icons[app.id] { return cached }
        guard let url = url(for: app) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        icons[app.id] = image
        return image
    }

    func open(_ app: App) {
        if running.contains(app.id), let link = app.showURL.flatMap(URL.init(string:)) {
            NSWorkspace.shared.open(link)
            return
        }
        guard let url = url(for: app) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    func quit(_ app: App) {
        NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == app.id }.forEach { $0.terminate() }
    }

    // MARK: Chrome

    /// Reads the open tabs. Only while Chrome is running, so it never opens Chrome by itself.
    func loadChromeTabs() async {
        guard running.contains("com.google.Chrome") else {
            chromeTabs = []
            chromeProblem = nil
            return
        }
        let script = """
        tell application "Google Chrome"
            set out to ""
            repeat with w from 1 to count windows
                repeat with t from 1 to count tabs of window w
                    set out to out & w & tab & t & tab & (title of tab t of window w) & tab & (URL of tab t of window w) & linefeed
                end repeat
            end repeat
            return out
        end tell
        """
        let result = await Shell.appleScript(script, timeout: 10)
        guard result.ok else {
            chromeProblem = "Allow Life Dashboard to control Google Chrome in System Settings, Privacy & Security, Automation."
            return
        }
        chromeProblem = nil
        chromeTabs = result.text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let w = Int(parts[0]), let t = Int(parts[1]) else { return nil }
            return ChromeTab(window: w, index: t, title: parts[2].isEmpty ? parts[3] : parts[2], url: parts[3])
        }
    }

    func showChromeTab(_ tab: ChromeTab) {
        Task {
            _ = await Shell.appleScript("""
            tell application "Google Chrome"
                set active tab index of window \(tab.window) to \(tab.index)
                set index of window \(tab.window) to 1
                activate
            end tell
            """)
        }
    }

    func openInChrome(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let chrome = url(for: Self.apps[4]) else { return }
        let target: URL?
        if trimmed.contains(".") && !trimmed.contains(" ") {
            target = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)")
        } else {
            var search = URLComponents(string: "https://www.google.com/search")!
            search.queryItems = [URLQueryItem(name: "q", value: trimmed)]
            target = search.url
        }
        guard let target else { return }
        NSWorkspace.shared.open([target], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    func closeChromeTab(_ tab: ChromeTab) {
        Task {
            _ = await Shell.appleScript("tell application \"Google Chrome\" to close tab \(tab.index) of window \(tab.window)")
            await loadChromeTabs()
        }
    }

    // MARK: Chrome bookmarks and history

    struct Bookmark: Identifiable, Hashable {
        let id: String
        let title: String
        let url: String
        let folder: String
    }

    struct HistoryItem: Identifiable, Hashable {
        let id: Int64
        let title: String
        let url: String
        let date: Date?
    }

    @Published private(set) var bookmarks: [Bookmark] = []
    @Published private(set) var history: [HistoryItem] = []

    /// Chrome's profile folder: Default, or the first other profile.
    private var chromeProfile: URL? {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome")
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []).filter { $0.hasPrefix("Profile ") }.sorted()
        return (["Default"] + others).map { base.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("History").path) }
    }

    /// Chrome's Bookmarks file is plain JSON.
    func loadBookmarks() {
        guard let file = chromeProfile?.appendingPathComponent("Bookmarks"),
              let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else { bookmarks = []; return }
        var found: [Bookmark] = []
        func walk(_ node: [String: Any], folder: String) {
            if (node["type"] as? String) == "url", let url = node["url"] as? String {
                found.append(Bookmark(id: (node["id"] as? String) ?? url, title: (node["name"] as? String) ?? url, url: url, folder: folder))
            }
            for child in node["children"] as? [[String: Any]] ?? [] {
                let name = (node["type"] as? String) == "folder" ? ((node["name"] as? String) ?? folder) : folder
                walk(child, folder: name)
            }
        }
        for key in ["bookmark_bar", "other", "synced"] {
            if let root = roots[key] as? [String: Any] { walk(root, folder: (root["name"] as? String) ?? "") }
        }
        bookmarks = found
    }

    /// Searches Chrome's history (a copy: Chrome keeps the file locked). Empty search = most recent.
    func searchHistory(_ query: String) {
        guard let source = chromeProfile?.appendingPathComponent("History") else { history = []; return }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("LifeDashboard-ChromeHistory.sqlite")
        try? FileManager.default.removeItem(at: copy)
        guard (try? FileManager.default.copyItem(at: source, to: copy)) != nil else { history = []; return }
        defer { try? FileManager.default.removeItem(at: copy) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { history = []; return }
        defer { sqlite3_close(db) }
        let sql = "SELECT id, title, url, last_visit_time FROM urls WHERE (title LIKE ?1 OR url LIKE ?1) AND hidden = 0 ORDER BY last_visit_time DESC LIMIT 40"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { history = []; return }
        defer { sqlite3_finalize(statement) }
        let pattern = "%\(query.trimmingCharacters(in: .whitespaces))%"
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, pattern, -1, transient)
        var items: [HistoryItem] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let url = sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? ""
            let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            // Chrome counts microseconds from 1601.
            let micro = sqlite3_column_int64(statement, 3)
            let date = micro > 0 ? Date(timeIntervalSince1970: Double(micro) / 1_000_000 - 11_644_473_600) : nil
            items.append(HistoryItem(id: sqlite3_column_int64(statement, 0), title: title.isEmpty ? url : title, url: url, date: date))
        }
        history = items
    }

    func openURLInChrome(_ url: String) {
        guard let target = URL(string: url), let chrome = self.url(for: Self.apps[4]) else { return }
        NSWorkspace.shared.open([target], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    // MARK: Disk space, for Purge

    var freeSpace: String? {
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " free on this Mac"
    }

    // MARK: WhatsApp

    static func digits(_ phone: String) -> String {
        var digits = phone.filter(\.isNumber)
        // Australian mobile written 04…: international is 614…
        if digits.hasPrefix("0") && digits.count == 10 { digits = "61" + digits.dropFirst() }
        return digits
    }

    func message(_ contact: Contact) {
        guard let url = URL(string: "whatsapp://send?phone=\(Self.digits(contact.phone))") else { return }
        NSWorkspace.shared.open(url)
    }

    func addContact(name: String, phone: String) {
        let digits = Self.digits(phone)
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, digits.count >= 8 else { return }
        contacts.append(Contact(name: name.trimmingCharacters(in: .whitespaces), phone: digits))
    }

    func removeContact(_ contact: Contact) {
        contacts.removeAll { $0.id == contact.id }
    }

    var homeDetail: String {
        let count = running.count
        return count == 0 ? "\(Self.apps.count) apps" : "\(count) of \(Self.apps.count) open"
    }
}

// MARK: - The screen

struct MyAppsView: View {
    @ObservedObject private var shelf = AppShelf.shared
    @ObservedObject private var spotify = SpotifyService.shared
    @EnvironmentObject var router: Router

    @State private var chromeAddress = ""
    @State private var chromeMode = "tabs"
    @State private var songSearch = ""
    @State private var newName = ""
    @State private var newPhone = ""

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 14)]

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    PageHeader("Apps", subtitle: "\(shelf.running.count) of \(AppShelf.apps.count) open right now.")

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(AppShelf.apps) { app in
                            AppTile(app: app)
                        }
                    }

                    // Joey's own apps (Joey, JoeyHub, Summarise…), wherever they are on this Mac.
                    OwnAppsSection()

                    if geo.size.width >= 1000 {
                        HStack(alignment: .top, spacing: Theme.gap) {
                            chromePanel
                            VStack(spacing: Theme.gap) {
                                spotifyPanel
                                whatsAppPanel
                            }
                            .frame(width: 380)
                        }
                    } else {
                        chromePanel
                        spotifyPanel
                        whatsAppPanel
                    }
                }
                .padding(Theme.pagePadding)
            }
        }
        .pageBackground()
        .task {
            shelf.refreshRunning()
            await shelf.loadChromeTabs()
        }
        .onChange(of: shelf.running) { _, _ in
            Task { await shelf.loadChromeTabs() }
        }
    }

    // MARK: Chrome

    private var chromePanel: some View {
        Panel("Chrome tabs", trailing: {
            Button {
                Task { await shelf.loadChromeTabs() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Read the tabs again")
        }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(chromeMode == "tabs" ? "Search Google or type an address" : (chromeMode == "bookmarks" ? "Filter bookmarks" : "Search your history"), text: $chromeAddress)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            if chromeMode == "tabs" {
                                shelf.openInChrome(chromeAddress)
                                chromeAddress = ""
                            }
                        }
                        .onChange(of: chromeAddress) { _, text in
                            if chromeMode == "history" { shelf.searchHistory(text) }
                        }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))

                Picker("", selection: $chromeMode) {
                    Text("Open tabs").tag("tabs")
                    Text("Bookmarks").tag("bookmarks")
                    Text("History").tag("history")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: chromeMode) { _, mode in
                    if mode == "bookmarks" { shelf.loadBookmarks() }
                    if mode == "history" { shelf.searchHistory(chromeAddress) }
                }

                if chromeMode == "bookmarks" {
                    linkList(shelf.bookmarks.filter { chromeAddress.isEmpty || $0.title.localizedCaseInsensitiveContains(chromeAddress) || $0.url.localizedCaseInsensitiveContains(chromeAddress) }
                        .prefix(60).map { LinkRow(id: $0.id, title: $0.title, detail: $0.folder.isEmpty ? (URL(string: $0.url)?.host ?? $0.url) : $0.folder, url: $0.url) },
                             empty: "No bookmarks found.")
                } else if chromeMode == "history" {
                    linkList(shelf.history.map { LinkRow(id: String($0.id), title: $0.title, detail: ($0.date.map { $0.formatted(.relative(presentation: .named)) } ?? "") + "  " + (URL(string: $0.url)?.host ?? ""), url: $0.url) },
                             empty: "Nothing in your history matches.")
                } else if let problem = shelf.chromeProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !shelf.running.contains("com.google.Chrome") {
                    Text("Chrome isn't open. Its tabs show here when it is.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if shelf.chromeTabs.isEmpty {
                    Text("No tabs open.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 2) {
                        ForEach(shelf.chromeTabs) { tab in
                            Button {
                                shelf.showChromeTab(tab)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(String(tab.host.prefix(1)).uppercased())
                                        .font(.caption.weight(.bold))
                                        .frame(width: 22, height: 22)
                                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.seriesA.opacity(0.15)))
                                        .foregroundStyle(Theme.seriesA)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tab.title)
                                            .lineLimit(1)
                                        Text(tab.host)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    if shelf.chromeTabs.contains(where: { $0.window != 1 }) {
                                        Text("Window \(tab.window)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Button {
                                        shelf.closeChromeTab(tab)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Close this tab")
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
                        }
                    }
                    Text("\(shelf.chromeTabs.count) tabs. Click one to jump to it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    struct LinkRow: Identifiable {
        let id: String
        let title: String
        let detail: String
        let url: String
    }

    private func linkList(_ rows: [LinkRow], empty: String) -> some View {
        VStack(spacing: 2) {
            if rows.isEmpty {
                Text(empty)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(rows) { row in
                Button {
                    shelf.openURLInChrome(row.url)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).lineLimit(1)
                        Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
            }
        }
    }

    // MARK: Spotify

    private var spotifyPanel: some View {
        Panel("Spotify", trailing: {
            Button("Music screen") { router.pane = .music }
                .buttonStyle(.borderless)
        }) {
            if let track = spotify.now {
                HStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.good.gradient))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name).lineLimit(1)
                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        control("backward.fill") { _ = await spotify.previous() }
                        control(track.isPlaying ? "pause.fill" : "play.fill") { _ = await spotify.toggle() }
                        control("forward.fill") { _ = await spotify.next() }
                    }
                }
            } else {
                Text(spotify.isConnected ? "Nothing playing." : "Connect Spotify on the Music screen to control it here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if spotify.isConnected {
                TextField("Search and play a song, artist or playlist", text: $songSearch)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        spotify.search(songSearch)
                        songSearch = ""
                    }
            }
        }
        .onAppear { spotify.attach() }
        .onDisappear { spotify.detach() }
    }

    private func control(_ symbol: String, _ action: @escaping () async -> Void) -> some View {
        Button {
            Task {
                await action()
                await spotify.refresh()
            }
        } label: {
            Image(systemName: symbol).frame(width: 26, height: 22)
        }
        .buttonStyle(.borderless)
    }

    // MARK: WhatsApp panel

    private var whatsAppPanel: some View {
        Panel("WhatsApp", trailing: {
            Button("Chats and sending") { router.pane = .whatsapp }
                .buttonStyle(.borderless)
        }) {
            VStack(alignment: .leading, spacing: 10) {
                if shelf.contacts.isEmpty {
                    Text("Add people you message most for a one-click chat.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(shelf.contacts) { contact in
                        HStack(spacing: 10) {
                            Text(String(contact.name.prefix(1)).uppercased())
                                .font(.callout.weight(.semibold))
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(Theme.good.opacity(0.18)))
                                .foregroundStyle(Theme.good)
                            Text(contact.name)
                            Spacer()
                            Button("Message") { shelf.message(contact) }
                            Button {
                                shelf.removeContact(contact)
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove")
                        }
                    }
                }
                HStack(spacing: 6) {
                    TextField("Name", text: $newName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Mobile, e.g. 0412 345 678", text: $newPhone)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        shelf.addContact(name: newName, phone: newPhone)
                        newName = ""
                        newPhone = ""
                    }
                    .disabled(newName.isEmpty || AppShelf.digits(newPhone).count < 8)
                }
                Text("Opens the chat in WhatsApp; nothing is sent until you send it there. Numbers stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - A tile

private struct AppTile: View {
    @ObservedObject private var shelf = AppShelf.shared
    let app: AppShelf.App
    @State private var hovering = false

    private var isRunning: Bool { shelf.running.contains(app.id) }
    private var installed: Bool { shelf.isInstalled(app) }

    var body: some View {
        Button {
            shelf.open(app)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Group {
                        if let icon = shelf.icon(for: app) {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                        } else {
                            Image(systemName: "app.dashed")
                                .resizable()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(hovering ? 0.25 : 0.12), radius: hovering ? 8 : 4, y: 3)
                    .scaleEffect(hovering ? 1.06 : 1)
                    Spacer()
                    if isRunning {
                        HStack(spacing: 4) {
                            Circle().fill(Theme.good).frame(width: 6, height: 6)
                            Text("Open").font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.good.opacity(0.14)))
                        .foregroundStyle(Theme.good)
                    } else if app.menuBar {
                        Image(systemName: "menubar.rectangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Lives in the menu bar")
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(installed ? (app.id == "io.getpurge.app" ? (shelf.freeSpace ?? app.blurb) : app.blurb) : "Not installed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Theme.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(isRunning ? Theme.good.opacity(0.45) : Theme.hairline, lineWidth: isRunning ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!installed)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .contextMenu {
            Button("Open") { shelf.open(app) }
            if isRunning {
                Button("Quit") { shelf.quit(app) }
            }
            if let url = shelf.url(for: app) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        .help(isRunning ? "Click to bring \(app.name) forward. Right-click to quit." : "Click to open \(app.name)")
    }
}
