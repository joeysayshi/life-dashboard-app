import SwiftUI
import AppKit
import AVFoundation
import CryptoKit

// Flick (like the Flik app): original photos, videos, links and files between the iPhone and
// this Mac, straight over the paired, sealed link (no cloud, nothing in between). Flick a paper
// up on the iPhone and it lands here as a floating paper; drop things on the Flick screen and the
// iPhone gets an offer to accept. Only on the same network: never through the away relay.

/// Something that arrived on this Mac, or is waiting to go to the iPhone.
struct FlickItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case photo, video, link, file }

    var id = UUID()
    var name: String
    var kind: Kind
    var size: Int
    /// Where it was saved (arrivals) or where it's sent from (outgoing).
    var path: String?
    var link: String?
    var date = Date()

    var url: URL? { path.map { URL(fileURLWithPath: $0) } }

    static func kind(of url: URL) -> Kind {
        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "tif", "webp", "bmp", "dng", "raw"].contains(ext) { return .photo }
        if ["mov", "mp4", "m4v", "avi", "hevc", "3gp"].contains(ext) { return .video }
        return .file
    }
}

/// One offer going to the iPhone, and how far it got.
struct FlickOutgoing: Identifiable, Equatable {
    enum State: String { case waiting, sending, sent, declined, failed }
    var item: FlickItem
    var state: State = .waiting
    var sentBytes = 0
    var sha256: String?
    var id: UUID { item.id }
}

@MainActor
final class FlickStation: ObservableObject {
    static let shared = FlickStation()

    /// Set while a request came in through the away relay: Flick refuses those.
    @TaskLocal static var overRelay = false

    /// Where arrivals go: the Downloads folder, a folder you pick, or the clipboard.
    enum SaveMode: String, CaseIterable, Identifiable {
        case downloads, folder, clipboard
        var id: String { rawValue }
        var title: String {
            switch self {
            case .downloads: return "Downloads"
            case .folder: return "A folder you pick"
            case .clipboard: return "Clipboard"
            }
        }
    }

    @Published private(set) var library: [FlickItem] = []
    @Published private(set) var outgoing: [FlickOutgoing] = []
    /// Arrivals showing as floating papers on the screen.
    @Published var papers: [FlickItem] = []
    @Published private(set) var receiving: [String: Double] = [:]

    @AppStorage("flick.saveMode") var saveModeRaw = SaveMode.downloads.rawValue
    @AppStorage("flick.folder") var folderPath = ""
    @AppStorage("flick.papers") var showPapers = true
    @AppStorage("flick.openLinks") var openLinks = true
    @AppStorage("flick.on") var isOn = true

    var saveMode: SaveMode {
        get { SaveMode(rawValue: saveModeRaw) ?? .downloads }
        set { saveModeRaw = newValue.rawValue }
    }

    static let chunkSize = 1_500_000

    private struct Incoming {
        var name: String
        var kind: FlickItem.Kind
        var size: Int
        var temp: URL
        var handle: FileHandle
        var hasher = SHA256()
        var received = 0
        var next = 0
        var started = Date()
    }
    private var incoming: [String: Incoming] = [:]

    private let libraryKey = "flick.library"
    private var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard/Flick", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: libraryKey),
           let saved = try? JSONDecoder().decode([FlickItem].self, from: data) {
            library = saved
        }
    }

    private func saveLibrary() {
        library = Array(library.prefix(200))
        if let data = try? JSONEncoder().encode(library) { UserDefaults.standard.set(data, forKey: libraryKey) }
    }

    // MARK: The link

    func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        guard isOn else { throw LinkError("Flick is switched off on the Mac, on the Flick screen.") }
        guard !FlickStation.overRelay else {
            throw LinkError("Flick only works when your iPhone is on the same Wi-Fi as the Mac, so files go straight across.")
        }
        guard TapIn.shared.state != .away else {
            throw LinkError("The Mac is locked in Away mode. Flick works again once you're back.")
        }
        switch method {
        case "flick.begin":
            let name = clean(params["name"]?.string ?? "")
            let size = params["size"]?.int ?? 0
            guard !name.isEmpty, size >= 0, size <= 20_000_000_000 else { throw LinkError("That file can't be sent.") }
            let kind = FlickItem.Kind(rawValue: params["kind"]?.string ?? "") ?? FlickItem.kind(of: URL(fileURLWithPath: name))
            let id = UUID().uuidString
            let temp = folder.appendingPathComponent("incoming-\(id).part")
            FileManager.default.createFile(atPath: temp.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: temp) else { throw LinkError("The Mac couldn't make room for that file.") }
            incoming[id] = Incoming(name: name, kind: kind, size: size, temp: temp, handle: handle)
            receiving[id] = 0
            return try JSONValue.from(FlickStartDTO(id: id, chunk: FlickStation.chunkSize))

        case "flick.chunk":
            guard let id = params["id"]?.string, var file = incoming[id] else { throw LinkError("That transfer was cancelled.") }
            guard let index = params["index"]?.int, index == file.next,
                  let text = params["data"]?.string, let data = Data(base64Encoded: text) else {
                throw LinkError("A piece of the file went missing. Try again.")
            }
            try file.handle.write(contentsOf: data)
            file.hasher.update(data: data)
            file.received += data.count
            file.next += 1
            guard file.received <= file.size else { cancel(id); throw LinkError("That file was bigger than it said.") }
            incoming[id] = file
            receiving[id] = file.size > 0 ? Double(file.received) / Double(file.size) : 1
            return try JSONValue.from(NoteDTO(message: "ok"))

        case "flick.end":
            guard let id = params["id"]?.string, let file = incoming.removeValue(forKey: id) else { throw LinkError("That transfer was cancelled.") }
            receiving[id] = nil
            try? file.handle.close()
            let digest = file.hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard file.received == file.size, params["sha256"]?.string?.lowercased() == digest else {
                try? FileManager.default.removeItem(at: file.temp)
                throw LinkError("\(file.name) didn't arrive whole. Try sending it again.")
            }
            let saved = try place(file)
            return try JSONValue.from(NoteDTO(message: saved))

        case "flick.cancel":
            if let id = params["id"]?.string { cancel(id) }
            return try JSONValue.from(NoteDTO(message: "Cancelled."))

        case "flick.link":
            guard let text = params["url"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  text.count < 4000, let url = URL(string: text) else { throw LinkError("That isn't a link.") }
            // TikToks go only to Finds (Services/Finds.swift) to be looked up, when that's switched
            // on: no Flick paper, no Flick library entry, so the two screens stay separate.
            if Finds.shared.catchFromFlick(text, note: nil) {
                NSSound(named: "Pop")?.play()
                return try JSONValue.from(NoteDTO(message: "Saving to Finds on the Mac."))
            }
            let item = FlickItem(name: params["title"]?.string ?? url.host ?? text, kind: .link, size: 0, link: text)
            arrived(item)
            // Only web pages open by themselves; anything else waits on its paper.
            if openLinks, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                NSWorkspace.shared.open(url)
                return try JSONValue.from(NoteDTO(message: "Opened on the Mac."))
            }
            return try JSONValue.from(NoteDTO(message: "On the Mac."))

        case "flick.inbox":
            // Files are offered once their fingerprint is ready, so the iPhone can check what it got.
            let offers = outgoing.filter { ($0.state == .waiting || $0.state == .sending) && ($0.sha256 != nil || $0.item.kind == .link) }.map { offer in
                FlickOfferDTO(id: offer.id.uuidString, name: offer.item.name, kind: offer.item.kind.rawValue,
                              size: offer.item.size, link: offer.item.link, sha256: offer.sha256)
            }
            return try JSONValue.from(FlickInboxDTO(offers: offers, macName: Host.current().localizedName ?? "Mac",
                                                    receiving: saveMode.title))

        case "flick.fetch":
            guard let raw = params["id"]?.string, let id = UUID(uuidString: raw),
                  let index = outgoing.firstIndex(where: { $0.id == id }), let url = outgoing[index].item.url,
                  let part = params["index"]?.int, part >= 0 else { throw LinkError("That offer isn't there any more.") }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(part) * UInt64(FlickStation.chunkSize))
            let data = try handle.read(upToCount: FlickStation.chunkSize) ?? Data()
            let sent = min(outgoing[index].item.size, (part + 1) * FlickStation.chunkSize)
            let last = sent >= outgoing[index].item.size
            outgoing[index].state = .sending
            outgoing[index].sentBytes = sent
            return try JSONValue.from(FlickChunkDTO(data: data.base64EncodedString(), last: last))

        case "flick.taken", "flick.decline":
            if let raw = params["id"]?.string, let id = UUID(uuidString: raw), let index = outgoing.firstIndex(where: { $0.id == id }) {
                outgoing[index].state = method == "flick.taken" ? .sent : .declined
                if method == "flick.taken" { Haptic.done() }
            }
            return try JSONValue.from(NoteDTO(message: "ok"))

        default:
            throw LinkError("The Mac doesn't know that Flick step. Update Life Dashboard on the Mac.")
        }
    }

    private func clean(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(base.prefix(180))
        // No hidden files: ".zshrc" arrives as "_.zshrc".
        return short.hasPrefix(".") ? "_" + short : short
    }

    private func cancel(_ id: String) {
        guard let file = incoming.removeValue(forKey: id) else { return }
        try? file.handle.close()
        try? FileManager.default.removeItem(at: file.temp)
        receiving[id] = nil
    }

    /// Moves a finished arrival where it belongs and shows its paper.
    private func place(_ file: Incoming) throws -> String {
        let fm = FileManager.default
        let destinationFolder: URL
        switch saveMode {
        case .downloads: destinationFolder = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        case .folder: destinationFolder = folderPath.isEmpty ? fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0] : URL(fileURLWithPath: folderPath)
        case .clipboard: destinationFolder = folder
        }
        let destination = unique(destinationFolder.appendingPathComponent(file.name))
        try fm.moveItem(at: file.temp, to: destination)
        let item = FlickItem(name: destination.lastPathComponent, kind: file.kind, size: file.size, path: destination.path)
        if saveMode == .clipboard {
            NSPasteboard.general.clearContents()
            if file.kind == .photo, let image = NSImage(contentsOf: destination) {
                NSPasteboard.general.writeObjects([image])
            } else {
                NSPasteboard.general.writeObjects([destination as NSURL])
            }
        }
        arrived(item)
        return saveMode == .clipboard ? "On the Mac's clipboard." : "Saved to \(destinationFolder.lastPathComponent) on the Mac."
    }

    private func unique(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    private func arrived(_ item: FlickItem) {
        library.insert(item, at: 0)
        saveLibrary()
        Haptic.done()
        NSSound(named: "Pop")?.play()
        if showPapers {
            papers.append(item)
            FlickPapers.shared.show()
        }
    }

    // MARK: Papers

    func dismiss(_ item: FlickItem) {
        papers.removeAll { $0.id == item.id }
        if papers.isEmpty { FlickPapers.shared.hide() }
    }

    func clearPapers() {
        papers = []
        FlickPapers.shared.hide()
    }

    func forget(_ item: FlickItem) {
        library.removeAll { $0.id == item.id }
        saveLibrary()
    }

    func clearLibrary() {
        library = []
        saveLibrary()
    }

    /// Copies these arrivals into a folder you pick.
    func saveAll(_ items: [FlickItem]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Where should these go?"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        for item in items {
            if let url = item.url {
                try? FileManager.default.copyItem(at: url, to: unique(target.appendingPathComponent(url.lastPathComponent)))
            } else if let link = item.link, let url = URL(string: link) {
                let file = unique(target.appendingPathComponent((item.name.isEmpty ? "Link" : item.name) + ".webloc"))
                let plist: [String: String] = ["URL": url.absoluteString]
                if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                    try? data.write(to: file)
                }
            }
        }
        NSWorkspace.shared.open(target)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let url = panel.url {
            folderPath = url.path
            saveMode = .folder
        }
    }

    // MARK: Sending to the iPhone

    func offer(_ urls: [URL]) {
        for url in urls.prefix(100) {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let offer = FlickOutgoing(item: FlickItem(name: url.lastPathComponent, kind: FlickItem.kind(of: url), size: size, path: url.path))
            outgoing.insert(offer, at: 0)
            let id = offer.id
            Task.detached(priority: .utility) {
                let digest = FlickStation.sha256(of: url)
                await MainActor.run {
                    if let index = FlickStation.shared.outgoing.firstIndex(where: { $0.id == id }) {
                        FlickStation.shared.outgoing[index].sha256 = digest
                    }
                }
            }
        }
    }

    func offer(link: String) {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, URL(string: text) != nil else { return }
        outgoing.insert(FlickOutgoing(item: FlickItem(name: URL(string: text)?.host ?? text, kind: .link, size: 0, link: text)), at: 0)
    }

    func withdraw(_ offer: FlickOutgoing) {
        outgoing.removeAll { $0.id == offer.id }
    }

    func clearFinished() {
        outgoing.removeAll { $0.state == .sent || $0.state == .declined || $0.state == .failed }
    }

    nonisolated static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try? handle.read(upToCount: 4_000_000), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Thumbnails

@MainActor
final class FlickThumbs: ObservableObject {
    static let shared = FlickThumbs()
    @Published private(set) var images: [UUID: NSImage] = [:]
    private var asked = Set<UUID>()

    func image(for item: FlickItem) -> NSImage? {
        if let image = images[item.id] { return image }
        guard !asked.contains(item.id), let url = item.url else { return nil }
        asked.insert(item.id)
        switch item.kind {
        case .photo:
            Task.detached(priority: .utility) {
                let image = NSImage(contentsOf: url)
                await MainActor.run { if let image { FlickThumbs.shared.images[item.id] = image } }
            }
        case .video:
            Task {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 600, height: 600)
                if let result = try? await generator.image(at: .zero) {
                    images[item.id] = NSImage(cgImage: result.image, size: .zero)
                }
            }
        default:
            images[item.id] = NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }
}

// MARK: - Papers floating on the screen

/// The floating papers: a borderless panel at the right edge of the screen, above other windows,
/// that you can drag anywhere. Click a paper to open it, drag it into Finder, or stack them.
@MainActor
final class FlickPapers {
    static let shared = FlickPapers()
    private var panel: NSPanel?
    private var hosting: NSHostingView<FlickPapersView>?

    func show() {
        if panel == nil {
            let view = NSHostingView(rootView: FlickPapersView(onSize: { [weak self] size in self?.fit(size) }))
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 200),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            panel.contentView = view
            if let screen = NSScreen.main?.visibleFrame {
                panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - 296, y: screen.maxY - 16))
            }
            self.panel = panel
            hosting = view
        }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Keeps the panel the size of its papers, growing down from where its top is.
    private func fit(_ size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let top = panel.frame.maxY
        var frame = panel.frame
        frame.size = size
        frame.origin.y = top - size.height
        panel.setFrame(frame, display: true)
    }
}

struct FlickPapersView: View {
    var onSize: (CGSize) -> Void
    @ObservedObject private var station = FlickStation.shared
    @State private var fanned = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if station.papers.count > 3 && !fanned {
                FlickStack(items: station.papers) { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { fanned = true } }
            } else {
                ForEach(Array(station.papers.suffix(8).reversed())) { item in
                    FlickPaper(item: item)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }
            }
            if station.papers.count > 1 {
                HStack(spacing: 8) {
                    if fanned && station.papers.count > 3 {
                        Button("Stack") { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { fanned = false } }
                    }
                    Button("Save all…") { station.saveAll(station.papers) }
                    Button("Clear") { station.clearPapers(); fanned = false }
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassBackground(Capsule())
            }
        }
        .padding(10)
        .fixedSize()
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: station.papers)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { onSize(geo.size) }
                .onChange(of: geo.size) { _, size in onSize(size) }
        })
    }
}

/// One floating paper: a picture of what arrived, its name, and what you can do with it.
struct FlickPaper: View {
    let item: FlickItem
    @ObservedObject private var thumbs = FlickThumbs.shared
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The picture on its own, no card behind it.
            preview
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            // Name and symbol on a small label of their own, so they're easy to read over anything.
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                Text(item.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button {
                    FlickStation.shared.dismiss(item)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Put it away (it stays in Flick's library)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: max(size.width, 180), alignment: .leading)
            .glassBackground(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            if hovering {
                HStack(spacing: 10) {
                    Button("Open") { open() }
                    if item.url != nil {
                        Button("Show in Finder") { if let url = item.url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                    }
                    Button("Copy") { copy() }
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassBackground(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .transition(.opacity)
            }
        }
        .frame(width: max(size.width, 180) + 4, alignment: .leading)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: size)
        .rotationEffect(.degrees(hovering ? 0 : tilt))
        .scaleEffect(hovering ? 1.02 : 1)
        .onHover { inside in withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { hovering = inside } }
        .onTapGesture(count: 2) { open() }
        .onDrag {
            if let url = item.url { return NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            if let link = item.link, let url = URL(string: link) { return NSItemProvider(object: url as NSURL) }
            return NSItemProvider()
        }
        .help("Double-click to open, or drag it to the Desktop or a Finder folder")
    }

    /// The paper takes the picture's own shape (no cropping): wide ones up to 270 across,
    /// tall ones up to 320 high. Files and links keep a plain card shape.
    private var size: CGSize {
        guard item.kind == .photo || item.kind == .video, let image = thumbs.image(for: item),
              image.size.width > 0, image.size.height > 0 else { return CGSize(width: 236, height: 150) }
        let ratio = image.size.width / image.size.height
        var width: CGFloat = 270
        var height = width / ratio
        if height > 320 {
            height = 320
            width = height * ratio
        }
        return CGSize(width: max(width, 90).rounded(), height: max(height, 60).rounded())
    }

    private var tilt: Double {
        // A small, steady tilt per paper, like papers dropped on a desk.
        Double(abs(item.id.hashValue % 5)) - 2
    }

    private var symbol: String {
        switch item.kind {
        case .photo: return "photo"
        case .video: return "video"
        case .link: return "link"
        case .file: return "doc"
        }
    }

    @ViewBuilder private var preview: some View {
        if let image = thumbs.image(for: item) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: item.kind == .file ? .fit : .fill)
                .padding(item.kind == .file ? 18 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.05))
                .overlay {
                    if item.kind == .video {
                        Image(systemName: "play.circle.fill").font(.system(size: 34)).foregroundStyle(.white.opacity(0.9)).shadow(radius: 4)
                    }
                }
        } else {
            ZStack {
                LinearGradient(colors: [Theme.seriesA.opacity(0.35), Theme.ember.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 28, weight: .semibold))
                    if let link = item.link {
                        Text(link).font(.caption2).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 10)
                    }
                }
                .foregroundStyle(.white)
            }
        }
    }

    private func open() {
        if let url = item.url { NSWorkspace.shared.open(url) }
        else if let link = item.link, let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        if let url = item.url {
            if item.kind == .photo, let image = NSImage(contentsOf: url) { NSPasteboard.general.writeObjects([image]) }
            else { NSPasteboard.general.writeObjects([url as NSURL]) }
        } else if let link = item.link {
            NSPasteboard.general.setString(link, forType: .string)
        }
        Haptic.tap()
    }
}

/// Several papers as one stack: click to fan them out.
struct FlickStack: View {
    let items: [FlickItem]
    var open: () -> Void
    @ObservedObject private var thumbs = FlickThumbs.shared

    var body: some View {
        Button(action: open) {
            ZStack {
                ForEach(Array(items.suffix(4).enumerated()), id: \.element.id) { index, item in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.clear)
                        .frame(width: 236, height: 150)
                        .overlay {
                            if let image = thumbs.image(for: item) {
                                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                                    .frame(width: 236, height: 150).clipped()
                            } else {
                                LinearGradient(colors: [Theme.seriesA.opacity(0.4), Theme.ember.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 2))
                        .rotationEffect(.degrees(Double(index) * 4 - 6))
                        .offset(x: CGFloat(index) * 3, y: CGFloat(index) * -4)
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                }
                Text("\(items.count)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Theme.accent))
                    .offset(x: 100, y: -64)
            }
            .padding(14)
            .frame(width: 276, height: 196)
            .glassBackground(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(items.count) things arrived. Click to spread them out.")
    }
}
