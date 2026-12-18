import Foundation
import CoreBluetooth
import UIKit

/// For Tap In's "My room" on the Mac. The Mac sends out a small Bluetooth beacon; this keeps a
/// connection to it, and every time the Mac nudges (about every 8 seconds) reads how strong
/// the signal is here and tells the Mac over the encrypted link ("room.signal"). It keeps
/// working in the background: iOS wakes the app for each nudge, and reconnects by itself when
/// you come back in range. Nothing is sent anywhere but your own Mac.
@MainActor
final class RoomReporter: NSObject, ObservableObject {
    static let shared = RoomReporter()
    static let service = CBUUID(string: "C6E4F1A2-5B7D-4E3A-9F21-7D0B3A9E5C41")
    static let tick = CBUUID(string: "C6E4F1A3-5B7D-4E3A-9F21-7D0B3A9E5C41")

    @Published private(set) var status = "Not started"
    @Published private(set) var lastLevel: Int?

    private var central: CBCentralManager?
    private var mac: CBPeripheral?
    private var lastSent = Date.distantPast
    private var sending = false
    // A quick run of readings for teaching a room (More, Rooms).
    private var burst: [Int] = []
    private var burstTarget = 0
    private var burstDone: (([Int]) -> Void)?

    /// Takes `count` signal readings as fast as Bluetooth allows (a few seconds at most).
    func sampleBurst(count: Int = 12) async -> [Int] {
        start()
        guard let mac, mac.state == .connected, burstDone == nil else { return [] }
        return await withCheckedContinuation { continuation in
            burst = []
            burstTarget = count
            burstDone = { continuation.resume(returning: $0) }
            mac.readRSSI()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                self.finishBurst()
            }
        }
    }

    private func finishBurst() {
        guard let done = burstDone else { return }
        burstDone = nil
        done(burst)
    }

    private func reading(_ level: Int) {
        if burstDone != nil {
            burst.append(level)
            if burst.count >= burstTarget { finishBurst() } else { mac?.readRSSI() }
        } else {
            send(level)
        }
    }

    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "LifeDashboard.room"])
    }

    private func connectOrScan() {
        guard let central, central.state == .poweredOn else { return }
        if let mac {
            if mac.state == .disconnected { central.connect(mac) }
            return
        }
        if let known = central.retrieveConnectedPeripherals(withServices: [Self.service]).first {
            adopt(known)
            central.connect(known)
            return
        }
        central.scanForPeripherals(withServices: [Self.service])
        status = "Looking for your Mac"
    }

    private func adopt(_ peripheral: CBPeripheral) {
        mac = peripheral
        peripheral.delegate = self
    }

    private func send(_ level: Int) {
        lastLevel = level
        guard LinkClient.shared.isPaired, !sending, Date().timeIntervalSince(lastSent) > 5 else { return }
        sending = true
        lastSent = Date()
        // A few seconds of background time to deliver it.
        let task = UIApplication.shared.beginBackgroundTask(withName: "Room signal") {}
        Task { @MainActor in
            _ = try? await LinkClient.shared.call("room.signal", ["level": .number(Double(level))], as: NoteDTO.self, timeout: 8)
            // While awake anyway: any new movement on the security camera (at most every 20 s).
            await CameraAlerts.shared.check()
            self.sending = false
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    // Called on the main queue (the manager was made with queue: .main).

    private func stateChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn: connectOrScan()
        case .poweredOff: status = "Bluetooth is off"
        case .unauthorized: status = "Bluetooth isn't allowed for Life Dashboard (Settings, Life Dashboard)"
        default: status = "Waiting for Bluetooth"
        }
    }

    private func restored(_ peripherals: [CBPeripheral]) {
        if let first = peripherals.first { adopt(first) }
    }

    private func found(_ peripheral: CBPeripheral) {
        central?.stopScan()
        adopt(peripheral)
        central?.connect(peripheral)
        status = "Connecting to your Mac"
    }

    private func connected(_ peripheral: CBPeripheral) {
        status = "Connected to your Mac"
        peripheral.discoverServices([Self.service])
    }

    private func lost(_ peripheral: CBPeripheral) {
        status = "Your Mac is out of range"
        // Waits as long as it takes, and connects again when you're back in range.
        central?.connect(peripheral)
    }
}

extension RoomReporter: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated { self.stateChanged(state) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        MainActor.assumeIsolated { self.restored(peripherals) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated { self.found(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { self.connected(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { self.lost(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { self.lost(peripheral) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] where service.uuid == RoomReporter.service {
            peripheral.discoverCharacteristics([RoomReporter.tick], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] where characteristic.uuid == RoomReporter.tick {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    /// The Mac's nudge: measure now.
    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        peripheral.readRSSI()
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let level = RSSI.intValue
        guard level < 0, level > -127 else { return }
        MainActor.assumeIsolated { self.reading(level) }
    }
}
