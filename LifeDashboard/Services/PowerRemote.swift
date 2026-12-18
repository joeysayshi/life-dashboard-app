import Foundation
import Darwin

/// What the iPhone needs to wake this Mac from sleep later (Mac tab, Power, Wake up): the hardware
/// addresses of its network connections, for Wake-on-LAN, and whether macOS's "Wake for network
/// access" is on. Read-only: Life Dashboard never changes that setting itself.
enum PowerRemote {
    static func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "power.info":
            let wake = await wakeOnNetwork()
            return try JSONValue.from(PowerInfoDTO(macs: hardwareAddresses(), wakeOnNetwork: wake))
        default:
            throw LinkError("The Mac doesn't know that power step. Update Life Dashboard on the Mac.")
        }
    }

    /// "aa:bb:cc:dd:ee:ff" for each network connection that's up with an IPv4 address (Ethernet, Wi-Fi).
    static func hardwareAddresses() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var withIPv4 = Set<String>()
        var links: [(name: String, mac: String)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            let name = String(cString: entry.pointee.ifa_name)
            let flags = Int32(bitPattern: entry.pointee.ifa_flags)
            if let address = entry.pointee.ifa_addr, (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 {
                switch Int32(address.pointee.sa_family) {
                case AF_INET:
                    withIPv4.insert(name)
                case AF_LINK:
                    address.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { link in
                        let length = Int(link.pointee.sdl_alen)
                        guard length == 6 else { return }
                        // The address follows the interface's name inside sdl_data.
                        guard let offset = MemoryLayout<sockaddr_dl>.offset(of: \sockaddr_dl.sdl_data) else { return }
                        let start = UnsafeRawPointer(link).advanced(by: offset + Int(link.pointee.sdl_nlen))
                        let bytes = (0..<6).map { start.load(fromByteOffset: $0, as: UInt8.self) }
                        guard bytes.contains(where: { $0 != 0 }) else { return }
                        links.append((name, bytes.map { String(format: "%02x", $0) }.joined(separator: ":")))
                    }
                default:
                    break
                }
            }
            cursor = entry.pointee.ifa_next
        }
        // Only real connections in use (en0, en1...), not bridges or virtual ones.
        return links.filter { withIPv4.contains($0.name) && $0.name.hasPrefix("en") }.map(\.mac)
    }

    /// Whether "Wake for network access" is on (pmset's womp). Nil if it can't be told.
    static func wakeOnNetwork() async -> Bool? {
        let result = await Shell.run("/usr/bin/pmset", ["-g"])
        guard result.ok else { return nil }
        for line in result.text.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.first == "womp", let value = parts.last { return value == "1" }
        }
        return nil
    }
}
