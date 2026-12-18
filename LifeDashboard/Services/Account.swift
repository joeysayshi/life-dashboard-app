import AppKit
import Foundation

/// A Life Dashboard account: signing in through the browser, Joey credits, and buying more.
/// With an account, Joey's requests go through the Life Dashboard server, which holds the
/// shared Claude key and takes each reply's cost off the credit. Someone with their own
/// Anthropic key doesn't need an account at all.
@MainActor
final class Account: ObservableObject {
    static let shared = Account()

    /// The account server. Can be pointed elsewhere for testing with
    /// `defaults write <bundle id> accountServer https://…`.
    nonisolated static var server: URL {
        if let custom = UserDefaults.standard.string(forKey: "accountServer"), let url = URL(string: custom) {
            return url
        }
        return URL(string: "https://life-dashboard-account.vercel.app")!
    }

    @Published private(set) var email: String? = UserDefaults.standard.string(forKey: "account.email")
    /// Millionths of a dollar.
    @Published private(set) var balanceMicros: Int? = nil
    @Published private(set) var isSigningIn = false
    @Published private(set) var problem: String? = nil

    private var signInTask: Task<Void, Never>?

    private init() {}

    var isSignedIn: Bool { Secrets.shared.has(.accountToken) }

    /// The owner (and anyone the owner picks) is never charged.
    var isUnlimited: Bool { (balanceMicros ?? 0) >= 100_000_000_000_000 }

    var balanceText: String {
        guard let balanceMicros else { return "…" }
        if isUnlimited { return "Unlimited" }
        return String(format: "$%.2f", Double(max(0, balanceMicros)) / 1_000_000)
    }

    var isOutOfCredit: Bool { (balanceMicros ?? 1) <= 0 }

    // MARK: Signing in

    /// Opens the account page in the browser and waits (up to 15 minutes) for the person to
    /// sign in there.
    func signIn() {
        signInTask?.cancel()
        problem = nil
        isSigningIn = true
        signInTask = Task {
            // A newer sign-in (or Cancel) takes over the flag when this one is cancelled.
            defer { if !Task.isCancelled { isSigningIn = false } }
            do {
                let start = try await post("api/link/start", [:])
                guard let code = start["code"] as? String,
                      let link = (start["url"] as? String).flatMap(URL.init(string:)) else {
                    throw ClaudeAPI.APIError(message: "The account server gave an odd answer.")
                }
                NSWorkspace.shared.open(link)
                let deadline = Date().addingTimeInterval(15 * 60)
                while Date() < deadline {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    let poll = try await post("api/link/poll", ["code": code])
                    switch poll["state"] as? String {
                    case "done":
                        guard let token = poll["token"] as? String else { break }
                        Secrets.shared.set(.accountToken, token)
                        setEmail(poll["email"] as? String)
                        balanceMicros = poll["balanceMicros"] as? Int
                        NSApp.activate(ignoringOtherApps: true)
                        Task { await CloudSync.shared.afterSignIn() }
                        return
                    case "expired":
                        problem = "The sign-in took too long. Try again."
                        return
                    default:
                        continue
                    }
                }
                problem = "The sign-in took too long. Try again."
            } catch is CancellationError {
                return
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        isSigningIn = false
    }

    func signOut() {
        if let token = Secrets.shared.get(.accountToken) {
            Task { _ = try? await post("api/signout", [:], token: token) }
        }
        Secrets.shared.set(.accountToken, nil)
        CloudSync.shared.reset()
        setEmail(nil)
        balanceMicros = nil
    }

    // MARK: Credit

    func refresh() async {
        guard let token = Secrets.shared.get(.accountToken) else { return }
        do {
            let me = try await request("api/me", method: "GET", body: nil, token: token)
            setEmail(me["email"] as? String)
            balanceMicros = me["balanceMicros"] as? Int
            problem = nil
        } catch let error as ClaudeAPI.APIError where error.status == 401 {
            signOut()
            problem = "You were signed out. Sign in again."
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Opens Square's checkout for a credit pack, then watches for the credit to arrive.
    func buy(dollars: Int = 1) {
        guard let token = Secrets.shared.get(.accountToken) else { return }
        problem = nil
        Task {
            do {
                let result = try await post("api/buy", ["dollars": dollars], token: token)
                guard let url = (result["url"] as? String).flatMap(URL.init(string:)) else { return }
                NSWorkspace.shared.open(url)
                let before = balanceMicros ?? 0
                for _ in 0..<60 {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    await refresh()
                    if (balanceMicros ?? 0) > before { return }
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// The server reports what's left after every Joey reply.
    func noteBalance(fromHeader value: String?) {
        if let value, let micros = Int(value) { balanceMicros = micros }
    }

    /// The account page, for anything not in the app.
    func openAccountPage() {
        NSWorkspace.shared.open(Self.server)
    }

    // MARK: Plumbing

    /// Calls the account server as the signed-in app. Used by sync and the device list.
    func call(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let token = Secrets.shared.get(.accountToken) else {
            throw ClaudeAPI.APIError(message: "Not signed in.", status: 401)
        }
        return try await request(path, method: method, body: body, token: token)
    }

    private func setEmail(_ value: String?) {
        email = value
        UserDefaults.standard.set(value, forKey: "account.email")
    }

    private func post(_ path: String, _ body: [String: Any], token: String? = nil) async throws -> [String: Any] {
        try await request(path, method: "POST", body: body, token: token)
    }

    private func request(_ path: String, method: String, body: [String: Any]?, token: String?) async throws -> [String: Any] {
        var request = URLRequest(url: Self.server.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let raw: Data
        let response: URLResponse
        do {
            (raw, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ClaudeAPI.APIError(message: "Couldn't reach the Life Dashboard server. Check the internet connection.")
        }
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "The account server said status \(status)."
            throw ClaudeAPI.APIError(message: message, status: status)
        }
        return json
    }
}
