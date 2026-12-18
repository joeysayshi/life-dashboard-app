import SwiftUI

// MARK: - Area goals at the top of the menu bar panel when the target shows

/// Area goal dot in the menu bar panel too (23 Nov): while the Sunday-evening target is showing
/// beside the menu bar icon (MenuBarAreaGoalDot), opening the menu bar panel puts its "Area goals"
/// block at the very top, above Tap In, instead of down under the focus goal ring. The runs that
/// would end tonight come first, each with a small amber "Ends tonight" beside it, so the ▶ that
/// saves them is the first thing you see. Which runs count comes straight from the dot
/// (FocusAreaGoalReminder.atRisk), so the dot, the panel, the notification and the Focus screen
/// always agree. While the target shows, the block appears even if "Area goals still to reach in the
/// menu bar panel" is switched off, since the target itself is the reason to look.
/// When the target goes away (goals reached, a block running, or midnight) the block goes back to
/// its usual place. Mac-only setting in UserDefaults (menuBar.areaGoalDotTop, on); switch in
/// Settings, General, "Focus timer", under the target's own switch. Nothing new is saved or sent.
@MainActor
enum MenuBarAreaGoalUrgent {
    static let onKey = "menuBar.areaGoalDotTop"

    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }

    /// True while the target beside the menu bar icon is showing and this switch is on.
    static var isActive: Bool {
        let dot = MenuBarAreaGoalDot.shared
        return isOn && dot.isOn && dot.count > 0
    }

    /// True when this area's run would end tonight (one of the runs the target counts).
    static func endsTonight(_ area: LifeArea) -> Bool {
        isActive && MenuBarAreaGoalDot.shared.areas.contains(area.title)
    }
}

/// The small amber "Ends tonight" tag beside a run at risk.
struct MenuBarEndsTonightTag: View {
    var body: some View {
        Text("Ends tonight")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.ember)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Theme.ember.opacity(0.14), in: Capsule())
            .fixedSize()
            .help("This goal was reached last week but not yet this week, so its run of weeks in a row ends at midnight unless you reach it")
    }
}

/// The switch, in Settings, General, "Focus timer", shown under the target's switch while it's on.
struct MenuBarAreaGoalUrgentSettings: View {
    @ObservedObject private var dot = MenuBarAreaGoalDot.shared
    @AppStorage(MenuBarAreaGoalUrgent.onKey) private var on = true

    var body: some View {
        if dot.isOn {
            Toggle("While the target shows, put Area goals at the top of the menu bar panel", isOn: $on)
                .help("Opening the menu bar panel while the target is showing puts the Area goals block first, with \"Ends tonight\" beside the runs at risk and a ▶ to start a block just long enough. It goes back to its usual place once the target goes away.")
        }
    }
}
