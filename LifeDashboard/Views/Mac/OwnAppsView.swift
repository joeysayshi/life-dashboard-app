import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - The apps Joey made

/// Joey's own apps (Joey, JoeyHub, Summarise, BirthdayRun, Jarvis Orb, plus any he adds): found
/// wherever they are on this Mac (Applications, or a build inside a project folder), opened with
/// one click on the Apps screen or from ⌘K. Summarise can also be handed text from ⌘K.
/// Read only: it never builds, moves or changes an app. Choices live in UserDefaults ownApps.*.
@MainActor
final class OwnApps: ObservableObject {
    static let shared = OwnApps()

    /// One of the apps Joey asked for by name.
    struct Known {
        let name: String
        /// Names it may go by, lower case with spaces, dashes and underscores taken out.
        let names: [String]
        let symbol: String
    }

    nonisolated static let known: [Known] = [
        Known(name: "Joey", names: ["joey"], symbol: "sparkles"),
        Known(name: "JoeyHub", names: ["joeyhub"], symbol: "square.grid.3x3.fill"),
        Known(name: "Summarise", names: ["summarise", "summarize", "summariser", "summarizer"], symbol: "text.append"),
        Known(name: "BirthdayRun", names: ["birthdayrun"], symbol: "gift.fill"),
        Known(name: "Jarvis Orb", names: ["jarvisorb", "jarvis"], symbol: "circle.hexagongrid.fill"),
    ]

    /// An app on the shelf, found or not.
    struct Item: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let symbol: String
        var url: URL?
        var bundleID: String?
        /// Joey picked this copy by hand (rather than it being found).
        var chosen = false
        /// Added by Joey, not one of the five he named.
        var isExtra = false
        /// Where it lives, in words: "Applications", "Built in Downloads/JoeyHub".
        var place: String = ""
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var running: Set<String> = []
    @Published private(set) var isSearching = false
    /// Project folders (in Downloads) with the same name as an app, for "Open project".
    @Published private(set) var projects: [String: FoundProject] = [:]

    /// Shows the apps and the Summarise row in ⌘K.
    @Published var inSearch: Bool {
        didSet { UserDefaults.standard.set(inSearch, forKey: "ownApps.search") }
    }

    private var lastSearch: Date = .distantPast
    private var icons: [String: NSImage] = [:]
    private var observers: [NSObjectProtocol] = []

    /// name → path of a copy Joey chose by hand.
    private var chosen: [String: String] {
        get { (UserDefaults.standard.dictionary(forKey: "ownApps.chosen") as? [String: String]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "ownApps.chosen") }
    }
    /// Paths of apps Joey added himself.
    private var extras: [String] {
        get { UserDefaults.standard.stringArray(forKey: "ownApps.extra") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "ownApps.extra") }
    }
    /// Names hidden from the shelf.
    var hidden: [String] {
        get { UserDefaults.standard.stringArray(forKey: "ownApps.hidden") ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: "ownApps.hidden")
            objectWillChange.send()
        }
    }

    var shown: [Item] { items.filter { !hidden.contains($0.name) } }
    var foundCount: Int { shown.filter { $0.url != nil }.count }

    private init() {
        inSearch = UserDefaults.standard.object(forKey: "ownApps.search") as? Bool ?? true
        items = Self.known.map { Item(name: $0.name, symbol: $0.symbol) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { OwnApps.shared.refreshRunning() }
            })
        }
    }

    // MARK: Finding them

    func refreshIfStale() {
        if Date().timeIntervalSince(lastSearch) > 120 { refresh() }
    }

    func refresh() {
        guard !isSearching else { return }
        isSearching = true
        lastSearch = Date()
        let chosen = self.chosen
        let extras = self.extras
        Task {
            let candidates = await OwnApps.candidates()
            let found = await Task.detached(priority: .utility) { OwnApps.pick(from: candidates) }.value
            var list: [Item] = []
            for known in Self.known {
                var item = Item(name: known.name, symbol: known.symbol)
                if let path = chosen[known.name], FileManager.default.fileExists(atPath: path) {
                    item.url = URL(fileURLWithPath: path)
                    item.chosen = true
                } else {
                    item.url = found[known.name]
                }
                list.append(item)
            }
            for path in extras where FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                let name = url.deletingPathExtension().lastPathComponent
                guard !list.contains(where: { $0.url?.path == path || $0.name == name }) else { continue }
                list.append(Item(name: name, symbol: "app.fill", url: url, chosen: true, isExtra: true))
            }
            for index in list.indices {
                if let url = list[index].url {
                    list[index].bundleID = Bundle(url: url)?.bundleIdentifier
                    list[index].place = OwnApps.place(of: url)
                }
            }
            items = list
            isSearching = false
            refreshRunning()
            await findProjects()
        }
    }

    func refreshRunning() {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        running = Set(items.compactMap(\.bundleID).filter { ids.contains($0) })
    }

    func isRunning(_ item: Item) -> Bool { item.bundleID.map { running.contains($0) } ?? false }

    /// Project folders in Downloads named like one of the apps, so a missing app can open its project.
    private func findProjects() async {
        let all = await ProjectScanner.scan(ProjectScanner.defaultFolder)
        var matches: [String: FoundProject] = [:]
        for item in items {
            let names = Self.known.first(where: { $0.name == item.name })?.names ?? [Self.squash(item.name)]
            if let project = all.first(where: { names.contains(Self.squash($0.name)) }) {
                matches[item.name] = project
            }
        }
        projects = matches
    }

    /// "Jarvis Orb" → "jarvisorb".
    nonisolated static func squash(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Every Mac app in the usual places, plus what Spotlight knows of in the home folder
    /// (so builds inside project folders are found too).
    nonisolated private static func candidates() async -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var paths = Set<String>()
        let query = "kMDItemContentType == \"com.apple.application-bundle\""
        for root in [home.path, "/Applications"] {
            let result = await Shell.run("/usr/bin/mdfind", ["-onlyin", root, query], timeout: 20)
            if result.ok { result.text.split(separator: "\n").forEach { paths.insert(String($0)) } }
        }
        // Spotlight can miss build folders, so look in Xcode's own build folder as well.
        let derived = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        let manager = FileManager.default
        for project in (try? manager.contentsOfDirectory(atPath: derived.path)) ?? [] {
            let products = derived.appendingPathComponent(project).appendingPathComponent("Build/Products")
            for configuration in (try? manager.contentsOfDirectory(atPath: products.path)) ?? [] {
                let folder = products.appendingPathComponent(configuration)
                for entry in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where entry.hasSuffix(".app") {
                    paths.insert(folder.appendingPathComponent(entry).path)
                }
            }
        }
        for root in ["/Applications", home.appendingPathComponent("Applications").path] {
            for entry in (try? manager.contentsOfDirectory(atPath: root)) ?? [] where entry.hasSuffix(".app") {
                paths.insert(root + "/" + entry)
            }
        }
        return paths.map { URL(fileURLWithPath: $0) }
    }

    /// The best copy of each named app: Applications first, then your own Applications folder,
    /// then the newest build anywhere else. Skips iPhone builds, apps inside apps and the Bin.
    nonisolated private static func pick(from candidates: [URL]) -> [String: URL] {
        let skip = ["/.Trash/", "-iphoneos/", "-iphonesimulator/", "/Index.noindex/", "/.feature-backups/", "/Intermediates.noindex/"]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var best: [String: (rank: Int, date: Date, url: URL)] = [:]
        for url in candidates {
            let path = url.path
            guard url.pathExtension == "app",
                  !skip.contains(where: { path.contains($0) }),
                  !url.deletingLastPathComponent().path.contains(".app") else { continue }
            let info = Bundle(url: url)?.infoDictionary
            if (info?["LSRequiresIPhoneOS"] as? Bool) == true { continue }
            if (info?["CFBundleIdentifier"] as? String) == Bundle.main.bundleIdentifier { continue }
            var names = [squash(url.deletingPathExtension().lastPathComponent)]
            if let shown = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String) {
                names.append(squash(shown))
            }
            guard let known = known.first(where: { k in names.contains(where: { k.names.contains($0) }) }) else { continue }
            let rank = path.hasPrefix("/Applications/") ? 0 : (path.hasPrefix(home + "/Applications/") ? 1 : 2)
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if let current = best[known.name] {
                if rank > current.rank || (rank == current.rank && date <= current.date) { continue }
            }
            best[known.name] = (rank, date, url)
        }
        return best.mapValues(\.url)
    }

    /// Where an app lives, in a few words.
    nonisolated static func place(of url: URL) -> String {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix("/Applications/") { return "In Applications" }
        if path.hasPrefix(home + "/Applications/") { return "In your Applications folder" }
        if path.contains("/DerivedData/") { return "Built by Xcode" }
        if path.hasPrefix(home + "/") {
            let parts = path.dropFirst(home.count + 1).split(separator: "/")
            if parts.count > 2 { return "Built in \(parts[0])/\(parts[1])" }
            return "In \(parts.first ?? "your home folder")"
        }
        return "On this Mac"
    }

    // MARK: Doing things

    func icon(for item: Item) -> NSImage? {
        guard let url = item.url else { return nil }
        if let cached = icons[url.path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 64, height: 64)
        icons[url.path] = image
        return image
    }

    func item(named name: String) -> Item? { items.first { $0.name == name } }

    func open(_ item: Item) {
        guard let url = item.url else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if error != nil {
                Task { @MainActor in LauncherHUD.show("\(item.name) didn't open", symbol: "exclamationmark.triangle.fill") }
            }
        }
    }

    func quit(_ item: Item) {
        guard let id = item.bundleID else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
    }

    func showInFinder(_ item: Item) {
        guard let url = item.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Asks which copy of an app to use (or, with no item, which app to add).
    func choose(for item: Item?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = item?.url?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/Applications")
        panel.message = item.map { "Where is \($0.name)?" } ?? "Pick an app you made to add to the shelf"
        panel.prompt = item == nil ? "Add" : "Use This"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let item, !item.isExtra {
            chosen[item.name] = url.path
        } else if let item, item.isExtra, let old = item.url {
            extras = extras.map { $0 == old.path ? url.path : $0 }
        } else if !extras.contains(url.path) {
            extras.append(url.path)
        }
        refresh()
    }

    /// Goes back to finding the app by itself.
    func forgetChoice(_ item: Item) {
        var all = chosen
        all[item.name] = nil
        chosen = all
        refresh()
    }

    func remove(_ item: Item) {
        if item.isExtra, let url = item.url {
            extras.removeAll { $0 == url.path }
            items.removeAll { $0.name == item.name }
        } else {
            hidden = hidden + [item.name]
        }
    }

    func showAllHidden() { hidden = [] }

    func openProject(for item: Item) {
        guard let project = projects[item.name] else { return }
        ProjectScanner.open(project)
    }

    // MARK: Summarise

    /// The text-taking Service Summarise offers in its Services menu, if it has one.
    nonisolated private static func textService(in app: URL) -> String? {
        let services = Bundle(url: app)?.infoDictionary?["NSServices"] as? [[String: Any]] ?? []
        let textTypes: Set<String> = ["NSStringPboardType", "NSPasteboardTypeString", "public.utf8-plain-text", "public.plain-text", "public.text"]
        for service in services {
            let sends = Set(service["NSSendTypes"] as? [String] ?? [])
            guard !sends.isDisjoint(with: textTypes),
                  let name = (service["NSMenuItem"] as? [String: String])?["default"] else { continue }
            return name
        }
        return nil
    }

    var hasSummarise: Bool { item(named: "Summarise")?.url != nil }

    /// Hands text to Summarise: straight through its Services entry when it has one, otherwise
    /// it goes on the clipboard and Summarise opens, ready for ⌘V. Nothing leaves the Mac here.
    func summarise(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let app = item(named: "Summarise"), let url = app.url else {
            LauncherHUD.show("Summarise isn't on this Mac. Find it on the Apps screen", symbol: "exclamationmark.triangle.fill")
            Router.shared.pane = .apps
            return
        }
        if !text.isEmpty, let service = Self.textService(in: url) {
            let board = NSPasteboard(name: NSPasteboard.Name("LifeDashboard.summarise"))
            board.clearContents()
            board.setString(text, forType: .string)
            if NSPerformService(service, board) {
                LauncherHUD.show("Sent to Summarise", symbol: "text.append")
                return
            }
        }
        open(app)
        if text.isEmpty {
            LauncherHUD.show("Opened Summarise", symbol: "text.append")
        } else {
            Paste.copy(text, message: "Copied. Paste it into Summarise with ⌘V")
        }
    }

    // MARK: ⌘K

    /// Rows for the apps that the box doesn't already list as Applications, and Summarise Clipboard.
    func paletteCommands() -> [PaletteCommand] {
        guard inSearch else { return [] }
        let listed = Set(AppIndex.shared.apps.map { $0.url.path })
        var list: [PaletteCommand] = []
        for item in shown {
            guard let url = item.url, !listed.contains(url.resolvingSymlinksInPath().path) else { continue }
            var actions: [PaletteAction] = [PaletteAction(title: "Show in Finder", symbol: "folder") { OwnApps.shared.showInFinder(item) }]
            if isRunning(item) {
                actions.insert(PaletteAction(title: "Quit \(item.name)", symbol: "xmark.circle") { OwnApps.shared.quit(item) }, at: 0)
            }
            list.append(PaletteCommand(id: "ownapps.open.\(item.name)", title: item.name, subtitle: "Your app · \(item.place)",
                                       symbol: item.symbol, group: "Your Apps",
                                       keywords: "my own app open launch made built " + (Self.known.first { $0.name == item.name }?.names.joined(separator: " ") ?? ""),
                                       icon: icon(for: item), accessory: "Your App", verb: "Open Application", actions: actions, boost: 2) {
                OwnApps.shared.open(item)
            })
        }
        if let app = item(named: "Summarise"), app.url != nil {
            list.append(PaletteCommand(id: "ownapps.summarise.clipboard", title: "Summarise Clipboard",
                                       subtitle: "Hands what you copied to your Summarise app",
                                       symbol: "text.append", group: "Your Apps", keywords: "summarise summarize summary tldr clipboard copied",
                                       icon: icon(for: app), accessory: "Summarise", verb: "Summarise") {
                OwnApps.shared.summarise(NSPasteboard.general.string(forType: .string) ?? "")
            })
        }
        return list
    }

    /// "summarise <text>" (or summarize, tldr) → a row at the very top that hands the text to Summarise.
    func instantRows(_ text: String) -> [PaletteCommand] {
        guard inSearch, let app = item(named: "Summarise"), app.url != nil else { return [] }
        let lower = text.lowercased()
        guard let prefix = ["summarise ", "summarize ", "tldr ", "tl;dr "].first(where: { lower.hasPrefix($0) }) else { return [] }
        let words = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard words.count >= 2 else { return [] }
        let preview = words.count > 60 ? String(words.prefix(60)) + "…" : words
        return [PaletteCommand(id: "ownapps.summarise", title: "Summarise \u{201C}\(preview)\u{201D}",
                               subtitle: "In your Summarise app", symbol: "text.append", group: "Your Apps",
                               icon: icon(for: app), accessory: "Summarise", verb: "Summarise",
                               actions: [PaletteAction(title: "Ask Joey to Summarise Instead", symbol: Pane.joey.symbol) {
                                   Assistant.shared.send("Summarise this:\n\n\(words)")
                                   Router.shared.pane = .joey
                               }],
                               remember: false) {
            OwnApps.shared.summarise(words)
        }]
    }
}

// MARK: - On the Apps screen

/// "Your own apps" on the Apps screen: a tile for each, and a box to hand text to Summarise.
struct OwnAppsSection: View {
    @ObservedObject private var own = OwnApps.shared
    @State private var summariseText = ""

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Your own apps")
                    .font(.headline)
                Text(own.isSearching ? "Looking…" : "\(own.foundCount) of \(own.shown.count) found on this Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Toggle("In ⌘K", isOn: $own.inSearch)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Show your apps and Summarise in the ⌘K box")
                Button {
                    own.choose(for: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add another app you made")
                Button {
                    own.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(own.isSearching)
                .help("Look for them again")
            }

            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(own.shown) { item in
                    OwnAppTile(item: item)
                }
            }

            if own.hasSummarise {
                HStack(spacing: 8) {
                    Image(systemName: "text.append")
                        .foregroundStyle(.secondary)
                    TextField("Paste text to summarise, or type \u{201C}summarise …\u{201D} in ⌘K", text: $summariseText)
                        .textFieldStyle(.plain)
                        .onSubmit(send)
                    Button("Summarise", action: send)
                        .disabled(summariseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
            }

            if !own.hidden.isEmpty {
                Button("Show \(own.hidden.count) hidden") { own.showAllHidden() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .onAppear { own.refreshIfStale() }
    }

    private func send() {
        let text = summariseText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        own.summarise(text)
        summariseText = ""
    }
}

/// One of Joey's apps, drawn like the tiles above it.
private struct OwnAppTile: View {
    @ObservedObject private var own = OwnApps.shared
    let item: OwnApps.Item
    @State private var hovering = false

    private var found: Bool { item.url != nil }
    private var isRunning: Bool { own.isRunning(item) }
    private var project: FoundProject? { own.projects[item.name] }

    var body: some View {
        Button {
            if found { own.open(item) } else { own.choose(for: item) }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Group {
                        if let icon = own.icon(for: item) {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                        } else {
                            Image(systemName: item.symbol)
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 52, height: 52)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                        }
                    }
                    .frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(found ? (hovering ? 0.25 : 0.12) : 0), radius: hovering ? 8 : 4, y: 3)
                    .scaleEffect(hovering && found ? 1.06 : 1)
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
                    } else if item.chosen {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("You picked this copy")
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(found ? item.place : (project != nil ? "Not built yet. Right-click to open its project" : "Not found. Click to show where it is"))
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
            .opacity(found ? 1 : 0.75)
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .contextMenu {
            if found {
                Button("Open") { own.open(item) }
                if isRunning {
                    Button("Quit") { own.quit(item) }
                }
                Button("Show in Finder") { own.showInFinder(item) }
            }
            if project != nil {
                Button("Open Its Project") { own.openProject(for: item) }
            }
            Divider()
            Button(found ? "Use a Different Copy…" : "Show Where It Is…") { own.choose(for: item) }
            if item.chosen && !item.isExtra {
                Button("Find It Automatically") { own.forgetChoice(item) }
            }
            Button(item.isExtra ? "Remove from Shelf" : "Hide") { own.remove(item) }
        }
        .help(found ? (isRunning ? "Click to bring \(item.name) forward. Right-click for more." : "Click to open \(item.name)") : "Click to show Life Dashboard where \(item.name) is")
    }
}
