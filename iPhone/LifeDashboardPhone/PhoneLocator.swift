import SwiftUI
import CoreLocation
import UIKit

/// For the Find My tab on the Mac: this iPhone's location and battery, sent only to your own
/// Mac over the encrypted link ("findmy.report"). Off until switched on under More, Find My.
/// With "Always" allowed it keeps up in the background through significant location changes
/// (a few hundred metres), and sends a fresh fix whenever the app is opened.
@MainActor
final class PhoneLocator: NSObject, ObservableObject {
    static let shared = PhoneLocator()

    @Published private(set) var isOn: Bool
    @Published private(set) var status = ""
    @Published private(set) var lastSent: Date?
    @Published private(set) var authorization: CLAuthorizationStatus

    private let manager = CLLocationManager()
    private var lastSentLocation: CLLocation?
    private var sending = false

    private override init() {
        isOn = UserDefaults.standard.bool(forKey: "findMy.on")
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.pausesLocationUpdatesAutomatically = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        if isOn { begin() }
    }

    func turnOn() {
        isOn = true
        UserDefaults.standard.set(true, forKey: "findMy.on")
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if manager.authorizationStatus == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
        }
        begin()
    }

    func turnOff() {
        isOn = false
        UserDefaults.standard.set(false, forKey: "findMy.on")
        manager.stopMonitoringSignificantLocationChanges()
        status = "Not sharing"
    }

    /// When the app comes to the front: one fresh fix.
    func refreshNow() {
        guard isOn else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: break
        }
    }

    private func begin() {
        guard isOn else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways:
            manager.startMonitoringSignificantLocationChanges()
            manager.requestLocation()
            status = "Sharing with your \(Words.computer), also in the background"
        case .authorizedWhenInUse:
            manager.requestLocation()
            // Second step of Apple's two-step permission: ask for Always now.
            manager.requestAlwaysAuthorization()
            status = "Sharing while the app is open. Allow Always in Settings, Life Dashboard, Location, for the background."
        case .denied, .restricted:
            status = "Location is off for Life Dashboard. Turn it on in Settings, Life Dashboard, Location."
        default:
            status = "Waiting for location permission"
        }
    }

    private func send(_ location: CLLocation) {
        guard isOn, LinkClient.shared.isPaired, !sending else { return }
        // Skip near-duplicates sent in the last minute.
        if let previous = lastSentLocation, let at = lastSent, Date().timeIntervalSince(at) < 60,
           location.distance(from: previous) < 25 { return }
        sending = true
        let device = UIDevice.current
        let battery = device.batteryLevel >= 0 ? Double(device.batteryLevel) : -1
        let charging = device.batteryState == .charging || device.batteryState == .full
        let params: [String: JSONValue] = [
            "latitude": .number(location.coordinate.latitude),
            "longitude": .number(location.coordinate.longitude),
            "accuracy": .number(location.horizontalAccuracy),
            "battery": .number(battery),
            "charging": .bool(charging),
            "at": .number(location.timestamp.timeIntervalSince1970),
        ]
        let task = UIApplication.shared.beginBackgroundTask(withName: "Find My report") {}
        Task { @MainActor in
            do {
                _ = try await LinkClient.shared.call("findmy.report", params, as: NoteDTO.self, timeout: 10)
                self.lastSent = Date()
                self.lastSentLocation = location
            } catch {
                self.status = "Couldn't reach your \(Words.computer). It'll try again next time you move or open the app."
            }
            // While awake anyway: any new movement on the security camera (at most every 20 s).
            await CameraAlerts.shared.check()
            self.sending = false
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func authorizationChanged(_ status: CLAuthorizationStatus) {
        authorization = status
        begin()
    }
}

extension PhoneLocator: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.authorizationChanged(status) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.send(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.status = "Couldn't get a location just now." }
    }
}

/// More, Find My: switching location sharing with the Mac on and off.
struct FindMySection: View {
    @ObservedObject private var locator = PhoneLocator.shared

    var body: some View {
        Section {
            if locator.isOn {
                LabeledContent("Last sent") {
                    Text(locator.lastSent.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet")
                }
                if !locator.status.isEmpty {
                    Text(locator.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Send now") { locator.refreshNow() }
                Button("Stop sharing", role: .destructive) { locator.turnOff() }
            } else {
                Button("Share this iPhone's location with your \(Words.computer)") { locator.turnOn() }
            }
        } header: {
            Text("Find My")
        } footer: {
            Text("Shows this iPhone on the Find My tab on your \(Words.computer), with its battery. It goes only to your \(Words.computer), over the encrypted link the app already uses.")
        }
    }
}
