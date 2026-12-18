import SwiftUI

// MARK: - Today / Tomorrow on the welcome screen's quick capture

/// The small day button beside the welcome screen's Quick capture box (tasks only), like the
/// "Today / Tomorrow" button beside Add on the iPhone's Mac screen web page. Click it to say when
/// the task you're typing is due: "No day" → "Today" → "Tomorrow" and round again. The task then
/// goes into Tasks due that day, and the line under the box says so ("Due tomorrow").
///
/// Words typed at the end still win: "call mum today" is due today whatever the button says, and
/// the button fades while they do. The choice stays put while the welcome is up, so several things
/// can go on tomorrow's list in a row, and goes back to where it starts each time the welcome opens.
///
/// Switches: Tap In screen, "Customise the welcome screen", Quick capture:
/// "Today / Tomorrow button beside the box" (UserDefaults welcome.captureDay, on) and
/// "Starts on" No day or Today (welcome.captureDay.start, No day, so the box works as before
/// until you click). Only adds to Tasks through AppStore.shared, like the box always has.
enum WelcomeCaptureDay: String, CaseIterable, Identifiable {
    case noDay = "none", today, tomorrow

    var id: String { rawValue }

    static let key = "welcome.captureDay"
    static let startKey = "welcome.captureDay.start"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// Where the button starts each time the welcome opens.
    static var start: WelcomeCaptureDay {
        guard isOn, let raw = UserDefaults.standard.string(forKey: startKey),
              let day = WelcomeCaptureDay(rawValue: raw) else { return .noDay }
        return day
    }

    var title: String {
        switch self {
        case .noDay: return "No day"
        case .today: return "Today"
        case .tomorrow: return "Tomorrow"
        }
    }

    var symbol: String {
        switch self {
        case .noDay: return "calendar"
        case .today: return "sun.max"
        case .tomorrow: return "sunrise"
        }
    }

    /// The next choice when the button is clicked.
    var next: WelcomeCaptureDay {
        switch self {
        case .noDay: return .today
        case .today: return .tomorrow
        case .tomorrow: return .noDay
        }
    }

    /// The due day this choice gives, counted from the welcome's "today".
    func due(from today: Date) -> Date? {
        switch self {
        case .noDay: return nil
        case .today: return Day.start(today)
        case .tomorrow: return Day.adding(1, to: Day.start(today))
        }
    }

    /// The task as it will be saved: a day typed at the end wins, otherwise the button's day.
    func apply(to parsed: QuickCaptureParser.Parsed, today: Date) -> QuickCaptureParser.Parsed {
        guard parsed.due == nil, WelcomeCaptureDay.isOn else { return parsed }
        var result = parsed
        result.due = due(from: today)
        return result
    }
}

/// The button itself: a small bordered capsule with the day, tinted once a day is chosen.
struct WelcomeCaptureDayButton: View {
    let day: WelcomeCaptureDay
    /// True when the words typed already end in today or tomorrow, which wins over the button.
    let typedDay: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(day.title, systemImage: day.symbol)
                .font(.callout)
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .tint(day == .noDay ? nil : Theme.accent)
        .opacity(typedDay ? 0.5 : 1)
        .fixedSize()
        .help(typedDay
              ? "The day you typed at the end is used. Click to change the button for the next one."
              : "When this task is due. Click for No day, Today or Tomorrow.")
        .accessibilityLabel("Due day: \(day.title)")
        .accessibilityHint("Changes when the task is due")
    }
}

/// The two switches, shown inside the Quick capture group of "Customise the welcome screen"
/// (WelcomeCaptureTonightSettings).
struct WelcomeCaptureDaySettings: View {
    @AppStorage(WelcomeCaptureDay.key) private var isOn = true
    @AppStorage(WelcomeCaptureDay.startKey) private var start = WelcomeCaptureDay.noDay.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Today / Tomorrow button beside the box", systemImage: "sunrise")
            }
            .help("A small button beside the capture box for tasks: click it for Today or Tomorrow and what you add goes on that day's list in Tasks. A day typed at the end (\u{201C}… tomorrow\u{201D}) still wins.")
            if isOn {
                Picker("Starts on", selection: $start) {
                    Text("No day").tag(WelcomeCaptureDay.noDay.rawValue)
                    Text("Today").tag(WelcomeCaptureDay.today.rawValue)
                }
                .fixedSize()
                .padding(.leading, 22)
                .help("What the button says each time the welcome opens.")
            }
        }
    }
}
