import SwiftUI
import AppKit
import CoreGraphics

// MARK: - Keyboard lock (what CleanMyKeyboard does)

/// The event tap's state lives here so the C callback below can reach it.
/// The tap runs on the main run loop, so this is only touched from the main thread.
private enum KeyboardLockTap {
    static var port: CFMachPort?
    static var swallowed = 0
}

/// Swallows every key (letters, modifiers, media and brightness keys) while the lock is on.
private func keyboardLockCallback(proxy: CGEventTapProxy, type: CGEventType,
                                  event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    // macOS switches a slow tap off; switch it straight back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let port = KeyboardLockTap.port { CGEvent.tapEnable(tap: port, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if type == .keyDown { KeyboardLockTap.swallowed += 1 }
    return nil
}

/// Locks the keyboard so you can wipe it without typing into anything.
/// The mouse and trackpad keep working, so the Unlock button always gets you out,
/// and it unlocks by itself when the timer runs out. Needs Accessibility permission,
/// the same one Hand Mouse and Joey's Mac control already use.
@MainActor
final class KeyboardLock: ObservableObject {
    static let shared = KeyboardLock()

    @Published private(set) var isLocked = false
    @Published private(set) var endsAt: Date?
    @Published private(set) var swallowed = 0
    @Published var problem: String?
    @Published var minutes: Int {
        didSet { UserDefaults.standard.set(minutes, forKey: "cleaner.lockMinutes") }
    }

    private var source: CFRunLoopSource?
    private var ticker: Timer?
    private var overlays: [NSWindow] = []

    private init() {
        let saved = UserDefaults.standard.integer(forKey: "cleaner.lockMinutes")
        minutes = saved == 0 ? 1 : saved
    }

    func lock() {
        guard !isLocked else { return }
        problem = nil
        guard MacControl.canControl else {
            problem = "Life Dashboard needs Accessibility permission to hold the keys. Allow it in the window macOS shows, then try again."
            MacControl.askToControl()
            return
        }
        var mask = CGEventMask(0)
        for type in [CGEventType.keyDown, .keyUp, .flagsChanged] {
            mask |= CGEventMask(1) << CGEventMask(type.rawValue)
        }
        // Media, volume and brightness keys arrive as "system defined" events (type 14).
        mask |= CGEventMask(1) << 14
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: keyboardLockCallback, userInfo: nil) else {
            problem = "macOS didn't let Life Dashboard hold the keyboard. Check Life Dashboard is on under Privacy & Security, Accessibility."
            return
        }
        KeyboardLockTap.port = port
        KeyboardLockTap.swallowed = 0
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.source = source

        isLocked = true
        Haptic.done()
        swallowed = 0
        endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        showOverlays()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { KeyboardLock.shared.tick() }
        }
    }

    func unlock() {
        guard isLocked else { return }
        if let port = KeyboardLockTap.port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        KeyboardLockTap.port = nil
        source = nil
        ticker?.invalidate()
        ticker = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        isLocked = false
        endsAt = nil
    }

    private func tick() {
        swallowed = KeyboardLockTap.swallowed
        if let endsAt, Date() >= endsAt { unlock() }
    }

    /// A dimmed cover on every screen with the countdown and a big Unlock button.
    private func showOverlays() {
        for screen in NSScreen.screens {
            let window = LockOverlayWindow(contentRect: screen.frame, styleMask: [.borderless],
                                           backing: .buffered, defer: false)
            window.level = .statusBar
            window.isOpaque = false
            window.backgroundColor = .clear
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = NSHostingView(rootView: KeyboardLockOverlay())
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            overlays.append(window)
        }
    }
}

/// A borderless window that still takes clicks, so the Unlock button works.
private final class LockOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private struct KeyboardLockOverlay: View {
    @ObservedObject private var lock = KeyboardLock.shared

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.72))
            VStack(spacing: 18) {
                Image(systemName: "keyboard.badge.ellipsis")
                    .font(.system(size: 64, weight: .light))
                    .foregroundStyle(.white)
                Text("Keyboard locked")
                    .font(.display(40))
                    .foregroundStyle(.white)
                Text("Wipe away. Nothing you press will type.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.75))
                if let endsAt = lock.endsAt {
                    Text(timerInterval: Date()...endsAt, countsDown: true)
                        .font(.stat(30))
                        .foregroundStyle(.white)
                }
                Text(lock.swallowed == 1 ? "1 press blocked" : "\(lock.swallowed) presses blocked")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.6))
                Button {
                    lock.unlock()
                } label: {
                    Label("Unlock", systemImage: "lock.open.fill")
                        .font(.title2.weight(.semibold))
                        .padding(.horizontal, 28)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 8)
                Text("Click Unlock with the mouse or trackpad when you're done.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Storage cleaner (what Purge does)

/// One thing that can be cleaned: an app's cache folder, a log folder, old Xcode build files...
struct CleanSpot: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case caches, logs, buildFiles, devCaches, deviceSupport, installers, trash
        var id: String { rawValue }

        var title: String {
            switch self {
            case .caches: return "App caches"
            case .logs: return "Logs"
            case .buildFiles: return "Xcode build files"
            case .devCaches: return "Developer tool caches"
            case .deviceSupport: return "iPhone support files"
            case .installers: return "Installers in Downloads"
            case .trash: return "Trash"
            }
        }

        var symbol: String {
            switch self {
            case .caches: return "internaldrive"
            case .logs: return "doc.text"
            case .buildFiles: return "hammer"
            case .devCaches: return "shippingbox"
            case .deviceSupport: return "iphone"
            case .installers: return "arrow.down.app"
            case .trash: return "trash"
            }
        }

        var explanation: String {
            switch self {
            case .caches: return "Files apps keep to load faster. They rebuild themselves when needed."
            case .logs: return "Diagnostic notes apps write as they run."
            case .buildFiles: return "Xcode's DerivedData. Projects rebuild from scratch next time."
            case .devCaches: return "npm, Homebrew, pip and similar download caches."
            case .deviceSupport: return "Xcode re-copies these the next time you plug in an iPhone, which takes a few minutes."
            case .installers: return "Disk images and installer packages you've already used. These go to the Trash."
            case .trash: return "Everything in the Trash, deleted for good."
            }
        }

        /// Ticked by default: only things that rebuild themselves.
        var safeByDefault: Bool {
            switch self {
            case .caches, .logs, .buildFiles, .devCaches: return true
            case .deviceSupport, .installers, .trash: return false
            }
        }
    }

    var id: String { url.path }
    let url: URL
    let kind: Kind
    let name: String
    let bytes: Int64
    /// The folder's own name when it's an app's bundle ID, to show that app's icon.
    let bundleID: String?
}

@MainActor
final class StorageCleaner: ObservableObject {
    static let shared = StorageCleaner()

    @Published private(set) var spots: [CleanSpot] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isCleaning = false
    @Published private(set) var freeBytes: Int64 = 0
    @Published private(set) var lastFreed: Int64?
    @Published var selected: Set<String> = []
    @Published private(set) var problems: [String] = []

    private var scannedOnce = false

    func scanIfNeeded() {
        guard !scannedOnce else { return }
        Task { await scan() }
    }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        scannedOnce = true
        let found = await Task.detached(priority: .userInitiated) { StorageCleaner.findSpots() }.value
        spots = found
        selected = Set(found.filter { $0.kind.safeByDefault && $0.bytes > 0 }.map(\.id))
        freeBytes = Self.freeSpace()
        isScanning = false
    }

    func spots(_ kind: CleanSpot.Kind) -> [CleanSpot] {
        spots.filter { $0.kind == kind }
    }

    func total(_ kind: CleanSpot.Kind) -> Int64 {
        spots(kind).reduce(0) { $0 + $1.bytes }
    }

    var selectedBytes: Int64 {
        spots.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    func isAllSelected(_ kind: CleanSpot.Kind) -> Bool {
        let ids = spots(kind).map(\.id)
        return !ids.isEmpty && ids.allSatisfy { selected.contains($0) }
    }

    func setAll(_ kind: CleanSpot.Kind, _ on: Bool) {
        for spot in spots(kind) {
            if on { selected.insert(spot.id) } else { selected.remove(spot.id) }
        }
    }

    func clean() async {
        guard !isCleaning else { return }
        isCleaning = true
        let before = Self.freeSpace()
        let chosen = spots.filter { selected.contains($0.id) }
        var failures: [String] = []
        if chosen.contains(where: { $0.kind == .trash }) {
            _ = await MacActions.emptyTrash()
        }
        let rest = chosen.filter { $0.kind != .trash }
        failures = await Task.detached(priority: .userInitiated) { StorageCleaner.remove(rest) }.value
        problems = failures
        lastFreed = max(0, Self.freeSpace() - before)
        Haptic.done()
        isCleaning = false
        await scan()
    }

    // MARK: Finding and removing (off the main thread)

    nonisolated private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    nonisolated private static func children(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                       options: [])) ?? []
    }

    nonisolated private static func findSpots() -> [CleanSpot] {
        var found: [CleanSpot] = []
        let ownID = Bundle.main.bundleIdentifier ?? ""

        func add(_ url: URL, _ kind: CleanSpot.Kind, name: String? = nil, bundleID: String? = nil) {
            let bytes = size(of: url)
            guard bytes > 0 else { return }
            found.append(CleanSpot(url: url, kind: kind, name: name ?? url.lastPathComponent,
                                   bytes: bytes, bundleID: bundleID))
        }

        // Each app's cache folder. Apple's own are left alone: macOS guards most of them.
        let caches = home.appendingPathComponent("Library/Caches")
        let devCacheNames: Set<String> = ["Homebrew", "pip", "pip-tools", "Yarn", "node-gyp", "CocoaPods",
                                         "org.carthage.CarthageKit", "com.apple.dt.Xcode"]
        for folder in children(of: caches) {
            let name = folder.lastPathComponent
            if devCacheNames.contains(name) { add(folder, .devCaches); continue }
            if name.hasPrefix("com.apple.") || name.hasPrefix(".") || name == ownID { continue }
            add(folder, .caches, name: appName(for: name) ?? name, bundleID: name.contains(".") ? name : nil)
        }

        for folder in children(of: home.appendingPathComponent("Library/Logs")) where !folder.lastPathComponent.hasPrefix(".") {
            add(folder, .logs)
        }

        for folder in children(of: home.appendingPathComponent("Library/Developer/Xcode/DerivedData"))
        where !folder.lastPathComponent.hasPrefix(".") {
            // Folders are named "Project-abcdef..."; show just the project.
            let name = folder.lastPathComponent.components(separatedBy: "-").dropLast().joined(separator: "-")
            add(folder, .buildFiles, name: name.isEmpty ? folder.lastPathComponent : name)
        }

        for path in [".npm/_cacache", ".cache", ".gradle/caches", ".cocoapods/repos"] {
            add(home.appendingPathComponent(path), .devCaches, name: "~/" + path)
        }

        for platform in ["iOS DeviceSupport", "watchOS DeviceSupport"] {
            for folder in children(of: home.appendingPathComponent("Library/Developer/Xcode/\(platform)"))
            where !folder.lastPathComponent.hasPrefix(".") {
                add(folder, .deviceSupport)
            }
        }

        let installerTypes: Set<String> = ["dmg", "pkg", "mpkg"]
        for file in children(of: home.appendingPathComponent("Downloads"))
        where installerTypes.contains(file.pathExtension.lowercased()) {
            add(file, .installers)
        }

        add(home.appendingPathComponent(".Trash"), .trash, name: "Everything in the Trash")

        return found.sorted { $0.bytes > $1.bytes }
    }

    /// Space a file or folder actually takes on disk.
    nonisolated static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                          options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            if let v = try? file.resourceValues(forKeys: keys), v.isDirectory != true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    nonisolated private static func appName(for bundleID: String) -> String? {
        guard bundleID.contains("."),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Empties cache, log and build folders (keeping the folder itself, which apps expect to find),
    /// and moves installers to the Trash. Returns what couldn't be removed.
    nonisolated private static func remove(_ chosen: [CleanSpot]) -> [String] {
        let manager = FileManager.default
        var failed: [String] = []
        for spot in chosen {
            switch spot.kind {
            case .installers:
                if (try? manager.trashItem(at: spot.url, resultingItemURL: nil)) == nil { failed.append(spot.name) }
            case .buildFiles, .deviceSupport:
                if (try? manager.removeItem(at: spot.url)) == nil { failed.append(spot.name) }
            case .caches, .logs, .devCaches:
                var any = false
                for item in children(of: spot.url) where (try? manager.removeItem(at: item)) == nil { any = true }
                if any { failed.append(spot.name) }
            case .trash:
                break
            }
        }
        return failed
    }

    nonisolated static func freeSpace() -> Int64 {
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

func byteText(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// MARK: - Screen

struct CleanerView: View {
    @ObservedObject private var cleaner = StorageCleaner.shared
    @ObservedObject private var lock = KeyboardLock.shared
    @State private var confirming = false
    @State private var expanded: Set<CleanSpot.Kind> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Cleaner", subtitle: "Free up space and lock the keyboard to wipe it.") {
                    Button {
                        Task { await cleaner.scan() }
                    } label: {
                        Label(cleaner.isScanning ? "Scanning…" : "Scan again", systemImage: "arrow.clockwise")
                    }
                    .disabled(cleaner.isScanning || cleaner.isCleaning)
                }

                HStack(spacing: Theme.gap) {
                    StatTile(value: byteText(cleaner.freeBytes), label: "Free space", detail: "On this Mac's disk")
                    StatTile(value: cleaner.isScanning ? "…" : byteText(cleaner.selectedBytes),
                             label: "Ready to clean", detail: "\(cleaner.selected.count) items ticked", color: Theme.ember)
                    StatTile(value: cleaner.lastFreed.map(byteText) ?? "–", label: "Last clean",
                             detail: cleaner.lastFreed == nil ? "Not yet this session" : "Freed", color: Theme.good)
                }

                keyboardPanel
                cleanPanel
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onAppear { cleaner.scanIfNeeded() }
        .confirmationDialog("Clean \(byteText(cleaner.selectedBytes))?", isPresented: $confirming) {
            Button("Clean", role: .destructive) { Task { await cleaner.clean() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Caches, logs and build files are deleted, and apps rebuild them as needed. Installers go to the Trash. If the Trash is ticked, it's emptied for good.")
        }
    }

    private var keyboardPanel: some View {
        Panel("Keyboard cleaning") {
            HStack(alignment: .center, spacing: 18) {
                Image(systemName: "keyboard")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 56)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Locks every key, including volume and brightness, so you can wipe the keyboard. The mouse and trackpad still work, so you can click Unlock any time.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Stepper(value: $lock.minutes, in: 1...10) {
                        Text("Unlocks by itself after \(lock.minutes) minute\(lock.minutes == 1 ? "" : "s")")
                    }
                    .frame(maxWidth: 360, alignment: .leading)
                    if let problem = lock.problem {
                        Text(problem)
                            .font(.callout)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                Button {
                    lock.lock()
                } label: {
                    Label("Lock keyboard", systemImage: "lock.fill")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    private var cleanPanel: some View {
        Panel("Clean up") {
            Button(cleaner.isCleaning ? "Cleaning…" : "Clean \(byteText(cleaner.selectedBytes))") {
                confirming = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(cleaner.selected.isEmpty || cleaner.isCleaning || cleaner.isScanning)
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ticked items rebuild themselves, so they're safe to clean. Open a group to choose item by item.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                if cleaner.isScanning && cleaner.spots.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Measuring caches, logs and build files…").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                }
                ForEach(CleanSpot.Kind.allCases) { kind in
                    if !cleaner.spots(kind).isEmpty {
                        category(kind)
                        Divider()
                    }
                }
                if !cleaner.problems.isEmpty {
                    Text("Some items couldn't be removed, usually because the app is using them: \(cleaner.problems.prefix(6).joined(separator: ", ")). Quit those apps and clean again.")
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }
        }
    }

    private func category(_ kind: CleanSpot.Kind) -> some View {
        let isOpen = expanded.contains(kind)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Toggle("", isOn: Binding(get: { cleaner.isAllSelected(kind) },
                                         set: { cleaner.setAll(kind, $0) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                Image(systemName: kind.symbol)
                    .frame(width: 22)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.body.weight(.medium))
                    Text(kind.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(byteText(cleaner.total(kind)))
                    .font(.stat(15))
                Button {
                    if isOpen { expanded.remove(kind) } else { expanded.insert(kind) }
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Hide items" : "Show items")
            }
            .padding(.vertical, 8)

            if isOpen {
                ForEach(cleaner.spots(kind)) { spot in
                    row(spot)
                }
            }
        }
    }

    private func row(_ spot: CleanSpot) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { cleaner.selected.contains(spot.id) },
                                     set: { on in
                                         if on { cleaner.selected.insert(spot.id) } else { cleaner.selected.remove(spot.id) }
                                     }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            icon(for: spot)
                .frame(width: 18, height: 18)
            Text(spot.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(byteText(spot.bytes))
                .font(.stat(13, weight: .regular))
                .foregroundStyle(.secondary)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([spot.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Show in Finder")
        }
        .padding(.leading, 34)
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func icon(for spot: CleanSpot) -> some View {
        if let id = spot.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
        } else {
            Image(systemName: spot.kind == .installers ? "shippingbox.fill" : "folder.fill")
                .foregroundStyle(.secondary)
        }
    }
}
