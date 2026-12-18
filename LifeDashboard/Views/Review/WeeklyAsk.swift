import SwiftUI
import AppKit

/// Joey knows your week: ask "how did my week go?" (typed, from the welcome screen, or out loud
/// with Hey Joey) and Joey answers from the same numbers as the "Your week" card on Review:
/// focus, habits, tasks, each day of the week, the highlights, your mood from the Journal, and how
/// it compares with the same days of the week before. Joey reads them through his get_week tool
/// (Services/AssistantTools.swift). The card also gets an "Ask Joey about this week" row that asks
/// for you and shows his answer right there.
/// Time at your desk and tap-in times come from Tap In, so they only go to Joey when you switch
/// "Include time at your desk" on (off by default). Everything else already goes to Joey through
/// his other tools (habits, tasks, focus, journal). Mac-only settings in UserDefaults (weeklyAsk.*).
@MainActor
final class WeeklyAsk: ObservableObject {
    static let shared = WeeklyAsk()

    private enum K {
        static let on = "weeklyAsk.on"
        static let desk = "weeklyAsk.desk"
    }

    private let defaults = UserDefaults.standard

    /// Joey can read the weekly review when you ask about your week.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Also tell Joey your time at the desk and usual tap-in time (from Tap In). Off by default.
    @Published var includeDesk: Bool { didSet { defaults.set(includeDesk, forKey: K.desk) } }

    private init() {
        defaults.register(defaults: [K.on: true, K.desk: false])
        isOn = defaults.bool(forKey: K.on)
        includeDesk = defaults.bool(forKey: K.desk)
    }

    // MARK: Which week

    /// What "my week" means when nothing else is said: this week, or last week on a Monday
    /// (the new week has barely started), the same as the card.
    var defaultWeeksBack: Int { WeeklyReview.opensOnLastWeek ? 1 : 0 }

    /// How many weeks before this one `week` is.
    static func weeksBack(of week: WeekSummary) -> Int {
        let days = Calendar.current.dateComponents([.day], from: week.start, to: WeeklyReview.weekStart()).day ?? 0
        return max(0, Int((Double(days) / 7).rounded()))
    }

    /// The question the card asks for you.
    static func question(weeksBack: Int, start: Date) -> String {
        switch weeksBack {
        case 0: return "How did my week go?"
        case 1: return "How did last week go?"
        default: return "How did my week of \(WeeklyReview.rangeText(start)) go? (\(weeksBack) weeks ago)"
        }
    }

    // MARK: What Joey reads

    /// The week in plain text for Joey (the get_week tool). `weeksBack` nil means the usual week.
    func report(weeksBack asked: Int?) -> String {
        guard isOn else {
            return "The user has switched off Joey reading the weekly review (Review screen, \"Your week\" card, \"Ask Joey about this week\"). Say so, and that get_review can still give simple totals if they want."
        }
        let review = WeeklyReview.shared
        let back = min(52, max(0, asked ?? defaultWeeksBack))
        let week = review.summary(weekOf: Day.adding(-7 * back, to: Date()))
        let before = review.previous(week)
        let desk = includeDesk && week.hasDesk
        let dayName: (Date) -> String = { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }

        var lines: [String] = []
        let which = back == 0 ? "This week" : back == 1 ? "Last week" : "The week \(back) weeks ago"
        var state: String
        if week.isCurrent {
            state = week.counted >= 7 ? "today is the last day" : "\(week.counted) of 7 days so far, today is \(Date().formatted(.dateTime.weekday(.wide)))"
            if review.isWrappedUp { state += ", the weekly review time has passed" }
        } else {
            state = "finished"
        }
        lines.append("\(which), Monday to Sunday \(WeeklyReview.rangeText(week.start)) (\(state)).")

        // Totals
        var totals = ["Focus \(FocusGoal.text(week.focus)) in \(week.sessions) \(week.sessions == 1 ? "session" : "sessions")"]
        if let rate = week.habitRate {
            totals.append("habits kept \(Int((rate * 100).rounded()))% (\(week.habitsDone) of \(week.habitsDue) due)")
        } else {
            totals.append("no habits were due")
        }
        totals.append("\(week.tasks) \(week.tasks == 1 ? "task" : "tasks") finished")
        if desk { totals.append("\(DeskTime.text(week.desk)) at the desk (tapped in), \(DeskTime.text(week.awayTotal)) away") }
        lines.append("Totals: " + totals.joined(separator: ", ") + ".")

        // Compared with the same days of the week before
        var compare: [String] = []
        let focusDiff = week.focus - before.focus
        compare.append(focusDiff == 0 ? "focus the same" : "focus \(FocusGoal.text(abs(focusDiff))) \(focusDiff > 0 ? "more" : "less") (\(FocusGoal.text(before.focus)) before)")
        if let now = week.habitRate, let then = before.habitRate {
            let points = Int(((now - then) * 100).rounded())
            compare.append(points == 0 ? "habits the same" : "habits \(abs(points)) points \(points > 0 ? "up" : "down") (\(Int((then * 100).rounded()))% before)")
        }
        let taskDiff = week.tasks - before.tasks
        compare.append(taskDiff == 0 ? "tasks the same" : "\(abs(taskDiff)) \(taskDiff > 0 ? "more" : "fewer") tasks (\(before.tasks) before)")
        if desk, before.hasDesk {
            let diff = week.desk - before.desk
            compare.append("desk time \(DeskTime.text(abs(diff))) \(diff >= 0 ? "more" : "less")")
        }
        lines.append("Compared with the same \(max(1, week.counted)) \(week.counted == 1 ? "day" : "days") of the week before: " + compare.joined(separator: ", ") + ".")

        // Each day
        lines.append("Day by day:")
        for i in 0..<week.counted {
            var parts = ["focus \(FocusGoal.text(week.focusByDay[i]))"]
            if week.habitsDueByDay[i] > 0 { parts.append("habits \(week.habitsDoneByDay[i])/\(week.habitsDueByDay[i])") }
            parts.append("\(week.tasksByDay[i]) \(week.tasksByDay[i] == 1 ? "task" : "tasks")")
            if desk { parts.append("desk \(DeskTime.text(week.deskByDay[i]))") }
            let log = AppStore.shared.log(week.days[i])
            if let mood = log.mood { parts.append("mood \(mood)/5") }
            if let sleep = log.sleepHours { parts.append("slept \(sleep.trimmed) h") }
            let label = Day.isSameDay(week.days[i], Date()) ? "\(dayName(week.days[i])) (today)" : dayName(week.days[i])
            lines.append("- \(label): " + parts.joined(separator: ", "))
        }

        // Habits one by one
        if !week.habits.isEmpty {
            let each = week.habits.map { "\($0.habit.name) \($0.done) of \($0.due)" }.joined(separator: "; ")
            lines.append("Habits: \(each).")
        }

        // Focus goal
        if week.goalIsOn, week.goalDays > 0 {
            lines.append("Daily focus goal reached on \(week.goalMet) of \(week.goalDays) goal days.")
        }
        if let streak = WeeklyFocusGoal.joeyLine(week) { lines.append(streak) }

        // Where the focus went, by life area (Views/WeeklyFocusAreas.swift)
        if let areas = WeeklyFocusAreas.joeyLine(week, before: before) { lines.append(areas) }

        // The Focus screen's weekly area goals (Views/WeeklyAreaGoals.swift)
        if let areaGoals = WeeklyAreaGoals.joeyLine(week, before: before) { lines.append(areaGoals) }

        // The week's most replayed focus song (Views/WeeklyOnRepeat.swift)
        if let onRepeat = WeeklyOnRepeat.joeyLine(week) { lines.append(onRepeat) }

        // The week's guided breathing breaks (Views/Review/WeeklyBreathe.swift)
        if let breathe = WeeklyBreathe.joeyLine(week) { lines.append(breathe) }

        // Mood from the Journal
        if let mood = WeeklyJournal.shared.moodLine(week) { lines.append(mood + ".") }

        // The card's highlights (leaving out the tap-in one unless desk time is shared)
        let highlights = review.highlights(week).map(\.text).filter { desk || !$0.hasPrefix("Usually tapped in") }
        if !highlights.isEmpty { lines.append("Highlights: " + highlights.joined(separator: "; ") + ".") }

        if !desk {
            lines.append("(Time at the desk isn't shared with Joey; the user can switch it on on the Review screen's \"Your week\" card.)")
        }
        lines.append("Answer from these numbers only: a short, friendly overview first (how the week went overall), then what went well and one thing to try next week. Don't invent numbers. If the week isn't over, say it's so far.")
        return lines.joined(separator: "\n")
    }

    // MARK: Asking from the card

    /// Sends the question to Joey and returns its chat line. Nil when he's busy with something else (nothing is sent).
    @discardableResult
    func ask(_ question: String) -> UUID? {
        let store = AppStore.shared
        let before = store.data.chat.last?.id
        Assistant.shared.send(question)
        let after = store.data.chat.last?.id
        return after == before ? nil : after
    }
}

// MARK: - The row on the "Your week" card

/// "Ask Joey about this week": one click asks Joey, and his answer shows here under the week.
struct WeeklyAskRow: View {
    var week: WeekSummary
    @ObservedObject private var ask = WeeklyAsk.shared
    @ObservedObject private var joey = Assistant.shared
    @ObservedObject private var store = AppStore.shared
    /// The question asked from here (its chat line), so only that answer shows.
    @State private var asked: UUID?
    @State private var askedWeek: Date?
    @State private var busy = false
    @State private var copied = false

    private var weeksBack: Int { WeeklyAsk.weeksBack(of: week) }

    /// The question and everything after it, while it's for the week on screen.
    private var thread: [ChatLine] {
        guard let asked, let askedWeek, Day.isSameDay(askedWeek, week.start),
              let index = store.data.chat.firstIndex(where: { $0.id == asked }) else { return [] }
        return Array(store.data.chat[index...])
    }

    private var answer: ChatLine? { thread.dropFirst().last(where: { $0.role == .joey }) }
    private var waiting: Bool { !thread.isEmpty && joey.isBusy && answer == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ask.isOn ? Theme.accent : Color.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask Joey about \(weeksBack == 0 ? "this week" : weeksBack == 1 ? "last week" : "the week of \(WeeklyReview.rangeText(week.start))")")
                        .font(.callout.weight(.medium))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                buttons
            }

            if waiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(joey.activity.isEmpty ? "Thinking" : joey.activity)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Stop") { joey.stop() }
                        .controlSize(.small)
                }
                if joey.approval != nil {
                    Text("Joey is asking before he does something. Open Joey to answer.")
                        .font(.caption)
                        .foregroundStyle(Theme.ember)
                }
            } else if let answer {
                Text(answer.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.08)))
                HStack(spacing: 10) {
                    Button {
                        let board = NSPasteboard.general
                        board.clearContents()
                        board.setString(answer.text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    } label: {
                        Label(copied ? "Copied" : "Copy answer", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    Button {
                        Task { await VoiceOutput.shared.speak(answer.text) }
                    } label: {
                        Label("Read it to me", systemImage: "speaker.wave.2")
                    }
                    Button {
                        Router.shared.pane = .joey
                        TapIn.openMainWindow()
                    } label: {
                        Label("Carry on with Joey", systemImage: "arrow.up.forward.app")
                    }
                    .help("Opens Joey with this conversation, for follow-up questions")
                    Spacer(minLength: 0)
                    Button("Clear") { asked = nil; askedWeek = nil }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            if busy {
                Text("Joey is busy with something else. Try again when he's finished.")
                    .font(.caption)
                    .foregroundStyle(Theme.warn)
            }

            HStack(spacing: 16) {
                Toggle("Joey can read your week", isOn: $ask.isOn)
                    .help("When you ask Joey how your week went (here, typed, or out loud), he reads this card's numbers")
                Toggle("Include time at your desk", isOn: $ask.includeDesk)
                    .disabled(!ask.isOn)
                    .help("Also tells Joey your time at the desk and usual tap-in time, from Tap In. Off unless you switch it on.")
                Spacer(minLength: 0)
            }
            .font(.callout)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .animation(.easeOut(duration: 0.2), value: answer?.id)
    }

    private var detail: String {
        guard ask.isOn else { return "Off. Joey won't read the weekly review; switch \"Joey can read your week\" on below." }
        return "Joey answers from these numbers: what went well, what slipped and one thing to try next. You can also just ask him \"how did my week go?\" anywhere, or out loud."
    }

    private var buttons: some View {
        Button {
            busy = false
            let question = WeeklyAsk.question(weeksBack: weeksBack, start: week.start)
            if let id = ask.ask(question) {
                asked = id
                askedWeek = week.start
            } else {
                busy = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    busy = false
                }
            }
        } label: {
            Label(answer == nil ? "Ask Joey" : "Ask again", systemImage: "sparkles")
        }
        .disabled(!ask.isOn || waiting)
        .help("Asks Joey \"\(WeeklyAsk.question(weeksBack: weeksBack, start: week.start))\" and shows his answer here")
    }
}
