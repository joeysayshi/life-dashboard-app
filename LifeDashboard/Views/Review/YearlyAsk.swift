import SwiftUI
import AppKit

/// Joey knows your year: ask "how did my year go?" (typed, from the welcome screen, or out loud with
/// Hey Joey) and Joey answers from the same numbers as the "Your year" card on Review: focus, habits
/// (each one, with last year's), tasks, mood, sleep, each month (per day), the highlights, and how it
/// compares with the same days of the year before and the two years before that. Joey reads them
/// through his get_year tool (Services/AssistantTools.swift), any time of year, even while the card
/// is still waiting for December. The card gets an "Ask Joey about this year" row that asks for you
/// ("Ask Joey" or "Compare years") and shows his answer right there.
/// It reads YearlyReview's numbers (AppStore and DeskTime); nothing goes online, and time at your
/// desk only goes to Joey when "Include time at your desk" is on (off by default, since it comes from
/// Tap In). Tap In is only read. Mac-only settings in UserDefaults (yearlyAsk.*).
@MainActor
final class YearlyAsk: ObservableObject {
    static let shared = YearlyAsk()

    private enum K {
        static let on = "yearlyAsk.on"
        static let desk = "yearlyAsk.desk"
    }

    private let defaults = UserDefaults.standard

    /// Joey can read the yearly review when you ask about your year.
    @Published var joeyCanRead: Bool { didSet { defaults.set(joeyCanRead, forKey: K.on) } }
    /// Also tell Joey your time at the desk (from Tap In). Off by default.
    @Published var includeDesk: Bool { didSet { defaults.set(includeDesk, forKey: K.desk) } }

    private init() {
        defaults.register(defaults: [K.on: true, K.desk: false])
        joeyCanRead = defaults.bool(forKey: K.on)
        includeDesk = defaults.bool(forKey: K.desk)
    }

    // MARK: Which year

    /// What "my year" means when nothing else is said: this year, or last year in January
    /// (the same year the card opens on).
    var defaultYearsBack: Int { YearlyReview.shared.defaultYearsBack }

    /// The question the card asks for you.
    static func question(yearsBack: Int, start: Date, compare: Bool) -> String {
        let name = YearlyReview.name(start)
        if compare {
            switch yearsBack {
            case 0: return "How does this year compare with last year?"
            case 1: return "How did last year (\(name)) compare with the years before it?"
            default: return "How did \(name) compare with the years before it? (\(yearsBack) years ago)"
            }
        }
        switch yearsBack {
        case 0: return "How did my year go?"
        case 1: return "How did last year (\(name)) go?"
        default: return "How did \(name) go? (\(yearsBack) years ago)"
        }
    }

    // MARK: What Joey reads

    /// The year in plain text for Joey (the get_year tool). `yearsBack` nil means the usual year.
    func report(yearsBack asked: Int?) -> String {
        guard joeyCanRead else {
            return "The user has switched off Joey reading the yearly review (Review screen, \"Your year\" card, \"Joey can read your years\"). Say so, and that get_month can still answer about single months if they want."
        }
        let review = YearlyReview.shared
        let back = min(5, max(0, asked ?? defaultYearsBack))
        let year = review.summary(yearsBack: back)
        let name = YearlyReview.name(year.start)
        guard year.hasAnything else {
            return "Nothing was recorded in \(name) (no focus, habits, tasks or mood). Say so plainly; don't invent numbers."
        }
        let before = review.previous(year)
        let desk = includeDesk && year.hasDesk
        let pct: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
        let one: (Double) -> String = { String(format: "%.1f", $0) }
        let monthName: (MonthSummary) -> String = { $0.start.formatted(.dateTime.month(.wide)) }

        var lines: [String] = []
        let which = back == 0 ? "This year" : back == 1 ? "Last year" : "The year \(back) years ago"
        let state: String
        if year.isCurrent {
            state = year.counted >= year.daysInYear
                ? "today is the last day"
                : "\(year.counted) of \(year.daysInYear) days so far, today is \(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))"
        } else {
            state = "finished"
        }
        lines.append("\(which), \(name) (\(state)).")

        // Totals
        var totals = ["focus \(FocusGoal.text(year.focus)) in \(year.sessions) \(year.sessions == 1 ? "session" : "sessions") (\(FocusGoal.text(Int(year.focusPerDay.rounded()))) a day)"]
        if let rate = year.habitRate {
            totals.append("habits kept \(pct(rate)) (\(year.habitsDone) of \(year.habitsDue) due)")
        } else {
            totals.append("no habits were due")
        }
        totals.append("\(year.tasks) \(year.tasks == 1 ? "task" : "tasks") finished (\(one(year.tasksPerDay)) a day)")
        if let mood = year.moodAverage { totals.append("average mood \(one(mood))/5 over \(year.moods.count) logged days") }
        if let sleep = year.sleepAverage { totals.append("average sleep \(one(sleep)) h") }
        if year.perfectDays > 0 { totals.append("\(year.perfectDays) \(year.perfectDays == 1 ? "day" : "days") with every habit done") }
        if desk { totals.append("\(DeskTime.text(year.desk)) at the desk (tapped in), \(DeskTime.text(year.awayTotal)) away") }
        lines.append("Totals: " + totals.joined(separator: ", ") + ".")

        // Compared with the same days of the year before
        if before.hasAnything {
            var compare: [String] = []
            let focusDiff = year.focus - before.focus
            compare.append(focusDiff == 0 ? "focus the same" : "focus \(FocusGoal.text(abs(focusDiff))) \(focusDiff > 0 ? "more" : "less") (\(FocusGoal.text(before.focus)) before)")
            if let now = year.habitRate, let then = before.habitRate {
                let points = Int(((now - then) * 100).rounded())
                compare.append(points == 0 ? "habits the same" : "habits \(abs(points)) points \(points > 0 ? "up" : "down") (\(pct(then)) before)")
            }
            let taskDiff = year.tasks - before.tasks
            compare.append(taskDiff == 0 ? "tasks the same" : "\(abs(taskDiff)) \(taskDiff > 0 ? "more" : "fewer") tasks (\(before.tasks) before)")
            if let now = year.moodAverage, let then = before.moodAverage {
                compare.append("mood \(one(now)) vs \(one(then))")
            }
            if desk, before.hasDesk {
                let diff = year.desk - before.desk
                compare.append("desk time \(DeskTime.text(abs(diff))) \(diff >= 0 ? "more" : "less")")
            }
            let span = year.isCurrent ? "the same days of \(YearlyReview.name(before.start))" : YearlyReview.name(before.start)
            lines.append("Compared with \(span): " + compare.joined(separator: ", ") + ".")
        } else {
            lines.append("Nothing was recorded in \(YearlyReview.name(before.start)), so there's no year before to compare with.")
        }

        // Earlier whole years, per day
        var earlier: [String] = []
        for extra in 1...2 where back + extra <= 6 {
            let y = review.summary(yearsBack: back + extra)
            guard y.hasAnything else { continue }
            var parts = ["focus \(FocusGoal.text(Int(y.focusPerDay.rounded()))) a day (\(FocusGoal.text(y.focus)) total)"]
            if let rate = y.habitRate { parts.append("habits \(pct(rate))") }
            parts.append("\(one(y.tasksPerDay)) tasks a day (\(y.tasks) total)")
            if let mood = y.moodAverage { parts.append("mood \(one(mood))/5") }
            earlier.append("- \(YearlyReview.name(y.start)) (whole year): " + parts.joined(separator: ", "))
        }
        if !earlier.isEmpty {
            lines.append("Years before, per day so they compare fairly with a year still going:")
            lines.append(contentsOf: earlier)
        }

        // Month by month, per day
        lines.append("Month by month (per day, so months of different lengths and a month still going compare fairly):")
        for m in year.months {
            let label = monthName(m) + (m.isCurrent && m.counted < m.days.count ? " (so far)" : "")
            guard m.hasAnything else {
                lines.append("- \(label): nothing recorded")
                continue
            }
            var parts = ["focus \(FocusGoal.text(Int(m.focusPerDay.rounded()))) a day (\(FocusGoal.text(m.focus)) total)"]
            if let rate = m.habitRate { parts.append("habits \(pct(rate))") }
            parts.append("\(m.tasks) tasks")
            if let mood = m.moodAverage { parts.append("mood \(one(mood))/5") }
            if let sleep = m.sleepAverage { parts.append("sleep \(one(sleep)) h") }
            if m.goalIsOn, m.goalDays > 0 { parts.append("focus goal \(m.goalMet)/\(m.goalDays) days") }
            if desk, m.hasDesk { parts.append("desk \(one(m.desk / Double(max(1, m.counted)) / 3600)) h a day") }
            lines.append("- \(label): " + parts.joined(separator: ", "))
        }

        // Habits one by one, with last year's same days
        let habits = year.habits
        if !habits.isEmpty {
            let then = Dictionary(before.habits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let each = habits.map { line -> String in
                var text = "\(line.habit.name) \(line.done) of \(line.due) (\(pct(line.rate)))"
                if let old = then[line.id], old.due > 0 { text += ", was \(old.done) of \(old.due)" }
                return text
            }
            lines.append("Habits: " + each.joined(separator: "; ") + ".")
        }

        if year.goalIsOn, year.goalDays > 0 {
            lines.append("Daily focus goal reached on \(year.goalMet) of \(year.goalDays) goal days.")
        }
        // Where the focus went, by life area, and month by month (Views/YearlyFocusAreas.swift).
        if let areas = YearlyFocusAreas.joeyLine(year, before: before) { lines.append(areas) }
        // The weekly area goals across the year, month by month (Views/YearlyAreaGoals.swift).
        if let areaGoals = YearlyAreaGoals.joeyLine(year) { lines.append(areaGoals) }
        // The year's most replayed focus song, and each month's (Views/YearlyOnRepeat.swift).
        if let onRepeat = YearlyOnRepeat.joeyLine(year) { lines.append(onRepeat) }
        if let run = year.longestFocusRun, run.days >= 2 {
            lines.append("Longest run of days with focus: \(run.days) days, ending \(run.end.formatted(.dateTime.day().month(.wide))).")
        }

        let highlights = review.highlights(year).map(\.text)
        if !highlights.isEmpty { lines.append("Highlights: " + highlights.joined(separator: "; ") + ".") }

        if !desk {
            lines.append("(Time at the desk isn't shared with Joey; the user can switch it on on the Review screen's \"Your year\" card.)")
        }
        lines.append("Answer from these numbers only: a short, friendly overview of the year first, then its best and hardest stretches (using the month-by-month per-day figures), how it compares with last year and the years before, and one or two things to carry into next year. Don't invent numbers. If the year isn't over, say it's so far.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - The row on the "Your year" card

/// "Ask Joey about this year": one click asks Joey (how did it go, or how it compares with the
/// years before), and his answer shows here under the year.
struct YearlyAskRow: View {
    var year: YearSummary
    @ObservedObject private var ask = YearlyAsk.shared
    @ObservedObject private var joey = Assistant.shared
    @ObservedObject private var store = AppStore.shared
    /// The question asked from here (its chat line), so only that answer shows.
    @State private var asked: UUID?
    @State private var askedYear: Date?
    @State private var busy = false
    @State private var copied = false

    private var yearsBack: Int { YearlyReview.yearsBack(of: year) }

    private var thread: [ChatLine] {
        guard let asked, let askedYear, Day.isSameDay(askedYear, year.start),
              let index = store.data.chat.firstIndex(where: { $0.id == asked }) else { return [] }
        return Array(store.data.chat[index...])
    }

    private var answer: ChatLine? { thread.dropFirst().last(where: { $0.role == .joey }) }
    private var waiting: Bool { !thread.isEmpty && joey.isBusy && answer == nil }

    private var yearWords: String {
        yearsBack == 0 ? "this year" : yearsBack == 1 ? "last year" : YearlyReview.name(year.start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ask.joeyCanRead ? Theme.accent : Color.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask Joey about \(yearWords)")
                        .font(.callout.weight(.medium))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                askButton(compare: false, title: answer == nil ? "Ask Joey" : "Ask again", symbol: "sparkles")
                askButton(compare: true, title: "Compare years", symbol: "chart.bar.xaxis")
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
                    Button("Clear") { asked = nil; askedYear = nil }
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
                Toggle("Joey can read your years", isOn: $ask.joeyCanRead)
                    .help("When you ask Joey how your year went or to compare years (here, typed, or out loud), he reads this card's numbers")
                Toggle("Include time at your desk", isOn: $ask.includeDesk)
                    .disabled(!ask.joeyCanRead)
                    .help("Also tells Joey your time at the desk, from Tap In. Off unless you switch it on.")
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
        guard ask.joeyCanRead else { return "Off. Joey won't read the yearly review; switch \"Joey can read your years\" on below." }
        return "Joey answers from these numbers, month by month and against the years before: your best and hardest stretches, and what to carry into next year. You can also just ask him \"how did my year go?\" anywhere, or out loud."
    }

    private func askButton(compare: Bool, title: String, symbol: String) -> some View {
        let question = YearlyAsk.question(yearsBack: yearsBack, start: year.start, compare: compare)
        return Button {
            busy = false
            if let id = WeeklyAsk.shared.ask(question) {
                asked = id
                askedYear = year.start
            } else {
                busy = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    busy = false
                }
            }
        } label: {
            Label(title, systemImage: symbol)
        }
        .disabled(!ask.joeyCanRead || waiting)
        .help("Asks Joey \"\(question)\" and shows his answer here")
    }
}
