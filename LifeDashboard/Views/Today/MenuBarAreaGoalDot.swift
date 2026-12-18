import SwiftUI
import Combine

// MARK: - Area goal dot beside the menu bar icon

/// Area goal dot (23 Nov): on Sunday evening, a small target beside the menu bar icon while an
/// area goal's run of weeks in a row would end tonight (the goal isn't reached yet this week), so
/// you can see it without opening anything. With two or more runs at risk it shows how many.
/// It goes away by itself once every run is safe (the goals are reached) or the day ends, and it
/// hides while a focus block runs (the timer takes the menu bar then). Which runs count comes
/// straight from the Sunday reminder (FocusAreaGoalReminder.atRisk), so the dot, the notification
/// and the Focus screen's Area goals panel always agree. Checks once a minute, only on Sundays
/// after the chosen time. Off by default.
/// Mac-only settings in UserDefaults (menuBar.areaGoalDot, menuBar.areaGoalDotFrom in minutes
/// after midnight, 18:00 by default); switch in Settings, General, "Focus timer".
/// Nothing new is saved or sent anywhere.
@MainActor
final class MenuBarAreaGoalDot: ObservableObject {
    static let shared = MenuBarAreaGoalDot()

    static let onKey = "menuBar.areaGoalDot"
    static let fromKey = "menuBar.areaGoalDotFrom"

    /// The dot (off by default).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.onKey); refresh() } }
    /// From when on Sunday the dot can show, in minutes after midnight (18:00 = 1080).
    @Published var fromMinutes: Int { didSet { defaults.set(fromMinutes, forKey: Self.fromKey); refresh() } }
    /// How many runs would end tonight; 0 hides the dot.
    @Published private(set) var count = 0
    /// The areas at risk, for the settings line.
    @Published private(set) var areas: [String] = []

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [Self.onKey: false, Self.fromKey: 18 * 60])
        isOn = d.bool(forKey: Self.onKey)
        fromMinutes = max(0, min(24 * 60 - 1, d.integer(forKey: Self.fromKey)))

        let ticker = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in MenuBarAreaGoalDot.shared.refresh() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        // A finished block can reach a goal, so look again straight away.
        NotificationCenter.default.publisher(for: .focusBlockFinished)
            .receive(on: RunLoop.main)
            .sink { _ in Task { @MainActor in MenuBarAreaGoalDot.shared.refresh() } }
            .store(in: &bag)
        refresh()
    }

    /// The dot's time today as a Date, for the settings' time picker.
    var fromTimeOfDay: Date {
        get { Calendar.current.date(bySettingHour: fromMinutes / 60, minute: fromMinutes % 60, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            fromMinutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
        }
    }

    /// True on Sunday from the chosen time until midnight.
    func inWindow(_ now: Date = Date()) -> Bool {
        guard Day.weekday(now) == 1 else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= fromMinutes
    }

    /// Works out the dot. Cheap outside Sunday evening: it only looks at the goals inside the window.
    func refresh(now: Date = Date()) {
        var risky: [FocusAreaGoalReminder.AtRisk] = []
        if isOn, inWindow(now), WeeklyAreaGoals.hasGoals {
            risky = FocusAreaGoalReminder.shared.atRisk(minRun: 1)
        }
        let names = risky.map(\.area.title)
        if count != risky.count { count = risky.count }
        if areas != names { areas = names }
    }
}

/// The target (and how many, when more than one) beside the menu bar icon, in MenuBarLabel.
struct MenuBarAreaGoalDotView: View {
    @ObservedObject private var dot = MenuBarAreaGoalDot.shared

    var body: some View {
        if dot.isOn && dot.count > 0 {
            HStack(spacing: 1) {
                Image(systemName: "target")
                if dot.count > 1 {
                    Text("\(dot.count)")
                        .monospacedDigit()
                }
            }
            .accessibilityLabel(dot.count == 1 ? "An area goal run ends tonight" : "\(dot.count) area goal runs end tonight")
        }
    }
}

/// The switch and the time, in Settings, General, "Focus timer".
struct MenuBarAreaGoalDotSettings: View {
    @ObservedObject private var dot = MenuBarAreaGoalDot.shared

    var body: some View {
        Toggle("Target beside the menu bar icon when an area goal run ends tonight", isOn: $dot.isOn)
            .help("A small target next to the menu bar icon on Sundays while an area goal you reached last week isn't reached yet this week. It goes away once the goal is reached or the day ends. Needs at least one area goal (Focus screen, Area goals).")
        if dot.isOn {
            DatePicker("Show it from", selection: Binding(get: { dot.fromTimeOfDay }, set: { dot.fromTimeOfDay = $0 }),
                       displayedComponents: .hourAndMinute)
                .help("The dot only shows on Sunday from this time until midnight.")
            Text(statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusLine: String {
        if dot.count > 0 {
            return "Showing now for " + dot.areas.joined(separator: ", ") + ". Open the menu bar panel to start a block."
        }
        if !WeeklyAreaGoals.hasGoals {
            return "Add an area goal on the Focus screen first."
        }
        return dot.inWindow() ? "Every run is safe tonight, so there's no dot." : "Hidden until Sunday evening."
    }
}
