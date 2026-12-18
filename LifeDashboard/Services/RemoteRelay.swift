import SwiftUI

/// Reaching this Mac from the iPhone when you're away from home (Settings, iPhone, "When you're away").
///
/// Off until switched on. The Mac keeps asking a small relay in the Life Dashboard account
/// (a Supabase function, "ld-relay") whether the phone has sent anything, and answers through it.
/// Everything that passes through is sealed with the pairing key that only this Mac and the paired
/// phone hold, exactly as on Wi-Fi, so the relay sees locked envelopes and nothing else. The phone
/// learns the mailbox over the sealed link ("relay.info") the next time it's on the same Wi-Fi.
/// Needs a Life Dashboard sign-in (the account token), which the relay checks.
@MainActor
final class RemoteRelay: ObservableObject {
    static let shared = RemoteRelay()
    static let endpoint = URL(string: "https://lncakveiajvhtvgweiaq.supabase.co/functions/v1/ld-relay")!

    enum Status: Equatable {
        case off
        case needsAccount
        case connecting
        case ready
        case problem(String)
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var lastUsed: Date?
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "relay.on")
            if isOn { start() } else { stop() }
        }
    }

    private var loop: Task<Void, Never>?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    private init() {
        isOn = UserDefaults.standard.bool(forKey: "relay.on")
    }

    /// The mailbox's secret name. Made once on this Mac and kept in Secrets; the relay only stores its hash.
    var mailbox: String {
        if let saved = Secrets.shared.get(.relayMailbox), saved.count >= 40 { return saved }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let made = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        Secrets.shared.set(.relayMailbox, made)
        return made
    }

    func start() {
        guard isOn, loop == nil else { return }
        status = .connecting
        loop = Task { @MainActor in await RemoteRelay.shared.run() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        status = .off
    }

    private func run() async {
        var registered = false
        var backoff: Double = 2
        while !Task.isCancelled && isOn {
            guard let token = Secrets.shared.get(.accountToken) else {
                status = .needsAccount
                registered = false
                try? await Task.sleep(for: .seconds(30))
                continue
            }
            do {
                if !registered {
                    _ = try await post(["action": "register", "mailbox": mailbox], token: token)
                    registered = true
                }
                status = .ready
                let reply = try await post(["action": "next", "mailbox": mailbox], token: token)
                for request in reply["requests"] as? [[String: Any]] ?? [] {
                    Task { @MainActor in await RemoteRelay.shared.answer(request, token: token) }
                }
                backoff = 2
            } catch is CancellationError {
                return
            } catch {
                if (error as? RelayError)?.status == 404 || (error as? RelayError)?.status == 401 { registered = false }
                status = (error as? RelayError)?.status == 401 ? .needsAccount : .problem(error.localizedDescription)
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(60, backoff * 2)
            }
        }
    }

    private func answer(_ request: [String: Any], token: String) async {
        guard let id = request["id"] as? String, let path = request["path"] as? String else { return }
        let text = request["body"] as? String ?? ""
        let body = Data(base64Encoded: text) ?? Data()
        let result = await PhoneLink.shared.relayed(path: path, device: request["device"] as? String, body: body)
        lastUsed = Date()
        _ = try? await post(["action": "reply", "mailbox": mailbox, "id": id, "status": result.status,
                             "body": result.body.base64EncodedString()], token: token)
    }

    struct RelayError: LocalizedError {
        let status: Int
        let message: String
        var errorDescription: String? { message }
    }

    private func post(_ body: [String: Any], token: String) async throws -> [String: Any] {
        var request = URLRequest(url: RemoteRelay.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw RelayError(status: code, message: (json["error"] as? String) ?? "The relay answered \(code).")
        }
        return json
    }

    var statusText: String {
        switch status {
        case .off: return "Off"
        case .needsAccount: return "Sign in to Life Dashboard (Settings, Joey) to use this."
        case .connecting: return "Connecting…"
        case .ready:
            if let lastUsed { return "Ready. Last used \(lastUsed.formatted(.relative(presentation: .named)))." }
            return "Ready. Your iPhone can reach this Mac from anywhere."
        case .problem(let message): return "Trying again: \(message)"
        }
    }
}

/// Settings, iPhone: the away-from-home switch.
struct RemoteRelaySection: View {
    @ObservedObject private var relay = RemoteRelay.shared

    var body: some View {
        Section("When you're away from home") {
            Toggle("Let my iPhone reach this Mac from anywhere", isOn: $relay.isOn)
            LabeledContent("Status") {
                Text(relay.statusText)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("When your iPhone can't find this Mac on the same Wi-Fi, it goes through your Life Dashboard account instead (over mobile data or any Wi-Fi). Everything is sealed with your pairing key, so the account server only passes on locked envelopes it can't read. Open the iPhone app once at home after switching this on, so it learns the way. This Mac needs to be awake, with Life Dashboard open.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
