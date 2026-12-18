import SwiftUI
import Combine
import CoreGraphics

// MARK: - How strong your phone's signal is

/// Your phone's signal, as "My room" sees it. It comes from RoomBeacon: the Life Dashboard
/// iPhone app measures this Mac's Bluetooth beacon and reports the strength over the encrypted
/// iPhone link. Walls cut Bluetooth sharply, so it tells your room from the hallway in a way
/// location never can (GPS is good to 5 to 50 m indoors).
enum PhoneSignal {
    enum Reading: Equatable {
        /// No phone: out of Bluetooth range, or the iPhone app isn't running.
        case unreachable
        /// Connected, but no fresh reading yet.
        case unknown
        /// Signal strength in dBm: about -45 next to the Mac, -90 through a couple of walls.
        case level(Int)
    }
}

// MARK: - Your room

/// Tap In for one room rather than the whole house. Once it knows how strong your phone's
/// signal is at the far end of your room and just outside the door, it:
/// - puts the Mac into Away mode when your phone has been outside the room for a couple of
///   minutes and nobody is using the Mac;
/// - after that, lets you back in when your phone is back in the room (two fresh readings in a
///   row, each sealed by your paired iPhone);
/// - makes "arrive by location" wait until your phone is in your room, not just in the house.
@MainActor
final class RoomPresence: ObservableObject {
    static let shared = RoomPresence()

    enum Spot { case inside, outside }

    struct Entry: Identifiable {
        let id = UUID()
        var date: Date
        var text: String
    }

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: K.on)
            outSince = nil
            if !isOn { forgetRoomExit() }
        }
    }
    /// How long your phone has to be out of the room before the Mac goes into Away mode.
    @Published var leaveMinutes: Int { didSet { defaults.set(leaveMinutes, forKey: K.minutes) } }
    @Published private(set) var insideLevel: Int?
    @Published private(set) var outsideLevel: Int?
    @Published private(set) var lastReading: PhoneSignal.Reading?
    @Published private(set) var lastReadAt: Date?
    @Published private(set) var measuring: Spot? = nil
    @Published private(set) var history: [Entry] = []

    private let defaults = UserDefaults.standard
    private var loop: Task<Void, Never>?
    private var outSince: Date?
    private var stateWatch: AnyCancellable?
    /// The report that first said "back in the room", so the second one has to be newer.
    private var insideFrom: Int?

    private enum K {
        static let on = "tapIn.room.on"
        static let minutes = "tapIn.room.leaveMinutes"
        static let inside = "tapIn.room.inside"
        static let outside = "tapIn.room.outside"
        static let leftAt = "tapIn.room.leftAt"
    }

    /// Only a room exit lets the room let you back in, and only for half a day.
    static let returnWindow: TimeInterval = 12 * 3600

    private init() {
        isOn = defaults.bool(forKey: K.on)
        let minutes = defaults.integer(forKey: K.minutes)
        leaveMinutes = minutes == 0 ? 2 : minutes
        insideLevel = defaults.object(forKey: K.inside) as? Int
        outsideLevel = defaults.object(forKey: K.outside) as? Int
    }

    // MARK: Setting it up

    /// The line between "in the room" and "outside", halfway between the two measurements.
    var threshold: Int? {
        guard let inside = insideLevel, let outside = outsideLevel, inside - outside >= 4 else { return nil }
        return (inside + outside) / 2
    }

    var calibrationProblem: String? {
        guard let inside = insideLevel, let outside = outsideLevel else {
            return "Measure both spots first."
        }
        if inside - outside < 4 {
            return "Those two readings are too close (\(inside) and \(outside) dBm) to tell your room apart. Measure outside again with the door shut, a couple of steps further away."
        }
        return nil
    }

    var isReady: Bool {
        isOn && threshold != nil && TapIn.shared.isOn && RoomBeacon.shared.hasHeardFromPhone
    }

    /// Takes the iPhone's readings for about 25 seconds where you're standing and keeps the result.
    func calibrate(_ spot: Spot) {
        guard measuring == nil else { return }
        guard RoomBeacon.shared.hasHeardFromPhone else {
            note("Open Life Dashboard on your iPhone first, so it can find this Mac.")
            return
        }
        measuring = spot
        Task { @MainActor in
            let beacon = RoomBeacon.shared
            var levels: [Int] = []
            var seen = beacon.reportCount
            for _ in 0..<25 {
                try? await Task.sleep(for: .seconds(1))
                if beacon.reportCount != seen, case .level(let value) = beacon.reading {
                    levels.append(value)
                    seen = beacon.reportCount
                }
            }
            measuring = nil
            guard levels.count >= 2 else {
                note("Not enough readings from your iPhone there. Keep Bluetooth on and the Life Dashboard app installed, and try again.")
                return
            }
            let average = levels.reduce(0, +) / levels.count
            switch spot {
            case .inside:
                insideLevel = average
                defaults.set(average, forKey: K.inside)
                note("Far end of your room: \(average) dBm.")
            case .outside:
                outsideLevel = average
                defaults.set(average, forKey: K.outside)
                note("Just outside your door: \(average) dBm.")
            }
            if let problem = calibrationProblem, insideLevel != nil, outsideLevel != nil { note(problem) }
        }
    }

    // MARK: Watching

    func start() {
        RoomBeacon.shared.start()
        stateWatch = TapIn.shared.$state.sink { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                if state == .home { self.forgetRoomExit() }
                self.outSince = nil
            }
        }
        guard loop == nil else { return }
        loop = Task { @MainActor in
            while !Task.isCancelled {
                self.check()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func check() {
        guard isReady, measuring == nil, let threshold else { return }
        let tapIn = TapIn.shared
        let beacon = RoomBeacon.shared
        let reading = beacon.reading
        lastReading = reading
        lastReadAt = Date()

        switch tapIn.state {
        case .home:
            insideFrom = nil
            guard isOutside(reading, threshold: threshold) else {
                if case .level = reading { outSince = nil }
                return
            }
            let since = outSince ?? Date()
            outSince = since
            let needed = TimeInterval(leaveMinutes * 60)
            guard Date().timeIntervalSince(since) >= needed else { return }
            // Someone using the Mac is at it, wherever the phone is.
            guard Self.idleSeconds >= needed else {
                outSince = nil
                return
            }
            outSince = nil
            note("Your phone left your room \(leaveMinutes) min ago and nobody's at the Mac, so it went into Away mode.")
            tapIn.leave()
            defaults.set(Date().timeIntervalSince1970, forKey: K.leftAt)

        case .away:
            guard let left = leftRoomAt, Date().timeIntervalSince(left) < Self.returnWindow else { return }
            guard isInside(reading, threshold: threshold) else {
                insideFrom = nil
                return
            }
            // Two separate sealed reports from your iPhone, both inside the room.
            guard let first = insideFrom else {
                insideFrom = beacon.reportCount
                return
            }
            guard beacon.reportCount > first else { return }
            insideFrom = nil
            note("Your phone came back into your room, so you're in.")
            forgetRoomExit()
            tapIn.arrive(.room)
        }
    }

    /// For "arrive by location": true once your phone's latest sealed reading is in your room.
    func phoneIsInRoom() async -> Bool {
        guard let threshold else { return false }
        let reading = RoomBeacon.shared.reading
        lastReading = reading
        lastReadAt = Date()
        return isInside(reading, threshold: threshold)
    }

    /// The check arriving by location waits for: your room when room mode is set up,
    /// otherwise just Bluetooth range, as before.
    func arrivalCheck() async -> Bool {
        if isReady { return await phoneIsInRoom() }
        return await TapIn.shared.checkPhone()
    }

    /// When the Mac went into Away mode because you walked out of your room.
    var leftRoomAt: Date? {
        let seconds = defaults.double(forKey: K.leftAt)
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// After leaving home or coming back in some other way, the room no longer lets you in.
    func forgetRoomExit() {
        defaults.removeObject(forKey: K.leftAt)
    }

    // A little margin either side of the line, so standing near it doesn't flip back and forth.
    private func isInside(_ reading: PhoneSignal.Reading, threshold: Int) -> Bool {
        if case .level(let value) = reading { return value >= threshold + 1 }
        return false
    }

    private func isOutside(_ reading: PhoneSignal.Reading, threshold: Int) -> Bool {
        switch reading {
        case .unreachable: return true
        case .unknown: return false
        case .level(let value): return value <= threshold - 2
        }
    }

    func isInsideNow() -> Bool? {
        guard let reading = lastReading, let threshold else { return nil }
        if isInside(reading, threshold: threshold) { return true }
        if isOutside(reading, threshold: threshold) { return false }
        return nil
    }

    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private func note(_ text: String) {
        history.insert(Entry(date: Date(), text: text), at: 0)
        if history.count > 6 { history.removeLast(history.count - 6) }
    }
}

// MARK: - The panel on the Tap In screen

struct RoomPresencePanel: View {
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var room = RoomPresence.shared
    @ObservedObject private var beacon = RoomBeacon.shared

    var body: some View {
        Panel("My room") {
            if let inside = room.isInsideNow(), room.isReady {
                Label(inside ? "Phone in your room" : "Phone outside your room",
                      systemImage: inside ? "door.left.hand.closed" : "door.left.hand.open")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(inside ? Theme.good : .secondary)
            }
        } content: {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Use my room, not the whole house", isOn: $room.isOn)
                        .toggleStyle(.switch)
                    Text("Walk out of your room with your phone and, once it's been gone \(room.leaveMinutes) min and nobody's using the Mac, the Mac goes into Away mode. Bring it back into the room and you're let in. Coming home by location waits until your phone is in your room. The Life Dashboard iPhone app measures this Mac's Bluetooth beacon (walls cut it sharply) and reports over the encrypted iPhone link, so no Bluetooth pairing is needed. Set it up by measuring two spots.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Stepper("Away after \(room.leaveMinutes) min out of the room", value: $room.leaveMinutes, in: 1...15)
                        .disabled(!room.isOn)
                    Label(beacon.status, systemImage: beacon.subscribers > 0 ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                        .font(.callout)
                        .foregroundStyle(beacon.subscribers > 0 ? Theme.good : .secondary)
                    if !beacon.hasHeardFromPhone {
                        warning("Install the updated Life Dashboard on your iPhone and open it once. It finds this Mac by itself and keeps reporting in the background.")
                    }
                    if room.isOn && !tapIn.isOn {
                        warning("Tap In is off, so your room isn't being watched.")
                    }
                    if room.isOn, room.insideLevel != nil, room.outsideLevel != nil, let problem = room.calibrationProblem {
                        warning(problem)
                    }
                    if !room.history.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(room.history) { entry in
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

                VStack(alignment: .leading, spacing: 10) {
                    Text("Set it up with your phone in your hand, unlocked:")
                        .font(.callout)
                    measureRow(1, "Stand at the far end of your room, the spot furthest from the Mac.",
                               spot: .inside, value: room.insideLevel)
                    measureRow(2, "Step just outside your door and close it behind you.",
                               spot: .outside, value: room.outsideLevel)
                    if let threshold = room.threshold {
                        Text("In your room means a signal above \(threshold) dBm.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let reading = room.lastReading, let at = room.lastReadAt {
                        Text("Last reading \(describe(reading)), \(at.formatted(.relative(presentation: .named))).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Each measurement takes about 25 seconds. Measure again if you move the Mac or the furniture.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 430)
            }
        }
    }

    private func measureRow(_ number: Int, _ text: String, spot: RoomPresence.Spot, value: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.ember.opacity(0.15)))
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(room.measuring == spot ? "Measuring…" : (value == nil ? "Measure here" : "Measure again")) {
                        room.calibrate(spot)
                    }
                    .disabled(room.measuring != nil || !beacon.hasHeardFromPhone)
                    if room.measuring == spot {
                        ProgressView().controlSize(.small)
                    } else if let value {
                        Text("\(value) dBm")
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func describe(_ reading: PhoneSignal.Reading) -> String {
        switch reading {
        case .unreachable: return "no iPhone in range"
        case .unknown: return "iPhone connected, waiting for a reading"
        case .level(let value): return "\(value) dBm"
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(Theme.warn)
            .fixedSize(horizontal: false, vertical: true)
    }
}
