import Foundation

/// Runs command-line tools with an argument array (never a shell string), off the main thread.
enum Shell {
    struct Output {
        var status: Int32
        var text: String
        var error: String

        var ok: Bool { status == 0 }
    }

    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 20) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: Output(status: -1, text: "", error: error.localizedDescription))
                    return
                }
                let watchdog = DispatchWorkItem {
                    if process.isRunning { process.terminate() }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()
                let text = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let error = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                continuation.resume(returning: Output(status: process.terminationStatus, text: text, error: error))
            }
        }
    }

    /// Runs a line of AppleScript. Anything that came from outside the app must go through `quoted`.
    static func appleScript(_ source: String, timeout: TimeInterval = 20) async -> Output {
        await run("/usr/bin/osascript", ["-e", source], timeout: timeout)
    }

    /// An AppleScript string literal, with quotes and backslashes escaped.
    static func quoted(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

/// Small secrets (API key, Google sign-in) kept in a file only this user can read,
/// next to the app's data. They never go into exports or backups.
final class Secrets: ObservableObject {
    static let shared = Secrets()

    enum Key: String, CaseIterable {
        case anthropicKey
        case joeyToken
        case googleClientID
        case googleClientSecret
        case googleRefreshToken
        case fishAudioKey
        case twilioSID
        case twilioToken
        case accountToken
        case tapInToken
        case ntfyTopic
        case tapInCommandTopic
        case printerAccessCode
        case spotifyRefreshToken
        case relayMailbox
        case findsKey
    }

    @Published private(set) var stored: [String: String] = [:]
    private let fileURL: URL

    private init() {
        fileURL = AppStore.shared.folderURL.appendingPathComponent("secrets.json")
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: raw) {
            stored = decoded
        }
    }

    func get(_ key: Key) -> String? {
        let value = stored[key.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty ?? true) ? nil : value
    }

    func has(_ key: Key) -> Bool {
        get(key) != nil
    }

    func set(_ key: Key, _ value: String?) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            stored.removeValue(forKey: key.rawValue)
        } else {
            stored[key.rawValue] = trimmed
        }
        save()
    }

    private func save() {
        guard let raw = try? JSONEncoder().encode(stored) else { return }
        try? raw.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
