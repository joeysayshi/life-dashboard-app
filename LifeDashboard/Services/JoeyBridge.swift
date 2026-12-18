import SwiftUI
import SQLite3

/// Brings the pieces of joey-server across: the Anthropic key, the Google sign-in,
/// Joey's personality and everything he was told to remember.
enum JoeyBridge {
    static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/joey final")
    }

    static func looksLikeJoeyServer(_ folder: URL) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: folder.appendingPathComponent("config.json").path)
            || manager.fileExists(atPath: folder.appendingPathComponent("personality.md").path)
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
    }

    /// Imports whatever is present and says what happened, line by line.
    @MainActor
    static func importAll(from folder: URL) -> [String] {
        var report: [String] = []
        let store = AppStore.shared
        let secrets = Secrets.shared
        store.data.settings.joeyFolder = folder.path

        if let config = json(folder.appendingPathComponent("config.json")) {
            if let key = config["anthropic_api_key"] as? String, !key.isEmpty, !key.hasPrefix("YOUR_") {
                secrets.set(.anthropicKey, key)
                report.append("Anthropic API key imported.")
            } else {
                report.append("No Anthropic API key in config.json.")
            }
            if let token = config["auth_token"] as? String, !token.isEmpty {
                secrets.set(.joeyToken, token)
            }
            if let port = config["server_port"] as? Int {
                store.data.settings.joeyServerURL = "http://127.0.0.1:\(port)"
            }
        } else {
            report.append("config.json wasn't found in that folder.")
        }

        if let google = json(folder.appendingPathComponent("oauth_secrets.json"))?["google"] as? [String: Any],
           let clientID = google["client_id"] as? String, let clientSecret = google["client_secret"] as? String {
            secrets.set(.googleClientID, clientID)
            secrets.set(.googleClientSecret, clientSecret)
        }
        if let tokens = json(folder.appendingPathComponent("google_tokens.json")),
           let refresh = tokens["refresh_token"] as? String, !refresh.isEmpty {
            secrets.set(.googleRefreshToken, refresh)
        }
        GmailService.shared.connectionChanged()
        report.append(GmailService.shared.isConnected
            ? "Google sign-in imported, so Mail is connected."
            : "No Google sign-in found. Connect Google in joey-server first, then import again.")

        if store.data.settings.persona.isEmpty,
           let persona = try? String(contentsOf: folder.appendingPathComponent("personality.md"), encoding: .utf8),
           !persona.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.data.settings.persona = persona
            report.append("Joey's personality imported.")
        }

        let facts = readFacts(folder.appendingPathComponent("joey_facts.db"))
        var added = 0
        for fact in facts {
            if let index = store.data.memory.firstIndex(where: { $0.key == fact.key }) {
                if store.data.memory[index].updatedAt < fact.updatedAt {
                    store.data.memory[index].value = fact.value
                    store.data.memory[index].updatedAt = fact.updatedAt
                }
            } else {
                store.data.memory.append(fact)
                added += 1
            }
        }
        if !facts.isEmpty {
            report.append("\(added) of Joey's \(facts.count) memories added.")
        }
        return report
    }

    /// Reads the `facts` table joey-server's memory_store.py keeps.
    static func readFacts(_ file: URL) -> [MemoryFact] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        var database: OpaquePointer?
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return []
        }
        defer { sqlite3_close(database) }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT key, value, updated_at FROM facts", -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        var facts: [MemoryFact] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let keyPointer = sqlite3_column_text(statement, 0),
                  let valuePointer = sqlite3_column_text(statement, 1) else { continue }
            let stamp = sqlite3_column_double(statement, 2)
            facts.append(MemoryFact(
                key: String(cString: keyPointer),
                value: String(cString: valuePointer),
                updatedAt: stamp > 0 ? Date(timeIntervalSince1970: stamp) : Date()
            ))
        }
        return facts
    }
}

/// The link to a running joey-server: his voice, and the memory and tools he shares with every device.
enum JoeyServer {
    static var baseURL: String {
        AppStore.shared.data.settings.joeyServerURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    static func isUp() async -> Bool {
        guard let url = URL(string: baseURL + "/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    // MARK: Shared brain: memory, conversation log and server-only tools

    private static func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                                timeout: TimeInterval = 4) async throws -> [String: Any] {
        guard let url = URL(string: baseURL + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let token = Secrets.shared.get(.joeyToken) {
            request.setValue(token, forHTTPHeaderField: "X-Joey-Token")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    struct SharedContext {
        var facts: [MemoryFact] = []
        /// Recent conversations from every device (voice puck, web page, this app), ready for the prompt.
        var conversation = ""
    }

    /// What Joey knows on the server right now. Empty if the server isn't running.
    static func sharedContext() async -> SharedContext {
        guard let reply = try? await request("/shared/context?source=app", timeout: 3) else { return SharedContext() }
        var context = SharedContext()
        context.conversation = reply["conversation"] as? String ?? ""
        for item in reply["facts"] as? [[String: Any]] ?? [] {
            guard let key = item["key"] as? String, let value = item["value"] as? String else { continue }
            let stamp = (item["updated_at"] as? NSNumber)?.doubleValue ?? 0
            context.facts.append(MemoryFact(key: key, value: value,
                                            updatedAt: stamp > 0 ? Date(timeIntervalSince1970: stamp) : Date()))
        }
        return context
    }

    /// Tools only the server has (searching and reading your files, diagnostics, feature ideas, phone calls).
    static func sharedTools() async -> [[String: Any]] {
        guard let reply = try? await request("/shared/tools", timeout: 3) else { return [] }
        return reply["tools"] as? [[String: Any]] ?? []
    }

    static func runSharedTool(_ name: String, _ input: [String: Any]) async throws -> String {
        let reply = try await request("/shared/tool", method: "POST", body: ["name": name, "input": input], timeout: 60)
        let result = reply["result"] ?? reply["error"] ?? "No result."
        if JSONSerialization.isValidJSONObject(result),
           let data = try? JSONSerialization.data(withJSONObject: result),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "\(result)"
    }

    /// Saves a turn to the shared conversation log, so the puck and web page remember it too.
    static func logTurn(user: String, joey: String, source: String) {
        Task.detached {
            _ = try? await request("/shared/turn", method: "POST",
                                   body: ["user": user, "joey": joey, "source": source])
        }
    }

    static func remember(key: String, value: String) {
        Task.detached {
            _ = try? await request("/shared/remember", method: "POST", body: ["key": key, "value": value])
        }
    }

    /// Asks joey-server to speak a line in his own voice. Returns WAV data.
    static func speak(_ text: String) async throws -> Data {
        guard let url = URL(string: baseURL + "/speak") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = Secrets.shared.get(.joeyToken) {
            request.setValue(token, forHTTPHeaderField: "X-Joey-Token")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
