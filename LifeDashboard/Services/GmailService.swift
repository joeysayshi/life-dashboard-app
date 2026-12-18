import SwiftUI

struct MailMessage: Identifiable, Hashable {
    var id: String
    var threadID: String
    var from: String
    var fromAddress: String
    var subject: String
    var snippet: String
    var date: Date?
    var isUnread: Bool

    var webURL: URL? {
        URL(string: "https://mail.google.com/mail/u/0/#inbox/\(threadID)")
    }
}

/// Reads Gmail with the Google sign-in that joey-server already holds (read-only scope).
/// The refresh token and OAuth client are imported once from the joey-server folder.
final class GmailService: ObservableObject {
    static let shared = GmailService()

    enum Status: Equatable {
        case notConnected
        case idle
        case loading
        case failed(String)
    }

    struct MailError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    @Published private(set) var status: Status = .notConnected
    @Published private(set) var messages: [MailMessage] = []
    @Published private(set) var unreadCount: Int? = nil
    @Published private(set) var lastRefreshed: Date? = nil
    @Published private(set) var bodies: [String: String] = [:]
    /// True once Google has refused the saved sign-in, until a new one is made.
    @Published private(set) var needsSignIn = false

    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private let base = "https://gmail.googleapis.com/gmail/v1/users/me"

    private init() {
        status = isConnected ? .idle : .notConnected
    }

    var isConnected: Bool {
        let secrets = Secrets.shared
        return secrets.has(.googleRefreshToken) && secrets.has(.googleClientID) && secrets.has(.googleClientSecret)
    }

    @MainActor
    func connectionChanged() {
        accessToken = nil
        accessExpiry = .distantPast
        needsSignIn = false
        status = isConnected ? .idle : .notConnected
        if !isConnected {
            messages = []
            unreadCount = nil
        }
    }

    // MARK: Tokens

    private func token() async throws -> String {
        if let accessToken, Date() < accessExpiry { return accessToken }
        let secrets = Secrets.shared
        guard let refresh = secrets.get(.googleRefreshToken),
              let clientID = secrets.get(.googleClientID),
              let clientSecret = secrets.get(.googleClientSecret) else {
            throw MailError(message: "Google isn't connected yet.")
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let fields = [
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": clientID,
            "client_secret": clientSecret
        ]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        request.httpBody = body.data(using: .utf8)
        let (raw, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let fresh = json["access_token"] as? String else {
            let reason = (json["error_description"] as? String) ?? (json["error"] as? String) ?? "unknown error"
            if (json["error"] as? String) == "invalid_grant" {
                await MainActor.run { self.needsSignIn = true }
                throw MailError(message: "Your Google sign-in has expired. Sign in again from the Mail screen to reconnect.")
            }
            throw MailError(message: "Google refused the sign-in (\(reason)).")
        }
        let lifetime = (json["expires_in"] as? Double) ?? 3000
        accessToken = fresh
        accessExpiry = Date().addingTimeInterval(lifetime - 120)
        return fresh
    }

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> [String: Any] {
        let bearer = try await token()
        var components = URLComponents(string: base + path)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (raw, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let detail = ((json["error"] as? [String: Any])?["message"] as? String) ?? "Gmail didn't answer."
            throw MailError(message: detail)
        }
        return json
    }

    // MARK: Sending (Joey writes emails, Services/JoeyEmail.swift)

    /// Sends one plain-text email from the signed-in account. Only ever called after the user
    /// approved the exact email (JoeyEmail). With `replyTo`, it goes in that message's thread
    /// with the right reply headers. Needs the "send" permission (joey.email, then signing in again).
    func send(to: String, subject: String, body: String, replyTo: String?) async throws {
        var headers = ["To: \(to)", "Subject: \(Self.encodedHeader(subject))",
                       "MIME-Version: 1.0", "Content-Type: text/plain; charset=UTF-8", "Content-Transfer-Encoding: 8bit"]
        var threadID: String?
        if let replyTo, !replyTo.isEmpty {
            let original = try await get("/messages/\(replyTo)", query: [
                URLQueryItem(name: "format", value: "metadata"),
                URLQueryItem(name: "metadataHeaders", value: "Message-ID")
            ])
            threadID = original["threadId"] as? String
            let found = ((original["payload"] as? [String: Any])?["headers"] as? [[String: Any]] ?? [])
                .first { ($0["name"] as? String)?.lowercased() == "message-id" }?["value"] as? String
            if let found { headers += ["In-Reply-To: \(found)", "References: \(found)"] }
        }
        let message = headers.joined(separator: "\r\n") + "\r\n\r\n" + body
        let raw = Data(message.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var payload: [String: Any] = ["raw": raw]
        if let threadID { payload["threadId"] = threadID }

        let bearer = try await token()
        var request = URLRequest(url: URL(string: base + "/messages/send")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let detail = ((json["error"] as? [String: Any])?["message"] as? String) ?? "Gmail didn't send it."
            if (response as? HTTPURLResponse)?.statusCode == 403 {
                throw MailError(message: "Gmail hasn't been given permission to send yet. Sign in to Google again from the Mail screen (\(detail)).")
            }
            throw MailError(message: detail)
        }
    }

    /// A subject line with anything beyond plain ASCII encoded the way mail expects.
    private static func encodedHeader(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { !$0.isASCII }) else { return text }
        return "=?UTF-8?B?\(Data(text.utf8).base64EncodedString())?="
    }

    // MARK: Reading

    /// Messages matching a Gmail search, newest first.
    func fetch(query: String, limit: Int) async throws -> [MailMessage] {
        let list = try await get("/messages", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "maxResults", value: String(min(50, max(1, limit))))
        ])
        let ids = ((list["messages"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        var found: [MailMessage] = []
        try await withThrowingTaskGroup(of: MailMessage?.self) { group in
            for id in ids {
                group.addTask {
                    let detail = try await self.get("/messages/\(id)", query: [
                        URLQueryItem(name: "format", value: "metadata"),
                        URLQueryItem(name: "metadataHeaders", value: "From"),
                        URLQueryItem(name: "metadataHeaders", value: "Subject")
                    ])
                    return GmailService.message(from: detail)
                }
            }
            for try await message in group {
                if let message { found.append(message) }
            }
        }
        return found.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private static func message(from json: [String: Any]) -> MailMessage? {
        guard let id = json["id"] as? String else { return nil }
        let payload = json["payload"] as? [String: Any] ?? [:]
        let headers = payload["headers"] as? [[String: Any]] ?? []
        func header(_ name: String) -> String {
            for entry in headers {
                if let key = entry["name"] as? String, key.caseInsensitiveCompare(name) == .orderedSame {
                    return entry["value"] as? String ?? ""
                }
            }
            return ""
        }
        let rawFrom = header("From")
        var name = rawFrom
        var address = rawFrom
        if let open = rawFrom.lastIndex(of: "<"), let close = rawFrom.lastIndex(of: ">"), open < close {
            address = String(rawFrom[rawFrom.index(after: open)..<close])
            name = String(rawFrom[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if name.isEmpty { name = address }
        }
        var date: Date? = nil
        if let stamp = json["internalDate"] as? String, let millis = Double(stamp) {
            date = Date(timeIntervalSince1970: millis / 1000)
        }
        let labels = json["labelIds"] as? [String] ?? []
        let subject = header("Subject")
        return MailMessage(
            id: id,
            threadID: json["threadId"] as? String ?? id,
            from: name,
            fromAddress: address,
            subject: subject.isEmpty ? "(no subject)" : subject,
            snippet: decodeEntities(json["snippet"] as? String ?? ""),
            date: date,
            isUnread: labels.contains("UNREAD")
        )
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        let entities = ["&#39;": "'", "&quot;": "\"", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (entity, plain) in entities {
            result = result.replacingOccurrences(of: entity, with: plain)
        }
        return result
    }

    /// A light check that the sign-in still works, which also picks up the unread count.
    @MainActor
    func checkConnection() async {
        guard isConnected, !needsSignIn else { return }
        if let inbox = try? await get("/labels/INBOX") {
            unreadCount = inbox["messagesUnread"] as? Int
        }
    }

    /// Refreshes the list shown in the Mail screen.
    @MainActor
    func refresh(query: String, limit: Int = 30) async {
        guard isConnected else {
            status = .notConnected
            return
        }
        if status == .loading { return }
        status = .loading
        do {
            let found = try await fetch(query: query, limit: limit)
            messages = found
            if let inbox = try? await get("/labels/INBOX") {
                unreadCount = inbox["messagesUnread"] as? Int
            }
            lastRefreshed = Date()
            status = .idle
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// The readable text of one message.
    func body(of id: String) async throws -> String {
        if let cached = bodies[id] { return cached }
        let detail = try await get("/messages/\(id)", query: [URLQueryItem(name: "format", value: "full")])
        let payload = detail["payload"] as? [String: Any] ?? [:]
        var text = GmailService.findPart(in: payload, mimeType: "text/plain") ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let html = GmailService.findPart(in: payload, mimeType: "text/html") {
            text = await MainActor.run { GmailService.plainText(fromHTML: html) }
        }
        if text.isEmpty { text = detail["snippet"] as? String ?? "" }
        let cleaned = text.replacingOccurrences(of: "\r\n", with: "\n")
        await MainActor.run { bodies[id] = cleaned }
        return cleaned
    }

    private static func findPart(in payload: [String: Any], mimeType: String) -> String? {
        if let type = payload["mimeType"] as? String, type == mimeType,
           let body = payload["body"] as? [String: Any], let data = body["data"] as? String,
           let decoded = decodeBase64URL(data) {
            return decoded
        }
        for part in payload["parts"] as? [[String: Any]] ?? [] {
            if let found = findPart(in: part, mimeType: mimeType) { return found }
        }
        return nil
    }

    private static func decodeBase64URL(_ text: String) -> String? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    @MainActor
    private static func plainText(fromHTML html: String) -> String {
        guard let data = html.data(using: .utf8),
              let attributed = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html,
                          .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
              ) else { return html }
        return attributed.string
    }
}
