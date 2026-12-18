import Foundation
import CoreBluetooth

/// A small Bluetooth beacon from this Mac, for "My room". iPhones won't pair with a Mac over
/// plain Bluetooth, so instead the Life Dashboard iPhone app connects to this beacon, reads how
/// strong it is every few seconds, and reports the strength back over the encrypted iPhone
/// link (PhoneRPC "room.signal"). Only a paired phone's sealed reports count, so nothing near
/// the Mac can fake being your phone. The beacon itself carries no data about you.
@MainActor
final class RoomBeacon: NSObject, ObservableObject {
    static let shared = RoomBeacon()
    static let service = CBUUID(string: "C6E4F1A2-5B7D-4E3A-9F21-7D0B3A9E5C41")
    static let tick = CBUUID(string: "C6E4F1A3-5B7D-4E3A-9F21-7D0B3A9E5C41")

    @Published private(set) var status = "Starting"
    @Published private(set) var subscribers = 0
    @Published private(set) var lastLevel: Int?
    @Published private(set) var lastReportAt: Date?
    /// Goes up by one with each report, so two readings can be told apart.
    private(set) var reportCount = 0

    private var manager: CBPeripheralManager?
    private var characteristic: CBMutableCharacteristic?
    private var ticker: Task<Void, Never>?
    private var lostAt: Date?

    func start() {
        guard manager == nil else { return }
        manager = CBPeripheralManager(delegate: self, queue: .main)
    }

    /// A sealed report from the paired iPhone: the beacon's strength where the phone is, in dBm.
    func report(level: Int, device: String) {
        guard level < 0, level > -127 else { return }
        lastLevel = level
        lastReportAt = Date()
        reportCount += 1
        // Find My, Indoors: which room the phone is in.
        HomeLocator.shared.observe(level)
    }

    var hasHeardFromPhone: Bool { lastReportAt != nil }

    /// What "My room" goes by: a fresh report, or no phone at all.
    var reading: PhoneSignal.Reading {
        let now = Date()
        if let at = lastReportAt, let level = lastLevel, now.timeIntervalSince(at) < 35,
           lostAt.map({ $0 < at }) ?? true {
            return .level(level)
        }
        guard let at = lastReportAt else { return .unreachable }
        if subscribers == 0 { return .unreachable }
        if now.timeIntervalSince(at) > 90 { return .unreachable }
        return .unknown
    }

    private func powerChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            guard characteristic == nil, let manager else { return }
            let tick = CBMutableCharacteristic(type: Self.tick, properties: [.notify, .read], value: nil, permissions: [.readable])
            let service = CBMutableService(type: Self.service, primary: true)
            service.characteristics = [tick]
            characteristic = tick
            manager.add(service)
            status = "Getting ready"
        case .poweredOff:
            status = "Bluetooth is off on this Mac"
            characteristic = nil
        case .unauthorized:
            status = "Life Dashboard isn't allowed to use Bluetooth (System Settings, Privacy & Security, Bluetooth)"
        case .unsupported:
            status = "This Mac can't send a Bluetooth beacon"
        default:
            status = "Waiting for Bluetooth"
        }
    }

    private func serviceAdded(_ error: Error?) {
        guard error == nil, let manager else {
            status = "Couldn't start the beacon: \(error?.localizedDescription ?? "unknown")"
            return
        }
        manager.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [Self.service],
            CBAdvertisementDataLocalNameKey: "Life Dashboard",
        ])
        status = "Ready for your iPhone"
    }

    private func subscribed() {
        subscribers += 1
        status = "Your iPhone is connected"
        guard ticker == nil else { return }
        // A nudge every 8 seconds wakes the iPhone app to measure and report.
        ticker = Task { @MainActor in
            while !Task.isCancelled {
                if let manager = self.manager, let characteristic = self.characteristic, self.subscribers > 0 {
                    let stamp = Data(String(Int(Date().timeIntervalSince1970)).utf8)
                    _ = manager.updateValue(stamp, for: characteristic, onSubscribedCentrals: nil)
                }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func unsubscribed() {
        subscribers = max(0, subscribers - 1)
        lostAt = Date()
        if subscribers == 0 {
            status = "Your iPhone is out of range"
            ticker?.cancel()
            ticker = nil
        }
    }
}

extension RoomBeacon: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let state = peripheral.state
        MainActor.assumeIsolated { self.powerChanged(state) }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        MainActor.assumeIsolated { self.serviceAdded(error) }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        MainActor.assumeIsolated { self.subscribed() }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        MainActor.assumeIsolated { self.unsubscribed() }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        request.value = Data(String(Int(Date().timeIntervalSince1970)).utf8)
        peripheral.respond(to: request, withResult: .success)
    }
}
