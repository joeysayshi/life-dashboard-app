import SwiftUI
import UIKit

/// The Life Dashboard account on the iPhone, so the app works with the Mac off: signing in through
/// the browser (the same link flow as the Mac's Account.swift), Joey's replies through the account
/// server (/api/claude, which holds the Claude key; there's no Anthropic key on the phone) and the
/// synced copy of tasks, habits and journal (PhoneStore). The ld_ token lives in this iPhone's keychain.
@MainActor
final class PhoneAccount: ObservableObject {
    static let shared = PhoneAccount()
    static let server = URL(string: "https://life-dashboard-account.vercel.app")!
    private static let tokenKey = "account.token"

    @Published private(set) var email: String? = UserDefaults.standard.string(forKey: "account.email")
    /// Millionths of a dollar.
    @Published private(set) var balanceMicros: Int?
    @Published private(set) var isSigningIn = false
    @Published var problem: String?
    /// The sign-in page, shown in a Safari sheet.
    @Published var signInPage: URL?

    private var signInTask: Task<Void, Never>?

    private init() {}

    var isSignedIn: Bool { token != nil }
    private var token: String? { Keychain.read(account: Self.tokenKey).flatMap { String(data: $0, encoding: .utf8) } }

    var isUnlimited: Bool { (balanceMicros ?? 0) >= 100_000_000_000_000 }

    var balanceText: String {
        guard let balanceMicros else { return "…" }
        if isUnlimited { return "Unlimited" }
        return String(format: "$%.2f", Double(max(0, balanceMicros)) / 1_000_000)
    }

    // MARK: Signing in

    /// Opens the account page and waits (up to 15 minutes) for the sign-in there.
    func signIn() {
        signInTask?.cancel()
        problem = nil
        isSigningIn = true
        signInTask = Task {
            defer { if !Task.isCancelled { isSigningIn = false } }
            do {
                let start = try await request("api/link/start", method: "POST", body: [:], token: nil)
                guard let code = start["code"] as? String,
                      let link = (start["url"] as? String).flatMap(URL.init(string:)) else {
                    throw Failure(message: "The account server gave an odd answer.")
                }
                signInPage = link
                let deadline = Date().addingTimeInterval(15 * 60)
                while Date() < deadline {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    let poll = try await request("api/link/poll", method: "POST", body: ["code": code], token: nil)
                    switch poll["state"] as? String {
                    case "done":
                        guard let token = poll["token"] as? String else { continue }
                        _ = Keychain.save(Data(token.utf8), account: Self.tokenKey)
                        setEmail(poll["email"] as? String)
                        balanceMicros = poll["balanceMicros"] as? Int
                        signInPage = nil
                        Haptics.success()
                        _ = try? await call("api/devices", method: "POST", body: ["action": "hello", "name": UIDevice.current.name])
                        await PhoneStore.shared.afterSignIn()
                        return
                    case "expired":
                        problem = "The sign-in took too long. Try again."
                        signInPage = nil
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
        signInPage = nil
    }

    func signOut() {
        if let token {
            Task { _ = try? await request("api/signout", method: "POST", body: [:], token: token) }
        }
        Keychain.delete(account: Self.tokenKey)
        setEmail(nil)
        balanceMicros = nil
        PhoneStore.shared.reset()
    }

    func refresh() async {
        guard isSignedIn else { return }
        do {
            let me = try await call("api/me")
            setEmail(me["email"] as? String)
            balanceMicros = me["balanceMicros"] as? Int
        } catch let failure as Failure where failure.status == 401 {
            signOut()
            problem = "You were signed out. Sign in again."
        } catch {}
    }

    // MARK: Calls

    struct Failure: LocalizedError {
        var message: String
        var status = 0
        var errorDescription: String? { message }
    }

    /// Calls the account server as the signed-in phone.
    func call(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 30) async throws -> [String: Any] {
        guard let token else { throw Failure(message: "Not signed in to your Life Dashboard account.", status: 401) }
        return try await request(path, method: method, body: body, token: token, timeout: timeout)
    }

    /// One Claude request through the account (same body as Anthropic's Messages API).
    func claude(_ body: [String: Any]) async throws -> [String: Any] {
        guard let token else { throw Failure(message: "Sign in to your Life Dashboard account in Settings to talk to Joey without the Mac.", status: 401) }
        var request = URLRequest(url: Self.server.appendingPathComponent("api/claude"), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let raw: Data
        let response: URLResponse
        do {
            (raw, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure(message: "Couldn't reach the Life Dashboard server. Check the internet connection.")
        }
        let http = response as? HTTPURLResponse
        if let left = http?.value(forHTTPHeaderField: "x-credits-left-micros"), let micros = Int(left) { balanceMicros = micros }
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        let status = http?.statusCode ?? 0
        guard (200...299).contains(status) else {
            if status == 402 { throw Failure(message: "You're out of Joey credit. Add some on the account page.", status: 402) }
            if status == 401 { signOut(); throw Failure(message: "You were signed out. Sign in again in Settings.", status: 401) }
            let detail = ((json["error"] as? [String: Any])?["message"] as? String) ?? "status \(status)"
            throw Failure(message: "Joey couldn't answer (\(detail)).", status: status)
        }
        return json
    }

    private func setEmail(_ value: String?) {
        email = value
        UserDefaults.standard.set(value, forKey: "account.email")
    }

    private func request(_ path: String, method: String, body: [String: Any]?, token: String?,
                         timeout: TimeInterval = 30) async throws -> [String: Any] {
        var request = URLRequest(url: Self.server.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let raw: Data
        let response: URLResponse
        do {
            (raw, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure(message: "Couldn't reach the Life Dashboard server. Check the internet connection.")
        }
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "The account server said status \(status)."
            throw Failure(message: message, status: status)
        }
        return json
    }
}
