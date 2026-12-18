import SwiftUI

/// One app installed on this Mac.
struct InstalledApp: Identifiable, Hashable {
    var id: String { url.path }
    var name: String
    var url: URL
    var bundleID: String?
}

/// Every app in Applications, Utilities and your own Applications folder, for the search box.
/// Read in the background when Life Dashboard starts and again (at most once a minute) when the
/// box opens, so new apps show up.
@MainActor
final class AppIndex: ObservableObject {
    static let shared = AppIndex()

    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var isScanning = false

    private var lastScan: Date = .distantPast
    private var icons: [String: NSImage] = [:]

    private init() {}

    func refreshIfStale() {
        if Date().timeIntervalSince(lastScan) > 60 { refresh() }
    }

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        lastScan = Date()
        Task.detached(priority: .utility) {
            let found = AppIndex.scan()
            await MainActor.run {
                AppIndex.shared.apps = found
                AppIndex.shared.isScanning = false
            }
        }
    }

    func icon(for app: InstalledApp) -> NSImage {
        if let cached = icons[app.id] { return cached }
        let image = NSWorkspace.shared.icon(forFile: app.url.path)
        image.size = NSSize(width: 64, height: 64)
        icons[app.id] = image
        return image
    }

    func isRunning(_ app: InstalledApp) -> NSRunningApplication? {
        guard let bundleID = app.bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    func open(_ app: InstalledApp) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { _, _ in }
    }

    nonisolated private static func scan() -> [InstalledApp] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
            home.appendingPathComponent("Applications")
        ]
        var seen = Set<String>()
        var found: [InstalledApp] = []

        func add(_ url: URL) {
            let resolved = url.resolvingSymlinksInPath()
            guard !seen.contains(resolved.path) else { return }
            seen.insert(resolved.path)
            let bundle = Bundle(url: resolved)
            let info = bundle?.localizedInfoDictionary ?? bundle?.infoDictionary
            // Background helpers have no place in a launcher.
            if (bundle?.infoDictionary?["LSBackgroundOnly"] as? Bool) == true { return }
            let shown = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
            let fileName = resolved.deletingPathExtension().lastPathComponent
            // The file name is what people know an app by; the bundle name only when it reads better.
            let name = (shown != nil && shown!.count > fileName.count && shown!.contains(fileName)) ? shown! : fileName
            found.append(InstalledApp(name: name, url: resolved, bundleID: bundle?.bundleIdentifier))
        }

        for root in roots {
            guard let items = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                if item.pathExtension == "app" {
                    add(item)
                } else if root.path == "/Applications" || root.path == home.appendingPathComponent("Applications").path {
                    // One folder down, for suites like "Adobe Photoshop 2026/" or "Microsoft Office/".
                    var isFolder: ObjCBool = false
                    if fileManager.fileExists(atPath: item.path, isDirectory: &isFolder), isFolder.boolValue,
                       let inner = try? fileManager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for app in inner where app.pathExtension == "app" { add(app) }
                    }
                }
            }
        }
        // Finder lives outside the usual folders.
        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
