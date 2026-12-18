import Foundation
import Network

/// Wakes the Mac from sleep (Mac tab, Power, Wake up). Sends Wake-on-LAN "magic packets" (six
/// 0xFF bytes, then the Mac's hardware address sixteen times) to every address the Mac has had,
/// then knocks on Life Dashboard's door until it answers. A Bonjour Sleep Proxy on the network
/// (an Apple TV or HomePod) also wakes the Mac when it's knocked on. Needs "Wake for network
/// access" on the Mac; a Mac that's shut down can't be turned on this way.
@MainActor
enum WakeMac {
    private static let key = "power.info"

    static var saved: PowerInfoDTO? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PowerInfoDTO.self, from: data)
    }

    static func remember(_ info: PowerInfoDTO) {
        guard !info.macs.isEmpty, let data = try? JSONEncoder().encode(info) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func packet(_ mac: String) -> Data? {
        let parts = mac.split(whereSeparator: { $0 == ":" || $0 == "-" }).compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6 else { return nil }
        var bytes = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 { bytes += parts }
        return Data(bytes)
    }

    /// Every address worth trying: the last one that worked, the paired addresses, and each
    /// home network's broadcast address (which iOS may refuse; that's fine).
    private static func targets() -> [String] {
        var hosts: [String] = []
        if let working = LinkClient.shared.workingHost { hosts.append(working) }
        hosts += LinkClient.shared.endpoint?.hosts ?? []
        var all: [String] = []
        for host in hosts where !all.contains(host) && host != AwayRelay.host {
            all.append(host)
            let pieces = host.split(separator: ".")
            if pieces.count == 4, pieces.allSatisfy({ UInt8($0) != nil }) {
                let broadcast = pieces.prefix(3).joined(separator: ".") + ".255"
                if !all.contains(broadcast) { all.append(broadcast) }
            }
        }
        return all
    }

    static func sendPackets() async {
        guard let info = saved else { return }
        let packets = info.macs.compactMap(packet)
        let hosts = targets()
        await withTaskGroup(of: Void.self) { group in
            for data in packets {
                for host in hosts {
                    for port: UInt16 in [9, 7] {
                        group.addTask { await WakeMac.sendUDP(data, host: host, port: port) }
                    }
                }
            }
        }
    }

    nonisolated private static func sendUDP(_ data: Data, host: String, port: UInt16) async {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .udp)
        let once = Once()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data, completion: .contentProcessed { _ in
                        once.run { connection.cancel(); continuation.resume() }
                    })
                case .failed, .cancelled:
                    once.run { continuation.resume() }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                once.run { connection.cancel(); continuation.resume() }
            }
        }
    }

    /// Wakes it and waits (up to about 45 seconds) for Life Dashboard on the Mac to answer.
    static func wake() async -> Bool {
        for attempt in 0..<23 {
            if attempt % 4 == 0 { await sendPackets() }
            if (try? await LinkClient.shared.call("mac.get", as: MacDTO.self, timeout: 3)) != nil { return true }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return false
    }
}

/// Runs something once, whichever of several callbacks gets there first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}
