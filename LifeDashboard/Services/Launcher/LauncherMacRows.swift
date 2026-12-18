import SwiftUI
import AppKit

// MARK: - System Settings panes and Finder helpers in the search box (overnight, 12–13 Dec)

/// More ⌘K rows for the Mac itself:
/// - System Settings panes: "Wi-Fi Settings", "Bluetooth Settings", "Displays Settings", "Sound
///   Settings", "Notifications Settings", "Focus Settings", "Privacy & Security Settings", "Keyboard
///   Settings", "Trackpad Settings", "Desktop & Dock Settings", "Wallpaper Settings", "Network
///   Settings", "Software Update", "Login Items", "Storage", "Users & Groups", "Date & Time",
///   "Sharing", "Accessibility" and "Lock Screen Settings". They only open the pane; nothing is changed.
/// - Finder: "Copy Path of Finder Selection", "Open Terminal Here" (the front Finder window's folder)
///   and "New Text File Here" (an empty, untitled .txt in that folder). These ask Finder through
///   AppleScript, so the first time macOS asks whether Life Dashboard may control Finder.
/// - "Clear the Clipboard".
/// - "now" or "date now": today's date and time in several forms to copy (ISO 8601, long, short, time).
/// One switch: Settings, Search, "Handy tools", "System Settings panes and Finder helpers"
/// (UserDefaults launcher.macRows, on). Nothing goes online.
@MainActor
enum LauncherMacRows {
    static let key = "launcher.macRows"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private static let panes: [(String, String, String, String)] = [
        ("Wi-Fi", "com.apple.wifi-settings-extension", "wifi", "wireless internet network"),
        ("Bluetooth", "com.apple.BluetoothSettings", "dot.radiowaves.left.and.right", "headphones airpods keyboard mouse"),
        ("Network", "com.apple.Network-Settings.extension", "network", "ethernet vpn internet"),
        ("Displays", "com.apple.Displays-Settings.extension", "display", "monitor screen resolution studio display"),
        ("Sound", "com.apple.Sound-Settings.extension", "speaker.wave.2.fill", "audio output input volume speakers"),
        ("Notifications", "com.apple.Notifications-Settings.extension", "bell.badge.fill", "alerts banners"),
        ("Focus", "com.apple.Focus-Settings.extension", "moon.fill", "do not disturb dnd sleep"),
        ("Privacy & Security", "com.apple.settings.PrivacySecurity.extension", "hand.raised.fill", "permissions camera microphone accessibility screen recording"),
        ("Keyboard", "com.apple.Keyboard-Settings.extension", "keyboard", "shortcuts typing"),
        ("Trackpad", "com.apple.Trackpad-Settings.extension", "rectangle.and.hand.point.up.left.fill", "gestures click"),
        ("Mouse", "com.apple.Mouse-Settings.extension", "computermouse.fill", "scroll"),
        ("Desktop & Dock", "com.apple.Desktop-Settings.extension", "dock.rectangle", "dock stage manager hot corners mission control"),
        ("Wallpaper", "com.apple.Wallpaper-Settings.extension", "photo.fill", "background desktop picture"),
        ("Appearance", "com.apple.Appearance-Settings.extension", "circle.lefthalf.filled", "dark light mode accent"),
        ("Lock Screen", "com.apple.Lock-Screen-Settings.extension", "lock.display", "screen saver password require"),
        ("Software Update", "com.apple.Software-Update-Settings.extension", "arrow.triangle.2.circlepath", "macos update upgrade"),
        ("Login Items", "com.apple.LoginItems-Settings.extension", "person.crop.circle.badge.checkmark", "startup open at login background"),
        ("Storage", "com.apple.settings.Storage", "internaldrive.fill", "disk space"),
        ("Users & Groups", "com.apple.Users-Groups-Settings.extension", "person.2.fill", "accounts"),
        ("Date & Time", "com.apple.Date-Time-Settings.extension", "clock.fill", "time zone clock"),
        ("Sharing", "com.apple.Sharing-Settings.extension", "square.and.arrow.up.fill", "airdrop file sharing screen sharing remote"),
        ("Accessibility", "com.apple.Accessibility-Settings.extension", "accessibility", "zoom voiceover larger text"),
        ("Battery & Energy", "com.apple.Energy-Settings.extension", "bolt.fill", "power sleep energy saver")
    ]

    static func commands() -> [PaletteCommand] {
        guard isOn else { return [] }
        var list: [PaletteCommand] = panes.map { name, id, symbol, words in
            PaletteCommand(id: "settings.pane.\(id)", title: "\(name) Settings", subtitle: "Opens System Settings at \(name)",
                           symbol: symbol, group: "System Settings", keywords: "system settings preferences pane " + words,
                           accessory: "System Settings", verb: "Open") {
                if let url = URL(string: "x-apple.systempreferences:\(id)") { NSWorkspace.shared.open(url) }
            }
        }
        list.append(PaletteCommand(id: "finder.copyPath", title: "Copy Path of Finder Selection", subtitle: "The full path of what's selected in Finder",
                                   symbol: "doc.on.doc", group: "Finder", keywords: "finder path location file folder copy",
                                   accessory: "Finder", verb: "Copy") {
            Task {
                let result = await Shell.appleScript("""
                tell application "Finder"
                    set picked to selection as alias list
                    set out to ""
                    repeat with one in picked
                        set out to out & POSIX path of one & linefeed
                    end repeat
                    return out
                end tell
                """)
                let paths = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if paths.isEmpty {
                    LauncherHUD.show("Nothing is selected in Finder", symbol: "exclamationmark.triangle")
                } else {
                    Paste.copy(paths, message: "Copied the path")
                }
            }
        })
        list.append(PaletteCommand(id: "finder.terminal", title: "Open Terminal Here", subtitle: "Terminal in the front Finder window's folder",
                                   symbol: "terminal.fill", group: "Finder", keywords: "terminal shell command line finder folder cd",
                                   accessory: "Finder", verb: "Open") {
            Task {
                guard let folder = await frontFinderFolder() else {
                    LauncherHUD.show("No Finder window is open", symbol: "exclamationmark.triangle")
                    return
                }
                let config = NSWorkspace.OpenConfiguration()
                if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                    try? await NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: terminal, configuration: config)
                }
            }
        })
        list.append(PaletteCommand(id: "finder.newText", title: "New Text File Here", subtitle: "An empty untitled.txt in the front Finder window's folder",
                                   symbol: "doc.badge.plus", group: "Finder", keywords: "new file text txt create finder folder",
                                   accessory: "Finder", verb: "Make") {
            Task {
                guard let folder = await frontFinderFolder() else {
                    LauncherHUD.show("No Finder window is open", symbol: "exclamationmark.triangle")
                    return
                }
                let base = URL(fileURLWithPath: folder)
                var url = base.appendingPathComponent("untitled.txt")
                var n = 2
                while FileManager.default.fileExists(atPath: url.path) {
                    url = base.appendingPathComponent("untitled \(n).txt")
                    n += 1
                }
                if FileManager.default.createFile(atPath: url.path, contents: Data()) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    LauncherHUD.show("Made \(url.lastPathComponent)", symbol: "doc.badge.plus")
                } else {
                    LauncherHUD.show("Couldn't make a file there", symbol: "exclamationmark.triangle")
                }
            }
        })
        list.append(PaletteCommand(id: "clipboard.clear", title: "Clear the Clipboard", subtitle: "Empties what's copied (Clipboard History keeps its list)",
                                   symbol: "clipboard", group: "Clipboard", keywords: "clipboard empty clear wipe pasteboard",
                                   accessory: "Tool", verb: "Clear") {
            NSPasteboard.general.clearContents()
            LauncherHUD.show("Clipboard cleared", symbol: "clipboard")
        })
        return list
    }

    /// The folder of the front Finder window (or the Desktop when Finder has no window).
    static func frontFinderFolder() async -> String? {
        let result = await Shell.appleScript("""
        tell application "Finder"
            if (count of Finder windows) is 0 then return POSIX path of (desktop as alias)
            return POSIX path of (target of front Finder window as alias)
        end tell
        """)
        let path = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }

    // MARK: "now"

    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard isOn else { return [] }
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard ["now", "date now", "time now", "datetime", "iso date", "today's date"].contains(lower) else { return [] }
        let now = Date()
        let iso = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withInternetDateTime])
        let long = now.formatted(date: .complete, time: .shortened)
        let short = now.formatted(date: .numeric, time: .omitted)
        let day = now.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))
        let time = now.formatted(date: .omitted, time: .shortened)
        return [PaletteCommand(id: "tools.now", title: long, subtitle: "\(iso) · \(short) · \(time)", symbol: "calendar.badge.clock",
                               group: "Date and time", accessory: "Tool", verb: "Copy",
                               actions: [
                                PaletteAction(title: "Copy \(iso)", symbol: "doc.on.doc") { Paste.copy(iso) },
                                PaletteAction(title: "Copy \(day)", symbol: "doc.on.doc") { Paste.copy(day) },
                                PaletteAction(title: "Copy \(short)", symbol: "doc.on.doc") { Paste.copy(short) },
                                PaletteAction(title: "Copy \(time)", symbol: "doc.on.doc") { Paste.copy(time) },
                                PaletteAction(title: "Paste \(long)", symbol: "doc.on.clipboard") { Paste.text(long) }
                               ],
                               card: .calculation(question: iso, answer: long, note: "Now"), remember: false) {
            Paste.copy(long)
        }]
    }
}

/// Settings, Search, "Handy tools".
struct LauncherMacRowsSettings: View {
    @AppStorage(LauncherMacRows.key) private var isOn = true

    var body: some View {
        Toggle("System Settings panes and Finder helpers", isOn: $isOn)
        Text("\u{201C}Wi-Fi Settings\u{201D}, \u{201C}Sound Settings\u{201D} and 20 more panes; Copy Path of Finder Selection, Open Terminal Here, New Text File Here, Clear the Clipboard, and \u{201C}now\u{201D} for today's date in several forms.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
