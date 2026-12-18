import SwiftUI

// MARK: - Git status

/// What git says about one project folder: the branch, changes not yet committed, commits not
/// yet pushed or pulled, and the last commit. Read-only: it never fetches, commits or changes
/// anything, and it doesn't take git's lock, so it can't get in the way of Xcode or VS Code.
struct GitStatus: Hashable {
    var branch: String
    /// Files changed (staged or not) that git already tracks.
    var changed: Int
    /// New files git isn't tracking yet.
    var untracked: Int
    var ahead: Int
    var behind: Int
    var hasUpstream: Bool
    var lastMessage: String
    var lastDate: Date?

    var isClean: Bool { changed == 0 && untracked == 0 }

    /// "3 changes, 1 to push" or "No changes, up to date".
    var summary: String {
        var parts: [String] = []
        let total = changed + untracked
        parts.append(total == 0 ? "No changes" : "\(total) \(total == 1 ? "change" : "changes")")
        if ahead > 0 { parts.append("\(ahead) to push") }
        if behind > 0 { parts.append("\(behind) to pull") }
        if hasUpstream && ahead == 0 && behind == 0 && total == 0 { parts.append("up to date") }
        if !hasUpstream && branch != "detached" { parts.append("not on GitHub yet") }
        return parts.joined(separator: ", ")
    }
}

/// Reads git status with the git that comes with Xcode's command-line tools.
enum GitReader {
    private static let git = "/usr/bin/git"

    /// nil when the folder isn't a git repository (or git isn't there).
    static func status(of path: String) async -> GitStatus? {
        let dotGit = URL(fileURLWithPath: path).appendingPathComponent(".git").path
        guard FileManager.default.fileExists(atPath: dotGit),
              FileManager.default.isExecutableFile(atPath: git) else { return nil }
        let out = await Shell.run(git, ["--no-optional-locks", "-C", path, "status", "--porcelain=v2", "--branch"], timeout: 8)
        guard out.ok else { return nil }
        var status = GitStatus(branch: "", changed: 0, untracked: 0, ahead: 0, behind: 0,
                               hasUpstream: false, lastMessage: "", lastDate: nil)
        for line in out.text.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") {
                let head = String(line.dropFirst("# branch.head ".count))
                status.branch = head == "(detached)" ? "detached" : head
            } else if line.hasPrefix("# branch.upstream ") {
                status.hasUpstream = true
            } else if line.hasPrefix("# branch.ab ") {
                // "# branch.ab +2 -1"
                for word in line.dropFirst("# branch.ab ".count).split(separator: " ") {
                    if word.hasPrefix("+") { status.ahead = Int(word.dropFirst()) ?? 0 }
                    if word.hasPrefix("-") { status.behind = Int(word.dropFirst()) ?? 0 }
                }
            } else if line.hasPrefix("1 ") || line.hasPrefix("2 ") || line.hasPrefix("u ") {
                status.changed += 1
            } else if line.hasPrefix("? ") {
                status.untracked += 1
            }
        }
        // The last commit: its time and first line. A brand new repository has none yet.
        let log = await Shell.run(git, ["--no-optional-locks", "-C", path, "log", "-1", "--format=%ct%x1f%s"], timeout: 8)
        if log.ok {
            let pieces = log.text.components(separatedBy: "\u{1f}")
            if pieces.count == 2 {
                if let seconds = TimeInterval(pieces[0]) { status.lastDate = Date(timeIntervalSince1970: seconds) }
                status.lastMessage = pieces[1]
            }
        }
        return status
    }

    /// Status for many folders at once, a few at a time.
    static func statuses(of paths: [String]) async -> [String: GitStatus] {
        var found: [String: GitStatus] = [:]
        var queue = paths[...]
        await withTaskGroup(of: (String, GitStatus?).self) { group in
            func addNext() {
                guard let path = queue.popFirst() else { return }
                group.addTask { (path, await GitReader.status(of: path)) }
            }
            for _ in 0..<4 { addNext() }
            while let (path, result) = await group.next() {
                if let result { found[path] = result }
                addNext()
            }
        }
        return found
    }
}

// MARK: - Open in…

/// An app a project can be opened in from the Projects screen. Only the ones installed on this
/// Mac are offered.
struct ProjectEditor: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleIDs: [String]

    static let all: [ProjectEditor] = [
        ProjectEditor(id: "xcode", name: "Xcode", bundleIDs: ["com.apple.dt.Xcode"]),
        ProjectEditor(id: "vscode", name: "Visual Studio Code", bundleIDs: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"]),
        ProjectEditor(id: "github", name: "GitHub Desktop", bundleIDs: ["com.github.GitHubClient"]),
        ProjectEditor(id: "codex", name: "Codex", bundleIDs: ["com.openai.codex", "com.openai.Codex"]),
        ProjectEditor(id: "terminal", name: "Terminal", bundleIDs: ["com.apple.Terminal"])
    ]

    static func named(_ id: String) -> ProjectEditor? { all.first { $0.id == id } }

    /// Where the app is, by its bundle id first, then by name in the Applications folders.
    var appURL: URL? {
        for bundleID in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return url }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let places = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"),
                      URL(fileURLWithPath: "/System/Applications/Utilities")]
        for place in places {
            let url = place.appendingPathComponent("\(name).app")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    var isInstalled: Bool { appURL != nil }

    /// The app's own icon, for the menu.
    var icon: NSImage? {
        guard let url = appURL else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    /// The editors on this Mac that make sense for this project (Xcode only for Xcode and Swift projects).
    static func available(for project: FoundProject) -> [ProjectEditor] {
        all.filter { editor in
            if editor.id == "xcode" && !(project.kind == "xcode" || project.kind == "swift") { return false }
            return editor.isInstalled
        }
    }

    /// Opens the project in this app. Xcode gets the workspace, project or Package.swift; the
    /// others get the folder (GitHub Desktop adds it to its list if it isn't there yet).
    func open(_ project: FoundProject) {
        guard let app = appURL else { return }
        let folder = URL(fileURLWithPath: project.path)
        var target = folder
        if id == "xcode" {
            let children = (try? FileManager.default.contentsOfDirectory(atPath: project.path)) ?? []
            if let file = children.first(where: { $0.hasSuffix(".xcworkspace") }) ?? children.first(where: { $0.hasSuffix(".xcodeproj") }) {
                target = folder.appendingPathComponent(file)
            } else if children.contains("Package.swift") {
                target = folder.appendingPathComponent("Package.swift")
            }
        }
        NSWorkspace.shared.open([target], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        ProjectEditor.remember(id, for: project.path)
    }

    // The last app each project was opened in, so the Open button goes straight there next time.
    // Mac-only, in UserDefaults projects.editors.
    private static let memoryKey = "projects.editors"

    static func remembered(for path: String) -> ProjectEditor? {
        let saved = UserDefaults.standard.dictionary(forKey: memoryKey) as? [String: String] ?? [:]
        guard let id = saved[path], let editor = named(id), editor.isInstalled else { return nil }
        return editor
    }

    static func remember(_ id: String, for path: String) {
        var saved = UserDefaults.standard.dictionary(forKey: memoryKey) as? [String: String] ?? [:]
        saved[path] = id
        UserDefaults.standard.set(saved, forKey: memoryKey)
    }
}
