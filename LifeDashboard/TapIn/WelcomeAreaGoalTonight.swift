import SwiftUI

// MARK: - "Ends tonight" on the welcome screen's area goals

/// "Ends tonight" on the welcome screen (23 Nov): on Sunday evening, the welcome screen's
/// "Area goals this week" line (WelcomeAreaGoalRunsRow) puts the runs that would end tonight first,
/// each with the same small amber "Ends tonight" tag as the menu bar panel (MenuBarEndsTonightTag),
/// adds "1 run ends tonight" by the heading and turns the card a soft amber, so the ▶ that saves
/// the run is the first thing you see when you tap in. Which runs count comes straight from the
/// Sunday reminder's own check (FocusAreaGoalReminder.atRisk(minRun: 1): reached last week, not yet
/// this week, the block running now included), so the welcome screen, the menu bar target, the
/// notification and the Focus screen always agree. It doesn't need the menu bar target switched on.
/// Mac-only settings in UserDefaults (welcome.areaGoalTonight, on; welcome.areaGoalTonightFrom in
/// minutes after midnight, 18:00 by default); switch on the Tap In screen, "Customise the welcome
/// screen", Today's habits, under the area goal runs switch. Nothing new is saved or sent anywhere.
@MainActor
enum WelcomeAreaGoalTonight {
    static let onKey = "welcome.areaGoalTonight"
    static let fromKey = "welcome.areaGoalTonightFrom"
    static let defaultFrom = 18 * 60

    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var fromMinutes: Int {
        let value = UserDefaults.standard.object(forKey: fromKey) as? Int ?? defaultFrom
        return max(0, min(24 * 60 - 1, value))
    }

    /// True on Sunday from the chosen time until midnight.
    static func inWindow(_ now: Date = Date()) -> Bool {
        guard Day.weekday(now) == 1 else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= fromMinutes
    }

    /// The areas whose run would end tonight, longest run first; empty outside Sunday evening.
    static func areas(now: Date = Date()) -> [LifeArea] {
        guard isOn, inWindow(now), WeeklyAreaGoals.hasGoals else { return [] }
        return FocusAreaGoalReminder.shared.atRisk(minRun: 1).map(\.area)
    }

    /// Puts the runs that end tonight first (in the reminder's order), the rest as they were.
    static func ordered(_ items: [WelcomeAreaGoalRuns.Item], tonight: [LifeArea]) -> [WelcomeAreaGoalRuns.Item] {
        guard !tonight.isEmpty else { return items }
        let rank = Dictionary(uniqueKeysWithValues: tonight.enumerated().map { ($0.element.rawValue, $0.offset) })
        return items.enumerated().sorted { a, b in
            let ra = rank[a.element.area.rawValue] ?? Int.max
            let rb = rank[b.element.area.rawValue] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// "1 run ends tonight" / "2 runs end tonight".
    static func headline(_ count: Int) -> String {
        count == 1 ? "1 run ends tonight" : "\(count) runs end tonight"
    }
}

/// The switch and the time, inside WelcomeAreaGoalRunsSettings (shown while the line is on).
struct WelcomeAreaGoalTonightSettings: View {
    @AppStorage(WelcomeAreaGoalTonight.onKey) private var on = true
    @AppStorage(WelcomeAreaGoalTonight.fromKey) private var fromMinutes = WelcomeAreaGoalTonight.defaultFrom

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $on) {
                Label("On Sunday evening, put runs that end tonight first", systemImage: "exclamationmark.circle")
            }
            .help("Runs you reached last week but not yet this week go to the front with an amber \"Ends tonight\" tag, so the ▶ that keeps them going is the first thing you see. Same check as the menu bar target and the Sunday reminder, but it doesn't need either switched on.")
            if on {
                DatePicker("From", selection: fromTime, displayedComponents: .hourAndMinute)
                    .fixedSize()
                    .padding(.leading, 22)
                    .help("The tag only shows on Sunday from this time until midnight.")
            }
        }
    }

    private var fromTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: fromMinutes / 60, minute: fromMinutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { newValue in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                fromMinutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
