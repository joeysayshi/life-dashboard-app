import SwiftUI
import AppKit
import UserNotifications

// MARK: - Buttons on a finished timer's notification (13 Dec daily feature)

/// When one of Joey's timers rings ("Pasta timer is done"), its Mac notification now has buttons:
/// "1 more minute", "5 more minutes" and "Start again". The pasta isn't quite ready? One click
/// and a minute's timer with the same name is running, without opening the app or asking Joey.
/// "Start again" runs the whole length once more. A click on the notification itself opens Today,
/// where the Timers panel shows it.
///
/// The extra minutes don't change the saved length ("pasta" stays 12 min), don't count as a new
/// start for the "usual timer", and aren't counted again in the nightly recap; when the extra
/// time is up the notification says "The extra 1 min is up." and has the same buttons again.
/// While it's on, the notification also shows while Life Dashboard is in front (without a
/// second sound, since the Glass sound has already played). A timer that ended while the app was
/// closed gets no buttons.
///
/// Nothing goes online and nothing here touches Tap In. Mac-only setting in UserDefaults
/// joey.timers.doneButtons (on), in Settings, Joey, under "Joey can set timers".
let joeyTimerDoneCategory = "joey.timer.done"
let joeyTimerDoneMore1 = "joey.timer.done.more1"
let joeyTimerDoneMore5 = "joey.timer.done.more5"
let joeyTimerDoneAgain = "joey.timer.done.again"

enum JoeyTimerDoneButtons {
    static let key = "joey.timers.doneButtons"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// The three buttons.
    static var category: UNNotificationCategory {
        let one = UNNotificationAction(identifier: joeyTimerDoneMore1, title: "1 more minute", options: [])
        let five = UNNotificationAction(identifier: joeyTimerDoneMore5, title: "5 more minutes", options: [])
        let again = UNNotificationAction(identifier: joeyTimerDoneAgain, title: "Start again", options: [])
        return UNNotificationCategory(identifier: joeyTimerDoneCategory, actions: [one, five, again], intentIdentifiers: [], options: [])
    }

    /// Adds this category to whatever's registered, without replacing the others.
    static func registerCategory() async {
        let center = UNUserNotificationCenter.current()
        var all = await center.notificationCategories().filter { $0.identifier != joeyTimerDoneCategory }
        all.insert(category)
        center.setNotificationCategories(all)
    }

    /// What the buttons need to know: the timer's name and its whole length (for "Start again").
    /// An extra minute's "Start again" uses the saved length when there is one.
    @MainActor
    static func userInfo(for item: JoeyTimers.Item) -> [String: Any] {
        var length = item.length
        if item.extra == true, let preset = JoeyTimerPresets.shared.preset(named: item.label) {
            length = preset.seconds
        }
        return ["label": item.label, "length": length]
    }

    /// Reads it back, for the notification delegate (Views/HabitNudge.swift).
    static func read(_ userInfo: [AnyHashable: Any]) -> (label: String, length: Double) {
        let label = userInfo["label"] as? String ?? ""
        let length = (userInfo["length"] as? Double) ?? (userInfo["length"] as? NSNumber)?.doubleValue ?? 0
        return (label, length)
    }

    /// A button or a click on a finished timer's notification.
    @MainActor
    static func handle(action: String, label: String, length: Double) {
        let timers = JoeyTimers.shared
        switch action {
        case joeyTimerDoneMore1:
            timers.addExtra(label: label, seconds: 60)
        case joeyTimerDoneMore5:
            timers.addExtra(label: label, seconds: 300)
        case joeyTimerDoneAgain:
            guard length >= 1, length <= 24 * 3600 else { return }
            timers.add(label: label, seconds: length)
        case UNNotificationDefaultActionIdentifier:
            Router.shared.pane = .today
            TapIn.openMainWindow()
        default:
            break
        }
    }
}

// MARK: - Settings

/// Under "Say it out loud when a timer ends", in Settings, Joey, "Controlling the Mac".
struct JoeyTimerDoneButtonsSettings: View {
    @AppStorage(JoeyTimerDoneButtons.key) private var isOn = true

    var body: some View {
        Toggle("\u{201C}1 more minute\u{201D}, \u{201C}5 more minutes\u{201D} and \u{201C}Start again\u{201D} on the notification when a timer ends", isOn: $isOn)
            .help("Hover over the notification (or click the arrow beside it) to see the buttons. The extra minutes keep the timer's name but don't change its saved length.")
        if isOn {
            Text("The notification also shows while Life Dashboard is in front, so the buttons are always there. If the buttons don't appear, set Life Dashboard's notifications to Alerts in System Settings, Notifications.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
