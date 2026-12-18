import SwiftUI

// MARK: - "Ends tonight" on the Focus screen's Area goals panel

/// "Ends tonight" on the Focus screen (23 Nov): on Sunday evening, the Focus screen's "Area goals"
/// panel (FocusAreaGoalsPanel) puts the rings whose run of weeks in a row would end tonight first,
/// tags each with the same small amber "Ends tonight" as the menu bar panel and the welcome screen
/// (MenuBarEndsTonightTag), gives those cards an amber edge, and adds "1 run ends tonight" under the
/// panel's summary. The ▶ on a card at risk starts a block just long enough to reach the goal (what's
/// left, rounded up to 5 min, 15 min to 2 h, same as the welcome screen's ▶) instead of the usual length.
/// Which runs count comes straight from the Sunday reminder's own check
/// (FocusAreaGoalReminder.atRisk(minRun: 1): reached last week, not yet this week, the block running
/// now included), so the Focus screen, the welcome screen, the menu bar target and the notification
/// always agree. It doesn't need the reminder or the menu bar target switched on.
/// Mac-only settings in UserDefaults (focusAreaGoals.tonight, on; focusAreaGoals.tonightFrom in
/// minutes after midnight, 18:00 by default); switch in the panel's Settings. Nothing new is saved or sent.
@MainActor
enum FocusAreaGoalTonight {
    static let onKey = "focusAreaGoals.tonight"
    static let fromKey = "focusAreaGoals.tonightFrom"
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

    /// Puts the rings whose run ends tonight first (in the reminder's order), the rest as they were.
    static func ordered(_ rings: [FocusAreaGoals.Progress], tonight: [LifeArea]) -> [FocusAreaGoals.Progress] {
        guard !tonight.isEmpty else { return rings }
        let rank = Dictionary(uniqueKeysWithValues: tonight.enumerated().map { ($0.element.rawValue, $0.offset) })
        return rings.enumerated().sorted { a, b in
            let ra = rank[a.element.area.rawValue] ?? Int.max
            let rb = rank[b.element.area.rawValue] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// The line under the panel's summary: "1 run ends tonight: Mind" / "2 runs end tonight: Mind, Work".
    static func headline(_ tonight: [LifeArea]) -> String {
        WelcomeAreaGoalTonight.headline(tonight.count) + ": " + tonight.map(\.title).joined(separator: ", ")
    }
}

/// The amber line under the panel's summary while a run would end tonight.
struct FocusAreaGoalTonightLine: View {
    let tonight: [LifeArea]

    var body: some View {
        Label(FocusAreaGoalTonight.headline(tonight), systemImage: "target")
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.ember)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.ember.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .help("These goals were reached last week but not yet this week, so their runs of weeks in a row end at midnight. ▶ on the card starts a block just long enough to reach the goal.")
            .accessibilityLabel(FocusAreaGoalTonight.headline(tonight))
    }
}

/// The switch and the time, in the Area goals panel's Settings.
struct FocusAreaGoalTonightSettings: View {
    @AppStorage(FocusAreaGoalTonight.onKey) private var on = true
    @AppStorage(FocusAreaGoalTonight.fromKey) private var fromMinutes = FocusAreaGoalTonight.defaultFrom

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("On Sunday evening, put runs that end tonight first", isOn: $on)
                .help("Rings you reached last week but not yet this week go to the front with an amber \"Ends tonight\" tag, and their ▶ starts a block just long enough to reach the goal. Same check as the welcome screen, the menu bar target and the Sunday reminder, but it doesn't need any of them switched on.")
            if on {
                DatePicker("From", selection: fromTime, displayedComponents: .hourAndMinute)
                    .fixedSize()
                    .padding(.leading, 20)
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
