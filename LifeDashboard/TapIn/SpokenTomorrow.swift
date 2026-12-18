import SwiftUI

// MARK: - Joey says what's on tomorrow when you tap in in the evening

/// "What's on tomorrow?" as the evening twin of the morning read-out (daily feature, 30 Nov, the top
/// unticked idea after Ask Joey "what's on tomorrow?"): when you tap in after a time you pick (6 pm at
/// first), the Spoken greeting ends with one short line about tomorrow:
/// "Tomorrow: Dentist at 9:00 am, then 2 more events. 3 things due: Call the dentist, Buy milk and Pay rent."
/// It's said once an evening (later taps that evening get the usual greeting).
///
/// Straight after, it hands the list to Ask Joey "what's on tomorrow?" (Views/Joey/ChatCopyTomorrow.swift),
/// so for 30 minutes "Hey Joey, add milk for tomorrow", "tick off number 2", "move number 1 to today" and
/// "take it off" work without asking "what's on tomorrow?" first. The numbers follow the order Joey read.
///
/// It's part of the Spoken greeting (TapIn/SpokenGreeting.swift), so its own rules still apply: off when
/// the greeting is off, quiet hours, "only when I've been out at least…", and it stops if you leave.
/// Events and reminders are only read when Life Dashboard already has access; it never asks. The hand-over
/// needs "Ask Joey “what’s on tomorrow?”" on and, when the list has reminders, "Let Joey use Reminders",
/// the same as asking Joey. Nothing is changed, stored or sent anywhere; the words go to Joey's voice
/// like his replies. Mac-only settings in UserDefaults greet.tomorrow.* (off at first). Switches in the
/// Spoken greeting panel on the Tap In screen, and in Settings, General, "Due today".
@MainActor
enum SpokenTomorrow {
    nonisolated static let onKey = "greet.tomorrow"
    nonisolated static let fromKey = "greet.tomorrow.from"
    nonisolated static let calendarKey = "greet.tomorrow.calendar"
    nonisolated static let remindersKey = "greet.tomorrow.reminders"
    nonisolated static let tasksKey = "greet.tomorrow.tasks"
    nonisolated static let namesKey = "greet.tomorrow.names"
    nonisolated static let nothingKey = "greet.tomorrow.sayNothing"
    nonisolated static let followUpKey = "greet.tomorrow.followUp"
    nonisolated static let hintsKey = "greet.tomorrow.hints"
    nonisolated private static let spokenDayKey = "greet.tomorrow.spokenDay"

    /// Registers the defaults once, before anything reads them.
    private static let registered: Void = {
        UserDefaults.standard.register(defaults: [
            onKey: false, fromKey: 18 * 60, calendarKey: true, remindersKey: true, tasksKey: true,
            namesKey: 3, nothingKey: true, followUpKey: true,
        ])
    }()

    private static var defaults: UserDefaults {
        _ = registered
        return UserDefaults.standard
    }

    static var isOn: Bool { defaults.bool(forKey: onKey) }
    /// Minutes after midnight; tapping in from this time until midnight gets the tomorrow line.
    static var fromMinutes: Int { defaults.integer(forKey: fromKey) }
    static var withCalendar: Bool { defaults.bool(forKey: calendarKey) }
    static var withReminders: Bool { defaults.bool(forKey: remindersKey) }
    static var withTasks: Bool { defaults.bool(forKey: tasksKey) }
    /// How many of the list Joey names (the rest are "and 2 more").
    static var nameCount: Int { min(8, max(1, defaults.integer(forKey: namesKey))) }
    /// Say "Nothing on for tomorrow yet." when it's clear.
    static var sayNothing: Bool { defaults.bool(forKey: nothingKey) }
    static var followUpOn: Bool { defaults.bool(forKey: followUpKey) }

    /// The list as Joey read it, waiting for him to finish speaking.
    private static var heard: [ChatCopyDue.Entry] = []

    /// Whether it's the evening (from the chosen time until midnight).
    static func isEvening(_ now: Date = Date()) -> Bool {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= fromMinutes
    }

    /// Already said this evening (by a real tap in, not "Hear it").
    static var spokenToday: Bool {
        guard let when = defaults.object(forKey: spokenDayKey) as? Date else { return false }
        return Day.isSameDay(when, Date())
    }

    /// Called by the Spoken greeting once Joey has said the line on a real tap in.
    static func markSpoken() {
        defaults.set(Date(), forKey: spokenDayKey)
    }

    /// The words for this tap in, or nil when this shouldn't speak now (off, before the evening, or
    /// already said tonight). `ignoreTime` is for "Hear tomorrow", which works any time.
    static func line(now: Date = Date(), preview: Bool = false, ignoreTime: Bool = false) async -> String? {
        guard isOn || ignoreTime else { return nil }
        if !ignoreTime {
            guard isEvening(now) else { return nil }
            if !preview, spokenToday { return nil }
        }
        let list = await gather(now: now)
        heard = list
        let calendar = withCalendar ? calendarWords(now: now) : nil
        guard let said = words(list, calendar: calendar) else { return nil }
        if let hint = spokenHint(for: list, preview: preview) { return said + " " + hint }
        return said
    }

    /// Open tasks and reminders due tomorrow, timed reminders first by time, then the rest by name.
    /// Reminders are read afresh only when access is already allowed.
    private static func gather(now: Date) async -> [ChatCopyDue.Entry] {
        let tomorrow = Day.adding(1, to: Day.start(now))
        var found: [ChatCopyDue.Entry] = []
        if withTasks {
            for task in AppStore.shared.data.tasks where !task.isDone {
                guard let due = task.due, Day.isSameDay(due, tomorrow) else { continue }
                found.append(ChatCopyDue.Entry(origin: .task(task.id), title: task.title, due: due, hasTime: false,
                                               place: "Tasks", overdue: false))
            }
        }
        let store = RemindersStore.shared
        if withReminders, store.access == .granted {
            await store.load()
            for item in store.pending where !item.isCompleted {
                guard let due = item.due, Day.isSameDay(due, tomorrow) else { continue }
                found.append(ChatCopyDue.Entry(origin: .reminder(item.id), title: item.title, due: due,
                                               hasTime: item.hasTime,
                                               place: item.listName.isEmpty ? "Reminders" : item.listName,
                                               overdue: false))
            }
        }
        return found.sorted { a, b in
            switch (a.hasTime, b.hasTime) {
            case (true, true) where a.due != b.due: return a.due < b.due
            case (true, false): return true
            case (false, true): return false
            default: return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
        }
    }

    /// "Dentist at 9:00 am, then 2 more events", "Mum's birthday all day", or nil when the calendar
    /// isn't allowed or tomorrow has nothing on it.
    private static func calendarWords(now: Date) -> String? {
        guard CalendarService.shared.eventAccess == .granted else { return nil }
        let day = Day.adding(1, to: Day.start(now))
        let next = Day.adding(1, to: day)
        let events = CalendarService.shared.upcoming(days: 2).filter { event in
            event.isAllDay ? (event.start < next && event.end > day) : (event.start >= day && event.start < next)
        }
        let timed = events.filter { !$0.isAllDay }.sorted { $0.start < $1.start }
        if let first = timed.first {
            var text = "\(clean(first.title)) at \(first.start.formatted(date: .omitted, time: .shortened))"
            let more = timed.count - 1
            if more > 0 { text += ", then \(more) more \(more == 1 ? "event" : "events")" }
            return text
        }
        if let allDay = events.first(where: \.isAllDay) {
            return "\(clean(allDay.title)) all day"
        }
        return nil
    }

    /// "Tomorrow: Dentist at 9:00 am, then 2 more events. 3 things due: A, B and C, and 2 more."
    static func words(_ list: [ChatCopyDue.Entry], calendar: String?) -> String? {
        var parts: [String] = []
        if let calendar { parts.append(calendar + ".") }
        if !list.isEmpty {
            let head = list.count == 1 ? "One thing due" : "\(list.count) things due"
            let names = list.prefix(nameCount).map { clean($0.title) }.filter { !$0.isEmpty }
            if names.isEmpty {
                parts.append(head + ".")
            } else {
                var text = names.count == 1 ? names[0]
                    : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
                let more = list.count - names.count
                if more > 0 { text += ", and \(more) more" }
                parts.append(head + ": " + text + ".")
            }
        }
        guard !parts.isEmpty else { return sayNothing ? "Nothing on for tomorrow yet." : nil }
        return "Tomorrow: " + parts.joined(separator: " ")
    }

    /// A title as it should be spoken: no trailing full stop (the sentence adds its own).
    private static func clean(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".!?,;:".contains(last) { text.removeLast() }
        return text
    }

    // MARK: Hey Joey straight after

    /// Whether the list can be handed to Joey (switches on, and Reminders allowed when there are any).
    static func canHandOver(_ list: [ChatCopyDue.Entry]) -> Bool {
        guard followUpOn, ChatCopyTomorrow.isOn else { return false }
        let hasReminders = list.contains { if case .reminder = $0.origin { return true } else { return false } }
        if hasReminders, !RemindersStore.shared.joeyMayUse { return false }
        return true
    }

    /// Called by the Spoken greeting once Joey has finished saying the line out loud.
    static func handOver() {
        let list = heard
        heard = []
        guard canHandOver(list) else { return }
        ChatCopyDue.adoptSpokenTomorrow(list)
        ChatCopyTomorrow.adoptSpoken()
    }

    /// A short spoken hint after the line, the first 2 times, so the words are easy to find.
    private static func spokenHint(for list: [ChatCopyDue.Entry], preview: Bool) -> String? {
        guard canHandOver(list) else { return nil }
        let said = defaults.integer(forKey: hintsKey)
        guard said < 2 else { return nil }
        if !preview { defaults.set(said + 1, forKey: hintsKey) }
        return "Say \u{201C}add milk for tomorrow\u{201D} to put something on it."
    }

    /// A few words for the switches.
    static func description(now: Date = Date()) -> String {
        let from = Calendar.current.startOfDay(for: now).addingTimeInterval(TimeInterval(fromMinutes * 60))
            .formatted(date: .omitted, time: .shortened)
        var text = "When you tap in after \(from), Joey ends the greeting with tomorrow's first event and what's due. Once an evening."
        if spokenToday, isEvening(now) { text += " Already said tonight." }
        return text
    }
}

// MARK: - Switches (Tap In screen, Spoken greeting; and Settings, General, "Due today")

struct SpokenTomorrowSettings: View {
    /// True in Settings, where it also says it needs the Spoken greeting.
    var inSettings = false

    @ObservedObject private var greet = SpokenGreeting.shared
    @ObservedObject private var reminders = RemindersStore.shared
    @AppStorage(SpokenTomorrow.onKey) private var isOn = false
    @AppStorage(SpokenTomorrow.fromKey) private var from = 18 * 60
    @AppStorage(SpokenTomorrow.calendarKey) private var calendar = true
    @AppStorage(SpokenTomorrow.remindersKey) private var withReminders = true
    @AppStorage(SpokenTomorrow.tasksKey) private var tasks = true
    @AppStorage(SpokenTomorrow.namesKey) private var names = 3
    @AppStorage(SpokenTomorrow.nothingKey) private var sayNothing = true
    @AppStorage(SpokenTomorrow.followUpKey) private var followUp = true
    @AppStorage(ChatCopyDue.key) private var askDue = true
    @AppStorage(ChatCopyTomorrow.key) private var askTomorrow = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(inSettings ? "Joey says what's on tomorrow when I tap in in the evening"
                              : "In the evening, say what's on tomorrow", isOn: $isOn)
                .help("After the time below, the Spoken greeting ends with tomorrow's first calendar event and what's due tomorrow, once an evening.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("After")
                        DatePicker("After", selection: timeBinding($from), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .fixedSize()
                        Stepper(value: $names, in: 1...8) {
                            Text("Name up to \(names)")
                        }
                        .fixedSize()
                        Spacer(minLength: 8)
                        Button {
                            if greet.isGreeting { greet.stop() } else { greet.previewTomorrow() }
                        } label: {
                            if greet.isGreeting {
                                Label("Stop", systemImage: "stop.fill")
                            } else {
                                Label("Hear tomorrow", systemImage: "play.fill")
                            }
                        }
                        .help("Hear Joey say what's on tomorrow right now, whatever the time")
                    }
                    HStack(alignment: .top, spacing: 28) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Tomorrow's first calendar event", isOn: $calendar)
                                .help("Needs Calendar allowed for Life Dashboard; this never asks for it.")
                            Toggle("Include Apple Reminders", isOn: $withReminders)
                                .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); this never asks for it.")
                            Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Say \u{201C}Nothing on for tomorrow yet\u{201D} when it's clear", isOn: $sayNothing)
                            Toggle("Then let me say \u{201C}add milk for tomorrow\u{201D}", isOn: $followUp)
                                .help("For 30 minutes after, Hey Joey can add to tomorrow's list, tick off or move what he read (\u{201C}move number 1 to today\u{201D}) without asking \u{201C}what's on tomorrow?\u{201D} first.")
                        }
                    }
                    if followUp, let note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(inSettings && !greet.isOn
                         ? "Turn on the Spoken greeting on the Tap In screen for this to speak. " + SpokenTomorrow.description()
                         : SpokenTomorrow.description())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String? {
        if !askDue || !askTomorrow {
            return "Needs \u{201C}Ask Joey what\u{2019}s on tomorrow?\u{201D} on in Settings, Joey, \u{201C}Memory and conversation\u{201D}."
        }
        if withReminders, !reminders.joeyMayUse {
            return "Lists with reminders need \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen."
        }
        return nil
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minutes.wrappedValue * 60)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
