import Foundation
import Security

// Google on the iPhone, without the Mac: the sign-in's tokens, Gmail (read-only) and Google Home
// through Google Assistant's text query, the same way the Mac does it (Services/GoogleHome.swift).
// Used by the app and by the widgets' Google Home buttons, so the refresh token lives in the App
// Group's keychain and the client ID in the App Group's settings. Nothing here is ever logged.

enum GoogleCore {
    static let group = SharedPairing.group
    private static let service = "LifeDashboardGoogle"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    static let scopes = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/assistant-sdk-prototype",
        "email",
    ]

    /// Commands Google Home is never sent from here, as on the Mac.
    static let blocked = ["unlock", "disarm", "open the garage", "open garage", "garage door open", "open the gate",
                          "turn off the alarm", "turn off alarm", "disable the alarm"]

    struct Problem: LocalizedError { var errorDescription: String? }

    // MARK: Settings

    /// The iOS OAuth client ID from Google Cloud (Settings, Google on the phone).
    static var clientID: String {
        get { defaults?.string(forKey: "google.clientID") ?? "" }
        set { defaults?.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "google.clientID") }
    }

    static var email: String? {
        get { defaults?.string(forKey: "google.email") }
        set { defaults?.set(newValue, forKey: "google.email") }
    }

    static var isSignedIn: Bool { refreshToken != nil }

    /// "com.googleusercontent.apps.<id>", the address Google sends the sign-in back to.
    static var redirectScheme: String? {
        let id = clientID
        guard id.hasSuffix(".apps.googleusercontent.com") else { return nil }
        let prefix = id.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        return "com.googleusercontent.apps.\(prefix)"
    }

    // MARK: Tokens

    static var refreshToken: String? {
        var search = query()
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setRefreshToken(_ token: String?) {
        SecItemDelete(query() as CFDictionary)
        guard let token else { return }
        var item = query()
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func query() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "refresh",
            kSecAttrAccessGroup as String: group,
        ]
    }

    private static let cache = TokenCache()

    /// A fresh access token (kept in memory for under an hour).
    static func accessToken() async throws -> String {
        if let token = await cache.valid() { return token }
        guard let refresh = refreshToken, !clientID.isEmpty else {
            throw Problem(errorDescription: "Google isn't connected on this iPhone. Connect it in Settings, Google.")
        }
        let json = try await tokenRequest([("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", clientID)])
        guard let token = json["access_token"] as? String else {
            throw Problem(errorDescription: "Google wouldn't renew the sign-in. Connect Google again in Settings.")
        }
        await cache.set(token, seconds: (json["expires_in"] as? Int) ?? 3000)
        return token
    }

    /// Swaps the code from the sign-in page for tokens, and keeps the refresh token.
    static func finishSignIn(code: String, verifier: String, redirect: String) async throws {
        let json = try await tokenRequest([("grant_type", "authorization_code"), ("code", code), ("client_id", clientID),
                                           ("code_verifier", verifier), ("redirect_uri", redirect)])
        guard let refresh = json["refresh_token"] as? String, let access = json["access_token"] as? String else {
            throw Problem(errorDescription: (json["error_description"] as? String) ?? "Google didn't finish the sign-in. Try again.")
        }
        setRefreshToken(refresh)
        await cache.set(access, seconds: (json["expires_in"] as? Int) ?? 3000)
        // Just the address, for showing which account is connected.
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v3/userinfo")!)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let (raw, _) = try? await URLSession.shared.data(for: request),
           let info = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] {
            email = info["email"] as? String
        }
    }

    static func signOut() {
        if let refresh = refreshToken, var parts = URLComponents(string: "https://oauth2.googleapis.com/revoke") {
            parts.queryItems = [URLQueryItem(name: "token", value: refresh)]
            if let url = parts.url {
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                URLSession.shared.dataTask(with: request).resume()
            }
        }
        setRefreshToken(nil)
        email = nil
        Task { await cache.clear() }
    }

    private static func tokenRequest(_ fields: [(String, String)]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = encode(fields).data(using: .utf8)
        let (raw, _) = try await URLSession.shared.data(for: request)
        return (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
    }

    static func encode(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }.joined(separator: "&")
    }

    // MARK: Gmail (read-only)

    struct Mail: Codable, Equatable, Identifiable {
        var id: String
        var from: String
        var subject: String
        var snippet: String
        var date: Date?
        var unread: Bool
    }

    /// Messages matching a Gmail search ("is:unread", "from:mum", or "" for the newest).
    static func searchMail(_ query: String, max: Int = 10) async throws -> [Mail] {
        var parts = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
        parts.queryItems = [URLQueryItem(name: "maxResults", value: String(min(25, max)))]
        if !query.isEmpty { parts.queryItems?.append(URLQueryItem(name: "q", value: query)) }
        let list = try await gmail(parts.url!)
        let ids = (list["messages"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        var out: [Mail] = []
        for id in ids {
            var one = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)")!
            one.queryItems = [URLQueryItem(name: "format", value: "metadata"),
                              URLQueryItem(name: "metadataHeaders", value: "From"),
                              URLQueryItem(name: "metadataHeaders", value: "Subject")]
            let message = try await gmail(one.url!)
            let headers = ((message["payload"] as? [String: Any])?["headers"] as? [[String: Any]]) ?? []
            func header(_ name: String) -> String {
                headers.first { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }?["value"] as? String ?? ""
            }
            let millis = Double(message["internalDate"] as? String ?? "") ?? 0
            out.append(Mail(id: id, from: header("From"), subject: header("Subject"),
                            snippet: decodeEntities(message["snippet"] as? String ?? ""),
                            date: millis > 0 ? Date(timeIntervalSince1970: millis / 1000) : nil,
                            unread: (message["labelIds"] as? [String] ?? []).contains("UNREAD")))
        }
        return out
    }

    /// The plain text of one message (trimmed).
    static func readMail(_ id: String) async throws -> String {
        var parts = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)")!
        parts.queryItems = [URLQueryItem(name: "format", value: "full")]
        let message = try await gmail(parts.url!)
        func text(_ part: [String: Any]) -> String? {
            if (part["mimeType"] as? String) == "text/plain",
               let data = (part["body"] as? [String: Any])?["data"] as? String,
               let decoded = Data(base64Encoded: data.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").padding(toLength: ((data.count + 3) / 4) * 4, withPad: "=", startingAt: 0)) {
                return String(data: decoded, encoding: .utf8)
            }
            for child in part["parts"] as? [[String: Any]] ?? [] {
                if let found = text(child) { return found }
            }
            return nil
        }
        let body = (message["payload"] as? [String: Any]).flatMap(text) ?? (message["snippet"] as? String ?? "")
        return String(body.prefix(6000))
    }

    private static func gmail(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        let (raw, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "Gmail didn't answer."
            throw Problem(errorDescription: message)
        }
        return json
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }

    // MARK: Google Home (Google Assistant's text query)

    /// Sends one command to Google Assistant and returns what it said. Unlocking, disarming and
    /// opening garages are refused before anything is sent.
    static func home(_ command: String) async -> String {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Say what to do." }
        if blocked.contains(where: { text.lowercased().contains($0) }) {
            return "For safety, unlocking, opening and disarming aren't sent from here. Use the Google Home app for that."
        }
        do {
            return try await assist(text)
        } catch {
            return error.localizedDescription
        }
    }

    private static func assist(_ text: String) async throws -> String {
        let token = try await accessToken()
        var audioOut = Proto(); audioOut.varint(1, 1); audioOut.varint(2, 16000); audioOut.varint(3, 0)
        var screenOut = Proto(); screenOut.varint(1, 3)
        var dialog = Proto(); dialog.string(2, "en-AU"); dialog.varint(7, 1)
        var device = Proto(); device.string(1, "life-dashboard"); device.string(3, "default")
        var config = Proto()
        config.message(2, audioOut); config.message(3, dialog); config.message(4, device); config.string(6, text); config.message(8, screenOut)
        var assist = Proto(); assist.message(1, config)
        var frame = Data([0])
        var length = UInt32(assist.data.count).bigEndian
        frame.append(Data(bytes: &length, count: 4))
        frame.append(assist.data)

        var request = URLRequest(url: URL(string: "https://embeddedassistant.googleapis.com/google.assistant.embedded.v1alpha2.EmbeddedAssistant/Assist")!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/grpc", forHTTPHeaderField: "Content-Type")
        request.setValue("trailers", forHTTPHeaderField: "TE")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = frame
        let (body, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if let code = http?.value(forHTTPHeaderField: "grpc-status"), code != "0" {
            let message = (http?.value(forHTTPHeaderField: "grpc-message") ?? "").removingPercentEncoding ?? ""
            if code == "7" || message.lowercased().contains("has not been used") || message.lowercased().contains("disabled") {
                throw Problem(errorDescription: "The Google Assistant API isn't switched on for this Google Cloud project yet.")
            }
            if code == "16" { throw Problem(errorDescription: "Google wants you to connect again (Settings, Google).") }
            throw Problem(errorDescription: "Google Assistant said no (\(code)): \(message)")
        }
        guard http?.statusCode == 200 else { throw Problem(errorDescription: "Google Assistant didn't answer (HTTP \(http?.statusCode ?? 0)).") }

        var said = ""
        var html = ""
        var offset = 0
        while offset + 5 <= body.count {
            let size = Int(body[offset + 1]) << 24 | Int(body[offset + 2]) << 16 | Int(body[offset + 3]) << 8 | Int(body[offset + 4])
            let start = offset + 5
            guard start + size <= body.count else { break }
            let message = body.subdata(in: start..<start + size)
            for (field, value) in Proto.fields(message) {
                if field == 5, case .bytes(let dialogOut) = value {
                    for (inner, v) in Proto.fields(dialogOut) where inner == 1 {
                        if case .bytes(let textData) = v, let text = String(data: textData, encoding: .utf8), !text.isEmpty { said = text }
                    }
                }
                if field == 4, case .bytes(let screen) = value {
                    for (inner, v) in Proto.fields(screen) where inner == 2 {
                        if case .bytes(let data) = v { html += String(data: data, encoding: .utf8) ?? "" }
                    }
                }
            }
            offset = start + size
        }
        if said.isEmpty, !html.isEmpty { said = GoogleCore.text(fromHTML: html) }
        return said.isEmpty ? "Sent to Google Home." : said
    }

    static func text(fromHTML html: String) -> String {
        var text = html
        for tag in ["script", "style"] {
            text = text.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return String(text.prefix(300))
    }
}

private actor TokenCache {
    private var token: String?
    private var expiry = Date.distantPast

    func valid() -> String? { Date() < expiry ? token : nil }
    func set(_ value: String, seconds: Int) { token = value; expiry = Date().addingTimeInterval(TimeInterval(seconds) - 120) }
    func clear() { token = nil; expiry = .distantPast }
}

/// Just enough Protocol Buffers to talk to Google Assistant (same as the Mac's).
struct Proto {
    enum Value { case varint(UInt64), bytes(Data), other }
    var data = Data()

    private mutating func raw(_ value: UInt64) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            data.append(byte)
        } while v != 0
    }
    mutating func varint(_ field: Int, _ value: UInt64) { raw(UInt64(field << 3)); raw(value) }
    mutating func bytes(_ field: Int, _ value: Data) { raw(UInt64(field << 3 | 2)); raw(UInt64(value.count)); data.append(value) }
    mutating func string(_ field: Int, _ value: String) { bytes(field, Data(value.utf8)) }
    mutating func message(_ field: Int, _ value: Proto) { bytes(field, value.data) }

    static func fields(_ data: Data) -> [(Int, Value)] {
        var out: [(Int, Value)] = []
        let bytes = [UInt8](data)
        var i = 0
        func read() -> UInt64? {
            var result: UInt64 = 0, shift: UInt64 = 0
            while i < bytes.count {
                let b = bytes[i]; i += 1
                result |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { return result }
                shift += 7
                if shift > 63 { return nil }
            }
            return nil
        }
        while i < bytes.count {
            guard let key = read() else { break }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0: guard let v = read() else { return out }; out.append((field, .varint(v)))
            case 2:
                guard let n = read(), i + Int(n) <= bytes.count else { return out }
                out.append((field, .bytes(Data(bytes[i..<i + Int(n)])))); i += Int(n)
            case 1: i += 8; out.append((field, .other))
            case 5: i += 4; out.append((field, .other))
            default: return out
            }
        }
        return out
    }
}
