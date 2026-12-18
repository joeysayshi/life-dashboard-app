import SwiftUI

// MARK: - Arrive and leave by location

/// What your iPhone says when it gets home or leaves: "arrived" or "left".
///
/// It comes through the same private command topic as the alert's buttons, so it reaches the
/// Mac from anywhere, even when your phone is already off the home Wi-Fi. Every one must
/// carry your Tap In token, so knowing the topic alone isn't enough.
struct PlaceCommand {
    enum Kind: String {
        case arrived, left
    }

    var kind: Kind
    var token: String

    /// Either JSON {"cmd": "arrived" or "left", "token": ...} (what the Shortcut sends) or
    /// "tapin arrived <token>" as plain text.
    static func parse(_ message: String) -> PlaceCommand? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let name = json["cmd"] as? String,
           let kind = Kind(rawValue: name.lowercased()),
           let token = json["token"] as? String {
            return PlaceCommand(kind: kind, token: token)
        }
        let words = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard words.count == 3, words[0].lowercased() == "tapin",
              let kind = Kind(rawValue: words[1].lowercased()) else { return nil }
        return PlaceCommand(kind: kind, token: words[2])
    }
}

/// Tap In without the sticker: your iPhone's own "arrive home" and "leave home" automations
/// tell the Mac where you are.
///
/// Leaving puts the Mac in Away mode, unless your phone still answers over Bluetooth (then it
/// was a false alarm and you're still here). Arriving never lifts the lock on its own: the Mac
/// waits until your phone is in Bluetooth range, so the lock goes when you're at the door, not
/// when you turn into the street. Both are off until you switch them on.
@MainActor
final class LocationTapIn: ObservableObject {
    static let shared = LocationTapIn()

    /// Mac-only settings, so they live in UserDefaults.
    @Published var leaveOn: Bool {
        didSet {
            defaults.set(leaveOn, forKey: K.leave)
            keepRelay()
        }
    }
    @Published var arriveOn: Bool {
        didSet {
            defaults.set(arriveOn, forKey: K.arrive)
            if !arriveOn { stopWaiting("Arriving by location is off.") }
        }
    }

    /// What happened last, in a few words.
    @Published private(set) var status = ""
    /// The last few things your phone said, newest first.
    @Published private(set) var history: [Entry] = []
    @Published private(set) var isWaiting = false

    struct Entry: Identifiable, Hashable {
        let id = UUID()
        var date: Date
        var text: String
    }

    /// How long to keep looking for your phone after it says you've arrived.
    static let waitMinutes = 15

    private let defaults = UserDefaults.standard
    private var waitTask: Task<Void, Never>?

    private enum K {
        static let leave = "tapIn.location.leave"
        static let arrive = "tapIn.location.arrive"
    }

    private init() {
        leaveOn = defaults.bool(forKey: K.leave)
        arriveOn = defaults.bool(forKey: K.arrive)
    }

    // MARK: The relay

    /// The command topic is normally only checked while you're away. To hear "left" it has to
    /// be checked while you're home too, but only when leaving by location is on.
    func keepRelay() {
        let tapIn = TapIn.shared
        guard tapIn.state == .home else { return }
        if tapIn.isOn && leaveOn {
            CommandRelay.shared.start()
        } else {
            CommandRelay.shared.stop()
        }
    }

    // MARK: What your phone said

    func handle(_ command: PlaceCommand) {
        let tapIn = TapIn.shared
        guard tapIn.isOn, !tapIn.token.isEmpty, TapInServer.same(command.token, tapIn.token) else { return }
        switch command.kind {
        case .left: phoneLeft()
        case .arrived: phoneArrived()
        }
    }

    private func phoneLeft() {
        let tapIn = TapIn.shared
        stopWaiting(nil)
        guard leaveOn else {
            note("Your phone said you left, but leaving by location is off.")
            return
        }
        guard tapIn.state == .home else {
            // Out of the house now, so coming back into your room alone mustn't let anyone in.
            RoomPresence.shared.forgetRoomExit()
            note("Your phone said you left. The Mac was already in Away mode.")
            return
        }
        guard !tapIn.phoneAddress.isEmpty else {
            note("Your phone said you left, so the Mac went into Away mode.")
            tapIn.leave()
            return
        }
        // A wobbly location can say you left while you're sitting here, so ask the phone first.
        note("Your phone said you left. Checking it isn't still next to the Mac…")
        Task { @MainActor in
            let near = await TapIn.shared.checkPhone()
            guard TapIn.shared.state == .home, LocationTapIn.shared.leaveOn else { return }
            if near {
                LocationTapIn.shared.note("Your phone said you left, but it still answers over Bluetooth, so the Mac stayed as it was.")
            } else {
                LocationTapIn.shared.note("Your phone said you left, so the Mac went into Away mode.")
                TapIn.shared.leave()
            }
        }
    }

    private func phoneArrived() {
        let tapIn = TapIn.shared
        guard arriveOn else {
            note("Your phone said you're home, but arriving by location is off.")
            return
        }
        guard tapIn.state == .away else {
            note("Your phone said you're home. The Mac was already unlocked.")
            return
        }
        guard !tapIn.phoneAddress.isEmpty else {
            note("Your phone said you're home, but no phone is chosen for the Bluetooth check, so the lock stays. Choose it under \"When your phone is nearby\".")
            return
        }
        guard waitTask == nil else { return }
        note("Your phone said you're nearly home. The lock goes when it's in Bluetooth range.")
        isWaiting = true
        waitTask = Task { @MainActor in
            let giveUp = Date().addingTimeInterval(TimeInterval(LocationTapIn.waitMinutes * 60))
            while !Task.isCancelled, Date() < giveUp {
                guard TapIn.shared.state == .away, LocationTapIn.shared.arriveOn else { break }
                // With room mode set up, that means in your room, not just in Bluetooth range.
                if await RoomPresence.shared.arrivalCheck() {
                    guard !Task.isCancelled, TapIn.shared.state == .away else { break }
                    LocationTapIn.shared.finishWaiting("Your phone is in range, so you're in.")
                    TapIn.shared.arrive(.location)
                    return
                }
                try? await Task.sleep(for: .seconds(5))
            }
            guard !Task.isCancelled else { return }
            if TapIn.shared.state == .away {
                LocationTapIn.shared.finishWaiting("Your phone didn't come into Bluetooth range within \(LocationTapIn.waitMinutes) minutes, so the lock stayed. Tap your tag or use your password.")
            } else {
                LocationTapIn.shared.finishWaiting(nil)
            }
        }
    }

    /// From the Tap In screen, or when arriving by location is switched off.
    func stopWaiting(_ reason: String?) {
        guard waitTask != nil else { return }
        waitTask?.cancel()
        finishWaiting(reason)
    }

    private func finishWaiting(_ text: String?) {
        waitTask = nil
        isWaiting = false
        if let text { note(text) }
    }

    private func note(_ text: String) {
        status = text
        history.insert(Entry(date: Date(), text: text), at: 0)
        if history.count > 6 { history.removeLast(history.count - 6) }
    }
}

// MARK: - The panel on the Tap In screen

struct LocationTapInPanel: View {
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var location = LocationTapIn.shared
    @State private var copied: String? = nil

    private var relayAddress: String {
        tapIn.commandTopic.isEmpty ? "" : PushAlert.server.appendingPathComponent(tapIn.commandTopic).absoluteString
    }

    var body: some View {
        Panel("Arrive and leave by location") {
            if location.isWaiting {
                Button("Stop waiting") { location.stopWaiting("Stopped waiting for your phone.") }
                    .buttonStyle(.link)
            }
        } content: {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Go into Away mode when my iPhone leaves home", isOn: $location.leaveOn)
                        .toggleStyle(.switch)
                    Toggle("Let me in when my iPhone gets home and is in Bluetooth range", isOn: $location.arriveOn)
                        .toggleStyle(.switch)
                    Text("No sticker needed. Your iPhone's own Arrive and Leave automations tell the Mac. Arriving never unlocks on location alone: the Mac waits up to \(LocationTapIn.waitMinutes) minutes for your phone to answer over Bluetooth, so the lock goes when you're at the door. Leaving is ignored if your phone still answers, in case the location wobbles.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if tapIn.phoneAddress.isEmpty && location.arriveOn {
                        Label("Choose your phone under \"When your phone is nearby\" first, or arriving can't let you in.", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !tapIn.isOn && (location.leaveOn || location.arriveOn) {
                        Label("Tap In is off, so your phone isn't being listened to.", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(Theme.warn)
                    }
                    if location.history.isEmpty {
                        Text("Nothing from your phone yet.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(location.history) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .frame(width: 64, alignment: .leading)
                                    Text(entry.text)
                                        .font(.callout)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    step(1, "In Shortcuts on your iPhone, go to Automation, tap + and choose Leave. Pick your home, and choose Run Immediately.")
                    step(2, "Add Get Contents of URL with the address below. Set Method to POST and Request Body to JSON.")
                    step(3, "Add two text fields: cmd with the value left, and token with your token.")
                    step(4, "Do the same again with Arrive, and cmd set to arrived.")
                    copyRow(label: "Address", value: relayAddress, key: "relay")
                    copyRow(label: "Token", value: tapIn.token, key: "token", secret: true)
                    Text("This goes through your private ntfy command topic, so it works on mobile data too. While leaving by location is on, the Mac checks that topic every ten seconds, even while you're home.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 430)
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.ember.opacity(0.15)))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyRow(label: String, value: String, key: String, secret: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Text(secret ? String(repeating: "•", count: 16) : value)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == key ? "Copied" : "Copy") {
                MacActions.copyToClipboard(value)
                copied = key
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if copied == key { copied = nil }
                }
            }
            .disabled(value.isEmpty)
        }
    }
}
