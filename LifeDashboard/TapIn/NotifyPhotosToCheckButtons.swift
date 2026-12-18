import SwiftUI
import AppKit
import UserNotifications

// MARK: - "Open" and "Later" on the "Photos to check" notification

/// The button identifiers, so the notification delegate (Views/HabitNudge.swift) can tell them apart.
let photosToCheckOpen = "tapIn.photosToCheck.open"
let photosToCheckLater = "tapIn.photosToCheck.later"

/// "Open" and "Later" buttons on the "Photos to check" notification (daily feature, 6 Dec; the next
/// idea on the list). The quiet notification a few minutes after tapping in
/// (TapIn/NotifyPhotosToCheck.swift) gets two buttons of its own: "Open" goes to Visitor history on
/// the "Not checked" filter, the same as clicking the banner, and "Later" puts it away and asks once
/// more 30 minutes on, but only if photos are still waiting and you're still home. Once more and no
/// more: saying Later a second time just puts it away until you next tap in.
///
/// The wait is kept in memory only, and leaving (Away) cancels it, so it never pops up over the
/// lock. Read only as far as Tap In goes: the lock, the password, the face check, the tokens, the
/// alerts and the phone check are untouched. Nothing is stored about the photos and nothing is sent
/// anywhere.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.notify.photosToCheck.buttons (off),
/// tapIn.notify.photosToCheck.laterMinutes (30).
@MainActor
final class NotifyPhotosToCheckButtons: ObservableObject {
    static let shared = NotifyPhotosToCheckButtons()

    nonisolated static let key = "tapIn.notify.photosToCheck.buttons"
    nonisolated static let laterKey = "tapIn.notify.photosToCheck.laterMinutes"

    /// How long "Later" waits, in minutes.
    static let choices = [15, 30, 60]

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    nonisolated static var laterMinutes: Int {
        let value = UserDefaults.standard.object(forKey: laterKey) as? Int ?? 30
        return max(5, min(120, value))
    }

    /// When "Later" will ask again, for the settings line. Nil when nothing is waiting.
    @Published private(set) var askingAt: Date?
    /// True once "Later" has been used this tap in, so it only asks once more.
    private(set) var askedAgain = false

    private var waiting: Task<Void, Never>?

    private init() {}

    // MARK: The buttons

    /// "Open" and "Later" while the switch is on; no buttons (a plain banner, as before) while it's off.
    nonisolated static var category: UNNotificationCategory { category(answers: false) }

    /// The buttons for one notification. With `answers`, "Me" and "Not me" come first, for when only
    /// one photo is waiting (TapIn/NotifyPhotosToCheckAnswer.swift); "Open" and "Later" follow while
    /// their switch is on.
    nonisolated static func category(answers: Bool) -> UNNotificationCategory {
        var actions: [UNNotificationAction] = answers ? NotifyPhotosToCheckAnswer.actions : []
        if isOn {
            actions.append(UNNotificationAction(identifier: photosToCheckOpen, title: "Open", options: [.foreground]))
            actions.append(UNNotificationAction(identifier: photosToCheckLater, title: "Later", options: []))
        }
        return UNNotificationCategory(identifier: photosToCheckCategory, actions: actions, intentIdentifiers: [], options: [])
    }

    /// Adds this category to whatever's registered, without replacing the others. Called before each
    /// notification, so turning the switch on or off shows on the very next one.
    nonisolated static func registerCategory(answers: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        var all = await center.notificationCategories().filter { $0.identifier != photosToCheckCategory }
        all.insert(category(answers: answers))
        center.setNotificationCategories(all)
    }

    // MARK: Later

    /// "Later" on the notification: put it away and ask once more after the wait.
    func later() {
        NotifyPhotosToCheck.shared.putAway()
        guard TapIn.shared.state == .home else { return }
        guard !askedAgain else {
            NotifyPhotosToCheck.shared.note("Later again at \(Self.clock(Date())): it won't ask again until you next tap in.")
            return
        }
        guard NotifyPhotosToCheck.count > 0 else {
            NotifyPhotosToCheck.shared.note("Later at \(Self.clock(Date())): nothing to check, so it won't ask again.")
            return
        }
        askedAgain = true
        let wait = Self.laterMinutes
        let when = Date().addingTimeInterval(Double(wait * 60))
        askingAt = when
        NotifyPhotosToCheck.shared.note("Later at \(Self.clock(Date())): asking once more at \(Self.clock(when)) if photos are still waiting.")
        waiting?.cancel()
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Double(wait * 60)))
            guard !Task.isCancelled else { return }
            NotifyPhotosToCheckButtons.shared.timeUp()
        }
    }

    private func timeUp() {
        waiting = nil
        askingAt = nil
        // Asks again only if you're still home and photos are still waiting.
        NotifyPhotosToCheck.shared.askAgain()
    }

    /// A new tap in, or leaving: forget any "Later" and let it ask once more next time.
    func reset() {
        waiting?.cancel()
        waiting = nil
        askingAt = nil
        askedAgain = false
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Settings

/// The switch, under "Photos to check as a quiet Mac notification" on the Tap In screen's Status panel.
struct NotifyPhotosToCheckButtonsSettings: View {
    @AppStorage(NotifyPhotosToCheckButtons.key) private var isOn = false
    @AppStorage(NotifyPhotosToCheckButtons.laterKey) private var laterMinutes = 30
    @ObservedObject private var buttons = NotifyPhotosToCheckButtons.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Open\u{201D} and \u{201C}Later\u{201D} buttons on the notification", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("Open goes to Visitor history on Not checked. Later puts the notification away and asks once more if photos are still waiting.")
            if isOn {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Later asks again after", selection: $laterMinutes) {
                        ForEach(NotifyPhotosToCheckButtons.choices, id: \.self) { minutes in
                            Text(minutes == 60 ? "1 hour" : "\(minutes) min").tag(minutes)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    if let when = buttons.askingAt {
                        Label("Asking again at \(when.formatted(date: .omitted, time: .shortened))", systemImage: "clock.arrow.circlepath")
                            .font(.caption)
                            .foregroundStyle(Theme.ember)
                    }
                    Text("Later asks once more, only if photos are still waiting and you're home. Leaving cancels it. Hover over the notification to see the buttons, or choose Alerts for Life Dashboard in System Settings, Notifications to keep them showing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }
}
