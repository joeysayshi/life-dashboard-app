import Foundation

/// Reaching the computer when you're away from home. The Mac (Settings, iPhone, "When you're away")
/// keeps a mailbox open at a small relay in the Life Dashboard account; this app learns its address
/// over the sealed link while on the same Wi-Fi ("relay.info"), and from then on, when the Mac
/// isn't on this network, requests go through the relay instead. They are sealed with the pairing
/// key exactly as on Wi-Fi, so the relay only ever passes on locked envelopes.
enum AwayRelay {
    /// The pretend address that stands for "through the relay" in the list of the Mac's addresses.
    static let host = "away.relay"
    private static let account = "ld-relay"

    static var info: RelayInfoDTO? {
        guard let data = Keychain.read(account: account) else { return nil }
        return try? JSONDecoder().decode(RelayInfoDTO.self, from: data)
    }

    static func save(_ info: RelayInfoDTO?) {
        if let info, let data = try? JSONEncoder().encode(info) {
            _ = Keychain.save(data, account: account)
        } else {
            Keychain.delete(account: account)
        }
    }

    /// The Mac's saved addresses, plus the relay when the app knows it.
    static func withRelay(_ endpoint: LinkEndpoint) -> LinkEndpoint {
        guard info != nil, !endpoint.hosts.contains(host) else { return endpoint }
        var copy = endpoint
        copy.hosts.append(host)
        return copy
    }
}

/// Sends to the Mac on the local network as before, or through the relay for the relay's address.
struct RelayingTransport: LinkTransport {
    let local = URLSessionTransport()

    func send(_ request: LinkWireRequest) async throws -> LinkWireReply {
        guard request.host == AwayRelay.host else { return try await local.send(request) }
        guard let info = AwayRelay.info, let url = URL(string: info.url) else {
            throw LinkUnreachable("This iPhone doesn't know the way to the Mac from outside yet.")
        }
        var body: [String: Any] = [
            "action": "send", "mailbox": info.mailbox, "path": request.path,
            "body": request.body.base64EncodedString(), "timeout": max(4, request.timeout),
        ]
        if let device = request.headers[LinkSpec.deviceHeader] { body["device"] = device }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = request.timeout + 8
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        let result: (Data, URLResponse)
        do {
            result = try await local.session.data(for: urlRequest)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw LinkUnreachable(error.localizedDescription)
        }
        let (data, response) = result
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let status = json["status"] as? Int else {
            // The Mac is asleep, offline or switched the relay off: the same as no answer on Wi-Fi.
            throw LinkUnreachable((json["error"] as? String) ?? "The relay couldn't reach the Mac.")
        }
        let reply = Data(base64Encoded: json["body"] as? String ?? "") ?? Data()
        return LinkWireReply(status: status, body: reply)
    }
}
