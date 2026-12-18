import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// The link between Life Dashboard on the Mac and its iPhone companion.
//
// This one file is shared, byte for byte, by both apps. It holds everything the two sides
// must agree on: how messages are sealed, what a pairing code looks like, and the shape of
// every message. Nothing in here touches the screen or the network, so it can be tested
// on its own.
//
// How a request travels:
//   iPhone  ->  POST /rpc, header X-LD-Device: <device id>, body = sealed LinkRequest
//   Mac     ->  200, body = sealed LinkResponse
// Both bodies are encrypted and authenticated with ChaCha20-Poly1305 under a 256-bit key
// that only this Mac and this phone hold. It was handed over once, in the pairing code.

enum LinkSpec {
    static let version = 1
    static let defaultPort = 47826
    static let deviceHeader = "X-LD-Device"
    /// The largest body either side will accept.
    static let maxBody = 12 * 1024 * 1024
    /// How far apart the two clocks may be before a request is refused.
    static let clockTolerance: Double = 300
    static let appName = "LifeDashboard"
}

struct LinkError: Error, LocalizedError, Equatable {
    var message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

// MARK: - Loose JSON

/// Any JSON value. Parameters and results travel as this, and are turned into
/// the typed messages below at each end.
enum JSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var double: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var int: Int? {
        guard let value = double, value.isFinite, abs(value) < 9e15 else { return nil }
        return Int(value.rounded())
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    var fields: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    /// Any Encodable thing as loose JSON.
    static func from<T: Encodable>(_ value: T) throws -> JSONValue {
        let raw = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(JSONValue.self, from: raw)
    }

    /// Loose JSON as a typed message.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let raw = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: raw)
    }
}

// MARK: - Envelope

struct LinkRequest: Codable, Equatable {
    /// Unique per request; the reply must carry the same one.
    var id: String
    /// When it was sent, seconds since 1970.
    var ts: Double
    var method: String
    var params: JSONValue
}

struct LinkResponse: Codable, Equatable {
    var id: String
    var ok: Bool
    var result: JSONValue?
    var error: String?
    /// Set on some refusals so the other side can react: "duplicate" or "stale".
    var code: String?

    init(id: String, ok: Bool, result: JSONValue?, error: String?, code: String? = nil) {
        self.id = id
        self.ok = ok
        self.result = result
        self.error = error
        self.code = code
    }
}

enum LinkCodec {
    /// A fresh 256-bit key.
    static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func newDeviceID() -> String {
        UUID().uuidString.lowercased()
    }

    // The direction and the device are bound into each sealed message, so a request can
    // never be passed off as a reply, nor one phone's message as another's.
    private static func requestContext(_ device: String) -> Data {
        Data("ld\(LinkSpec.version)|req|\(device)".utf8)
    }

    private static func responseContext(_ device: String) -> Data {
        Data("ld\(LinkSpec.version)|res|\(device)".utf8)
    }

    static func seal(_ plain: Data, key: Data, context: Data) throws -> Data {
        guard key.count == 32 else { throw LinkError("The pairing key is the wrong size.") }
        let box = try ChaChaPoly.seal(plain, using: SymmetricKey(data: key), authenticating: context)
        return box.combined
    }

    static func open(_ sealed: Data, key: Data, context: Data) throws -> Data {
        guard key.count == 32 else { throw LinkError("The pairing key is the wrong size.") }
        // 12-byte nonce + 16-byte tag is the smallest a sealed message can be.
        guard sealed.count >= 28 else { throw LinkError("The message is too short to be genuine.") }
        do {
            let box = try ChaChaPoly.SealedBox(combined: sealed)
            return try ChaChaPoly.open(box, using: SymmetricKey(data: key), authenticating: context)
        } catch {
            throw LinkError("The message couldn't be unlocked with this pairing.")
        }
    }

    static func encodeRequest(_ request: LinkRequest, device: String, key: Data) throws -> Data {
        try seal(try JSONEncoder().encode(request), key: key, context: requestContext(device))
    }

    static func decodeRequest(_ sealed: Data, device: String, key: Data) throws -> LinkRequest {
        let plain = try open(sealed, key: key, context: requestContext(device))
        do {
            return try JSONDecoder().decode(LinkRequest.self, from: plain)
        } catch {
            throw LinkError("The request wasn't in a form this Mac understands.")
        }
    }

    static func encodeResponse(_ response: LinkResponse, device: String, key: Data) throws -> Data {
        try seal(try JSONEncoder().encode(response), key: key, context: responseContext(device))
    }

    /// Unlocks a reply and checks it answers the request it claims to.
    static func decodeResponse(_ sealed: Data, expecting id: String, device: String, key: Data) throws -> LinkResponse {
        let plain = try open(sealed, key: key, context: responseContext(device))
        let response: LinkResponse
        do {
            response = try JSONDecoder().decode(LinkResponse.self, from: plain)
        } catch {
            throw LinkError("The reply wasn't in a form this app understands.")
        }
        guard response.id == id else { throw LinkError("The reply was for a different request.") }
        return response
    }
}

/// Refuses requests that are stale or have been seen before, so a recorded request
/// can't be played back at the Mac later.
struct ReplayGuard {
    private var seen: [String: Double] = [:]

    init() {}

    enum Verdict: Equatable {
        case fresh
        /// The sender's clock is too far from this one, or the request is old.
        case stale
        /// This exact request has already been received.
        case duplicate
    }

    mutating func check(id: String, ts: Double, now: Double) -> Verdict {
        guard !id.isEmpty, ts.isFinite, abs(now - ts) <= LinkSpec.clockTolerance else { return .stale }
        if seen[id] != nil { return .duplicate }
        seen[id] = ts
        if seen.count > 512 {
            let cutoff = now - LinkSpec.clockTolerance * 2
            seen = seen.filter { $0.value >= cutoff }
        }
        return .fresh
    }

    mutating func accept(id: String, ts: Double, now: Double) -> Bool {
        check(id: id, ts: ts, now: now) == .fresh
    }

    var count: Int { seen.count }
}

/// The Mac's doorman: looks at one HTTP request and decides whether it is let in.
/// The real server and the tests both go through this, so they can't drift apart.
struct LinkGate {
    enum Decision {
        /// Answer straight away with these bytes of body.
        case reply(status: Int, contentType: String, body: Data)
        /// Genuine and fresh: carry it out, then seal the answer with `LinkGate.sealed`.
        case run(request: LinkRequest, device: String, key: Data)
    }

    private var guardians: [String: ReplayGuard] = [:]

    /// The web page for seeing and controlling the screen from a browser, when the Mac offers
    /// one. The page itself holds no secrets: it can do nothing until a browser is paired.
    var page: Data? = nil

    init() {}

    mutating func decide(head: HTTPHead, body: Data, macName: String, now: Double, keyFor: (String) -> Data?) -> Decision {
        switch (head.method, head.path) {
        case ("GET", "/hello"):
            // Says only that Life Dashboard is here, so a phone can tell a wrong address
            // from a refused pairing. Nothing personal is in it.
            let hello = HelloDTO(app: LinkSpec.appName, version: LinkSpec.version, name: macName)
            return .reply(status: 200, contentType: "application/json", body: (try? JSONEncoder().encode(hello)) ?? Data())

        case ("POST", "/rpc"):
            guard let device = head.headers[LinkSpec.deviceHeader.lowercased()], !device.isEmpty,
                  let key = keyFor(device),
                  let request = try? LinkCodec.decodeRequest(body, device: device, key: key) else {
                // Unknown phone, wrong key or tampered bytes all look the same from outside.
                return .reply(status: 401, contentType: "application/octet-stream", body: Data())
            }
            var guardian = guardians[device] ?? ReplayGuard()
            let verdict = guardian.check(id: request.id, ts: request.ts, now: now)
            guardians[device] = guardian
            // From here the sender has proved it holds the key, so it may be told why.
            switch verdict {
            case .fresh:
                return .run(request: request, device: device, key: key)
            case .duplicate:
                let refusal = LinkResponse(id: request.id, ok: false, result: nil,
                                           error: "That request was already received.", code: "duplicate")
                return LinkGate.sealed(refusal, device: device, key: key)
            case .stale:
                let refusal = LinkResponse(id: request.id, ok: false, result: nil,
                                           error: "This Mac and your device disagree about the time, so the request was refused. Check that both set their clocks automatically.",
                                           code: "stale")
                return LinkGate.sealed(refusal, device: device, key: key)
            }

        case ("GET", "/"), ("GET", "/remote"):
            guard let page else {
                return .reply(status: 404, contentType: "application/octet-stream", body: Data())
            }
            return .reply(status: 200, contentType: HTTPParse.pageType, body: page)

        case (_, "/hello"), (_, "/rpc"), (_, "/"), (_, "/remote"):
            return .reply(status: 405, contentType: "application/octet-stream", body: Data())

        default:
            return .reply(status: 404, contentType: "application/octet-stream", body: Data())
        }
    }

    /// Forgets a phone's replay history, for when it is unpaired.
    mutating func forget(_ device: String) {
        guardians.removeValue(forKey: device)
    }

    static func sealed(_ response: LinkResponse, device: String, key: Data) -> Decision {
        if let body = try? LinkCodec.encodeResponse(response, device: device, key: key) {
            return .reply(status: 200, contentType: "application/octet-stream", body: body)
        }
        return .reply(status: 400, contentType: "application/octet-stream", body: Data())
    }
}

// MARK: - Pairing

/// What the Mac shows as a QR code and the phone scans, once.
struct PairingOffer: Codable, Equatable {
    var v: Int
    /// The Mac's name, for display.
    var name: String
    /// Addresses to try, best first: the Mac's .local name, then its current IP addresses.
    var hosts: [String]
    var port: Int
    /// The identity this phone will use.
    var device: String
    /// The shared key, base64url.
    var key: String

    static let prefix = "LD1:"

    var keyData: Data? {
        guard let data = Base64URL.decode(key), data.count == 32 else { return nil }
        return data
    }

    func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let raw = (try? encoder.encode(self)) ?? Data()
        return PairingOffer.prefix + Base64URL.encode(raw)
    }

    /// Reads a scanned or pasted code. Returns nil for anything that isn't a complete offer.
    static func decode(_ text: String) -> PairingOffer? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix) else { return nil }
        let body = String(trimmed.dropFirst(prefix.count))
        guard let raw = Base64URL.decode(body),
              let offer = try? JSONDecoder().decode(PairingOffer.self, from: raw) else { return nil }
        guard offer.v == LinkSpec.version, !offer.hosts.isEmpty, (1...65535).contains(offer.port),
              !offer.device.isEmpty, offer.keyData != nil else { return nil }
        return offer
    }
}

/// The link a web browser opens to pair with the Mac. The identity and key ride in the part
/// after the "#", which a browser keeps to itself and never sends over the network.
enum BrowserLink {
    static let marker = "ld1"

    static func fragment(device: String, key: String) -> String {
        "\(marker).\(device).\(key)"
    }

    /// "http://host:port/remote#ld1.<device>.<key>", or nil if the host isn't usable.
    static func url(host: String, port: Int, device: String, key: String) -> String? {
        guard let clean = cleanHost(host) else { return nil }
        // An IPv6 address needs brackets in a link.
        let shown = clean.contains(":") ? "[\(clean)]" : clean
        return "http://\(shown):\(port)/remote#\(fragment(device: device, key: key))"
    }

    /// Accepts a bare host name or address, tolerating a pasted "http://" or trailing slash.
    static func cleanHost(_ text: String) -> String? {
        var host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["http://", "https://"] where host.hasPrefix(scheme) {
            host = String(host.dropFirst(scheme.count))
        }
        if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            host = String(host[host.index(after: host.startIndex)..<close])
        } else if host.filter({ $0 == ":" }).count == 1, let colon = host.firstIndex(of: ":") {
            host = String(host[..<colon])          // a port was pasted along with it
        }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-:")
        guard !host.isEmpty, host.count <= 253, host.allSatisfy({ allowed.contains($0) }),
              !host.hasPrefix("."), !host.hasPrefix("-") else { return nil }
        return host
    }

    /// Reads the part after the "#". Returns nil for anything that isn't a complete link.
    static func read(fragment: String) -> (device: String, key: Data)? {
        var text = fragment
        if text.hasPrefix("#") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == marker, !parts[1].isEmpty,
              let key = Base64URL.decode(parts[2]), key.count == 32 else { return nil }
        return (parts[1], key)
    }
}

enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var base = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base)
    }
}

// MARK: - The little bit of HTTP the Mac speaks

struct HTTPHead: Equatable {
    var method: String
    var target: String
    /// Header names in lower case.
    var headers: [String: String]
    /// Bytes taken up by the request line and headers, including the blank line.
    var headLength: Int
    var contentLength: Int

    /// The path without any query string.
    var path: String {
        if let mark = target.firstIndex(of: "?") { return String(target[..<mark]) }
        return target
    }
}

enum HTTPParse {
    enum Outcome: Equatable {
        case needMore
        case invalid
        case tooLarge
        case head(HTTPHead)
    }

    static let maxHead = 16 * 1024

    /// The content type the remote page is served with.
    static let pageType = "text/html; charset=utf-8"

    /// Sent with the remote page. It may run only its own script, talk only to this Mac,
    /// load nothing from anywhere else, and can't be framed by another site.
    static let pageHeaders = [
        "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        "X-Content-Type-Options: nosniff",
        "X-Frame-Options: DENY",
        "Referrer-Policy: no-referrer"
    ]

    /// Reads the request line and headers from what has arrived so far.
    static func parse(_ buffer: Data) -> Outcome {
        // Anything that doesn't start like an HTTP request is turned away at once, instead of
        // waiting for more. A browser that tries a secure (TLS) connection first then finds out
        // straight away that this port isn't one, and carries on with plain http.
        if let first = buffer.first, !((65...90).contains(first)) { return .invalid }
        let terminator = Data([13, 10, 13, 10])
        guard let end = buffer.range(of: terminator) else {
            return buffer.count > maxHead ? .invalid : .needMore
        }
        let headLength = buffer.distance(from: buffer.startIndex, to: end.upperBound)
        guard headLength <= maxHead else { return .invalid }
        guard let text = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { return .invalid }
        let parts = first.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return .invalid }
        let method = String(parts[0])
        let target = String(parts[1])
        guard target.hasPrefix("/"), method.allSatisfy({ $0.isLetter && $0.isASCII }) else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .invalid }
            headers[name] = value
        }
        if headers["transfer-encoding"] != nil { return .invalid }
        var length = 0
        if let stated = headers["content-length"] {
            guard let parsed = Int(stated), parsed >= 0 else { return .invalid }
            length = parsed
        }
        guard length <= LinkSpec.maxBody else { return .tooLarge }
        return .head(HTTPHead(method: method, target: target, headers: headers,
                              headLength: headLength, contentLength: length))
    }

    static func response(status: Int, contentType: String = "application/octet-stream", body: Data = Data()) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 413: reason = "Payload Too Large"
        default: reason = "Error"
        }
        var extra = ""
        if contentType == pageType {
            extra = pageHeaders.map { $0 + "\r\n" }.joined()
        }
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n\(extra)Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }
}

// MARK: - Days and sleep

enum LinkDay {
    /// "2026-10-10" for a date, in the given calendar's time zone.
    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

enum SleepMath {
    struct Span: Equatable {
        var start: Date
        var end: Date

        init(start: Date, end: Date) {
            self.start = start
            self.end = end
        }
    }

    /// Joins spans that overlap or touch, so a night recorded by both a watch and a phone
    /// is counted once.
    static func merged(_ spans: [Span]) -> [Span] {
        let ordered = spans.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var out: [Span] = []
        for span in ordered {
            if var last = out.last, span.start <= last.end {
                if span.end > last.end {
                    last.end = span.end
                    out[out.count - 1] = last
                }
            } else {
                out.append(span)
            }
        }
        return out
    }

    /// Hours asleep for each night, keyed by the day you woke up on. A "night" runs from
    /// 6 pm to 6 pm, so sleep before midnight belongs to the next morning.
    static func hoursByNight(_ spans: [Span], calendar: Calendar = .current) -> [String: Double] {
        var totals: [String: Double] = [:]
        for span in merged(spans) {
            let key = LinkDay.key(span.end.addingTimeInterval(6 * 3600), calendar: calendar)
            totals[key, default: 0] += span.end.timeIntervalSince(span.start) / 3600
        }
        var rounded: [String: Double] = [:]
        for (key, hours) in totals where hours >= 0.25 && hours <= 20 {
            rounded[key] = (hours * 10).rounded() / 10
        }
        return rounded
    }
}

enum FishVoice {
    /// The voice chosen for the assistant: "Jarvis (MCU) J.A.R.V.I.S" on Fish Audio.
    static let defaultID = "612b878b113047d9a770c069c8b4fdfe"

    /// Pulls the 32-character voice id out of a fish.audio link, or accepts a bare id.
    static func id(from text: String) -> String? {
        let lowered = text.lowercased()
        var run = ""
        var found: String? = nil
        for character in lowered {
            if character.isHexDigit && character.isASCII {
                run.append(character)
            } else {
                if run.count == 32 { found = run }
                run = ""
            }
        }
        if run.count == 32 { found = run }
        return found
    }
}

// MARK: - Messages

struct HelloDTO: Codable, Equatable {
    var app: String
    var version: Int
    var name: String
    /// "windows" from the Windows app. The Mac app leaves it out.
    var kind: String? = nil
}

struct TaskDTO: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var done: Bool
    var priority: Bool
    var overdue: Bool
    /// "Today", "Yesterday", "Mon 12 Oct" or "".
    var due: String
}

struct HabitDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    var done: Bool
    var streak: Int
}

struct CheckInDTO: Codable, Equatable {
    var mood: Int?
    var energy: Int?
    var sleep: Double?
    var water: Int
    var coffee: Int
    var waterTarget: Int
    var sleepTarget: Double
    var steps: Int?
}

struct FocusDTO: Codable, Equatable {
    /// "idle", "running" or "paused"
    var status: String
    /// "focus" or "break"
    var phase: String
    /// Seconds left, as of when this was sent.
    var remaining: Double
    var total: Double
    var minutesToday: Int
    var focusMinutes: Int
}

struct EventDTO: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var start: Double
    var end: Double
    var allDay: Bool
    var calendar: String
    var location: String
}

struct ReminderDTO: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var list: String
}

struct WeatherDTO: Codable, Equatable {
    var temperature: Double
    var summary: String
    var symbol: String
    var high: Double?
    var low: Double?
    var city: String
    var fahrenheit: Bool
}

struct TodayDTO: Codable, Equatable {
    var name: String
    var tasks: [TaskDTO]
    var habits: [HabitDTO]
    var checkIn: CheckInDTO
    var focus: FocusDTO
    var events: [EventDTO]
    var reminders: [ReminderDTO]
    var calendarConnected: Bool
    var weather: WeatherDTO?
    var unread: Int?
    var nowPlaying: String?
    /// "PC" from the Windows app, and what its assistant is called. The Mac app leaves both out.
    var computer: String? = nil
    var assistantName: String? = nil
}

struct ChatLineDTO: Codable, Equatable, Identifiable {
    var id: String
    /// "user", "joey" or "note"
    var role: String
    var text: String
    var date: Double
    var tools: [String]
}

struct AssistantDTO: Codable, Equatable {
    var hasKey: Bool
    /// "idle", "thinking", "acting" or "failed"
    var phase: String
    var activity: String
    var busy: Bool
    var approvalID: String?
    var approvalMessage: String?
    var controlling: Bool
    var computerUse: Bool
    /// True when the Mac can speak in the chosen Fish Audio voice.
    var voiceReady: Bool
    var lines: [ChatLineDTO]
    /// What the assistant is called, when the computer says. The Mac app leaves it out.
    var name: String? = nil
}

struct ModeDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    var summary: String
}

struct AppDTO: Codable, Equatable, Identifiable {
    var name: String
    var running: Bool

    var id: String { name }
}

struct MacDTO: Codable, Equatable {
    var name: String
    var cpu: Double
    var memory: Double
    var memoryUsedGB: Double
    var memoryTotalGB: Double
    var disk: Double
    var diskFreeGB: Double
    var uptime: Double
    var volume: Int?
    var ip: String
    var modes: [ModeDTO]
    var apps: [AppDTO]
    var canControl: Bool
    var canSeeScreen: Bool
}

struct TrackDTO: Codable, Equatable {
    var id: String
    var name: String
    var artist: String
    var album: String
    var artworkURL: String
    var duration: Double
    var position: Double
    var playing: Bool
    var volume: Int
    var shuffling: Bool
    var repeating: Bool
}

struct PlayDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var artist: String
    var artworkURL: String
    var date: Double
}

struct MusicDTO: Codable, Equatable {
    /// "notConnected", "notRunning", "stopped", "active" or "denied"
    var status: String
    var track: TrackDTO?
    var recent: [PlayDTO]
}

struct MailDTO: Codable, Equatable, Identifiable {
    var id: String
    var from: String
    var subject: String
    var snippet: String
    var date: Double?
    var unread: Bool
}

struct MailboxDTO: Codable, Equatable {
    var connected: Bool
    var needsSignIn: Bool
    var unread: Int?
    var messages: [MailDTO]
    var problem: String?
}

struct MailBodyDTO: Codable, Equatable {
    var text: String
}

struct ScreenDTO: Codable, Equatable {
    /// A JPEG, base64.
    var jpeg: String
}

/// What the iPhone sees of the security camera.
struct CameraDTO: Codable, Equatable {
    /// A JPEG, base64.
    var jpeg: String
    var armed: Bool
    /// Counts up with every new picture; send it back as "after" to wait for the next one.
    var frame: Int?
    /// The alarm is sounding on the Mac.
    var alarm: Bool?
    /// A clip is being recorded right now.
    var recording: Bool?
}

/// One motion event the security camera saved, newest first.
struct CameraEventDTO: Codable, Equatable {
    var id: String
    /// Seconds since 1970.
    var at: Double
    /// A small JPEG, base64.
    var thumb: String
    /// When there's a video clip with it: how long it is, and its size for downloading.
    var clipSeconds: Double?
    var clipBytes: Int?
}

struct CameraEventsDTO: Codable, Equatable {
    var armed: Bool
    var events: [CameraEventDTO]
}

/// A piece of a clip's .mp4, base64, from "offset"; ask again from offset + its length until total.
struct CameraClipPartDTO: Codable, Equatable {
    var data: String
    var total: Int
}

/// Sound from the Mac's microphone: 16-bit mono little-endian PCM at `rate`, base64 per chunk.
/// Send `seq` back as "after" to get the chunks that came next.
struct CameraSoundDTO: Codable, Equatable {
    var seq: Int
    var rate: Double
    var chunks: [String]
}

/// One thing to do on the Mac's screen, as the iPhone app or the web page asks for it.
/// Both the Mac and the tests read requests through this, so they agree on what was meant.
struct ScreenCommand: Equatable {
    enum Place: Equatable {
        /// Fractions of the screen's width and height, each from 0 to 1. The web page uses these.
        case fraction(Double, Double)
        /// Pixels of the last picture the iPhone app was sent.
        case pixel(Double, Double)
    }

    enum Kind: String, Equatable {
        case click, doubleClick, rightClick, move, drag, type, key, scroll
    }

    var kind: Kind
    /// Where it happens. Always set for clicks, moves and drags; optional for a scroll.
    var at: Place?
    /// Where a drag ends.
    var to: Place?
    /// What to type, or the key or chord to press ("Return", "cmd+c").
    var text: String
    /// "up", "down", "left" or "right", for a scroll.
    var direction: String
    var amount: Int

    static let longestText = 4000

    static func parse(_ params: JSONValue) throws -> ScreenCommand {
        guard let kind = Kind(rawValue: params["action"]?.string ?? "") else {
            throw LinkError("Unknown screen action.")
        }
        func unit(_ value: Double) -> Double { min(1, max(0, value)) }
        var at: Place? = nil
        if let fx = params["fx"]?.double, let fy = params["fy"]?.double, fx.isFinite, fy.isFinite {
            at = .fraction(unit(fx), unit(fy))
        } else if let x = params["x"]?.double, let y = params["y"]?.double, x.isFinite, y.isFinite {
            at = .pixel(x, y)
        }
        var command = ScreenCommand(kind: kind, at: at, to: nil, text: "", direction: "down", amount: 3)
        switch kind {
        case .click, .doubleClick, .rightClick, .move:
            guard at != nil else { throw LinkError("That action needs a position on the screen.") }
        case .drag:
            guard at != nil, let tx = params["tx"]?.double, let ty = params["ty"]?.double, tx.isFinite, ty.isFinite else {
                throw LinkError("A drag needs a start and an end.")
            }
            command.to = .fraction(unit(tx), unit(ty))
        case .type:
            command.text = String((params["text"]?.string ?? "").prefix(longestText))
        case .key:
            let key = (params["text"]?.string ?? "").trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.count <= 40 else { throw LinkError("Which key?") }
            command.text = key
        case .scroll:
            let direction = (params["direction"]?.string ?? "down").lowercased()
            command.direction = ["up", "down", "left", "right"].contains(direction) ? direction : "down"
            command.amount = min(50, max(1, params["amount"]?.int ?? 3))
        }
        return command
    }
}

/// The screen for the web page. It asks with the tag of the picture it already has, and is
/// told "same" instead of being sent that picture again.
struct ScreenViewDTO: Codable, Equatable {
    /// A JPEG, base64. Missing when `same` is true.
    var jpeg: String?
    /// Identifies this exact picture.
    var tag: String
    var width: Int
    var height: Int
    var same: Bool
    /// False when the Mac can show its screen but isn't allowed to click or type.
    var canControl: Bool
}

struct SpeechDTO: Codable, Equatable {
    /// Audio, base64.
    var audio: String
    var format: String
}

struct HealthAckDTO: Codable, Equatable {
    var steps: Int
    var sleep: Int
}

struct NoteDTO: Codable, Equatable {
    var message: String
}
