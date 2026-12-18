import SwiftUI
import IOBluetooth
import AVFoundation

// MARK: - Your phone nearby

/// Whether your phone is close by, over Bluetooth. Used so that someone at the desk while your
/// phone is in the room (you, most likely) isn't photographed or reported.
enum PhoneNearby {
    struct Device: Identifiable, Hashable {
        var id: String
        var name: String
    }

    /// The Bluetooth devices paired with this Mac. Your iPhone has to be one of them.
    static func pairedDevices() -> [Device] {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return devices
            .compactMap { device -> Device? in
                guard let address = device.addressString, !address.isEmpty else { return nil }
                return Device(id: address, name: device.name ?? address)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// True when the phone is connected, or answers a short Bluetooth call (three seconds at most).
    static func isNearby(address: String) async -> Bool {
        guard !address.isEmpty else { return false }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let device = IOBluetoothDevice(addressString: address) else {
                    continuation.resume(returning: false)
                    return
                }
                if device.isConnected() {
                    continuation.resume(returning: true)
                    return
                }
                // 4800 slots of 0.625 ms: about three seconds before giving up.
                let result = device.openConnection(nil, withPageTimeout: 4800, authenticationRequired: false)
                let reached = result == kIOReturnSuccess
                if reached { _ = device.closeConnection() }
                continuation.resume(returning: reached)
            }
        }
    }
}

// MARK: - The alarm

/// A loud siren from the Mac's speakers, at full volume, for up to a minute.
/// The volume goes back to where it was when it stops.
@MainActor
final class MacAlarm {
    static let shared = MacAlarm()

    private var player: AVAudioPlayer?
    private var savedVolume: Int?
    private var stopTask: Task<Void, Never>?

    var isRinging: Bool { player?.isPlaying == true }

    private init() {}

    func ring(for seconds: Double = 60) {
        stopTask?.cancel()
        if player == nil {
            guard let made = try? AVAudioPlayer(data: MacAlarm.siren()) else { return }
            made.numberOfLoops = -1
            player = made
        }
        let needsSaving = savedVolume == nil
        Task { @MainActor in
            if needsSaving { MacAlarm.shared.savedVolume = await MacActions.volume() }
            await MacActions.setMuted(false)
            await MacActions.setVolume(100)
        }
        player?.play()
        TapIn.shared.alarmRinging = true
        stopTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            MacAlarm.shared.stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        TapIn.shared.alarmRinging = false
        guard let player else { return }
        player.stop()
        self.player = nil
        if let level = savedVolume {
            savedVolume = nil
            Task { await MacActions.setVolume(level) }
        }
    }

    /// One second of a rising and falling tone, as a WAV file in memory, looped while ringing.
    static func siren() -> Data {
        let rate = 22050
        let count = rate
        var samples = [Int16](repeating: 0, count: count)
        var phase = 0.0
        for index in 0..<count {
            let t = Double(index) / Double(rate)
            let sweep = t < 0.5 ? t / 0.5 : (1 - t) / 0.5
            let frequency = 650 + 650 * sweep
            phase += 2 * Double.pi * frequency / Double(rate)
            samples[index] = Int16(sin(phase) * 0.9 * Double(Int16.max))
        }

        var data = Data()
        func put32(_ value: UInt32) {
            var little = value.littleEndian
            data.append(Data(bytes: &little, count: 4))
        }
        func put16(_ value: UInt16) {
            var little = value.littleEndian
            data.append(Data(bytes: &little, count: 2))
        }
        let byteCount = UInt32(count * 2)
        data.append(contentsOf: Array("RIFF".utf8))
        put32(36 + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        put32(16)
        put16(1)                      // PCM
        put16(1)                      // mono
        put32(UInt32(rate))
        put32(UInt32(rate * 2))       // bytes per second
        put16(2)                      // bytes per frame
        put16(16)                     // bits per sample
        data.append(contentsOf: Array("data".utf8))
        put32(byteCount)
        for sample in samples {
            put16(UInt16(bitPattern: sample))
        }
        return data
    }
}

// MARK: - Commands from your phone, from anywhere

/// What your phone can ask the Mac to do while you're away.
struct RemoteCommand {
    enum Kind: String {
        /// Sound the siren and show the warning.
        case alarm
        /// Stop the siren and clear the screen message.
        case stop
        /// Show the warning without a sound.
        case warn
        /// Show your own words.
        case say
    }

    var kind: Kind
    var token: String
    var text: String

    /// Either "tapin <command> <token> [words]" (what the alert's buttons send) or
    /// JSON {"cmd": ..., "token": ..., "text": ...} (what the Shortcut sends).
    static func parse(_ message: String) -> RemoteCommand? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let name = json["cmd"] as? String,
           let kind = Kind(rawValue: name.lowercased()),
           let token = json["token"] as? String {
            return RemoteCommand(kind: kind, token: token, text: json["text"] as? String ?? "")
        }
        let words = trimmed.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true).map(String.init)
        guard words.count >= 3, words[0].lowercased() == "tapin",
              let kind = Kind(rawValue: words[1].lowercased()) else { return nil }
        return RemoteCommand(kind: kind, token: words[2], text: words.count > 3 ? words[3] : "")
    }
}

/// Your phone can't reach the Mac directly when you're out, so commands go through a second
/// private ntfy topic. While you're away the Mac checks it every ten seconds. Every command
/// must carry your Tap In token, so knowing the topic alone isn't enough.
@MainActor
final class CommandRelay {
    static let shared = CommandRelay()

    private var task: Task<Void, Never>?
    private var since = ""
    private var seen = Set<String>()

    var isRunning: Bool { task != nil }

    private init() {}

    func start() {
        guard task == nil else { return }
        since = String(Int(Date().timeIntervalSince1970))
        task = Task { @MainActor in
            while !Task.isCancelled {
                await CommandRelay.shared.poll()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        seen = []
    }

    private func poll() async {
        let topic = TapIn.shared.commandTopic
        guard !topic.isEmpty,
              var parts = URLComponents(url: PushAlert.server.appendingPathComponent(topic).appendingPathComponent("json"),
                                        resolvingAgainstBaseURL: false) else { return }
        parts.queryItems = [URLQueryItem(name: "poll", value: "1"), URLQueryItem(name: "since", value: since)]
        guard let url = parts.url else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: result.0, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  json["event"] as? String == "message",
                  let id = json["id"] as? String,
                  !seen.contains(id) else { continue }
            seen.insert(id)
            since = id
            if let message = json["message"] as? String, let command = RemoteCommand.parse(message) {
                TapIn.shared.remote(command)
            } else if let message = json["message"] as? String, let place = PlaceCommand.parse(message) {
                // "arrived" or "left" from your iPhone's location automations.
                LocationTapIn.shared.handle(place)
            }
        }
    }
}
