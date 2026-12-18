import SwiftUI

// MARK: - Joey reads the morning "Due today" out loud

/// Joey reads the morning "Due today" out loud when you tap in (daily feature, 29 Nov, the next step on
/// from the Due today list, panel and notification): when you tap in before a time you pick (noon at
/// first), the Spoken greeting says how many are due today and overdue and names the first few
/// ("3 due today, 1 overdue: Call the dentist, Finish essay and Buy milk."), using the same list as the
/// welcome screen's "Due today" (Tasks screen and Apple Reminders, overdue first, then by time).
/// It takes the place of the greeting's shorter "tasks due" line, so nothing is said twice.
///
/// It's part of the Spoken greeting (TapIn/SpokenGreeting.swift), so the greeting's own rules still
/// apply: off when the greeting is off, quiet hours, "only when I've been out at least…", and it stops
/// if you leave. Reminders are only read when Life Dashboard already has Reminders access; it never
/// asks. Nothing is changed, saved or sent anywhere; the words go to Joey's voice like his replies.
/// Mac-only settings in UserDefaults greet.morningDue.* (off at first). Switches in the Spoken greeting
/// panel on the Tap In screen, and in Settings, General, "Due today".
@MainActor
enum SpokenDue {
    nonisolated static let onKey = "greet.morningDue"
    nonisolated static let remindersKey = "greet.morningDue.reminders"
    nonisolated static let tasksKey = "greet.morningDue.tasks"
    nonisolated static let untilKey = "greet.morningDue.until"
    nonisolated static let namesKey = "greet.morningDue.names"
    nonisolated static let firstOnlyKey = "greet.morningDue.firstOnly"
    nonisolated static let nothingKey = "greet.morningDue.sayNothing"
    nonisolated private static let spokenDayKey = "greet.morningDue.spokenDay"

    /// Registers the defaults once, before anything reads them.
    private static let registered: Void = {
        UserDefaults.standard.register(defaults: [
            onKey: false, remindersKey: true, tasksKey: true, untilKey: 12 * 60,
            namesKey: 3, firstOnlyKey: true, nothingKey: true,
        ])
    }()

    private static var defaults: UserDefaults {
        _ = registered
        return UserDefaults.standard
    }

    static var isOn: Bool { defaults.bool(forKey: onKey) }
    /// Minutes after midnight; tapping in from this time on gets the usual greeting.
    static var untilMinutes: Int { defaults.integer(forKey: untilKey) }
    /// How many of the list Joey names (the rest are "and 2 more").
    static var nameCount: Int { min(8, max(1, defaults.integer(forKey: namesKey))) }
    /// Only the first tap in each morning reads the list; later ones get the short line.
    static var firstOnly: Bool { defaults.bool(forKey: firstOnlyKey) }
    /// Say "Nothing due today." when the list is empty.
    static var sayNothing: Bool { defaults.bool(forKey: nothingKey) }

    /// The same list as the welcome screen, with this feature's own switches (TapIn/WelcomeDue.swift).
    private static var model: WelcomeDue { WelcomeDue.onGreeting }

    /// Whether it's before the cut-off time.
    static func isMorning(_ now: Date = Date()) -> Bool {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) < untilMinutes
    }

    /// Already read out today (by a real tap in, not "Hear it").
    static var spokenToday: Bool {
        guard let when = defaults.object(forKey: spokenDayKey) as? Date else { return false }
        return Day.isSameDay(when, Date())
    }

    /// Called by the Spoken greeting once Joey has read the list on a real tap in.
    static func markSpoken() {
        defaults.set(Date(), forKey: spokenDayKey)
    }

    /// The words for this tap in, or nil when this feature shouldn't speak now (off, afternoon,
    /// or already read this morning). `ignoreTime` is for "Hear the list", which works any time.
    static func line(now: Date = Date(), preview: Bool = false, ignoreTime: Bool = false) async -> String? {
        guard isOn || ignoreTime else { return nil }
        if !ignoreTime {
            guard isMorning(now) else { return nil }
            if !preview, firstOnly, spokenToday { return nil }
        }
        let left = await gather()
        // So Hey Joey can tick off or move what was read out (TapIn/SpokenDueFollowUp.swift).
        SpokenDueFollowUp.remember(left)
        guard let said = words(left) else { return nil }
        if let hint = SpokenDueFollowUp.spokenHint(for: left, preview: preview) { return said + " " + hint }
        return said
    }

    /// Reads Reminders afresh (when allowed), then everything due today and overdue, still to do.
    private static func gather() async -> [WelcomeDue.Item] {
        let store = RemindersStore.shared
        if model.withReminders, store.access == .granted { await store.load() }
        model.refresh()
        return model.items.filter { model.changes[$0.id] == nil }
    }

    /// "3 due today, 1 overdue: Call the dentist, Finish essay and Buy milk, and 2 more."
    static func words(_ left: [WelcomeDue.Item]) -> String? {
        let count = max(left.count, model.total)
        guard count > 0 else { return sayNothing ? "Nothing due today." : nil }
        let late = left.filter(\.overdue).count
        let head: String
        if count == 1 {
            head = late == 1 ? "One thing overdue" : "One thing due today"
        } else if late == count {
            head = "\(count) things overdue"
        } else {
            head = "\(count) due today" + (late > 0 ? ", \(late) overdue" : "")
        }
        let names = left.prefix(nameCount).map { clean($0.title) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return head + "." }
        var list: String
        if names.count == 1 {
            list = names[0]
        } else {
            list = names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
        let more = count - names.count
        if more > 0 { list += ", and \(more) more" }
        return head + ": " + list + "."
    }

    /// A title as it should be spoken: no trailing full stop (the sentence adds its own).
    private static func clean(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".!?,;:".contains(last) { text.removeLast() }
        return text
    }

    /// A few words for the switches.
    static func description(now: Date = Date()) -> String {
        let until = Calendar.current.startOfDay(for: now).addingTimeInterval(TimeInterval(untilMinutes * 60))
            .formatted(date: .omitted, time: .shortened)
        var text = "When you tap in before \(until), Joey names what's due today and overdue instead of the short tasks line."
        if firstOnly { text += spokenToday ? " Already read this morning." : " Once a morning." }
        return text
    }
}

// MARK: - Switches (Tap In screen, Spoken greeting; and Settings, General, "Due today")

struct SpokenDueSettings: View {
    /// True in Settings, where it also says it needs the Spoken greeting.
    var inSettings = false

    @ObservedObject private var greet = SpokenGreeting.shared
    @AppStorage(SpokenDue.onKey) private var isOn = false
    @AppStorage(SpokenDue.remindersKey) private var reminders = true
    @AppStorage(SpokenDue.tasksKey) private var tasks = true
    @AppStorage(SpokenDue.untilKey) private var until = 12 * 60
    @AppStorage(SpokenDue.namesKey) private var names = 3
    @AppStorage(SpokenDue.firstOnlyKey) private var firstOnly = true
    @AppStorage(SpokenDue.nothingKey) private var sayNothing = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(inSettings ? "Joey reads what's due out loud when I tap in in the morning"
                              : "In the morning, read out what's due today", isOn: $isOn)
                .help("Before the time below, the Spoken greeting names what's due today and overdue, from the same list as the welcome screen's Due today.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("Before")
                        DatePicker("Before", selection: timeBinding($until), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .fixedSize()
                        Stepper(value: $names, in: 1...8) {
                            Text("Name up to \(names)")
                        }
                        .fixedSize()
                        Spacer(minLength: 8)
                        Button {
                            if greet.isGreeting { greet.stop() } else { greet.previewMorningDue() }
                        } label: {
                            if greet.isGreeting {
                                Label("Stop", systemImage: "stop.fill")
                            } else {
                                Label("Hear the list", systemImage: "play.fill")
                            }
                        }
                        .help("Hear Joey read what's due right now, whatever the time")
                    }
                    HStack(alignment: .top, spacing: 28) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Include Apple Reminders", isOn: $reminders)
                                .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); this never asks for it.")
                            Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Only the first time each morning", isOn: $firstOnly)
                                .help("Later taps that morning get the short tasks line instead")
                            Toggle("Say \u{201C}Nothing due today\u{201D} when it's clear", isOn: $sayNothing)
                        }
                    }
                    SpokenDueFollowUpToggle()
                    Text(inSettings && !greet.isOn
                         ? "Turn on the Spoken greeting on the Tap In screen for this to speak. " + SpokenDue.description()
                         : SpokenDue.description())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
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
