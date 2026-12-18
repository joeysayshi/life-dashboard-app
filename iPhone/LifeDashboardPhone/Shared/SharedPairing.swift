import Foundation
import Security

/// What Flick in the Share menu (the FlickShare extension) needs to reach the Mac: the pairing,
/// the address that worked last, and the pairing key. The app keeps a copy in its App Group
/// (UserDefaults suite and a keychain access group) so the extension can read it; nothing else can.
enum SharedPairing {
    static let group = "group.com.example.LifeDashboardPhone"
    private static let service = "LifeDashboardLink.shared"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: group,
        ]
    }

    /// Called by the app whenever the pairing is loaded or changes.
    static func store(_ endpoint: LinkEndpoint, key: Data, workingHost: String?) {
        guard let defaults, let encoded = try? JSONEncoder().encode(endpoint) else { return }
        defaults.set(encoded, forKey: "endpoint")
        if let workingHost { defaults.set(workingHost, forKey: "workingHost") }
        let base = query(endpoint.device)
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func remember(host: String) {
        defaults?.set(host, forKey: "workingHost")
    }

    static func clear() {
        if let raw = defaults?.data(forKey: "endpoint"), let endpoint = try? JSONDecoder().decode(LinkEndpoint.self, from: raw) {
            SecItemDelete(query(endpoint.device) as CFDictionary)
        }
        defaults?.removeObject(forKey: "endpoint")
        defaults?.removeObject(forKey: "workingHost")
    }

    /// For the extension: the pairing, its key and the last good address, if the app has shared them.
    static func load() -> (endpoint: LinkEndpoint, key: Data, host: String?)? {
        guard let raw = defaults?.data(forKey: "endpoint"),
              let endpoint = try? JSONDecoder().decode(LinkEndpoint.self, from: raw) else { return nil }
        var search = query(endpoint.device)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess, let key = found as? Data else { return nil }
        return (endpoint, key, defaults?.string(forKey: "workingHost"))
    }
}
