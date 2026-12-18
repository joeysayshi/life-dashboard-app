import SwiftUI
import AppKit
import UserNotifications

// MARK: - Gentle reminders and the evening summary (overnight, 12–13 Dec)

/// Quiet Notification Centre nudges while you're actually at the Mac (all off at first):
/// - Stretch: after a stretch of time at the Mac without a break (default 50 min), "Time to stand up
///   and stretch". A break of 5 minutes or more away from the keyboard and mouse starts the count again.
/// - Water: every so often while you're at the Mac (default 90 min), "Have a glass of water".
/// - Eyes: the 20-20-20 rule (default every 20 min): "Look at something far away for 20 seconds".
/// - Evening summary: once a day at a time you pick (default 9 pm), one notification with how the day
///   went: tasks done, habits done and left, and focus time.
/// None of them show while Tap In is Away, while you're away from the Mac, or (switch, on) during a
/// focus block. Nothing goes online. Mac-only settings in UserDefaults gentle.* (Settings, General,
/// "Gentle reminders"). Nothing here touches Tap In.
@MainActor
final class GentleReminders: ObservableObject {
    static let shared = GentleReminders()

    enum Kind: String, CaseIterable, Identifiable {
        case stretch, water, eyes
        var id: String { rawValue }

        var onKey: String { "gentle.\(rawValue)" }
        var minutesKey: String { "gentle.\(rawValue).minutes" }
        var defaultMinutes: Int {
            switch self {
            case .stretch: return 50
            case .water: return 90
            case .eyes: return 20
            }
        }
        var title: String {
            switch self {
            case .stretch: return "Time to stand up and stretch"
            case .water: return "Have a glass of water"
            case .eyes: return "Rest your eyes"
            }
        }
        var body: String {
            switch self {
            case .stretch: return "You've been at the Mac for a while. A minute on your feet helps."
            case .water: return "A quick drink keeps the energy up."
            case .eyes: return "Look at something about 6 metres away for 20 seconds."
            }
        }
        var label: String {
            switch self {
            case .stretch: return "Stretch: after this long at the Mac without a break"
            case .water: return "Water: every so often while I'm at the Mac"
            case .eyes: return "Eyes: the 20-20-20 rule"
            }
        }
    }

    static let quietInFocusKey = "gentle.quietInFocus"
    static let eveningKey = "gentle.evening"
    static let eveningHourKey = "gentle.evening.hour"
    static let eveningSentKey = "gentle.evening.sent"

    private let defaults = UserDefaults.standard
    private var ticker: Timer?
    /// When the current stretch at the Mac began (reset by a 5-minute break).
    private var activeSince = Date()
    private var lastSent: [Kind: Date] = [:]

    private init() {}

    func start() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in GentleReminders.shared.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func isOn(_ kind: Kind) -> Bool { defaults.bool(forKey: kind.onKey) }
    func minutes(_ kind: Kind) -> Int {
        let value = defaults.integer(forKey: kind.minutesKey)
        return value > 0 ? value : kind.defaultMinutes
    }

    private var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private func tick(now: Date = Date()) {
        let idle = idleSeconds
        // A 5-minute break counts as a break: everything starts again from when you're back.
        if idle >= 300 {
            activeSince = now
            for kind in Kind.allCases { lastSent[kind] = nil }
        }
        let away = TapIn.shared.state == .away
        let focusing = FocusTimer.shared.status == .running && FocusTimer.shared.phase == .focus
        let quietInFocus = defaults.object(forKey: Self.quietInFocusKey) as? Bool ?? true
        let present = idle < 120 && !away

        if present && !(focusing && quietInFocus) {
            for kind in Kind.allCases where isOn(kind) {
                let every = TimeInterval(minutes(kind) * 60)
                let since = lastSent[kind] ?? activeSince
                if now.timeIntervalSince(since) >= every {
                    lastSent[kind] = now
                    notify(id: "gentle.\(kind.rawValue)", title: kind.title, body: kind.body)
                }
            }
        }
        eveningCheck(now: now, present: !away)
    }

    // MARK: Evening summary

    private func eveningCheck(now: Date, present: Bool) {
        guard defaults.bool(forKey: Self.eveningKey), present else { return }
        let hour = defaults.object(forKey: Self.eveningHourKey) as? Int ?? 21
        let cal = Calendar.current
        guard cal.component(.hour, from: now) >= hour, defaults.string(forKey: Self.eveningSentKey) != Day.key(now) else { return }
        defaults.set(Day.key(now), forKey: Self.eveningSentKey)
        notify(id: "gentle.evening", title: "How today went", body: Self.summary(now))
    }

    /// "4 tasks done, 3 of 4 habits (Gym left), 1 h 20 min of focus."
    static func summary(_ now: Date = Date()) -> String {
        let store = AppStore.shared
        var parts: [String] = []
        let doneTasks = store.data.tasks.filter { $0.completedAt.map { Day.isSameDay($0, now) } ?? false }.count
        parts.append(doneTasks == 0 ? "No tasks ticked off" : "\(doneTasks) task\(doneTasks == 1 ? "" : "s") done")
        let habits = store.habits(scheduledOn: now)
        if !habits.isEmpty {
            let left = habits.filter { !$0.isDone(on: now) }
            if left.isEmpty {
                parts.append("all \(habits.count) habits done")
            } else {
                let names = left.prefix(2).map(\.name).joined(separator: " and ")
                parts.append("\(habits.count - left.count) of \(habits.count) habits (\(names)\(left.count > 2 ? " and more" : "") left)")
            }
        }
        let minutes = store.focusMinutes(on: now)
        if minutes > 0 { parts.append("\(JoeyTimers.lengthText(TimeInterval(minutes * 60))) of focus") }
        let open = store.todayTasks.filter { !$0.isDone }.count
        if open > 0 { parts.append("\(open) still on today's list") }
        return parts.joined(separator: ", ") + "."
    }

    // MARK: Notifications

    private func notify(id: String, title: String, body: String) {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = nil
            // The same id replaces an older one still on screen.
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    /// For the settings' "Try it" button.
    func preview(_ kind: Kind) { notify(id: "gentle.\(kind.rawValue)", title: kind.title, body: kind.body) }
    func previewEvening() { notify(id: "gentle.evening", title: "How today went", body: Self.summary()) }
}

// MARK: - Settings

/// Settings, General, "Gentle reminders".
struct GentleRemindersSettings: View {
    @AppStorage(GentleReminders.Kind.stretch.onKey) private var stretch = false
    @AppStorage(GentleReminders.Kind.water.onKey) private var water = false
    @AppStorage(GentleReminders.Kind.eyes.onKey) private var eyes = false
    @AppStorage(GentleReminders.Kind.stretch.minutesKey) private var stretchMinutes = 50
    @AppStorage(GentleReminders.Kind.water.minutesKey) private var waterMinutes = 90
    @AppStorage(GentleReminders.Kind.eyes.minutesKey) private var eyesMinutes = 20
    @AppStorage(GentleReminders.quietInFocusKey) private var quietInFocus = true
    @AppStorage(GentleReminders.eveningKey) private var evening = false
    @AppStorage(GentleReminders.eveningHourKey) private var eveningHour = 21

    var body: some View {
        row(.stretch, isOn: $stretch, minutes: $stretchMinutes, choices: [30, 45, 50, 60, 90])
        row(.water, isOn: $water, minutes: $waterMinutes, choices: [45, 60, 90, 120])
        row(.eyes, isOn: $eyes, minutes: $eyesMinutes, choices: [20, 30, 45])
        Toggle("Keep quiet during focus blocks", isOn: $quietInFocus)
        HStack {
            Toggle("Evening summary: how the day went, once a day", isOn: $evening)
            Spacer()
            Picker("", selection: $eveningHour) {
                ForEach(17..<24) { hour in
                    Text(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date())?
                        .formatted(date: .omitted, time: .shortened) ?? "\(hour):00").tag(hour)
                }
            }
            .labelsHidden()
            .frame(width: 100)
            .disabled(!evening)
            Button("Try It") { GentleReminders.shared.previewEvening() }
        }
        Text("Notifications only while you're at the Mac (not when you've stepped away or Tap In is Away). A 5-minute break starts the count again.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func row(_ kind: GentleReminders.Kind, isOn: Binding<Bool>, minutes: Binding<Int>, choices: [Int]) -> some View {
        HStack {
            Toggle(kind.label, isOn: isOn)
            Spacer()
            Picker("", selection: minutes) {
                ForEach(choices, id: \.self) { Text("\($0) min").tag($0) }
            }
            .labelsHidden()
            .frame(width: 90)
            .disabled(!isOn.wrappedValue)
            Button("Try It") { GentleReminders.shared.preview(kind) }
        }
    }
}
