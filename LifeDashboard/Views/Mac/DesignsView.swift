import SwiftUI
import QuickLookThumbnailing
import Combine

/// Which app a design belongs to. Figma, Canva and Affinity are the main three; Photoshop,
/// Illustrator, Sketch, Pixelmator and Adobe XD files count as "Other" and can be switched off.
enum DesignApp: String, CaseIterable, Identifiable {
    case figma, canva, affinity, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .figma: return "Figma"
        case .canva: return "Canva"
        case .affinity: return "Affinity"
        case .other: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .figma: return "pencil.and.outline"
        case .canva: return "paintpalette.fill"
        case .affinity: return "triangle.fill"
        case .other: return "paintbrush.pointed.fill"
        }
    }

    var color: Color {
        switch self {
        case .figma: return Color(light: 0x9747FF, dark: 0xB57BFF)
        case .canva: return Color(light: 0x7D2AE8, dark: 0x9B5CF0)
        case .affinity: return Theme.seriesA
        case .other: return Theme.ember
        }
    }
}

/// One design: a file on this Mac, or a Figma or Canva design on the web.
struct DesignFile: Identifiable, Hashable {
    /// The file's path, or "figma:<key>" / "canva:<id>" for web designs.
    var id: String
    var name: String
    var app: DesignApp
    /// "Affinity Designer", "Figma file", "Canva design"...
    var kind: String
    /// Set for files on this Mac.
    var path: String?
    /// Set for web designs.
    var link: URL?
    var date: Date
    /// Where it was found: a folder name, "Figma app", "Browser" or "Canva tab".
    var place: String

    var isLocal: Bool { path != nil }
}

/// Recent design files from Figma, Canva and Affinity in one list. Files on this Mac are found
/// with Spotlight (read only, never moved or changed); Figma designs come from the Figma app's
/// own list of open tabs and from the Browser's history; Canva designs from the Canva tab and
/// the Browser's history. Nothing goes online and nothing leaves the Mac.
@MainActor
final class DesignFiles: ObservableObject {
    static let shared = DesignFiles()

    @Published private(set) var files: [DesignFile] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastScan: Date?
    /// QuickLook previews of files on this Mac, by path.
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var pinned: Set<String>
    @Published private(set) var hidden: Set<String>

    /// Settings (Mac only).
    static let othersKey = "designs.others"         // include Photoshop, Sketch and the rest
    static let canvaRecentKey = "designs.canvaRecent" // remember Canva designs opened in the Canva tab
    private static let pinnedKey = "designs.pinned"
    private static let hiddenKey = "designs.hidden"
    private static let canvaListKey = "designs.canvaList"

    /// File extensions and what they are.
    nonisolated static let kinds: [String: (DesignApp, String)] = [
        "fig": (.figma, "Figma file"),
        "af": (.affinity, "Affinity"),
        "afdesign": (.affinity, "Affinity Designer"),
        "afphoto": (.affinity, "Affinity Photo"),
        "afpub": (.affinity, "Affinity Publisher"),
        "aftemplate": (.affinity, "Affinity template"),
        "psd": (.other, "Photoshop"),
        "ai": (.other, "Illustrator"),
        "sketch": (.other, "Sketch"),
        "pxd": (.other, "Pixelmator Pro"),
        "xd": (.other, "Adobe XD"),
    ]

    private init() {
        let defaults = UserDefaults.standard
        pinned = Set(defaults.stringArray(forKey: Self.pinnedKey) ?? [])
        hidden = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
    }

    var includeOthers: Bool { UserDefaults.standard.object(forKey: Self.othersKey) as? Bool ?? true }

    /// For the tile on Home.
    var homeDetail: String {
        let count = files.filter { !hidden.contains($0.id) }.count
        return count == 0 ? "Figma, Canva, Affinity" : "\(count) recent"
    }

    // MARK: Pin and hide

    func togglePin(_ file: DesignFile) {
        if pinned.contains(file.id) { pinned.remove(file.id) } else { pinned.insert(file.id) }
        UserDefaults.standard.set(Array(pinned), forKey: Self.pinnedKey)
    }

    /// Only takes it off this list. The file itself is never touched.
    func hide(_ file: DesignFile) {
        hidden.insert(file.id)
        pinned.remove(file.id)
        UserDefaults.standard.set(Array(hidden), forKey: Self.hiddenKey)
        UserDefaults.standard.set(Array(pinned), forKey: Self.pinnedKey)
    }

    func showHiddenAgain() {
        hidden = []
        UserDefaults.standard.set([String](), forKey: Self.hiddenKey)
    }

    // MARK: Canva tab

    /// Called by the Canva tab when its page changes. Keeps the last 60 designs opened there
    /// (title, link and when), on this Mac only. Switch: designs.canvaRecent.
    func noteCanvaPage(url: URL?, title: String) {
        guard UserDefaults.standard.object(forKey: Self.canvaRecentKey) as? Bool ?? true,
              let url, url.host?.hasSuffix("canva.com") == true,
              let id = Self.canvaID(url) else { return }
        let name = Self.cleanTitle(title, app: .canva)
        guard !name.isEmpty else { return }
        var list = Self.loadCanvaList()
        list.removeAll { $0.url == Self.canvaLink(id).absoluteString }
        list.insert(SavedLink(title: name, url: Self.canvaLink(id).absoluteString), at: 0)
        if list.count > 60 { list.removeLast(list.count - 60) }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: Self.canvaListKey)
        }
    }

    private static func loadCanvaList() -> [SavedLink] {
        guard let data = UserDefaults.standard.data(forKey: canvaListKey) else { return [] }
        return (try? JSONDecoder().decode([SavedLink].self, from: data)) ?? []
    }

    // MARK: Scanning

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        let others = includeOthers
        let browsed = BrowserStore.shared.history
        let canvaTab = Self.loadCanvaList()
        Task {
            async let local = Self.findLocal(includeOthers: others)
            async let figmaApp = Self.figmaAppDesigns()
            var all = await local + figmaApp
            all += Self.webDesigns(from: browsed, place: "Browser")
            all += Self.webDesigns(from: canvaTab, place: "Canva tab")
            // Web designs seen in more than one place: keep the newest.
            var seen: [String: DesignFile] = [:]
            for file in all {
                if let old = seen[file.id], old.date >= file.date { continue }
                seen[file.id] = file
            }
            files = seen.values.sorted { $0.date > $1.date }
            lastScan = Date()
            isScanning = false
        }
    }

    /// Design files in your home folder changed in the last year, through Spotlight.
    nonisolated private static func findLocal(includeOthers: Bool) async -> [DesignFile] {
        let wanted = kinds.filter { includeOthers || $0.value.0 != .other }.keys.sorted()
        let query = wanted.map { "kMDItemFSName == \"*.\($0)\"c" }.joined(separator: " || ")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let result = await Shell.run("/usr/bin/mdfind", ["-onlyin", home, query], timeout: 20)
        guard result.ok else { return [] }
        let skip = ["/Library/", "/.Trash/", "/node_modules/", ".app/", "/DerivedData/", "/.feature-backups/", "/build/"]
        let yearAgo = Date().addingTimeInterval(-365 * 86_400)
        var found: [DesignFile] = []
        for path in result.text.split(separator: "\n").map(String.init) {
            guard !skip.contains(where: { path.contains($0) }) else { continue }
            let url = URL(fileURLWithPath: path)
            guard let info = kinds[url.pathExtension.lowercased()] else { continue }
            let (app, kind) = info
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isHiddenKey])
            if values?.isHidden == true { continue }
            let date = values?.contentModificationDate ?? .distantPast
            guard date > yearAgo else { continue }
            found.append(DesignFile(id: path, name: url.deletingPathExtension().lastPathComponent, app: app, kind: kind,
                                    path: path, link: nil, date: date,
                                    place: url.deletingLastPathComponent().lastPathComponent))
        }
        return Array(found.sorted { $0.date > $1.date }.prefix(300))
    }

    /// The designs the Figma app had open, read from its settings file (read only). Figma
    /// doesn't say when each was opened, so they take the time the file was last saved.
    nonisolated private static func figmaAppDesigns() async -> [DesignFile] {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Figma")
        var designs: [DesignFile] = []
        for name in ["settings.json", "app_state.json"] {
            let file = folder.appendingPathComponent(name)
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            for link in figmaLinks(in: text) {
                guard let design = figmaDesign(link, date: date, title: nil, place: "Figma app") else { continue }
                designs.append(design)
            }
        }
        return designs
    }

    nonisolated private static func figmaLinks(in text: String) -> [URL] {
        let pattern = #"https://(?:www\.)?figma\.com/(?:file|design|board|slides|proto|site|make)/[A-Za-z0-9]+(?:/[^"'\s\\?#]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).flatMap { URL(string: String(text[$0])) }
        }
    }

    /// Figma and Canva designs among saved pages (the Browser's history or the Canva tab's list).
    nonisolated private static func webDesigns(from links: [SavedLink], place: String) -> [DesignFile] {
        links.compactMap { link in
            guard let url = URL(string: link.url), let host = url.host else { return nil }
            if host.hasSuffix("figma.com") {
                return figmaDesign(url, date: link.date, title: link.title, place: place)
            }
            if host.hasSuffix("canva.com"), let id = canvaID(url) {
                let name = cleanTitle(link.title, app: .canva)
                return DesignFile(id: "canva:\(id)", name: name.isEmpty ? "Canva design" : name, app: .canva,
                                  kind: "Canva design", path: nil, link: canvaLink(id), date: link.date, place: place)
            }
            return nil
        }
    }

    nonisolated private static func figmaDesign(_ url: URL, date: Date, title: String?, place: String) -> DesignFile? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2,
              ["file", "design", "board", "slides", "proto", "site", "make"].contains(parts[0]) else { return nil }
        let key = parts[1]
        var name = cleanTitle(title ?? "", app: .figma)
        if name.isEmpty, parts.count >= 3 {
            name = (parts[2].removingPercentEncoding ?? parts[2]).replacingOccurrences(of: "-", with: " ")
        }
        let kinds = ["board": "FigJam board", "slides": "Figma Slides", "proto": "Figma prototype",
                     "site": "Figma Site", "make": "Figma Make"]
        let kind = kinds[parts[0]] ?? "Figma design"
        let kindPath = parts[0] == "file" ? "design" : parts[0]
        guard let link = URL(string: "https://www.figma.com/\(kindPath)/\(key)") else { return nil }
        return DesignFile(id: "figma:\(key)", name: name.isEmpty ? "Untitled" : name, app: .figma, kind: kind,
                          path: nil, link: link, date: date, place: place)
    }

    /// The design's id in a canva.com/design/<id>/... link.
    nonisolated private static func canvaID(_ url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, parts[0] == "design", parts[1].count >= 6 else { return nil }
        return parts[1]
    }

    nonisolated private static func canvaLink(_ id: String) -> URL {
        URL(string: "https://www.canva.com/design/\(id)/edit")!
    }

    /// Takes " – Figma" or " - Canva" off a page title.
    nonisolated private static func cleanTitle(_ title: String, app: DesignApp) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for ending in [" – \(app.title)", " - \(app.title)", " | \(app.title)", " — \(app.title)"] where text.hasSuffix(ending) {
            text = String(text.dropLast(ending.count))
        }
        if text.lowercased() == app.title.lowercased() || text == "New tab" { return "" }
        return text.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Previews

    /// A QuickLook preview of a file on this Mac (Affinity, Photoshop and Sketch files carry one).
    func loadThumbnail(for file: DesignFile) async {
        guard let path = file.path, thumbnails[path] == nil else { return }
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path),
                                                   size: CGSize(width: 160, height: 120),
                                                   scale: 2, representationTypes: .thumbnail)
        if let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage {
            thumbnails[path] = image
        }
    }

    // MARK: Opening

    func open(_ file: DesignFile) {
        if let path = file.path {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return
        }
        guard let link = file.link else { return }
        switch file.app {
        case .canva:
            CanvaStore.shared.tab.load(link)
            Router.shared.pane = .canva
        default:
            if let figma = Self.figmaApp {
                NSWorkspace.shared.open([link], withApplicationAt: figma, configuration: NSWorkspace.OpenConfiguration())
            } else {
                openInBrowser(file)
            }
        }
    }

    func openInBrowser(_ file: DesignFile) {
        guard let link = file.link else { return }
        BrowserStore.shared.newTab(link)
        Router.shared.pane = .browser
    }

    static var figmaApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.figma.Desktop")
    }

    /// The app icon for a file on this Mac or for the Figma app.
    func appIcon(for file: DesignFile) -> NSImage? {
        if let path = file.path {
            guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: path)) else { return nil }
            return NSWorkspace.shared.icon(forFile: app.path)
        }
        if file.app == .figma, let figma = Self.figmaApp { return NSWorkspace.shared.icon(forFile: figma.path) }
        return nil
    }
}

// MARK: - Screen

/// Designs: recent Figma, Canva and Affinity files in one list (sidebar, This Mac).
struct DesignsView: View {
    @ObservedObject private var designs = DesignFiles.shared
    @State private var filter: DesignApp?
    @State private var search = ""
    @AppStorage(DesignFiles.othersKey) private var includeOthers = true
    @AppStorage(DesignFiles.canvaRecentKey) private var rememberCanva = true
    private let pulse = Timer.publish(every: 120, on: .main, in: .common).autoconnect()

    private var visible: [DesignFile] {
        designs.files.filter { !designs.hidden.contains($0.id) && (includeOthers || $0.app != .other) }
    }

    private var shown: [DesignFile] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return visible
            .filter { filter == nil || $0.app == filter }
            .filter { needle.isEmpty || $0.name.lowercased().contains(needle) || $0.place.lowercased().contains(needle) }
            .sorted { a, b in
                let pinA = designs.pinned.contains(a.id), pinB = designs.pinned.contains(b.id)
                if pinA != pinB { return pinA }
                return a.date > b.date
            }
    }

    private var subtitle: String {
        let count = visible.count
        if count == 0 { return designs.isScanning ? "Looking for your designs…" : "Figma, Canva and Affinity files, newest first." }
        let apps = DesignApp.allCases.compactMap { app -> String? in
            let n = visible.filter { $0.app == app }.count
            return n == 0 ? nil : "\(n) \(app.title)"
        }
        return "\(count) recent design\(count == 1 ? "" : "s"): " + apps.joined(separator: ", ") + "."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Designs", subtitle: subtitle) {
                    HStack(spacing: 10) {
                        Picker("Show", selection: $filter) {
                            Text("All").tag(DesignApp?.none)
                            ForEach(DesignApp.allCases.filter { includeOthers || $0 != .other }) { app in
                                Text(app.title).tag(DesignApp?.some(app))
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        TextField("Filter", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 160)
                        Button {
                            designs.scan()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Look again")
                        .disabled(designs.isScanning)
                    }
                }

                if shown.isEmpty {
                    Surface {
                        if designs.isScanning && designs.files.isEmpty {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                        } else {
                            EmptyHint(symbol: "paintbrush.pointed",
                                      title: visible.isEmpty ? "No designs yet" : "Nothing matches",
                                      message: visible.isEmpty
                                        ? "Affinity and Figma files on this Mac show up here, and Figma and Canva designs once you open them in the Figma app, the Canva tab or the Browser."
                                        : "Try another filter or app.")
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.gap, alignment: .top)],
                          alignment: .leading, spacing: Theme.gap) {
                    ForEach(shown) { file in
                        DesignCard(file: file)
                    }
                }

                Panel("Where these come from") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Files on this Mac are found with Spotlight in your home folder (changed in the last year). Figma designs come from the Figma app's open tabs and the Browser; Canva designs from the Canva tab and the Browser. It's all read on this Mac; nothing goes online, and hiding a design never touches the file.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Toggle("Include Photoshop, Illustrator, Sketch, Pixelmator and Adobe XD files", isOn: $includeOthers)
                        Toggle("Remember Canva designs I open in the Canva tab", isOn: $rememberCanva)
                        HStack(spacing: 10) {
                            if !designs.hidden.isEmpty {
                                Button("Show \(designs.hidden.count) hidden again") { designs.showHiddenAgain() }
                            }
                            if let last = designs.lastScan {
                                Text("Looked \(last.formatted(.relative(presentation: .named)))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .controlSize(.small)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .task { designs.scan() }
        .onReceive(pulse) { _ in designs.scan() }
        .onChange(of: includeOthers) { _, _ in
            if filter == .other { filter = nil }
            designs.scan()
        }
    }
}

private struct DesignCard: View {
    let file: DesignFile
    @ObservedObject private var designs = DesignFiles.shared

    var body: some View {
        let pinned = designs.pinned.contains(file.id)
        Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    preview
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name)
                            .font(.headline)
                            .lineLimit(2)
                            .help(file.path ?? file.link?.absoluteString ?? file.name)
                        HStack(spacing: 5) {
                            Circle().fill(file.app.color).frame(width: 7, height: 7)
                            Text(file.kind)
                        }
                        .font(.caption)
                        Text(detailLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        designs.togglePin(file)
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin")
                            .foregroundStyle(pinned ? Theme.ember : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(pinned ? "Unpin" : "Pin to the top")
                }
                HStack(spacing: 8) {
                    Button("Open") { designs.open(file) }
                        .help(openHelp)
                    if let path = file.path {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                    } else if file.app == .figma && DesignFiles.figmaApp != nil {
                        Button("Open in Browser") { designs.openInBrowser(file) }
                    }
                }
                .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { designs.open(file) }
        .contextMenu {
            Button("Open") { designs.open(file) }
            if file.link != nil {
                Button("Open in Browser") { designs.openInBrowser(file) }
                Button("Copy link") { copy(file.link?.absoluteString ?? "") }
            }
            if let path = file.path {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                Button("Copy path") { copy(path) }
            }
            Divider()
            Button(pinned ? "Unpin" : "Pin to the top") { designs.togglePin(file) }
            Button("Hide from this list") { designs.hide(file) }
        }
        .task(id: file.id) { await designs.loadThumbnail(for: file) }
    }

    /// The file's own preview when QuickLook has one, else the app's icon, else a badge.
    @ViewBuilder
    private var preview: some View {
        if let path = file.path, let image = designs.thumbnails[path] {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.hairline))
        } else if let icon = designs.appIcon(for: file) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 40, height: 40)
                .frame(width: 64, height: 48)
        } else {
            SymbolBadge(symbol: file.app.symbol, color: file.app.color, size: 40)
                .frame(width: 64, height: 48)
        }
    }

    private var detailLine: String {
        let when = Day.relativePhrase(file.date)
        if file.isLocal { return "Changed \(when) · \(file.place)" }
        return "Opened \(when) · \(file.place)"
    }

    private var openHelp: String {
        if file.isLocal { return "Open in its app" }
        if file.app == .canva { return "Open in the Canva tab" }
        return DesignFiles.figmaApp != nil ? "Open in the Figma app" : "Open in the Browser"
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
