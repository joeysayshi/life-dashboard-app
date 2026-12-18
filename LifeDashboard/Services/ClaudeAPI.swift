import Foundation

/// A minimal client for the Claude Messages API. Messages and content blocks are kept as
/// plain JSON dictionaries so whatever the API returns (thinking, server tool results,
/// computer actions) can be sent straight back unchanged on the next turn.
enum ClaudeAPI {
    struct APIError: LocalizedError {
        var message: String
        var status: Int? = nil
        var errorDescription: String? { message }
    }

    struct Model: Identifiable, Hashable {
        var id: String
        var name: String
        var note: String
    }

    static let models = [
        Model(id: "claude-haiku-5-5", name: "Haiku 5.5", note: "Fastest and cheapest. Good for quick voice replies."),
        Model(id: "claude-sonnet-5-5", name: "Sonnet 5.5", note: "The balanced default."),
        Model(id: "claude-opus-5-5", name: "Opus 5.5", note: "Most capable, and the best at controlling the Mac.")
    ]

    /// Joey can talk to Claude: with the person's own Anthropic key, or through their
    /// Life Dashboard account (the shared key on the server, paid for with credits).
    static var hasKey: Bool {
        Secrets.shared.has(.anthropicKey) || Secrets.shared.has(.accountToken)
    }

    /// True when requests go through the Life Dashboard account rather than an own key.
    static var usesAccount: Bool {
        !Secrets.shared.has(.anthropicKey) && Secrets.shared.has(.accountToken)
    }

    static func send(
        model: String,
        system: String,
        messages: [[String: Any]],
        tools: [[String: Any]],
        maxTokens: Int = 2048,
        cache: Bool = false
    ) async throws -> [String: Any] {
        let ownKey = Secrets.shared.get(.anthropicKey)
        let accountToken = Secrets.shared.get(.accountToken)
        let url: URL
        if ownKey != nil {
            url = URL(string: "https://api.anthropic.com/v1/messages")!
        } else if accountToken != nil {
            url = Account.server.appendingPathComponent("api/claude")
        } else {
            throw APIError(message: "Joey isn't set up yet. Sign in to Life Dashboard in Settings, under Joey.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let ownKey {
            request.setValue(ownKey, forHTTPHeaderField: "x-api-key")
        } else if let accountToken {
            request.setValue("Bearer \(accountToken)", forHTTPHeaderField: "authorization")
        }
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": messages
        ]
        if !tools.isEmpty { body["tools"] = tools }
        if cache { addCacheMarks(&body) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (raw, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse else {
            throw APIError(message: "No response from the Claude API.")
        }
        if ownKey == nil {
            let left = http.value(forHTTPHeaderField: "x-credits-left-micros")
            await MainActor.run { Account.shared.noteBalance(fromHeader: left) }
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = ((json["error"] as? [String: Any])?["message"] as? String) ?? "status \(http.statusCode)"
            if ownKey == nil {
                switch http.statusCode {
                case 402:
                    await MainActor.run { Account.shared.noteBalance(fromHeader: "0") }
                    throw APIError(message: "You're out of Joey credit. Add $1 in Settings, under Joey.", status: 402)
                case 401:
                    throw APIError(message: "Your Life Dashboard sign-in has ended. Sign in again in Settings, under Joey.", status: 401)
                case 503:
                    throw APIError(message: "Joey's shared account isn't ready yet: \(detail)", status: 503)
                default:
                    break
                }
            }
            switch http.statusCode {
            case 401: throw APIError(message: "The Anthropic API key was rejected. Check it in Settings, under Joey.")
            case 429: throw APIError(message: "The Claude API is rate-limiting this key. Give it a moment.")
            case 529: throw APIError(message: "The Claude API is overloaded right now. Try again shortly.")
            default: throw APIError(message: "Claude API error: \(detail)")
            }
        }
        return json
    }

    /// All the plain text in a response's content blocks.
    static func text(in content: [[String: Any]]) -> String {
        content
            .filter { ($0["type"] as? String) == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A custom tool definition.
    /// Prompt caching for a long back-and-forth (Joey working the Mac): the tools, the instructions
    /// and the conversation so far are marked so each next step re-reads them from Anthropic's
    /// cache instead of processing them again. Steps come back noticeably faster and cost less.
    private static func addCacheMarks(_ body: inout [String: Any]) {
        let mark: [String: Any] = ["type": "ephemeral"]
        if var tools = body["tools"] as? [[String: Any]],
           let last = tools.lastIndex(where: { $0["input_schema"] != nil }) {
            tools[last]["cache_control"] = mark
            body["tools"] = tools
        }
        if let system = body["system"] as? String, !system.isEmpty {
            body["system"] = [["type": "text", "text": system, "cache_control": mark]]
        }
        if var messages = body["messages"] as? [[String: Any]], var last = messages.last {
            if let text = last["content"] as? String, !text.isEmpty {
                last["content"] = [["type": "text", "text": text, "cache_control": mark]]
            } else if var blocks = last["content"] as? [[String: Any]], !blocks.isEmpty {
                blocks[blocks.count - 1]["cache_control"] = mark
                last["content"] = blocks
            }
            messages[messages.count - 1] = last
            body["messages"] = messages
        }
    }

    static func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": description, "input_schema": schema]
    }

    static func string(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    static func integer(_ description: String) -> [String: Any] {
        ["type": "integer", "description": description]
    }

    static func number(_ description: String) -> [String: Any] {
        ["type": "number", "description": description]
    }

    static func boolean(_ description: String) -> [String: Any] {
        ["type": "boolean", "description": description]
    }

    static func choice(_ description: String, _ options: [String]) -> [String: Any] {
        ["type": "string", "description": description, "enum": options]
    }
}
