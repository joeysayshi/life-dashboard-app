import SwiftUI

// Google Home for JARVIS. Google doesn't offer Mac apps a way to read or switch Google Home devices
// directly, but Google Assistant takes typed commands: this sends "turn off the bedroom lights" to
// Google Assistant (the Assistant SDK's text query, over gRPC) as your Google account, and Google
// Home does it, exactly as if you'd said it to a speaker. Opt-in: nothing is sent until you connect
// Google Home and then give a command. Commands that unlock doors, open garages or disarm alarms
// are refused here.

@MainActor
final class GoogleHome: ObservableObject {
    static let shared = GoogleHome()

    enum State: Equatable { case notConnected, connecting, ready, working, failed(String) }
    struct Entry: Identifiable { var id = UUID(); var asked: String; var answer: String; var failed = false }

    @Published private(set) var state: State = .notConnected
    @Published private(set) var log: [Entry] = []
    @Published private(set) var status: [String: String] = [:]
    @Published private(set) var rooms: [String] = UserDefaults.standard.stringArray(forKey: "google.rooms") ?? [] {
        didSet { UserDefaults.standard.set(rooms, forKey: "google.rooms") }
    }

    static let setupNote = "Needs, once: the Google Assistant API switched on in the same Google Cloud project as Life Dashboard's Gmail sign-in (console.cloud.google.com, APIs & Services, Library, \u{201C}Google Assistant API\u{201D}, Enable). Then press Connect and allow Google Assistant."
    private static let blocked = ["unlock", "disarm", "open the garage", "open garage", "garage door open", "open the gate", "turn off the alarm", "turn off alarm", "disable the alarm"]

    private var accessToken: String?
    private var expiry = Date.distantPast
    private var conversation: Data?

    private init() {
        if UserDefaults.standard.bool(forKey: "google.home.granted"), Secrets.shared.has(.googleRefreshToken) { state = .ready }
    }

    var isReady: Bool { state == .ready || state == .working }

    func connect() {
        guard GoogleSignIn.shared.hasClient else {
            state = .failed("Life Dashboard has no Google sign-in client yet. Connect Gmail first (Mail screen), then come back.")
            return
        }
        UserDefaults.standard.set(true, forKey: "google.home")
        state = .connecting
        GoogleSignIn.shared.start()
        Task { @MainActor in
            for _ in 0..<600 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if UserDefaults.standard.bool(forKey: "google.home.granted") { self.state = .ready; self.accessToken = nil; return }
                if case .failed(let why) = GoogleSignIn.shared.phase { self.state = .failed(why); return }
                if case .idle = GoogleSignIn.shared.phase, !UserDefaults.standard.bool(forKey: "google.home.granted") {
                    self.state = .failed("Google didn't give access to Google Assistant. When you sign in, tick the box that allows it.")
                    return
                }
            }
            if self.state == .connecting { self.state = .notConnected }
        }
    }

    func addRoom(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, !rooms.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else { return }
        rooms.append(clean)
    }

    func removeRoom(_ name: String) { rooms.removeAll { $0 == name } }

    func send(_ command: String) {
        let text = command.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        Task { _ = await self.ask(text) }
    }

    func check(_ room: String) {
        Task {
            let answer = await self.ask("are the \(room) lights on")
            self.status[room] = answer
        }
    }

    /// Sends one command to Google Assistant and returns what it said.
    @discardableResult
    func ask(_ command: String) async -> String {
        if GoogleHome.blocked.contains(where: { command.lowercased().contains($0) }) {
            let answer = "For safety, unlocking, opening and disarming aren't sent from here. Use the Google Home app for that."
            log.insert(Entry(asked: command, answer: answer, failed: true), at: 0)
            return answer
        }
        guard isReady else { return "Google Home isn't connected. Connect it in full-screen Joey, Home." }
        state = .working
        defer { if state == .working { state = .ready } }
        do {
            let answer = try await assist(command)
            log.insert(Entry(asked: command, answer: answer), at: 0)
            if log.count > 30 { log.removeLast() }
            return answer
        } catch {
            let answer = error.localizedDescription
            log.insert(Entry(asked: command, answer: answer, failed: true), at: 0)
            return answer
        }
    }

    // MARK: Google's side

    struct Problem: LocalizedError { var errorDescription: String? }

    private func token() async throws -> String {
        if let accessToken, Date() < expiry { return accessToken }
        let secrets = Secrets.shared
        guard let refresh = secrets.get(.googleRefreshToken), let id = secrets.get(.googleClientID), let secret = secrets.get(.googleClientSecret) else {
            throw Problem(errorDescription: "Google isn't connected.")
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = GoogleSignIn.encode([("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", id), ("client_secret", secret)]).data(using: .utf8)
        let (raw, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let fresh = json["access_token"] as? String else {
            throw Problem(errorDescription: "Google wouldn't renew the sign-in. Connect Google Home again.")
        }
        accessToken = fresh
        expiry = Date().addingTimeInterval(TimeInterval((json["expires_in"] as? Int) ?? 3000) - 120)
        return fresh
    }

    private func assist(_ text: String) async throws -> String {
        let token = try await token()
        // AssistRequest { config: AssistConfig { text_query, audio_out_config, screen_out_config, dialog_state_in, device_config } }
        var audioOut = Proto(); audioOut.varint(1, 1); audioOut.varint(2, 16000); audioOut.varint(3, 0)
        var screenOut = Proto(); screenOut.varint(1, 3)
        var dialog = Proto(); dialog.string(2, Locale.current.identifier.replacingOccurrences(of: "_", with: "-").hasPrefix("en") ? Locale.current.identifier.replacingOccurrences(of: "_", with: "-") : "en-AU")
        if let conversation { dialog.bytes(1, conversation) } else { dialog.varint(7, 1) }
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
                throw Problem(errorDescription: "Google Assistant API isn't switched on for this Google Cloud project yet. " + GoogleHome.setupNote)
            }
            if code == "16" { UserDefaults.standard.set(false, forKey: "google.home.granted"); state = .notConnected; throw Problem(errorDescription: "Google wants you to connect Google Home again.") }
            throw Problem(errorDescription: "Google Assistant said no (\(code)): \(message)")
        }
        guard http?.statusCode == 200 else { throw Problem(errorDescription: "Google Assistant didn't answer (HTTP \(http?.statusCode ?? 0)).") }

        // AssistResponse frames: dialog_state_out (5) has the text; screen_out (4) has an HTML card.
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
                    for (inner, v) in Proto.fields(dialogOut) {
                        if inner == 1, case .bytes(let textData) = v, let text = String(data: textData, encoding: .utf8), !text.isEmpty { said = text }
                        if inner == 2, case .bytes(let state) = v, !state.isEmpty { conversation = state }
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
        if said.isEmpty, !html.isEmpty { said = GoogleHome.text(fromHTML: html) }
        return said.isEmpty ? "Sent to Google Home." : said
    }

    /// The readable words from Google's HTML card.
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

/// Just enough Protocol Buffers to talk to Google Assistant.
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
