import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The iPhone's side of the conversation with the Mac: find the Mac, send one sealed request,
// read the sealed reply. It knows nothing about the screen, so it can be tested without one.

/// How bytes get to the Mac and back. The app uses URLSession; tests use a stand-in.
protocol LinkTransport: Sendable {
    func send(_ request: LinkWireRequest) async throws -> LinkWireReply
}

struct LinkWireRequest: Sendable, Equatable {
    var method: String
    var host: String
    var port: Int
    var path: String
    var headers: [String: String]
    var body: Data
    var timeout: TimeInterval
}

struct LinkWireReply: Sendable, Equatable {
    var status: Int
    var body: Data
}

/// Thrown by a transport when the Mac couldn't be reached at that address at all.
struct LinkUnreachable: Error, Equatable {
    var detail: String

    init(_ detail: String) {
        self.detail = detail
    }
}

enum LinkFailure: Error, LocalizedError, Equatable {
    /// No address answered.
    case unreachable
    /// The Mac answered, but no longer accepts this phone.
    case refused
    /// The Mac understood and said no, with a reason.
    case rejected(String)
    /// A retried request had in fact already been carried out.
    case alreadyDone
    /// The reply couldn't be read.
    case garbled

    var errorDescription: String? {
        switch self {
        case .unreachable:
            return "Can't reach your \(Words.computer). Check that it's awake, Life Dashboard is open, and both are on the same Wi-Fi."
        case .refused:
            return "Your \(Words.computer) no longer accepts this iPhone. Pair it again."
        case .rejected(let why):
            return why
        case .alreadyDone:
            return "That went through."
        case .garbled:
            return "Your \(Words.computer) sent something this app couldn't read. Make sure both apps are up to date."
        }
    }
}

/// The few words that depend on what this iPhone is paired with: a Mac, whose assistant is
/// Joey, or a Windows PC, whose assistant has whatever name its owner gave it. They are kept
/// in the app's settings so that every screen, and every message, can read them.
enum Words {
    static let computerKey = "words.computer"
    static let assistantKey = "words.assistant"

    /// "Mac" or "PC".
    static var computer: String {
        UserDefaults.standard.string(forKey: computerKey) ?? "Mac"
    }

    static var isPC: Bool { computer == "PC" }

    /// The assistant's name.
    static var assistant: String {
        if let name = UserDefaults.standard.string(forKey: assistantKey), !name.isEmpty { return name }
        return isPC ? "Jarvis" : "Joey"
    }

    /// Takes in what the computer said about itself. Returns true if anything changed.
    @discardableResult
    static func learn(computer: String?, assistant: String?) -> Bool {
        let defaults = UserDefaults.standard
        var changed = false
        if let computer, computer == "PC" || computer == "Mac", computer != Words.computer {
            defaults.set(computer, forKey: computerKey)
            changed = true
        }
        if let assistant {
            let name = String(assistant.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
            if !name.isEmpty, name != Words.assistant {
                defaults.set(name, forKey: assistantKey)
                changed = true
            }
        }
        return changed
    }

    /// Back to a Mac and Joey, for when the pairing is removed.
    static func reset() {
        UserDefaults.standard.removeObject(forKey: computerKey)
        UserDefaults.standard.removeObject(forKey: assistantKey)
    }
}

struct LinkEndpoint: Codable, Equatable, Sendable {
    var macName: String
    var hosts: [String]
    var port: Int
    var device: String
}

/// One paired Mac. Finds which of its addresses works, and sends requests to it.
actor LinkSession {
    let endpoint: LinkEndpoint
    private let key: Data
    private let transport: LinkTransport
    private(set) var workingHost: String?

    init(endpoint: LinkEndpoint, key: Data, transport: LinkTransport, preferredHost: String? = nil) {
        self.endpoint = endpoint
        self.key = key
        self.transport = transport
        if let preferredHost, endpoint.hosts.contains(preferredHost) {
            workingHost = preferredHost
        }
    }

    /// Asks every address at once whether Life Dashboard is there; the first to say yes wins.
    func findHost(timeout: TimeInterval = 3) async -> String? {
        let port = endpoint.port
        let transport = self.transport
        let found = await withTaskGroup(of: String?.self) { group -> String? in
            for host in endpoint.hosts {
                group.addTask {
                    let probe = LinkWireRequest(method: "GET", host: host, port: port, path: "/hello",
                                                headers: [:], body: Data(), timeout: timeout)
                    guard let reply = try? await transport.send(probe), reply.status == 200,
                          let hello = try? JSONDecoder().decode(HelloDTO.self, from: reply.body),
                          hello.app == LinkSpec.appName else { return nil }
                    return host
                }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
        workingHost = found
        return found
    }

    /// Sends one request and returns its result.
    ///
    /// The request is sealed once and those same bytes are used for any retry, so however the
    /// network misbehaves the Mac carries it out at most once.
    func call(_ method: String, _ params: [String: JSONValue] = [:], timeout: TimeInterval = 12,
              now: Date = Date()) async throws -> JSONValue {
        let request = LinkRequest(id: UUID().uuidString, ts: now.timeIntervalSince1970, method: method, params: .object(params))
        let sealed: Data
        do {
            sealed = try LinkCodec.encodeRequest(request, device: endpoint.device, key: key)
        } catch {
            throw LinkFailure.garbled
        }

        var host = workingHost
        if host == nil { host = await findHost() }
        guard let first = host else { throw LinkFailure.unreachable }

        do {
            return try await deliver(sealed, id: request.id, to: first, timeout: timeout)
        } catch is LinkUnreachable {
            // The address that used to work has gone quiet. Look again, then try once more.
            workingHost = nil
            guard let second = await findHost() else { throw LinkFailure.unreachable }
            do {
                return try await deliver(sealed, id: request.id, to: second, timeout: timeout)
            } catch is LinkUnreachable {
                workingHost = nil
                throw LinkFailure.unreachable
            }
        }
    }

    private func deliver(_ sealed: Data, id: String, to host: String, timeout: TimeInterval) async throws -> JSONValue {
        let wire = LinkWireRequest(method: "POST", host: host, port: endpoint.port, path: "/rpc",
                                   headers: [LinkSpec.deviceHeader: endpoint.device, "Content-Type": "application/octet-stream"],
                                   body: sealed, timeout: timeout)
        let reply = try await transport.send(wire)
        if reply.status == 401 { throw LinkFailure.refused }
        guard reply.status == 200 else { throw LinkFailure.garbled }
        let response: LinkResponse
        do {
            response = try LinkCodec.decodeResponse(reply.body, expecting: id, device: endpoint.device, key: key)
        } catch {
            throw LinkFailure.garbled
        }
        if response.ok { return response.result ?? .null }
        if response.code == "duplicate" { throw LinkFailure.alreadyDone }
        throw LinkFailure.rejected(response.error ?? "Your \(Words.computer) couldn't do that.")
    }
}

/// The real transport: plain HTTP on the local network. Privacy and authenticity come from
/// the sealing in LinkCodec, not from the connection.
struct URLSessionTransport: LinkTransport {
    let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        #if !canImport(FoundationNetworking)
        configuration.waitsForConnectivity = false
        #endif
        session = URLSession(configuration: configuration)
    }

    static func url(host: String, port: Int, path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = path
        return components.url
    }

    func send(_ request: LinkWireRequest) async throws -> LinkWireReply {
        guard let url = URLSessionTransport.url(host: request.host, port: request.port, path: request.path) else {
            throw LinkUnreachable("That address isn't valid.")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = request.timeout
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if request.method != "GET" {
            urlRequest.httpBody = request.body
        }
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { throw LinkFailure.garbled }
            return LinkWireReply(status: http.statusCode, body: data)
        } catch let failure as LinkFailure {
            throw failure
        } catch let error as URLError {
            switch error.code {
            case .cancelled:
                throw CancellationError()
            case .badServerResponse, .cannotParseResponse, .dataLengthExceedsMaximum, .cannotDecodeContentData,
                 .cannotDecodeRawData:
                throw LinkFailure.garbled
            default:
                // Couldn't connect, timed out, lost the connection, no network, name not found…
                throw LinkUnreachable(error.localizedDescription)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LinkUnreachable(error.localizedDescription)
        }
    }
}
