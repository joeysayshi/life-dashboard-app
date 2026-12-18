import SwiftUI

/// A project found on disk, with any older numbered copies folded under it.
struct FoundProject: Identifiable, Hashable {
    var name: String
    var path: String
    var kind: String
    var modified: Date
    /// Paths of earlier copies such as "Name 2", "Name 3".
    var olderCopies: [String]

    var id: String { path }

    var kindTitle: String {
        switch kind {
        case "xcode": return "Xcode project"
        case "swift": return "Swift package"
        case "node": return "Node"
        case "python": return "Python"
        case "rust": return "Rust"
        default: return "Folder"
        }
    }

    var symbol: String {
        switch kind {
        case "xcode": return "hammer.fill"
        case "swift": return "swift"
        case "node": return "shippingbox.fill"
        case "python": return "chevron.left.forwardslash.chevron.right"
        case "rust": return "gearshape.2.fill"
        default: return "folder.fill"
        }
    }
}

/// Finds project folders under one directory by looking for the usual marker files.
enum ProjectScanner {
    static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    private static func detectKind(children: [String]) -> String? {
        if children.contains(where: { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }) { return "xcode" }
        if children.contains("Package.swift") { return "swift" }
        if children.contains("Cargo.toml") { return "rust" }
        if children.contains("package.json") { return "node" }
        if children.contains("main.py") || children.contains("requirements.txt") || children.contains("pyproject.toml") { return "python" }
        return nil
    }

    /// "HandMouseController 8" → ("HandMouseController", 8); "jarvis" → ("jarvis", 0)
    private static func split(_ name: String) -> (base: String, version: Int) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var digits = ""
        var rest = Substring(trimmed)
        while let last = rest.last, last.isNumber {
            digits = String(last) + digits
            rest = rest.dropLast()
        }
        let base = rest.trimmingCharacters(in: CharacterSet(charactersIn: " -_"))
        if digits.isEmpty || base.isEmpty || digits.count > 3 { return (trimmed, 0) }
        return (base, Int(digits) ?? 0)
    }

    static func scan(_ root: URL) async -> [FoundProject] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let manager = FileManager.default
                let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
                let entries = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
                var groups: [String: [(version: Int, project: FoundProject)]] = [:]
                for entry in entries {
                    guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                    let folderName = entry.lastPathComponent
                    if folderName.hasSuffix(".app") || folderName.hasSuffix(".sdPlugin") { continue }
                    let children = (try? manager.contentsOfDirectory(atPath: entry.path)) ?? []
                    guard let kind = detectKind(children: children) else { continue }
                    let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    let parts = split(folderName)
                    let project = FoundProject(name: parts.base, path: entry.path, kind: kind, modified: modified, olderCopies: [])
                    groups[parts.base.lowercased(), default: []].append((parts.version, project))
                }
                var found: [FoundProject] = []
                for (_, copies) in groups {
                    let ordered = copies.sorted { a, b in
                        if a.version != b.version { return a.version > b.version }
                        return a.project.modified > b.project.modified
                    }
                    guard var newest = ordered.first?.project else { continue }
                    newest.olderCopies = ordered.dropFirst().map { $0.project.path }
                    found.append(newest)
                }
                continuation.resume(returning: found.sorted { $0.modified > $1.modified })
            }
        }
    }

    /// Opens a project the way its kind suggests.
    static func open(_ project: FoundProject) {
        let folder = URL(fileURLWithPath: project.path)
        let manager = FileManager.default
        let children = (try? manager.contentsOfDirectory(atPath: project.path)) ?? []
        if project.kind == "xcode",
           let file = children.first(where: { $0.hasSuffix(".xcworkspace") }) ?? children.first(where: { $0.hasSuffix(".xcodeproj") }) {
            NSWorkspace.shared.open(folder.appendingPathComponent(file))
            return
        }
        if project.kind == "swift" {
            NSWorkspace.shared.open(folder.appendingPathComponent("Package.swift"))
            return
        }
        let code = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        if manager.fileExists(atPath: code.path) {
            NSWorkspace.shared.open([folder], withApplicationAt: code, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(folder)
        }
    }
}
