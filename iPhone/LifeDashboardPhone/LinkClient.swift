import SwiftUI
import Security
import UIKit

/// The pairing with the Mac, and the one door every screen goes through to talk to it.
@MainActor
final class LinkClient: ObservableObject {
    static let shared = LinkClient()

    enum Reach: Equatable {
        case unknown
        case connected
        case unreachable
        case refused
    }

    @Published private(set) var endpoint: LinkEndpoint?
    @Published private(set) var reach: Reach = .unknown
    @Published private(set) var workingHost: String?

    private var session: LinkSession?
    /// Wi-Fi as before, or the away-from-home relay (AwayRelay.swift) when the Mac isn't on this network.
    private let transport = RelayingTransport()
    private let defaults = UserDefaults.standard

    var isPaired: Bool { endpoint != nil }
    var macName: String { endpoint?.macName ?? "your \(Words.computer)" }

    private init() {
        guard let raw = defaults.data(forKey: "endpoint"),
              let saved = try? JSONDecoder().decode(LinkEndpoint.self, from: raw),
              let key = Keychain.read(account: saved.device) else { return }
        endpoint = saved
        workingHost = defaults.string(forKey: "workingHost")
        session = LinkSession(endpoint: AwayRelay.withRelay(saved), key: key, transport: transport, preferredHost: workingHost)
        // Flick in the Share menu reads the pairing from the App Group.
        SharedPairing.store(saved, key: key, workingHost: workingHost)
    }

    /// When the app comes to the front: start again from the local network (it's quicker when
    /// you're home), keep the relay as the fallback, and learn the relay's address if the Mac offers one.
    func refreshRoute() {
        guard let saved = endpoint, let key = Keychain.read(account: saved.device) else { return }
        let local = workingHost == AwayRelay.host ? nil : workingHost
        session = LinkSession(endpoint: AwayRelay.withRelay(saved), key: key, transport: transport, preferredHost: local)
        Task { @MainActor in
            // Every address the Mac has now, including its Tailscale name, so the phone finds it anywhere.
            if let anywhere = try? await self.call("anywhere.hosts", as: AnywhereDTO.self, timeout: 8) {
                self.learn(hosts: anywhere.hosts)
            }
            guard let info = try? await self.call("relay.info", as: RelayInfoDTO.self, timeout: 8) else { return }
            if info != AwayRelay.info {
                AwayRelay.save(info)
                if let current = self.endpoint, let key = Keychain.read(account: current.device) {
                    self.session = LinkSession(endpoint: AwayRelay.withRelay(current), key: key,
                                               transport: self.transport, preferredHost: self.workingHost)
                }
            }
        }
    }

    // MARK: Pairing

    /// Checks a scanned or pasted code against the Mac, and keeps it only if the Mac answers.
    func pair(with code: String) async throws {
        guard let offer = PairingOffer.decode(code), let key = offer.keyData else {
            throw LinkFailure.rejected("That isn't a Life Dashboard pairing code. On your Mac or PC, open Life Dashboard and choose Pair an iPhone.")
        }
        let candidate = LinkEndpoint(macName: offer.name, hosts: offer.hosts, port: offer.port, device: offer.device)
        let trial = LinkSession(endpoint: candidate, key: key, transport: transport)
        let hello: HelloDTO?
        do {
            let answer = try await trial.call("pair.confirm", ["name": .string(UIDevice.current.name)])
            hello = try? answer.decode(HelloDTO.self)
        } catch LinkFailure.refused {
            throw LinkFailure.rejected("That code has expired. Close the pairing window on your computer, open it again, and scan the new code.")
        }
        guard Keychain.save(key, account: candidate.device) else {
            throw LinkFailure.rejected("The pairing couldn't be saved on this iPhone. Try again.")
        }
        if let old = endpoint, old.device != candidate.device {
            Keychain.delete(account: old.device)
        }
        defaults.set(try? JSONEncoder().encode(candidate), forKey: "endpoint")
        SharedPairing.store(candidate, key: key, workingHost: nil)
        // A new pairing starts from scratch: a Mac unless the computer says it is a Windows PC.
        Words.reset()
        Words.learn(computer: hello?.kind == "windows" ? "PC" : "Mac", assistant: nil)
        endpoint = candidate
        session = trial
        reach = .connected
        remember(await trial.workingHost)
    }

    /// Forgets the Mac here straight away, and asks the Mac to forget this iPhone too. If the
    /// Mac can't be reached it keeps the pairing until it's removed there, in Settings, iPhone.
    func unpair() {
        if let leaving = session {
            Task { _ = try? await leaving.call("pair.forget", [:], timeout: 5) }
        }
        if let old = endpoint {
            Keychain.delete(account: old.device)
        }
        AwayRelay.save(nil)
        SharedPairing.clear()
        defaults.removeObject(forKey: "endpoint")
        defaults.removeObject(forKey: "workingHost")
        Words.reset()
        endpoint = nil
        session = nil
        workingHost = nil
        reach = .unknown
    }

    /// Adds another address for the Mac, such as a VPN name, and returns whether it answered.
    func addHost(_ text: String) async -> Bool {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !host.isEmpty, !host.contains(" "), !host.contains("/"), var updated = endpoint,
              let key = Keychain.read(account: updated.device) else { return false }
        let probe = LinkEndpoint(macName: updated.macName, hosts: [host], port: updated.port, device: updated.device)
        let trial = LinkSession(endpoint: probe, key: key, transport: transport)
        guard await trial.findHost() != nil else { return false }
        if !updated.hosts.contains(host) {
            updated.hosts.append(host)
        }
        defaults.set(try? JSONEncoder().encode(updated), forKey: "endpoint")
        SharedPairing.store(updated, key: key, workingHost: host)
        endpoint = updated
        session = LinkSession(endpoint: AwayRelay.withRelay(updated), key: key, transport: transport, preferredHost: host)
        remember(host)
        reach = .connected
        return true
    }

    /// The Mac's Tailscale addresses this phone knows (its 100.x address and .ts.net name).
    var tailscaleHosts: [String] {
        (endpoint?.hosts ?? []).filter { $0.hasSuffix(".ts.net") || $0.hasPrefix("100.") }
    }

    /// Whether the Mac answers at its Tailscale addresses right now. False when Tailscale is off on
    /// this iPhone (or the Mac is off), nil when no Tailscale address is known.
    func tailscaleReachable() async -> Bool? {
        let hosts = tailscaleHosts
        guard !hosts.isEmpty, let saved = endpoint, let key = Keychain.read(account: saved.device) else { return nil }
        let probe = LinkEndpoint(macName: saved.macName, hosts: hosts, port: saved.port, device: saved.device)
        return await LinkSession(endpoint: probe, key: key, transport: URLSessionTransport()).findHost(timeout: 4) != nil
    }

    /// Adds addresses the Mac reports that this phone didn't know yet (never removes any).
    private func learn(hosts: [String]) {
        guard var updated = endpoint, let key = Keychain.read(account: updated.device) else { return }
        let fresh = hosts.filter { !$0.isEmpty && $0 != AwayRelay.host && !updated.hosts.contains($0) }
        guard !fresh.isEmpty else { return }
        updated.hosts.append(contentsOf: fresh)
        defaults.set(try? JSONEncoder().encode(updated), forKey: "endpoint")
        SharedPairing.store(updated, key: key, workingHost: workingHost)
        endpoint = updated
        session = LinkSession(endpoint: AwayRelay.withRelay(updated), key: key, transport: transport, preferredHost: workingHost)
    }

    private func remember(_ host: String?) {
        guard host != workingHost else { return }
        workingHost = host
        // The relay is never saved as the place to start: next time, the local network gets the first try.
        if let host, host != AwayRelay.host {
            defaults.set(host, forKey: "workingHost")
            SharedPairing.remember(host: host)
        } else {
            defaults.removeObject(forKey: "workingHost")
        }
    }

    // MARK: Talking to the Mac

    func call<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type = T.self,
                            timeout: TimeInterval = 12) async throws -> T {
        guard let session else { throw LinkFailure.refused }
        do {
            let value = try await session.call(method, params, timeout: timeout)
            if reach != .connected { reach = .connected }
            remember(await session.workingHost)
            do {
                let decoded = try value.decode(T.self)
                // The Windows app says what it is and what its assistant is called.
                var learned = false
                if let today = decoded as? TodayDTO {
                    learned = Words.learn(computer: today.computer, assistant: today.assistantName)
                } else if let assistant = decoded as? AssistantDTO {
                    learned = Words.learn(computer: nil, assistant: assistant.name)
                }
                if learned { objectWillChange.send() }
                return decoded
            } catch {
                throw LinkFailure.garbled
            }
        } catch let failure as LinkFailure {
            switch failure {
            case .unreachable:
                if reach != .unreachable { reach = .unreachable }
            case .refused:
                if reach != .refused { reach = .refused }
            default:
                // The Mac answered, even if the answer was no.
                if reach != .connected { reach = .connected }
            }
            throw failure
        }
    }

    /// For actions with nothing useful to hand back.
    func run(_ method: String, _ params: [String: JSONValue] = [:], timeout: TimeInterval = 20) async throws -> String {
        do {
            let note: NoteDTO = try await call(method, params, timeout: timeout)
            return note.message
        } catch LinkFailure.alreadyDone {
            return "Done."
        }
    }
}

/// The pairing key lives in the iPhone's keychain, not in the app's files.
enum Keychain {
    private static let service = "LifeDashboardLink"

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func save(_ data: Data, account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        var attributes = query(account)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func read(account: String) -> Data? {
        var search = query(account)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess else { return nil }
        return found as? Data
    }

    static func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
