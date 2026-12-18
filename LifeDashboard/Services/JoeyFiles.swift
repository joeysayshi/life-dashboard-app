import SwiftUI
import PDFKit

// MARK: - "Joey, find it in my files" (12 Dec)

/// Find in my files, from the JARVIS caption about the assistant looking up spec files. Ask
/// "what's the max voltage on the buck converter datasheet?", "find my lease and tell me when it
/// ends", "what did my notes say about the gym plan?" and Joey searches the Mac with Spotlight,
/// opens the best matches and answers from them, showing the answer on his own screen in
/// full-screen Joey (draw_screen) and naming the file it came from.
///
/// Joey asked for the whole Mac (12 Dec), so it searches everything in the home folder except
/// the private places it never touches: Library, hidden folders (dot folders such as .ssh),
/// the Trash, app bundles, build folders, keychains, and anything whose name says password,
/// secret, key, token or credentials. Files are found and read on the Mac; only the short bits
/// Joey needs for the answer (up to about 12,000 characters per file) go to Claude with that one
/// request. Nothing is changed, moved or saved.
///
/// Joey's find_files and read_file tools, given to him only while UserDefaults joey.files is on
/// (off; Settings, Joey, "Controlling the Mac"). Nothing while Tap In is Away.
enum JoeyFiles {
    nonisolated static let key = "joey.files"
    nonisolated static let findTool = "find_files"
    nonisolated static let readTool = "read_file"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    nonisolated static func toolDefinitions() -> [[String: Any]] {
        [
            ClaudeAPI.tool(findTool, "Search the user's files on this Mac with Spotlight (names and contents): documents, PDFs, manuals, datasheets, notes, spreadsheets. Returns up to 15 matches with their paths, newest first. Then use read_file on the best one or two and answer from them, naming the file. For a detailed answer in full-screen Joey, lay it out with draw_screen.", [
                "query": ClaudeAPI.string("Words to search for, e.g. LM2596 datasheet, lease end date, gym plan"),
                "kind": ClaudeAPI.choice("Optional: only this kind of file", ["any", "pdf", "document", "spreadsheet", "presentation", "text", "image"])
            ], required: ["query"]),
            ClaudeAPI.tool(readTool, "Read the text of one file that find_files returned (PDF, Word, Pages, text, Markdown, CSV, code and the like). Returns up to about 12,000 characters; for a long PDF pass page to read further on.", [
                "path": ClaudeAPI.string("The full path from find_files"),
                "page": ClaudeAPI.integer("For PDFs: the page to start from (default 1)")
            ], required: ["path"])
        ]
    }

    // MARK: Where Joey may look

    /// The parts of a path that keep a file out, whatever it's called.
    private static let blockedParts = ["/Library/", "/.Trash/", "/node_modules/", "/DerivedData/", "/build/",
                                       "/.feature-backups/", ".app/", ".keychain", "/Keychains/"]
    /// Words in a file's name that keep it out (passwords, keys and the like).
    private static let blockedNames = ["password", "passwd", "secret", "credential", "token", "apikey", "api_key",
                                       "private key", "privatekey", ".env", "id_rsa", "id_ed25519", ".pem", ".p12", ".key",
                                       "keychain", "recovery"]

    /// True when a path is inside the home folder and not somewhere private.
    static func allowed(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let full = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        guard full.hasPrefix(home + "/") else { return false }
        let inside = String(full.dropFirst(home.count))
        // Hidden folders and files anywhere under home (.ssh, .config, .env …).
        if inside.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return false }
        if blockedParts.contains(where: { (inside + "/").contains($0) }) { return false }
        let name = (full as NSString).lastPathComponent.lowercased()
        if blockedNames.contains(where: { name.contains($0) }) { return false }
        // Life Dashboard's own keys file.
        if full.contains("Application Support/LifeDashboard") { return false }
        return true
    }

    @MainActor
    private static func refusal() -> String? {
        guard isOn else {
            return "Searching files is switched off (Settings, Joey, \u{201C}Let Joey search my files\u{201D}). Say so in one short sentence."
        }
        guard TapIn.shared.state == .home else {
            return "Tap In is Away, so files aren't searched. Say so in one short sentence."
        }
        return nil
    }

    // MARK: Find

    @MainActor
    static func find(query rawQuery: String, kind: String) async -> String {
        if let no = refusal() { return no }
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "What should I search for? Ask briefly." }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var arguments = ["-onlyin", home]
        // Plain words go to Spotlight as they are (names and contents); no shell is involved.
        let filter: String? = {
            switch kind {
            case "pdf": return "kMDItemContentType == com.adobe.pdf"
            case "document": return "kMDItemContentTypeTree == public.composite-content || kMDItemContentTypeTree == com.apple.iwork.pages.sffpages || kMDItemContentTypeTree == org.openxmlformats.wordprocessingml.document"
            case "spreadsheet": return "kMDItemContentTypeTree == public.spreadsheet"
            case "presentation": return "kMDItemContentTypeTree == public.presentation"
            case "text": return "kMDItemContentTypeTree == public.text"
            case "image": return "kMDItemContentTypeTree == public.image"
            default: return nil
            }
        }()
        if let filter {
            // Words AND the kind: each word must appear in the name or the text.
            let words = query.split(separator: " ").prefix(6).map { word -> String in
                let safe = word.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\\", with: "")
                return "(kMDItemFSName == \"*\(safe)*\"cd || kMDItemTextContent == \"*\(safe)*\"cd)"
            }
            arguments.append(([("(" + filter + ")")] + words).joined(separator: " && "))
        } else {
            arguments.append(query)
        }
        let result = await Shell.run("/usr/bin/mdfind", arguments, timeout: 15)
        let paths = result.text.split(separator: "\n").map(String.init).filter(allowed)
        guard !paths.isEmpty else {
            return "No files on the Mac matched \u{201C}\(query)\u{201D} (private folders such as Library and hidden ones aren't searched). Say so and suggest other words."
        }
        // Newest first, up to 15.
        let dated = paths.prefix(200).map { path -> (String, Date) in
            let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
            return (path, date)
        }.sorted { $0.1 > $1.1 }.prefix(15)
        let home2 = home + "/"
        let lines = dated.map { path, date in
            let shown = path.hasPrefix(home2) ? "~/" + String(path.dropFirst(home2.count)) : path
            return "- \(path)  (\(shown), changed \(date.formatted(date: .abbreviated, time: .omitted)))"
        }
        return "Files matching \u{201C}\(query)\u{201D}, newest first (\(paths.count) in all):\n" + lines.joined(separator: "\n")
            + "\nRead the best one or two with read_file before answering."
    }

    // MARK: Read

    static let readLimit = 12_000

    @MainActor
    static func read(path: String, page: Int) async -> String {
        if let no = refusal() { return no }
        let expanded = (path as NSString).expandingTildeInPath
        guard allowed(expanded) else {
            return "That file is somewhere private (or outside the home folder), so it isn't read. Say so briefly."
        }
        guard FileManager.default.isReadableFile(atPath: expanded) else {
            return "That file isn't there any more, or can't be opened. Search again."
        }
        let url = URL(fileURLWithPath: expanded)
        let name = url.lastPathComponent
        let text: String
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let document = PDFDocument(url: url) else { return "\(name) couldn't be opened as a PDF." }
            let start = max(1, page)
            guard start <= document.pageCount else { return "\(name) only has \(document.pageCount) pages." }
            var collected = ""
            var last = start
            for index in (start - 1)..<document.pageCount {
                let pageText = document.page(at: index)?.string ?? ""
                collected += "\n[Page \(index + 1)]\n" + pageText
                last = index + 1
                if collected.count > readLimit { break }
            }
            let more = last < document.pageCount ? "\n[Continues: \(document.pageCount) pages in all; read again with page \(last + 1).]" : ""
            text = String(collected.prefix(readLimit)) + more
        case "docx", "doc", "rtf", "rtfd", "pages", "odt", "html", "htm", "webarchive":
            // The Mac's own converter, the same one Quick Look and TextEdit use.
            let result = await Shell.run("/usr/bin/textutil", ["-convert", "txt", "-stdout", expanded], timeout: 15)
            guard result.ok, !result.text.isEmpty else { return "\(name) has no readable text." }
            text = String(result.text.prefix(readLimit))
        default:
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return "\(name) couldn't be read." }
            guard data.count < 30_000_000 else { return "\(name) is too big to read." }
            guard let decoded = String(data: data.prefix(200_000), encoding: .utf8) ?? String(data: data.prefix(200_000), encoding: .isoLatin1),
                  !decoded.contains("\u{0}") else {
                return "\(name) isn't a text file Joey can read (it may be an image, app or other binary file)."
            }
            text = String(decoded.prefix(readLimit))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "\(name) has no readable text (it may be a scan)." }
        return "Text of \(name):\n\(trimmed)\n\nAnswer in your own words and name the file. Don't read out anything that looks like a password, card number or other secret."
    }
}

/// The switch, in Settings, Joey, "Controlling the Mac".
struct JoeyFilesSettings: View {
    @AppStorage(JoeyFiles.key) private var isOn = false

    var body: some View {
        Toggle("Let Joey search my files", isOn: $isOn)
        Text("Ask \u{201C}what does the datasheet say about…\u{201D} or \u{201C}find my lease\u{201D}. Joey searches your Mac with Spotlight and reads the best matches here; only the bits he needs go to Claude with that question. Never Library, hidden folders, keychains, or files named like passwords or keys. Nothing while you're Away.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
