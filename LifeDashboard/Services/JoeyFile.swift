import AppKit
import CoreServices

/// .joey files: double-click one in Finder and Life Dashboard opens on Joey's latest conversation.
///
/// The type is declared in Info.plist (Exported Type Identifiers + Document Types), so Finder
/// knows Life Dashboard owns it. A .joey file is a small JSON note; Life Dashboard only looks at
/// the extension, so opening one never sends anything to Joey or runs anything. It just brings
/// the window forward on the Joey screen. While Tap In is Away it does nothing at all.
enum JoeyFile {
    /// The file type's identifier, as declared in Info.plist.
    static let typeID = "com.joey.LifeDashboard.joey"
    static let fileExtension = "joey"

    static func isJoeyFile(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == fileExtension
    }

    /// Opens Joey's latest conversation (the one on the Joey screen).
    @MainActor
    static func open(_ url: URL) {
        guard TapIn.shared.state != .away else { return }
        Router.shared.pane = .joey
        TapIn.openMainWindow()
    }

    /// Tells Finder about this copy of the app, so .joey files open here straight after an update.
    static func registerWithFinder() {
        LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
    }

    /// What goes inside a new .joey file: a note for anyone who opens it in a text editor.
    private static var contents: Data {
        let note: [String: Any] = [
            "app": "Life Dashboard",
            "opens": "Joey's latest conversation",
            "version": 1
        ]
        return (try? JSONSerialization.data(withJSONObject: note, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// Puts "Talk to Joey.joey" on the Desktop ("Talk to Joey 2.joey" and so on if the name is
    /// taken) and shows it in Finder. Never overwrites a file.
    @MainActor
    @discardableResult
    static func makeOnDesktop() -> URL? {
        guard let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return nil }
        for number in 1...99 {
            let name = number == 1 ? "Talk to Joey" : "Talk to Joey \(number)"
            let url = desktop.appendingPathComponent(name).appendingPathExtension(fileExtension)
            if FileManager.default.fileExists(atPath: url.path) { continue }
            do {
                try contents.write(to: url, options: .withoutOverwriting)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return url
            } catch {
                return nil
            }
        }
        return nil
    }
}
