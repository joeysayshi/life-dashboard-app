import SwiftUI
import AppKit
import Combine

/// Year in review on your phone: on 31 December, at the time you pick, Life Dashboard sends the
/// "Your year" summary from the Review screen to your iPhone as one ntfy message (the app Tap In's
/// alerts and the nightly recap arrive in): focus, habits kept, tasks finished, how that compares
/// with last year, the best month and, if you like, a line per month.
///
/// It sits with the nightly recap (Review screen, "Nightly recap on your phone") and goes the same
/// way: to Tap In's private alert topic on ntfy.sh. Because that sends a summary of your year off
/// the Mac, it stays off until you switch it on, and it works whether or not the nightly recap is on.
/// Only numbers and month names are sent: never task, focus or journal text. Habit names only with
/// "Name the strongest and slipped habits", and mood and sleep only with "Mood and sleep" (both off).
/// The numbers come from YearlyReview (Views/YearlyReview.swift), so they match the card exactly.
/// If the Mac is asleep or Life Dashboard is closed at that time, it still sends up to three hours
/// later (still for the year that just ended, even past midnight); after that the year is skipped.
/// It only reads Tap In's alert topic; Tap In's lock, checks, alerts and topics are never changed.
/// Mac-only settings in UserDefaults (yearRecap.*).
@MainActor
final class YearRecap: ObservableObject {
    static let shared = YearRecap()

    private enum K {
        static let on = "yearRecap.on"
        static let minutes = "yearRecap.minutes"
        static let months = "yearRecap.months"
        static let habitNames = "yearRecap.habitNames"
        static let mood = "yearRecap.mood"
        static let desk = "yearRecap.desk"
        static let quiet = "yearRecap.quiet"
        static let sentYear = "yearRecap.sentYear"
        static let last = "yearRecap.last"
    }

    /// How late it still sends when the Mac was asleep at the time.
    static let lateWindow: TimeInterval = 3 * 3600

    /// Send the year to your phone on 31 Dec (off by default: it sends a summary of your year to ntfy.sh).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); check() } }
    /// When to send on 31 Dec, in minutes after midnight (6:00 pm = 1080).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// A short line for each month.
    @Published var months: Bool { didSet { defaults.set(months, forKey: K.months) } }
    /// Name the strongest habit and one that slipped (sends their names).
    @Published var habitNames: Bool { didSet { defaults.set(habitNames, forKey: K.habitNames) } }
    /// Mood and sleep from your check-ins.
    @Published var mood: Bool { didSet { defaults.set(mood, forKey: K.mood) } }
    /// Time at your desk, from Tap In's desk time (only when that's on).
    @Published var desk: Bool { didSet { defaults.set(desk, forKey: K.desk) } }
    /// Arrives without a sound (ntfy's low priority).
    @Published var quiet: Bool { didSet { defaults.set(quiet, forKey: K.quiet) } }

    /// What happened last time, in a few words.
    @Published private(set) var last: String? { didSet { defaults.set(last, forKey: K.last) } }
    @Published private(set) var sending = false

    /// The year ("2026") whose summary has already gone.
    private(set) var sentYear: String { didSet { defaults.set(sentYear, forKey: K.sentYear) } }
    /// After a failed send, waits a while before trying again.
    private var retryAfter: Date? = nil

    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.minutes: 18 * 60, K.months: true, K.habitNames: false,
            K.mood: false, K.desk: true, K.quiet: false,
        ])
        isOn = d.bool(forKey: K.on)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        months = d.bool(forKey: K.months)
        habitNames = d.bool(forKey: K.habitNames)
        mood = d.bool(forKey: K.mood)
        desk = d.bool(forKey: K.desk)
        quiet = d.bool(forKey: K.quiet)
        last = d.string(forKey: K.last)
        sentYear = d.string(forKey: K.sentYear) ?? ""

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in YearRecap.shared.check() }
        }
        // Catches up straight after the Mac wakes, if the time passed while it slept.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(25))
                YearRecap.shared.check()
            }
        }
    }

    // MARK: When (31 December)

    /// The send time on 31 Dec of the year starting on `yearStart`.
    private func sendTime(forYear yearStart: Date) -> Date? {
        var parts = DateComponents()
        parts.year = Calendar.current.component(.year, from: yearStart)
        parts.month = 12
        parts.day = 31
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        return Calendar.current.date(from: parts)
    }

    /// The year (its 1 Jan) whose summary is due now: this year's on 31 Dec, or last year's just
    /// after midnight on 1 Jan when the Mac was asleep at the time.
    private func dueYear(now: Date = Date()) -> Date? {
        let thisYear = YearlyReview.yearStart(now)
        for back in 0...1 {
            guard let start = Calendar.current.date(byAdding: .year, value: -back, to: thisYear),
                  let time = sendTime(forYear: start) else { continue }
            if time <= now, now < time.addingTimeInterval(Self.lateWindow) { return start }
        }
        return nil
    }

    var sendTimeOfDay: Date {
        get { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
        }
    }

    /// When the next one goes: "31 Dec at 6:00 pm", "today at 6:00 pm", "any moment now".
    func nextDescription(now: Date = Date()) -> String {
        let time = sendTimeOfDay.formatted(date: .omitted, time: .shortened)
        if let due = dueYear(now: now), YearlyReview.name(due) != sentYear { return "any moment now" }
        let thisYear = YearlyReview.yearStart(now)
        if let send = sendTime(forYear: thisYear), now < send {
            return Day.isSameDay(now, send) ? "today at \(time)" : "31 Dec at \(time)"
        }
        return "31 Dec next year at \(time)"
    }

    /// The alert topic Tap In set up; empty until alerts are set up.
    var hasTopic: Bool { !TapIn.shared.alertTopic.isEmpty }

    /// The year "Send now" and the preview use: this year, or last year in January (like the card).
    var previewYear: YearSummary {
        YearlyReview.shared.summary(yearsBack: YearlyReview.shared.defaultYearsBack)
    }

    // MARK: Checking

    /// Runs every minute: sends the year once its time has come on 31 Dec.
    func check() {
        guard isOn, !sending else { return }
        guard let start = dueYear() else { return }
        guard YearlyReview.name(start) != sentYear else { return }
        if let retryAfter, Date() < retryAfter { return }
        guard hasTopic else {
            last = "Couldn't send: set up Tap In alerts first (Tap In screen, Alerts)."
            retryAfter = Date().addingTimeInterval(30 * 60)
            return
        }
        Task { await send(YearlyReview.shared.summary(start: start), automatic: true) }
    }

    /// Sends a year now (the Send now button sends the year the card opens on, so far).
    func send(_ year: YearSummary? = nil, automatic: Bool = false) async {
        guard !sending else { return }
        let topic = TapIn.shared.alertTopic
        guard !topic.isEmpty else {
            last = "Couldn't send: set up Tap In alerts first (Tap In screen, Alerts)."
            return
        }
        let y = year ?? previewYear
        sending = true
        let recap = message(for: y)
        let problem = await NightlyRecap.post(topic: topic, title: recap.title, body: recap.body, quiet: quiet, tags: "sparkles")
        sending = false
        let now = Date().formatted(date: .omitted, time: .shortened)
        let name = YearlyReview.name(y.start)
        if let problem {
            last = "Couldn't send at \(now): \(problem)"
            if automatic { retryAfter = Date().addingTimeInterval(10 * 60) }
        } else {
            last = automatic ? "Sent \(name) to your phone at \(now) on 31 Dec." : "Sent \(name)\(isUnfinished(y) ? " so far" : "") to your phone at \(now)."
            if automatic { sentYear = name; retryAfter = nil }
        }
    }

    // MARK: The message

    private func isUnfinished(_ y: YearSummary) -> Bool {
        y.isCurrent && y.counted < y.daysInYear - 1
    }

    private func percent(_ rate: Double) -> Int { Int((rate * 100).rounded()) }

    /// The title and lines that go to your phone. Numbers and month names only, unless habit
    /// names or mood are switched on.
    func message(for y: YearSummary) -> (title: String, body: String) {
        let review = YearlyReview.shared
        let before = review.previous(y)
        let compare = before.hasAnything
        var lines: [String] = []

        if !y.hasAnything {
            let title = "Your year: \(YearlyReview.name(y.start))"
            return (title, "Nothing recorded this year yet.")
        }

        if isUnfinished(y) { lines.append("So far: \(y.counted) of \(y.daysInYear) days") }

        // Focus, with last year's same days.
        var focus = "Focus: \(FocusGoal.text(y.focus)) in \(y.sessions) \(y.sessions == 1 ? "session" : "sessions") (\(FocusGoal.text(Int(y.focusPerDay.rounded()))) a day)"
        if compare {
            let difference = y.focus - before.focus
            focus += abs(difference) < 60 ? ", about the same as last year"
                : ", \(FocusGoal.text(abs(difference))) \(difference > 0 ? "more" : "less") than last year"
        }
        lines.append(focus)

        if let rate = y.habitRate {
            var line = "Habits: \(percent(rate))% kept (\(y.habitsDone) of \(y.habitsDue))"
            if compare, let old = before.habitRate {
                let points = percent(rate) - percent(old)
                line += points == 0 ? ", same as last year" : ", \(abs(points)) \(abs(points) == 1 ? "point" : "points") \(points > 0 ? "up" : "down") on last year"
            }
            lines.append(line)
        }
        if y.perfectDays > 0 {
            lines.append("Every habit done on \(y.perfectDays) \(y.perfectDays == 1 ? "day" : "days")")
        }

        var tasks = "Tasks: \(y.tasks) finished (\(String(format: "%.1f", y.tasksPerDay)) a day)"
        if compare {
            let difference = y.tasks - before.tasks
            if difference != 0 { tasks += ", \(abs(difference)) \(difference > 0 ? "more" : "fewer") than last year" }
        }
        lines.append(tasks)

        if y.goalIsOn, y.goalDays > 0 {
            lines.append("Focus goal reached on \(y.goalMet) of \(y.goalDays) days")
        }
        if let run = y.longestFocusRun, run.days >= 3 {
            lines.append("Longest focus run: \(run.days) days in a row")
        }

        let active = y.months.filter { $0.hasAnything }
        let monthName: (MonthSummary) -> String = { $0.start.formatted(.dateTime.month(.wide)) }
        if active.count >= 2, let best = active.max(by: { $0.focusPerDay < $1.focusPerDay }), best.focus > 0 {
            lines.append("Best month for focus: \(monthName(best)) (\(FocusGoal.text(Int(best.focusPerDay.rounded()))) a day)")
        }
        let habitMonths = active.filter { $0.habitRate != nil }
        if habitMonths.count >= 2, let best = habitMonths.max(by: { ($0.habitRate ?? 0) < ($1.habitRate ?? 0) }), let rate = best.habitRate, rate > 0 {
            lines.append("Best month for habits: \(monthName(best)) (\(percent(rate))%)")
        }

        if habitNames {
            let habits = y.habits
            if let top = habits.first, top.done > 0 {
                lines.append("Strongest habit: \(top.habit.name), \(top.done) of \(top.due)")
            }
            if let slipped = habits.filter({ $0.due >= 10 && $0.rate < 0.6 }).min(by: { $0.rate < $1.rate }),
               slipped.habit.id != habits.first?.habit.id {
                lines.append("Slipped: \(slipped.habit.name), \(slipped.done) of \(slipped.due)")
            }
        }

        if mood {
            if let average = y.moodAverage {
                lines.append("Mood: mostly \(Mood.name(Int(average.rounded()))) (\(y.moods.count) \(y.moods.count == 1 ? "day" : "days") logged)")
            }
            if let sleep = y.sleepAverage {
                lines.append("Sleep: \(String(format: "%.1f", sleep)) h a night on average")
            }
        }

        if desk, y.hasDesk {
            lines.append("At your desk: \(DeskTime.text(y.desk)), away \(DeskTime.text(y.awayTotal))")
        }

        if months, !active.isEmpty {
            lines.append("")
            lines.append("Month by month:")
            for m in active {
                var parts = ["focus \(FocusGoal.text(Int(m.focusPerDay.rounded())))/day"]
                if let rate = m.habitRate { parts.append("habits \(percent(rate))%") }
                parts.append("\(m.tasks) \(m.tasks == 1 ? "task" : "tasks")")
                lines.append("\(MonthlyReview.shortName(m.start)): " + parts.joined(separator: ", "))
            }
        }

        let title = "Your year: \(YearlyReview.name(y.start))\(isUnfinished(y) ? " so far" : "")"
        return (title, lines.joined(separator: "\n"))
    }
}

// MARK: - Review screen

/// "Year in review on your phone": the part of the Nightly recap panel (foot of the Review screen)
/// that sends the year on 31 Dec.
struct YearRecapSection: View {
    @ObservedObject private var recap = YearRecap.shared
    @ObservedObject private var tapIn = TapIn.shared
    @State private var showPreview = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()

            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.ember))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Year in review on your phone")
                        .font(.body.weight(.semibold))
                    Text(headline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Send the year on 31 Dec", isOn: $recap.isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help("On 31 December, the \"Your year\" summary from the Review screen arrives in ntfy on your phone")
            }

            Text("On 31 December your iPhone gets the \"Your year\" summary as one message in ntfy, through ntfy.sh to the same private alert topic. Only numbers and month names are sent, unless you switch on the habit names or mood below. It works whether or not the nightly recap is on.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    DatePicker("On 31 Dec at", selection: Binding(get: { recap.sendTimeOfDay }, set: { recap.sendTimeOfDay = $0 }),
                               displayedComponents: .hourAndMinute)
                        .fixedSize()
                    Spacer(minLength: 8)
                    Toggle("Quiet (no sound)", isOn: $recap.quiet)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .leading)],
                          alignment: .leading, spacing: 8) {
                    Toggle("Month by month", isOn: $recap.months)
                    Toggle("Time at your desk", isOn: $recap.desk)
                    Toggle("Mood and sleep", isOn: $recap.mood)
                }
                Toggle("Name the strongest and slipped habits (sends their names)", isOn: $recap.habitNames)
            }

            if showPreview {
                VStack(alignment: .leading, spacing: 4) {
                    let year = recap.previewYear
                    let preview = recap.message(for: year)
                    Text("PREVIEW, \(YearlyReview.name(year.start))\(year.isCurrent ? " SO FAR" : "")")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Label(preview.title, systemImage: "sparkles")
                        .font(.callout.weight(.semibold))
                    Text(preview.body)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
            }

            HStack(spacing: 10) {
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
                Spacer()
                Button(showPreview ? "Hide preview" : "Preview") { showPreview.toggle() }
                    .help("See the message your phone would get, with the year so far")
                Button {
                    Task { await recap.send() }
                } label: {
                    Label(recap.sending ? "Sending…" : "Send now", systemImage: "paperplane.fill")
                }
                .disabled(recap.sending || !recap.hasTopic)
                .help("Send the year so far to your phone now")
            }
        }
    }

    private var headline: String {
        recap.isOn ? "Next: \(recap.nextDescription())" : "Off: nothing is sent"
    }

    private var footer: String {
        if !recap.hasTopic { return "Set up Tap In alerts first (button above)." }
        if let last = recap.last { return last }
        return "If the Mac is asleep at that time it sends when it wakes, up to three hours late. Settings stay on this Mac."
    }
}
