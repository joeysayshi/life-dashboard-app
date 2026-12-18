import SwiftUI
import Carbon.HIToolbox

// MARK: - What the search box can show

/// One more thing you can do with a result: ⌘↩ runs the first, ⌘K lists them all.
struct PaletteAction {
    let title: String
    let symbol: String
    /// False for things like "Add to Favourites" that shouldn't close the box.
    var closes: Bool = true
    let run: @MainActor () -> Void
}

/// A list the box can open in place of the main results, like Raycast's commands: Clipboard
/// History, Search Files, Emoji and so on. Esc (or ⌫ on an empty box) goes back.
struct PaletteList {
    let id: String
    let title: String
    let symbol: String
    let placeholder: String
    /// Wait a moment after each key before loading (for lists that search the disk).
    var debounce: Bool = false
    /// The rows for what's typed.
    let rows: @MainActor (String) async -> [PaletteCommand]
}

/// A bigger card shown in place of a normal row.
enum PaletteCard {
    /// The calculator: what you typed on the left, the answer on the right.
    case calculation(question: String, answer: String, note: String)
}

// MARK: - The launcher's own state

/// Everything the Raycast-style search shares: favourites, how often you pick things,
/// whether it was opened over another app (so pasting goes there), and starting the
/// pieces that run in the background.
@MainActor
final class Launcher: ObservableObject {
    static let shared = Launcher()

    /// Pinned to the top of the box when nothing's typed. Kept by result id.
    @Published private(set) var favourites: [String] {
        didSet { UserDefaults.standard.set(favourites, forKey: "launcher.favourites") }
    }

    /// How often and how recently each result was chosen: [id: [count, last time]].
    @Published private(set) var usage: [String: [Double]] {
        didSet { UserDefaults.standard.set(usage, forKey: "launcher.usage") }
    }

    /// The box was floating over another app when the last result ran, so pasting and
    /// window moves are meant for that app.
    var cameFromOtherApp = false

    /// "Keep Mac Awake" is on (macOS's own caffeinate, stopped when you turn it off or quit).
    @Published private(set) var isKeepingAwake = false
    private var awake: Process?

    private var started = false

    private init() {
        favourites = UserDefaults.standard.stringArray(forKey: "launcher.favourites") ?? []
        usage = (UserDefaults.standard.dictionary(forKey: "launcher.usage") as? [String: [Double]]) ?? [:]
    }

    func start() {
        guard !started else { return }
        started = true
        AppIndex.shared.refresh()
        ClipboardHistory.shared.start()
        WindowShortcuts.shared.apply()
    }

    // MARK: Keep awake

    func toggleKeepAwake() {
        if let awake, awake.isRunning {
            awake.terminate()
            self.awake = nil
            isKeepingAwake = false
            LauncherHUD.show("The Mac can sleep again", symbol: "cup.and.saucer")
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -d display, -i system; -w ends it if Life Dashboard quits.
        process.arguments = ["-di", "-w", String(ProcessInfo.processInfo.processIdentifier)]
        do {
            try process.run()
            awake = process
            isKeepingAwake = true
            LauncherHUD.show("Keeping the Mac awake", symbol: "cup.and.saucer.fill")
        } catch {
            LauncherHUD.show("Couldn't keep the Mac awake", symbol: "exclamationmark.triangle.fill")
        }
    }

    // MARK: Favourites

    func isFavourite(_ id: String) -> Bool { favourites.contains(id) }

    func toggleFavourite(_ id: String) {
        if let index = favourites.firstIndex(of: id) {
            favourites.remove(at: index)
            LauncherHUD.show("Removed from Favourites", symbol: "star.slash")
        } else {
            favourites.append(id)
            LauncherHUD.show("Added to Favourites", symbol: "star.fill")
        }
    }

    // MARK: Frecency

    func record(_ id: String) {
        var entry = usage[id] ?? [0, 0]
        if entry.count < 2 { entry = [0, 0] }
        entry[0] += 1
        entry[1] = Date().timeIntervalSince1970
        usage[id] = entry
        // Keep the list from growing forever: drop the least useful once it's big.
        if usage.count > 400 {
            let keep = usage.sorted { boost(for: $0.key) > boost(for: $1.key) }.prefix(300)
            usage = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    /// Points added to a result's rank for being picked often and lately (0 to about 40).
    func boost(for id: String) -> Double {
        guard let entry = usage[id], entry.count >= 2 else { return 0 }
        let days = max(0, (Date().timeIntervalSince1970 - entry[1]) / 86_400)
        // Halves every two weeks.
        let weight = entry[0] * pow(0.5, days / 14)
        return min(40, 12 * log2(1 + weight))
    }

    /// Ids picked most, best first.
    func recent(limit: Int) -> [String] {
        usage.keys
            .filter { boost(for: $0) > 3 }
            .sorted { boost(for: $0) > boost(for: $1) }
            .prefix(limit)
            .map { $0 }
    }

    func clearHistory() {
        usage = [:]
    }
}

// MARK: - Pasting into the app you were using

@MainActor
enum Paste {
    /// Puts text on the clipboard and, when the box was floating over another app, pastes it
    /// there (needs Accessibility). Otherwise it's left on the clipboard.
    static func text(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        deliver()
    }

    static func files(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
        deliver()
    }

    static func copy(_ text: String, message: String = "Copied to clipboard") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        LauncherHUD.show(message, symbol: "doc.on.clipboard")
    }

    private static func deliver() {
        guard Launcher.shared.cameFromOtherApp else {
            LauncherHUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
            return
        }
        guard AXIsProcessTrusted() else {
            LauncherHUD.show("Copied. Allow Accessibility to paste straight in", symbol: "doc.on.clipboard")
            return
        }
        Task { @MainActor in
            // Let the box close and the app you were in take the keys back first.
            try? await Task.sleep(nanoseconds: 140_000_000)
            pressCommandV()
        }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

// MARK: - A little message after something happens

/// The small rounded note Raycast shows after copying or moving a window. It never takes
/// focus or clicks, and fades after a moment.
@MainActor
enum LauncherHUD {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(_ message: String, symbol: String = "checkmark.circle.fill") {
        let panel = self.panel ?? make()
        self.panel = panel
        let content = NSHostingView(rootView: HUDBubble(message: message, symbol: symbol))
        let size = content.fittingSize
        panel.contentView = content
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.minY + visible.height * 0.16,
                                  width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                LauncherHUD.panel?.animator().alphaValue = 0
            }, completionHandler: nil)
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            LauncherHUD.panel?.orderOut(nil)
        }
    }

    private static func make() -> NSPanel {
        let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 44),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        made.level = .statusBar
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        made.backgroundColor = .clear
        made.isOpaque = false
        made.hasShadow = false
        made.ignoresMouseEvents = true
        made.hidesOnDeactivate = false
        made.isReleasedWhenClosed = false
        return made
    }
}

private struct HUDBubble: View {
    let message: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.good)
            Text(message)
                .font(.callout.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .padding(14)
        .fixedSize()
    }
}

// MARK: - Quicklinks and snippets

/// A web address with a place for your words, like Raycast's Quicklinks: "yt lofi" searches
/// YouTube. Without {query} it just opens the address.
struct Quicklink: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var keyword: String
    var url: String
    /// Open in Life Dashboard's own Browser instead of your default browser.
    var inBrowser: Bool = false
    var builtIn: Bool = false

    var needsQuery: Bool { url.contains("{query}") }

    var symbol: String {
        let lower = url.lowercased()
        if lower.contains("youtube") { return "play.rectangle.fill" }
        if lower.contains("github") { return "chevron.left.forwardslash.chevron.right" }
        if lower.hasPrefix("maps:") || lower.contains("maps.") { return "map.fill" }
        if lower.contains("wikipedia") { return "book.fill" }
        if lower.contains("translate") { return "character.bubble.fill" }
        if lower.contains("amazon") { return "cart.fill" }
        if lower.hasPrefix("spotify:") { return "music.note" }
        if lower.contains("reddit") { return "bubble.left.and.bubble.right.fill" }
        if lower.contains("tbm=isch") { return "photo.fill" }
        return "link"
    }

    func address(for query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? query
        return URL(string: url.replacingOccurrences(of: "{query}", with: encoded))
    }

    @MainActor
    func open(_ query: String) {
        guard let address = address(for: query) else {
            LauncherHUD.show("That quicklink's address doesn't work", symbol: "exclamationmark.triangle.fill")
            return
        }
        if inBrowser, address.scheme?.hasPrefix("http") == true {
            BrowserStore.shared.newTab(address)
            Router.shared.pane = .browser
            TapIn.openMainWindow()
        } else {
            NSWorkspace.shared.open(address)
        }
    }

    static let standard: [Quicklink] = [
        Quicklink(name: "Google", keyword: "g", url: "https://www.google.com/search?q={query}", builtIn: true),
        Quicklink(name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={query}", builtIn: true),
        Quicklink(name: "Google Images", keyword: "img", url: "https://www.google.com/search?tbm=isch&q={query}", builtIn: true),
        Quicklink(name: "Maps", keyword: "maps", url: "maps://?q={query}", builtIn: true),
        Quicklink(name: "Wikipedia", keyword: "wiki", url: "https://en.wikipedia.org/wiki/Special:Search?search={query}", builtIn: true),
        Quicklink(name: "GitHub", keyword: "gh", url: "https://github.com/search?q={query}", builtIn: true),
        Quicklink(name: "Translate", keyword: "tr", url: "https://translate.google.com/?sl=auto&tl=en&text={query}", builtIn: true),
        Quicklink(name: "Amazon", keyword: "amz", url: "https://www.amazon.com.au/s?k={query}", builtIn: true),
        Quicklink(name: "Reddit", keyword: "red", url: "https://www.reddit.com/search/?q={query}", builtIn: true),
        Quicklink(name: "Spotify", keyword: "sp", url: "spotify:search:{query}", builtIn: true)
    ]
}

/// Text you paste often, with {date}, {time} and {clipboard} filled in when it's pasted.
struct Snippet: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var keyword: String
    var text: String

    @MainActor
    var expanded: String {
        let now = Date()
        return text
            .replacingOccurrences(of: "{date}", with: now.formatted(date: .long, time: .omitted))
            .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
            .replacingOccurrences(of: "{clipboard}", with: NSPasteboard.general.string(forType: .string) ?? "")
    }
}

/// Your own quicklinks and snippets, kept on this Mac.
@MainActor
final class LauncherLibrary: ObservableObject {
    static let shared = LauncherLibrary()

    @Published var quicklinks: [Quicklink] {
        didSet { save(quicklinks, "launcher.quicklinks") }
    }
    @Published var snippets: [Snippet] {
        didSet { save(snippets, "launcher.snippets") }
    }

    private init() {
        quicklinks = LauncherLibrary.load("launcher.quicklinks") ?? []
        snippets = LauncherLibrary.load("launcher.snippets") ?? [
            Snippet(name: "Today's date", keyword: "dd", text: "{date}")
        ]
    }

    /// Yours first, then the built-in ones whose keyword you haven't reused.
    var allQuicklinks: [Quicklink] {
        let taken = Set(quicklinks.map { $0.keyword.lowercased() })
        return quicklinks + Quicklink.standard.filter { !taken.contains($0.keyword.lowercased()) }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
