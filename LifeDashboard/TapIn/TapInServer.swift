import Foundation
import Network

/// Listens for the iPhone Shortcut that runs when the NFC tag is tapped.
///
/// It is separate from PhoneLink, which only takes the iPhone app's sealed requests: a
/// Shortcut can only send a plain request. So this one understands four paths and nothing
/// else, and every request must carry the long random token in an `X-TapIn-Token` header.
/// After 20 wrong tokens in ten minutes it stops listening to anyone for a while.
final class TapInServer {
    enum Command: String {
        case tap, arrive, leave, status
        /// While you're away: sound the alarm, stop it, show the warning, or show your own words.
        case alarm, stop, warn, say
    }

    enum Status: Equatable {
        case off
        case starting
        case listening
        case failed(String)
    }

    let port: UInt16

    private var listener: NWListener?
    /// Whether Tap In wants to be listening. After an update the old copy can hold the port for a
    /// few seconds, and a Wi-Fi change can knock the listener over: while this is true it keeps trying.
    private var wanted = false
    private var retries = 0
    private let queue = DispatchQueue(label: "com.joey.LifeDashboard.tapin")

    // Written on the main thread, read on the listener's queue.
    private let lock = NSLock()
    private var token = ""

    // Only touched on the listener's queue.
    private var refusals: [Double] = []

    init(port: UInt16) {
        self.port = port
    }

    func setToken(_ value: String) {
        lock.lock()
        token = value
        lock.unlock()
    }

    private var currentToken: String {
        lock.lock()
        defer { lock.unlock() }
        return token
    }

    // MARK: Switching on and off (main thread)

    func start() {
        stop()
        wanted = true
        report(.starting)
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            report(.failed("Port \(port) isn't usable."))
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: endpointPort)
            let port = self.port
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    DispatchQueue.main.async { self?.retries = 0 }
                    self?.report(.listening)
                case .failed(let error), .waiting(let error):
                    if case .posix(let code) = error, code == .EADDRINUSE {
                        self?.report(.failed("Port \(port) is busy (the previous copy of Life Dashboard is probably still closing). Trying again…"))
                    } else {
                        self?.report(.failed("Stopped listening: \(error.localizedDescription). Trying again…"))
                    }
                    DispatchQueue.main.async { self?.retryLater() }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            report(.failed("Couldn't start listening: \(error.localizedDescription)"))
        }
    }

    /// Every 3 seconds for the first minute, then every 15 seconds, for as long as Tap In is on.
    private func retryLater() {
        guard wanted else { return }
        retries += 1
        let wait: Double = retries <= 20 ? 3 : 15
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.wanted, self.listener == nil else { return }
            self.start()
        }
    }

    func stop() {
        wanted = false
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
    }

    private func report(_ status: Status) {
        Task { @MainActor in
            TapIn.shared.serverStatus = status
        }
    }

    // MARK: Connections (on the listener's queue)

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 20) {
            connection.cancel()
        }
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var buffer = buffer
            if let data { buffer.append(data) }
            let ended = isComplete || error != nil

            switch HTTPParse.parse(buffer) {
            case .needMore:
                if ended {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            case .invalid:
                self.reply(connection, 400, ["ok": false, "error": "That isn't a request Tap In understands."])
            case .tooLarge:
                self.reply(connection, 413, ["ok": false])
            case .head(let head):
                let have = buffer.count - head.headLength
                if have < head.contentLength && !ended {
                    self.receive(on: connection, buffer: buffer)
                } else {
                    let start = buffer.startIndex + head.headLength
                    let length = min(head.contentLength, max(0, have))
                    let body = buffer.subdata(in: start..<(start + length))
                    self.route(head, body, connection)
                }
            }
        }
    }

    private func route(_ head: HTTPHead, _ body: Data, _ connection: NWConnection) {
        let now = Date().timeIntervalSince1970
        refusals.removeAll { now - $0 > 600 }
        if refusals.count >= 20 {
            reply(connection, 429, ["ok": false, "error": "Too many wrong tokens. Try again in a few minutes."])
            return
        }

        let name = head.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard let command = Command(rawValue: name) else {
            reply(connection, 404, ["ok": false, "error": "Use /tap, /arrive, /leave, /status, /alarm, /stop, /warn or /say."])
            return
        }
        guard head.method == "POST" || head.method == "GET" else {
            reply(connection, 405, ["ok": false])
            return
        }

        let expected = currentToken
        let supplied = head.headers["x-tapin-token"] ?? TapInServer.bearer(head.headers["authorization"])
        guard !expected.isEmpty, let supplied, TapInServer.same(supplied, expected) else {
            refusals.append(now)
            reply(connection, 401, ["ok": false, "error": "Wrong or missing token. Copy it again from Tap In on the Mac."])
            return
        }

        let text = TapInServer.text(from: body)
        Task { @MainActor in
            let said = TapIn.shared.handle(command, text: text)
            let state = TapIn.shared.state.rawValue
            self.queue.async {
                self.reply(connection, 200, ["ok": true, "state": state, "said": said])
            }
        }
    }

    private func reply(_ connection: NWConnection, _ status: Int, _ json: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        let bytes = HTTPParse.response(status: status, contentType: "application/json", body: body)
        connection.send(content: bytes, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: Helpers

    /// The words for /say: a JSON body's "text", or the body as plain text.
    static func text(from body: Data) -> String {
        if let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
           let text = json["text"] as? String {
            return text
        }
        return String(data: body, encoding: .utf8) ?? ""
    }

    static func bearer(_ value: String?) -> String? {
        guard let value, value.lowercased().hasPrefix("bearer ") else { return nil }
        return String(value.dropFirst(7)).trimmingCharacters(in: .whitespaces)
    }

    /// Compares in the same time whatever the input, so the token can't be guessed a letter at a time.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<x.count {
            difference |= x[index] ^ y[index]
        }
        return difference == 0
    }
}
