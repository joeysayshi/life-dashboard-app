import SwiftUI

/// Plain Mac actions carried over from joey-server's `actions.py` and Jarvis's system commands.
/// Everything goes through `open`, `osascript` or another system tool with an argument array.
enum MacActions {
    static func isRunning(_ appName: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.localizedName?.caseInsensitiveCompare(appName) == .orderedSame
        }
    }

    @discardableResult
    static func openApp(_ name: String) async -> String {
        let result = await Shell.run("/usr/bin/open", ["-a", name])
        return result.ok ? "Opened \(name)." : "Couldn't find or open an app called \(name)."
    }

    @discardableResult
    static func quitApp(_ name: String) async -> String {
        guard isRunning(name) else { return "\(name) isn't running." }
        let result = await Shell.appleScript("tell application \(Shell.quoted(name)) to quit")
        return result.ok ? "Closed \(name)." : "Couldn't close \(name)."
    }

    static func volume() async -> Int? {
        let result = await Shell.appleScript("output volume of (get volume settings)")
        return Int(result.text)
    }

    @discardableResult
    static func setVolume(_ level: Int) async -> String {
        let clamped = min(100, max(0, level))
        let result = await Shell.appleScript("set volume output volume \(clamped)")
        return result.ok ? "Volume set to \(clamped)." : "Couldn't change the volume."
    }

    @discardableResult
    static func setMuted(_ muted: Bool) async -> String {
        let result = await Shell.appleScript("set volume output muted \(muted ? "true" : "false")")
        if !result.ok { return "Couldn't change mute." }
        return muted ? "Muted." : "Unmuted."
    }

    @discardableResult
    static func lockScreen() async -> String {
        let result = await Shell.appleScript(
            "tell application \"System Events\" to keystroke \"q\" using {control down, command down}"
        )
        if result.ok { return "Screen locked." }
        let fallback = await Shell.run("/usr/bin/pmset", ["displaysleepnow"])
        return fallback.ok ? "Display put to sleep." : "Couldn't lock the screen."
    }

    @discardableResult
    static func sleepDisplay() async -> String {
        let result = await Shell.run("/usr/bin/pmset", ["displaysleepnow"])
        return result.ok ? "Display asleep." : "Couldn't sleep the display."
    }

    @discardableResult
    static func toggleDarkMode() async -> String {
        let result = await Shell.appleScript(
            "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"
        )
        return result.ok ? "Switched appearance." : "Couldn't switch appearance. Allow Life Dashboard to control System Events."
    }

    @discardableResult
    static func saveScreenshot() async -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        let file = desktop.appendingPathComponent("Screenshot \(formatter.string(from: Date())).png")
        let result = await Shell.run("/usr/sbin/screencapture", ["-x", file.path])
        return result.ok ? "Saved a screenshot to the Desktop." : "Couldn't take a screenshot."
    }

    @discardableResult
    static func emptyTrash() async -> String {
        let result = await Shell.appleScript("tell application \"Finder\" to empty trash")
        return result.ok ? "Trash emptied." : "Couldn't empty the Trash."
    }

    @discardableResult
    static func power(_ verb: String) async -> String {
        // verb is one of: sleep, restart, shut down
        guard ["sleep", "restart", "shut down"].contains(verb) else { return "Unknown power action." }
        let result = await Shell.appleScript("tell application \"System Events\" to \(verb)")
        return result.ok ? "Done." : "Couldn't do that."
    }

    static func ipAddress() async -> String {
        for interface in ["en0", "en1"] {
            let result = await Shell.run("/usr/sbin/ipconfig", ["getifaddr", interface])
            if result.ok, !result.text.isEmpty { return result.text }
        }
        return "Not connected"
    }

    static func openFolder(_ name: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name)
        NSWorkspace.shared.open(url)
    }

    static func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Runs a saved mode: closes and opens apps, sets the volume, nudges Spotify.
    @discardableResult
    static func run(_ mode: WorkMode) async -> String {
        for app in mode.close {
            await quitApp(app)
        }
        for app in mode.launch {
            await openApp(app)
        }
        if let volume = mode.volume {
            await setVolume(volume)
        }
        if mode.music == "play" {
            await SpotifyService.shared.play()
        } else if mode.music == "pause" {
            await SpotifyService.shared.pause()
        }
        if mode.startFocus {
            await MainActor.run {
                if FocusTimer.shared.status != .running { FocusTimer.shared.start() }
            }
        }
        return "\(mode.name) mode is on."
    }

    /// The icon macOS shows for an app, looked up by name.
    static func icon(forApp name: String) -> NSImage? {
        let candidates = [
            "/Applications/\(name).app",
            "/System/Applications/\(name).app",
            "/System/Applications/Utilities/\(name).app",
            "/Applications/Utilities/\(name).app",
            "/System/Library/CoreServices/\(name).app",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(name).app").path
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return nil
    }
}
