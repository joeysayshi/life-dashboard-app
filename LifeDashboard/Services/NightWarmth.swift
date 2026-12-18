import SwiftUI
import AppKit
import Combine

// MARK: - Night Shift, from the app

/// Talks to Night Shift through macOS's own CoreBrightness framework (CBBlueLightClient), the same
/// way the brightness sliders use DisplayServices. Looked up once; if macOS doesn't offer it,
/// `available` is false and nothing is ever called.
@MainActor
final class NightShiftClient {
    static let shared = NightShiftClient()

    private typealias GetStatus = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> ObjCBool
    private typealias GetStrength = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> ObjCBool
    private typealias SetStrength = @convention(c) (AnyObject, Selector, Float, ObjCBool) -> ObjCBool
    private typealias SetEnabled = @convention(c) (AnyObject, Selector, ObjCBool) -> ObjCBool

    private let client: NSObject?

    private init() {
        _ = Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load()
        if let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type {
            client = type.init()
        } else {
            client = nil
        }
    }

    /// Finds one of the client's methods and hands back something callable.
    private func method<T>(_ name: String, as type: T.Type) -> (selector: Selector, call: T)? {
        guard let client else { return nil }
        let selector = NSSelectorFromString(name)
        guard client.responds(to: selector),
              let found = class_getInstanceMethod(Swift.type(of: client), selector) else { return nil }
        return (selector, unsafeBitCast(method_getImplementation(found), to: T.self))
    }

    /// True when this Mac lets the app read and set Night Shift.
    lazy var available: Bool = {
        method("setStrength:commit:", as: SetStrength.self) != nil
            && method("setEnabled:", as: SetEnabled.self) != nil
            && status() != nil
    }()

    /// Whether Night Shift is on, and how warm it is set (0 to 1).
    func status() -> (enabled: Bool, strength: Double)? {
        guard let client, let get = method("getBlueLightStatus:", as: GetStatus.self) else { return nil }
        // Room to spare for macOS's status record; the second byte is "enabled".
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: 128)
        guard get.call(client, get.selector, buffer).boolValue else { return nil }
        let enabled = buffer.load(fromByteOffset: 1, as: UInt8.self) != 0
        var strength: Float = 0
        if let read = method("getStrength:", as: GetStrength.self) {
            _ = read.call(client, read.selector, &strength)
        }
        return (enabled, Double(max(0, min(1, strength))))
    }

    /// How warm the screen is right now: 0 when Night Shift is off.
    func warmth() -> Double? {
        guard let now = status() else { return nil }
        return now.enabled ? now.strength : 0
    }

    /// Sets the warmth: 0 switches Night Shift off, anything else switches it on at that warmth.
    func set(_ warmth: Double) {
        guard let client else { return }
        if warmth < 0.02 {
            if let off = method("setEnabled:", as: SetEnabled.self) {
                _ = off.call(client, off.selector, ObjCBool(false))
            }
            return
        }
        if let strength = method("setStrength:commit:", as: SetStrength.self) {
            _ = strength.call(client, strength.selector, Float(max(0.02, min(1, warmth))), ObjCBool(true))
        }
        if status()?.enabled != true, let on = method("setEnabled:", as: SetEnabled.self) {
            _ = on.call(client, on.selector, ObjCBool(true))
        }
    }

    /// Puts Night Shift back exactly as it was (on or off, and its own warmth).
    func restore(enabled: Bool, strength: Double) {
        guard let client else { return }
        if let set = method("setStrength:commit:", as: SetStrength.self), strength > 0.01 {
            _ = set.call(client, set.selector, Float(min(1, strength)), ObjCBool(true))
        }
        if let toggle = method("setEnabled:", as: SetEnabled.self) {
            _ = toggle.call(client, toggle.selector, ObjCBool(enabled))
        }
    }
}

// MARK: - Warmer colours with the evening brightness

/// Warmer colours with Brightness by time of day: each part of the day (Day, Evening, Night) also
/// has a Night Shift warmth, and the screen eases to it at the same time and over the same
/// change-over as the brightness. "Dim for the evening" and the other quick buttons bring the warmth
/// along. If you change Night Shift yourself (Control Centre or System Settings), it leaves Night
/// Shift alone until the next part of the day. Switching it off (or switching off Brightness by time
/// of day) puts Night Shift back exactly as it was before.
/// Only runs while Brightness by time of day is on. Does nothing while Tap In has you away.
/// Off by default. Mac-only settings in UserDefaults (nightWarmth.*); nothing goes online.
@MainActor
final class NightWarmth: ObservableObject {
    static let shared = NightWarmth()

    private enum K {
        static let on = "nightWarmth.on"
        static let levels = "nightWarmth.levels"
        static let original = "nightWarmth.original"
        static let pausedUntil = "nightWarmth.pausedUntil"
        static let last = "nightWarmth.last"
    }

    /// Day off, Evening a little warm, Night warm.
    static let defaultLevels = [0.0, 0.45, 0.8]

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: K.on)
            if isOn {
                if schedule.isOn { start(saying: "Switched on at \(BrightnessSchedule.time(Date())).") }
            } else {
                putBack(saying: "Switched off at \(BrightnessSchedule.time(Date())). Night Shift is back how you had it.")
            }
        }
    }
    /// Warmth for Day, Evening and Night (same order and ids as the brightness periods), 0 to 1.
    @Published var levels: [Double] {
        didSet {
            defaults.set(levels, forKey: K.levels)
            if running, pausedUntil == nil { tick() }
        }
    }
    /// Set when you changed Night Shift yourself: it rests until then.
    @Published private(set) var pausedUntil: Date?
    /// What happened last time, for the panel.
    @Published private(set) var last: String?

    let available: Bool

    private let defaults = UserDefaults.standard
    private var client: NightShiftClient { NightShiftClient.shared }
    private var schedule: BrightnessSchedule { BrightnessSchedule.shared }
    private var timer: Timer?
    /// The warmth it set last, to notice when someone changes Night Shift by hand.
    private var lastSet: Double?
    private var watching: Set<AnyCancellable> = []
    private var easing: Task<Void, Never>?

    /// True while it's switched on, Brightness by time of day is on and Night Shift can be set.
    var running: Bool { isOn && schedule.isOn && available }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: false])
        available = NightShiftClient.shared.available
        levels = (d.array(forKey: K.levels) as? [Double]).flatMap { $0.count == 3 ? $0 : nil }?
            .map { max(0, min(1, $0)) } ?? Self.defaultLevels
        isOn = d.bool(forKey: K.on)
        let until = d.double(forKey: K.pausedUntil)
        pausedUntil = until > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: until) : nil
        last = d.string(forKey: K.last)

        // Same rhythm as the brightness, so both change together.
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task { @MainActor in NightWarmth.shared.tick() }
        }
        // After waking or tapping back in, start fresh rather than calling macOS's own restore a hand change.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in NightWarmth.shared.refreshSoon(after: 5) }
            }
        }
        TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .filter { $0 == .home }
            .sink { _ in Task { @MainActor in NightWarmth.shared.refreshSoon(after: 3) } }
            .store(in: &watching)
        // Brightness by time of day switched on or off.
        BrightnessSchedule.shared.$isOn
            .removeDuplicates()
            .dropFirst()
            .sink { on in
                Task { @MainActor in
                    let warmth = NightWarmth.shared
                    guard warmth.isOn, warmth.available else { return }
                    if on {
                        warmth.start(saying: "Brightness by time of day switched on, so the warmth follows it again.")
                    } else {
                        warmth.putBack(saying: "Brightness by time of day was switched off, so Night Shift is back how you had it.")
                    }
                }
            }
            .store(in: &watching)
        // "Dim for the evening", "Back on schedule" and the like: bring the warmth along at once.
        BrightnessSchedule.shared.$heldID
            .removeDuplicates()
            .dropFirst()
            .sink { _ in
                Task { @MainActor in
                    let warmth = NightWarmth.shared
                    guard warmth.running else { return }
                    warmth.setPaused(nil)
                    warmth.lastSet = nil
                    warmth.ease(to: warmth.target())
                }
            }
            .store(in: &watching)

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            NightWarmth.shared.tick()
        }
    }

    // MARK: The warmth through the day

    private static func minuteOfDay(_ date: Date) -> Double {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
    }

    func level(for period: BrightnessSchedule.Period) -> Double {
        levels.indices.contains(period.id) ? levels[period.id] : 0
    }

    /// The warmth the schedule wants at this minute, easing in after each start just like the brightness.
    func warmth(atMinute m: Double) -> Double {
        let list = schedule.periods.sorted { $0.minutes < $1.minutes }
        guard !list.isEmpty else { return 0 }
        let index = list.lastIndex { Double($0.minutes) <= m } ?? (list.count - 1)
        let now = list[index]
        let before = list[(index - 1 + list.count) % list.count]
        var since = m - Double(now.minutes)
        if since < 0 { since += 24 * 60 }
        let fade = schedule.fadeMinutes
        if fade > 0, since < Double(fade) {
            let t = since / Double(fade)
            let eased = t * t * (3 - 2 * t)
            return level(for: before) + (level(for: now) - level(for: before)) * eased
        }
        return level(for: now)
    }

    /// What it wants now: a held part of the day ("Dim for the evening") wins, otherwise the schedule.
    func target(at date: Date = Date()) -> Double {
        if let held = schedule.held { return level(for: held) }
        return warmth(atMinute: Self.minuteOfDay(date))
    }

    // MARK: Running

    /// Sets Night Shift to where the schedule wants it, unless it's off, resting or you're away.
    func tick(now: Date = Date()) {
        guard running else { return }
        if TapIn.shared.isOn && TapIn.shared.state == .away { return }

        if let until = pausedUntil {
            if now < until { return }
            setPaused(nil)
            lastSet = nil
            note("Warmth back on schedule at \(BrightnessSchedule.time(now)).")
        }

        guard let current = client.warmth() else { return }
        // Changed by hand since it last set it? Then leave Night Shift alone until the next part of the day.
        if let lastSet, abs(current - lastSet) > 0.04 {
            let upcoming = schedule.next(after: now)
            setPaused(upcoming.date)
            self.lastSet = nil
            note("You changed Night Shift yourself at \(BrightnessSchedule.time(now)), so the warmth is resting until \(upcoming.period.name) at \(BrightnessSchedule.time(upcoming.date)).")
            return
        }

        let wanted = target(at: now)
        if abs(current - wanted) > 0.01 {
            let first = lastSet == nil
            client.set(wanted)
            let period = schedule.held ?? schedule.period(at: now)
            if first || abs(wanted - level(for: period)) < 0.01 {
                note("\(period.name): warmth \(Self.describe(wanted)) at \(BrightnessSchedule.time(now)).")
            }
        }
        lastSet = client.warmth() ?? wanted
    }

    /// Remembers how Night Shift was (once), then follows the schedule.
    private func start(saying text: String) {
        guard available else { return }
        if defaults.object(forKey: K.original) == nil, let now = client.status() {
            defaults.set([now.enabled ? 1.0 : 0.0, now.strength], forKey: K.original)
        }
        setPaused(nil)
        lastSet = nil
        note(text)
        tick()
    }

    /// Puts Night Shift back how it was before this took over.
    private func putBack(saying text: String) {
        easing?.cancel()
        setPaused(nil)
        lastSet = nil
        if available, let original = defaults.array(forKey: K.original) as? [Double], original.count == 2 {
            client.restore(enabled: original[0] > 0.5, strength: original[1])
        }
        defaults.removeObject(forKey: K.original)
        note(text)
    }

    /// "Apply now" / "Resume": back to where the schedule wants it.
    func resume() {
        guard running else { return }
        setPaused(nil)
        lastSet = nil
        note("Warmth put back on schedule at \(BrightnessSchedule.time(Date())).")
        ease(to: target())
    }

    private func refreshSoon(after seconds: Double) {
        lastSet = nil
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            NightWarmth.shared.tick()
        }
    }

    private func setPaused(_ date: Date?) {
        pausedUntil = date
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: K.pausedUntil)
        } else {
            defaults.removeObject(forKey: K.pausedUntil)
        }
    }

    /// A quick, smooth change (about a second) after a button press.
    private func ease(to wanted: Double) {
        easing?.cancel()
        guard running, let start = client.warmth() else { return }
        easing = Task { @MainActor in
            let steps = 10
            for i in 1...steps {
                if Task.isCancelled { return }
                let t = Double(i) / Double(steps)
                let value = start + (wanted - start) * t * t * (3 - 2 * t)
                // Stay on until the last step, so going to "off" doesn't flick off early.
                NightShiftClient.shared.set(i == steps ? wanted : max(value, 0.02))
                try? await Task.sleep(for: .milliseconds(90))
            }
            self.lastSet = NightShiftClient.shared.warmth() ?? wanted
        }
    }

    func restoreDefaults() { levels = Self.defaultLevels }

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }

    static func describe(_ warmth: Double) -> String {
        warmth < 0.02 ? "off" : "\(Int((warmth * 100).rounded()))%"
    }

    /// One line for the panel: what's happening now.
    func headline(now: Date = Date()) -> String {
        guard available else { return "Night Shift can't be set from Life Dashboard on this Mac" }
        guard schedule.isOn else { return "Switch on Brightness by time of day above first" }
        guard isOn else { return "Off: Night Shift is left to macOS" }
        if let until = pausedUntil, until > now {
            return "Resting until \(schedule.next(after: now).period.name) at \(BrightnessSchedule.time(until)), because you changed Night Shift yourself"
        }
        if let held = schedule.held {
            return "Holding \(held.name.lowercased()) warmth, \(Self.describe(level(for: held)))"
        }
        let current = schedule.period(at: now)
        let upcoming = schedule.next(after: now)
        let today = Calendar.current.isDate(upcoming.date, inSameDayAs: now)
        return "\(current.name) now, warmth \(Self.describe(target(at: now))). \(upcoming.period.name) at \(BrightnessSchedule.time(upcoming.date))\(today ? "" : " tomorrow"), \(Self.describe(level(for: upcoming.period)))"
    }
}

// MARK: - In the "Brightness by time of day" panel

/// "Warmer colours too (Night Shift)": a switch and a warmth slider for each part of the day,
/// inside the Brightness by time of day panel on the Control screen.
struct NightWarmthSection: View {
    @ObservedObject private var warmth = NightWarmth.shared
    @ObservedObject private var schedule = BrightnessSchedule.shared
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "thermometer.sun.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.ember))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Warmer colours too (Night Shift)")
                        .font(.body.weight(.semibold))
                    Text(warmth.headline(now: now))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if warmth.running {
                    Button {
                        warmth.resume()
                    } label: {
                        Label(warmth.pausedUntil == nil ? "Apply now" : "Resume", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help("Set Night Shift to where the schedule wants it right now")
                }
                Toggle("Warmer colours too", isOn: $warmth.isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!warmth.available)
                    .help("Make the screen warmer in the evening and at night, along with the brightness")
            }

            if !warmth.available {
                Label("macOS didn't let Life Dashboard reach Night Shift on this Mac, so this can't work here. Night Shift in Control Centre still works as usual.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            } else if warmth.isOn {
                VStack(spacing: 6) {
                    ForEach(schedule.periods) { period in
                        warmthRow(period)
                    }
                }
                .disabled(!schedule.isOn)
                .opacity(schedule.isOn ? 1 : 0.55)

                HStack {
                    Text(warmth.last ?? "Changes at the same times and over the same change-over as the brightness.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Restore defaults") { warmth.restoreDefaults() }
                        .controlSize(.small)
                        .disabled(!schedule.isOn)
                }
            } else {
                Text("Each part of the day gets a warmth too, changing with the brightness; \"Dim for the evening\" brings it along. Switch it off and Night Shift goes back how you had it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func warmthRow(_ period: BrightnessSchedule.Period) -> some View {
        let isNow = schedule.isOn && (schedule.held ?? schedule.period(at: now)).id == period.id
        let value = Binding<Double>(
            get: { warmth.level(for: period) },
            set: { new in
                guard warmth.levels.indices.contains(period.id) else { return }
                warmth.levels[period.id] = new < 0.03 ? 0 : new
            })
        return HStack(spacing: 12) {
            Image(systemName: period.symbol)
                .foregroundStyle(isNow ? Theme.ember : Color.secondary)
                .frame(width: 22)
            Text(period.name)
                .font(.body.weight(isNow ? .semibold : .regular))
                .frame(width: 70, alignment: .leading)
            Text("Off")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: value, in: 0...1)
                .tint(Theme.ember)
                .frame(maxWidth: 260)
                .accessibilityLabel("\(period.name) warmth")
                .accessibilityValue(NightWarmth.describe(value.wrappedValue))
            Text("Warm")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(NightWarmth.describe(value.wrappedValue))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
            Spacer(minLength: 0)
            if isNow {
                Text("NOW")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.ember)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(isNow ? Theme.ember.opacity(0.10) : Color.clear))
    }
}
