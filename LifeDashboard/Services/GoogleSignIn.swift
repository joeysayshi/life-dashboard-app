import SwiftUI
import Darwin

/// Signs in to Google in the browser and keeps the refresh token it hands back, so Mail can
/// be connected or renewed from inside the app.
///
/// It uses the Google client imported from joey-server. That is a desktop client, which lets
/// Google send its reply to any port on this Mac, so a small one-shot listener on 127.0.0.1
/// catches it. Nothing is reachable from outside the Mac and the listener closes as soon as
/// the reply arrives, the sign-in is cancelled, or five minutes pass.
final class GoogleSignIn: ObservableObject {
    static let shared = GoogleSignIn()

    enum Phase: Equatable {
        case idle
        case waiting
        case finishing
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    /// Read-only Gmail. Calendar comes from the Mac's own Calendar app, so it isn't asked for.
    private static let scope = "https://www.googleapis.com/auth/gmail.readonly"

    /// What's asked for: read-only Gmail, plus Google Home and, only while "Joey can send emails"
    /// is on (Services/JoeyEmail.swift), permission to send.
    static var scopes: String {
        var list = [scope]
        if UserDefaults.standard.bool(forKey: "google.home") { list.append("https://www.googleapis.com/auth/assistant-sdk-prototype") }
        if UserDefaults.standard.bool(forKey: JoeyEmail.key) { list.append("https://www.googleapis.com/auth/gmail.send") }
        return list.joined(separator: " ")
    }

    private var attempt: Attempt?

    private init() {}

    var hasClient: Bool {
        Secrets.shared.has(.googleClientID) && Secrets.shared.has(.googleClientSecret)
    }

    var isBusy: Bool {
        phase == .waiting || phase == .finishing
    }

    // MARK: Starting and stopping

    @MainActor
    func start() {
        guard let clientID = Secrets.shared.get(.googleClientID), hasClient else {
            phase = .failed("There's no Google client yet. Import it from joey-server first.")
            return
        }
        attempt?.cancel()
        guard let opened = GoogleSignIn.openListener() else {
            phase = .failed("Couldn't open a port on this Mac for Google's reply.")
            return
        }
        let state = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let redirect = "http://127.0.0.1:\(opened.port)"
        let current = Attempt(socket: opened.socket, state: state, redirect: redirect)
        attempt = current
        phase = .waiting

        let query = GoogleSignIn.encode([
            ("client_id", clientID),
            ("redirect_uri", redirect),
            ("response_type", "code"),
            ("scope", GoogleSignIn.scopes),
            ("include_granted_scopes", "true"),
            ("access_type", "offline"),
            ("prompt", "consent"),
            ("state", state)
        ])
        guard let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?\(query)") else {
            current.cancel()
            phase = .failed("Couldn't build the Google sign-in address.")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = current.waitForReply()
            Task { @MainActor in
                guard let self, self.attempt === current else { return }
                switch outcome {
                case .code(let code):
                    await self.finish(code: code, redirect: redirect)
                case .refused(let why):
                    self.attempt = nil
                    self.phase = .failed(why)
                case .timedOut:
                    self.attempt = nil
                    self.phase = .failed("Sign-in timed out. Try again when you're ready.")
                case .cancelled:
                    break
                }
            }
        }
        NSWorkspace.shared.open(url)
    }

    @MainActor
    func cancel() {
        attempt?.cancel()
        attempt = nil
        phase = .idle
    }

    @MainActor
    func clearProblem() {
        if case .failed = phase { phase = .idle }
    }

    // MARK: Trading the code for a sign-in

    @MainActor
    private func finish(code: String, redirect: String) async {
        phase = .finishing
        attempt = nil
        let secrets = Secrets.shared
        guard let clientID = secrets.get(.googleClientID), let clientSecret = secrets.get(.googleClientSecret) else {
            phase = .failed("The Google client went missing. Import it from joey-server again.")
            return
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = GoogleSignIn.encode([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirect),
            ("client_id", clientID),
            ("client_secret", clientSecret)
        ]).data(using: .utf8)

        do {
            let (raw, response) = try await URLSession.shared.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let reason = (json["error_description"] as? String) ?? (json["error"] as? String) ?? "no reason given"
                phase = .failed("Google didn't accept the sign-in (\(reason)).")
                return
            }
            guard let refresh = json["refresh_token"] as? String, !refresh.isEmpty else {
                phase = .failed("Google signed you in but didn't give this Mac a lasting sign-in. Try again.")
                return
            }
            secrets.set(.googleRefreshToken, refresh)
            if (json["scope"] as? String ?? "").contains("assistant-sdk") { UserDefaults.standard.set(true, forKey: "google.home.granted") }
            if (json["scope"] as? String ?? "").contains("gmail.send") { UserDefaults.standard.set(true, forKey: JoeyEmail.grantedKey) }
            GmailService.shared.connectionChanged()
            phase = .idle
            NSApp.activate(ignoringOtherApps: true)
            await GmailService.shared.refresh(query: "in:inbox")
        } catch {
            phase = .failed("Couldn't reach Google: \(error.localizedDescription)")
        }
    }

    // MARK: Helpers

    /// Form encoding, in the order given.
    static func encode(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields
            .map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    /// A listening socket on 127.0.0.1 with whatever free port the system picks.
    private static func openListener() -> (socket: Int32, port: UInt16)? {
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        var reuse: Int32 = 1
        _ = Darwin.setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: Darwin.inet_addr("127.0.0.1"))
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, size) }
        }
        guard bound == 0, Darwin.listen(descriptor, 4) == 0 else {
            Darwin.close(descriptor)
            return nil
        }

        var actual = sockaddr_in()
        var length = size
        let named = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(descriptor, $0, &length) }
        }
        guard named == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        return (descriptor, UInt16(bigEndian: actual.sin_port))
    }
}

/// One sign-in attempt: the listening socket and the wait for Google's reply.
private final class Attempt {
    enum Outcome {
        case code(String)
        case refused(String)
        case timedOut
        case cancelled
    }

    private let socket: Int32
    private let state: String
    private let redirect: String
    private let lock = NSLock()
    private var isCancelled = false

    init(socket: Int32, state: String, redirect: String) {
        self.socket = socket
        self.state = state
        self.redirect = redirect
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
    }

    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    /// Blocks (on a background queue) until Google's reply arrives, then closes the socket.
    func waitForReply() -> Outcome {
        defer { Darwin.close(socket) }
        let deadline = Date().addingTimeInterval(300)
        while true {
            if cancelled { return .cancelled }
            if Date() > deadline { return .timedOut }

            var watch = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            guard Darwin.poll(&watch, 1, 400) > 0 else { continue }
            let client = Darwin.accept(socket, nil, nil)
            guard client >= 0 else { continue }

            var patience = timeval(tv_sec: 5, tv_usec: 0)
            _ = Darwin.setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
            var buffer = [UInt8](repeating: 0, count: 16384)
            let count = Darwin.recv(client, &buffer, buffer.count, 0)
            let request = count > 0 ? String(decoding: buffer[0..<count], as: UTF8.self) : ""

            switch read(request) {
            case .some(.code(let code)):
                reply(client, status: "200 OK", heading: "You're signed in", detail: "Taking you back to Life Dashboard… You can close this tab.", backToApp: true)
                return .code(code)
            case .some(.refused(let why)):
                reply(client, status: "200 OK", heading: "Sign-in didn't go through", detail: "Taking you back to Life Dashboard to try again.", backToApp: true)
                return .refused(why)
            default:
                reply(client, status: "404 Not Found", heading: "Nothing here", detail: "")
            }
        }
    }

    /// Pulls the code out of `GET /?state=…&code=… HTTP/1.1`. Anything else (a favicon
    /// request, a reply with the wrong state) is ignored.
    private func read(_ request: String) -> Outcome? {
        guard let line = request.split(whereSeparator: { $0.isNewline }).first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
              let components = URLComponents(string: "http://127.0.0.1" + String(parts[1])) else { return nil }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        if let problem = value("error") {
            return .refused(problem == "access_denied" ? "Sign-in was cancelled." : "Google said: \(problem).")
        }
        guard let code = value("code"), value("state") == state else { return nil }
        return .code(code)
    }

    /// `backToApp` sends the browser straight on to lifedashboard://, which brings Life
    /// Dashboard to the front (the browser may ask once whether to open it).
    private func reply(_ client: Int32, status: String, heading: String, detail: String, backToApp: Bool = false) {
        let bounce = backToApp
            ? "<meta http-equiv=\"refresh\" content=\"0;url=lifedashboard://signed-in\">"
            : ""
        let button = backToApp
            ? "<p><a href=\"lifedashboard://signed-in\">Open Life Dashboard</a></p>"
            : ""
        let page = """
        <!doctype html><html><head><meta charset="utf-8"><title>Life Dashboard</title>\
        <meta name="color-scheme" content="light dark">\(bounce)</head>\
        <body style="font: 17px -apple-system, system-ui, sans-serif; margin: 18vh auto; max-width: 28em; text-align: center">\
        <h2>\(heading)</h2><p>\(detail)</p>\(button)</body></html>
        """
        let body = Array(page.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let bytes = Array(head.utf8) + body
        var sent = 0
        while sent < bytes.count {
            let wrote = bytes[sent...].withUnsafeBytes { Darwin.send(client, $0.baseAddress, $0.count, 0) }
            if wrote <= 0 { break }
            sent += wrote
        }
        Darwin.close(client)
    }
}

/// The button for signing in, or the progress of a sign-in that's under way.
struct GoogleSignInButton: View {
    @EnvironmentObject var signIn: GoogleSignIn
    var title = "Sign in with Google"
    var prominent = false

    var body: some View {
        switch signIn.phase {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Waiting for Google in your browser")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Cancel") { signIn.cancel() }
            }
        case .finishing:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Finishing")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        default:
            if prominent {
                Button(title) { signIn.start() }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(title) { signIn.start() }
            }
        }
    }
}
