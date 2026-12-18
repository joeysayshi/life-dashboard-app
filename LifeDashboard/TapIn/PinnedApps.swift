import SwiftUI
import UniformTypeIdentifiers

// MARK: - Pinned apps

/// Apps Joey pins to the welcome screen's launchpad. They always come first, in his order,
/// before the recent ones. Kept on this Mac only (UserDefaults tapIn.pinnedApps).
/// Nothing pinned means the launchpad works exactly as before.
@MainActor
final class PinnedApps: ObservableObject {
    static let shared = PinnedApps()

    /// The launchpad has room for eight, so that's the most you can pin.
    static let limit = 8
    private static let key = "tapIn.pinnedApps"

    /// Bundle ids, in the order they show.
    @Published private(set) var ids: [String] {
        didSet { UserDefaults.standard.set(ids, forKey: PinnedApps.key) }
    }

    private init() {
        ids = UserDefaults.standard.stringArray(forKey: PinnedApps.key) ?? []
    }

    var isFull: Bool { ids.count >= PinnedApps.limit }

    func isPinned(_ id: String) -> Bool { ids.contains(id) }

    func pin(_ id: String) {
        guard !ids.contains(id), !isFull, id != Bundle.main.bundleIdentifier else { return }
        ids.append(id)
    }

    func unpin(_ id: String) {
        ids.removeAll { $0 == id }
    }

    func toggle(_ id: String) {
        if isPinned(id) { unpin(id) } else { pin(id) }
    }

    /// Moves a pinned app left (-1) or right (+1).
    func move(_ id: String, by offset: Int) {
        guard let index = ids.firstIndex(of: id) else { return }
        let target = index + offset
        guard ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
    }

    func clear() { ids = [] }

    /// A pinned or pinnable app as a tile, or nil if it isn't on this Mac any more.
    static func app(for id: String) -> RecentApp? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return RecentApp(id: id, name: name, url: url, icon: NSWorkspace.shared.icon(forFile: url.path),
                         pinned: shared.isPinned(id))
    }

    /// Apps worth offering in the Pin menu: recent ones, then whatever is open, not already pinned.
    var suggestions: [RecentApp] {
        var seen = Set(ids)
        var out: [RecentApp] = []
        let open = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
        for id in RecentApps.shared.ids + open where out.count < 14 {
            guard !seen.contains(id), id != Bundle.main.bundleIdentifier, let app = PinnedApps.app(for: id) else { continue }
            seen.insert(id)
            out.append(app)
        }
        return out
    }

    /// Lets Joey pick any app from Applications.
    func chooseFromApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Pin"
        panel.message = "Pick apps to pin to the welcome screen"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { pin(id) }
        }
    }
}

// MARK: - Settings panel (on the Tap In screen)

/// Pin favourite apps so they always come first on the welcome screen's launchpad.
struct PinnedAppsPanel: View {
    @ObservedObject private var pinned = PinnedApps.shared
    @ObservedObject private var layout = WelcomeLayout.shared

    var body: some View {
        Panel("Pinned apps") {
            Menu {
                let suggestions = pinned.suggestions
                if !suggestions.isEmpty {
                    Section("Recent and open") {
                        ForEach(suggestions) { app in
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { pinned.pin(app.id) }
                            } label: {
                                Label { Text(app.name) } icon: { Image(nsImage: app.icon) }
                            }
                        }
                    }
                }
                Button("Choose from Applications…") { pinned.chooseFromApplications() }
            } label: {
                Label("Pin an app", systemImage: "pin")
            }
            .fixedSize()
            .disabled(pinned.isFull)
            .help(pinned.isFull ? "The launchpad holds eight apps. Unpin one to add another." : "Pin an app to the launchpad")
            if !pinned.ids.isEmpty {
                Button("Unpin all") {
                    withAnimation(.easeOut(duration: 0.2)) { pinned.clear() }
                }
                .help("Go back to recent apps only")
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if pinned.ids.isEmpty {
                    EmptyHint(symbol: "pin",
                              title: "Nothing pinned",
                              message: "Pin your favourites and they'll always come first on the welcome screen, before recent apps. You can also right-click an app on the welcome screen.")
                        .frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        ForEach(Array(pinned.ids.enumerated()), id: \.element) { index, id in
                            PinnedAppCard(id: id, number: index + 1, isFirst: index == 0,
                                          isLast: index == pinned.ids.count - 1)
                        }
                    }
                }
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        let count = pinned.ids.count
        if !layout.shows(.apps) {
            return "Apps are hidden on the welcome screen right now. Tick Apps above to see your pins."
        }
        if count == 0 { return "The launchpad shows your eight most recent apps." }
        if count >= PinnedApps.limit { return "All eight places are pinned, so recent apps won't show. Keys 1 to 8 open them in this order." }
        let left = PinnedApps.limit - count
        return "\(count) pinned first (keys 1 to \(count)), then \(left) recent \(left == 1 ? "app" : "apps")."
    }
}

private struct PinnedAppCard: View {
    let id: String
    let number: Int
    let isFirst: Bool
    let isLast: Bool
    @ObservedObject private var pinned = PinnedApps.shared
    @State private var hovering = false

    var body: some View {
        let app = PinnedApps.app(for: id)
        VStack(spacing: 8) {
            if let app {
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: 44, height: 44)
            } else {
                Image(systemName: "questionmark.app.dashed")
                    .font(.system(size: 30))
                    .foregroundStyle(.tertiary)
                    .frame(width: 44, height: 44)
            }
            Text(app?.name ?? "Not on this Mac")
                .font(.callout.weight(.medium))
                .foregroundStyle(app == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { pinned.move(id, by: -1) }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(isFirst)
                .help("Move earlier")
                .accessibilityLabel("Move \(app?.name ?? "app") earlier")
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { pinned.unpin(id) }
                } label: {
                    Image(systemName: "pin.slash")
                }
                .help("Unpin")
                .accessibilityLabel("Unpin \(app?.name ?? "app")")
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { pinned.move(id, by: 1) }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(isLast)
                .help("Move later")
                .accessibilityLabel("Move \(app?.name ?? "app") later")
            }
            .buttonStyle(.borderless)
            .opacity(hovering ? 1 : 0.6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .overlay(alignment: .topTrailing) {
            Text("\(number)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(8)
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help(app?.url.path ?? "This app isn't on this Mac any more. Unpin it, or it's skipped on the welcome screen.")
    }
}
