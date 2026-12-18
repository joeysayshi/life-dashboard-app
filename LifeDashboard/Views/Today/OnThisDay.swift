import SwiftUI
import Photos

// MARK: - On this day

/// Finds photos taken on today's date in past years, straight from the Photos library on this Mac
/// (PhotoKit). Nothing leaves the Mac: photos are only read, and only to show them on the Today screen.
@MainActor
final class OnThisDay: ObservableObject {
    static let shared = OnThisDay()

    enum Access { case notAsked, granted, denied }

    /// One past year that has photos from today's date.
    struct Memory: Identifiable {
        var id: Int { year }
        var year: Int
        var yearsAgo: Int
        var date: Date
        /// The day's photos, best first (favourites, then anything that isn't a screenshot).
        var assetIDs: [String]
        var total: Int
    }

    @Published private(set) var access: Access = .notAsked
    @Published private(set) var memories: [Memory] = []
    @Published private(set) var isLoading = false
    /// Which year is showing, and which of that day's photos.
    @Published var index = 0
    @Published var photoIndex = 0

    /// Show the "On this day" panel on the Today screen. Switch: Settings, General, or the panel's own "Not now".
    @Published var showOnToday: Bool {
        didSet {
            UserDefaults.standard.set(showOnToday, forKey: "photos.today")
            if showOnToday { Task { await loadIfNeeded() } }
        }
    }

    private var loadedDay = ""
    private var images: [String: NSImage] = [:]

    private init() {
        showOnToday = UserDefaults.standard.object(forKey: "photos.today") as? Bool ?? true
        updateAccess()
    }

    var current: Memory? {
        memories.indices.contains(index) ? memories[index] : nil
    }

    var currentAssetID: String? {
        guard let memory = current, !memory.assetIDs.isEmpty else { return nil }
        return memory.assetIDs[photoIndex % memory.assetIDs.count]
    }

    func updateAccess() {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: access = .granted
        case .denied, .restricted: access = .denied
        default: access = .notAsked
        }
    }

    /// Asks macOS for Photos access (only when Joey presses Connect Photos), then looks for today's photos.
    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        _ = status
        updateAccess()
        await loadIfNeeded(force: true)
    }

    /// Looks for today's photos once a day (or again when asked).
    func loadIfNeeded(force: Bool = false) async {
        updateAccess()
        guard access == .granted, showOnToday else { return }
        let today = Day.key(Date())
        guard force || today != loadedDay, !isLoading else { return }
        isLoading = true
        let found = await Task.detached(priority: .utility) { OnThisDay.findMemories(on: Date()) }.value
        memories = found
        index = 0
        photoIndex = 0
        images = [:]
        loadedDay = today
        isLoading = false
    }

    func step(_ delta: Int) {
        guard !memories.isEmpty else { return }
        index = (index + delta + memories.count) % memories.count
        photoIndex = 0
    }

    /// Another photo from the same day.
    func shuffle() {
        guard let memory = current, memory.assetIDs.count > 1 else { return }
        photoIndex = (photoIndex + 1) % memory.assetIDs.count
    }

    /// A screen-sized copy of a photo (downloaded from iCloud Photos by macOS when only a preview is on this Mac).
    func image(for id: String) async -> NSImage? {
        if let cached = images[id] { return cached }
        let loaded = await OnThisDay.loadImage(id: id, size: CGSize(width: 1200, height: 900))
        if let loaded {
            // Keep only a handful in memory.
            if images.count > 12 { images.removeAll() }
            images[id] = loaded
        }
        return loaded
    }

    /// Selects the photo in the Photos app and brings Photos forward.
    func showInPhotos(_ id: String) {
        Task {
            _ = await Shell.appleScript("tell application \"Photos\" to spotlight media item id \(Shell.quoted(id))")
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photos.app"))
        }
    }

    // MARK: Reading the library (off the main thread)

    nonisolated private static func findMemories(on date: Date, yearsBack: Int = 30) -> [Memory] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: date)
        let wanted = calendar.dateComponents([.month, .day], from: today)
        var result: [Memory] = []
        for back in 1...yearsBack {
            // The same date that many years ago; skipped when it doesn't exist (29 February).
            guard let start = calendar.date(byAdding: .year, value: -back, to: today),
                  calendar.dateComponents([.month, .day], from: start) == wanted,
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let assets = PHAsset.fetchAssets(with: .image, options: options)
            guard assets.count > 0 else { continue }
            var favourites: [String] = []
            var photos: [String] = []
            var screenshots: [String] = []
            assets.enumerateObjects { asset, _, stop in
                if asset.isFavorite {
                    favourites.append(asset.localIdentifier)
                } else if asset.mediaSubtypes.contains(.photoScreenshot) {
                    screenshots.append(asset.localIdentifier)
                } else {
                    photos.append(asset.localIdentifier)
                }
                if favourites.count + photos.count >= 60 { stop.pointee = true }
            }
            // Screenshots only count when they're all that day has.
            let best = favourites + photos
            let picks = best.isEmpty ? screenshots : best
            guard !picks.isEmpty else { continue }
            result.append(Memory(year: calendar.component(.year, from: start), yearsAgo: back,
                                 date: start, assetIDs: Array(picks.prefix(60)), total: assets.count))
        }
        return result
    }

    nonisolated private static func loadImage(id: String, size: CGSize) async -> NSImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        return await withCheckedContinuation { continuation in
            let once = Once()
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !degraded || image == nil, once.claim() else { return }
                continuation.resume(returning: image)
            }
        }
    }

    /// Makes sure the photo callback answers only once.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

// MARK: - Today panel

struct TodayOnThisDayPanel: View {
    @ObservedObject private var photos = OnThisDay.shared

    var body: some View {
        Group {
            if photos.showOnToday {
                switch photos.access {
                case .notAsked:
                    Panel("On this day") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("See a photo you took on this date in past years, from your Photos library. Photos stay on this Mac.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 12) {
                                Button("Connect Photos") {
                                    Task { await photos.requestAccess() }
                                }
                                Button("Not now") { photos.showOnToday = false }
                                    .buttonStyle(.link)
                                    .help("You can switch it back on in Settings, General.")
                            }
                        }
                    }
                case .denied:
                    Panel("On this day") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Photos access is off. Allow Life Dashboard in System Settings, under Privacy & Security, Photos.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 12) {
                                Button("Open System Settings") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                Button("Hide this") { photos.showOnToday = false }
                                    .buttonStyle(.link)
                            }
                        }
                    }
                case .granted:
                    if let memory = photos.current {
                        MemoryCard(memory: memory)
                    }
                }
            }
        }
        .task { await photos.loadIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await photos.loadIfNeeded() }
        }
    }
}

private struct MemoryCard: View {
    @ObservedObject private var photos = OnThisDay.shared
    var memory: OnThisDay.Memory

    @State private var image: NSImage?
    @State private var shownID: String?
    @State private var hovering = false

    var body: some View {
        let id = photos.currentAssetID
        Panel("On this day") {
            if photos.memories.count > 1 {
                HStack(spacing: 10) {
                    Button { photos.step(-1) } label: { Image(systemName: "chevron.left") }
                        .help("A more recent year")
                    Text("\(photos.index + 1) of \(photos.memories.count)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button { photos.step(1) } label: { Image(systemName: "chevron.right") }
                        .help("An earlier year")
                }
                .buttonStyle(.plain)
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    if let id { photos.showInPhotos(id) }
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.track)
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                                .transition(.opacity)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        Text(agoText)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.45), in: Capsule())
                            .padding(10)
                    }
                    .frame(height: 230)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.hairline)
                    )
                    .scaleEffect(hovering ? 1.01 : 1)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("Show in Photos")

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(memory.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                            .font(.callout)
                        Text(memory.total == 1 ? "1 photo that day" : "\(memory.total) photos that day")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if memory.assetIDs.count > 1 {
                        Button {
                            photos.shuffle()
                        } label: {
                            Image(systemName: "shuffle")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Another photo from that day")
                    }
                    Button("Show in Photos") {
                        if let id { photos.showInPhotos(id) }
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .task(id: id) {
            guard let id, id != shownID else { return }
            let loaded = await photos.image(for: id)
            withAnimation(.easeOut(duration: 0.2)) {
                image = loaded
                shownID = id
            }
        }
    }

    private var agoText: String {
        memory.yearsAgo == 1 ? "1 year ago" : "\(memory.yearsAgo) years ago"
    }
}
