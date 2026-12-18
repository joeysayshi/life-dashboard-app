import SwiftUI

// MARK: - Tick off or move what Joey read out when you tapped in

/// "Due today" read-out with Hey Joey (daily feature, 29 Nov, the next step on from Joey reading the
/// morning "Due today" when you tap in): once the Spoken greeting has read the list ("3 due today,
/// 1 overdue: Call the dentist, Finish essay and Buy milk."), you can say "Hey Joey, tick off number 2",
/// "done with the dentist", "move number 1 to tomorrow" or "push it back a day" straight away, without
/// asking "what's due today?" first. The numbers follow the order Joey read them in (the same order as
/// the welcome screen's numbered "Due today"), including the ones he summed up as "and 2 more".
///
/// It hands the list Joey just read to Ask Joey "what's due today?" (Views/Joey/ChatCopyDue.swift), so
/// everything that works after that answer works here too, for the same 30 minutes: tick off, "put it
/// back", move to a day or time, "move it back". A Reminders list read afterwards takes "number 2" over
/// as usual. "Hear the list" does the same, so it can be tried any time.
///
/// It never weakens anything: it needs "Ask Joey “what’s due today?”" on (and "Move things after…"
/// for moves), and when the list has reminders it needs "Let Joey use Reminders" on the Reminders
/// screen, the same as asking Joey; without it nothing is handed over. Ticks and moves go through
/// AppStore (Tasks, synced as usual) and EventKit (Reminders), exactly like asking Joey. Nothing new is
/// stored or sent anywhere. Mac-only switch in UserDefaults greet.morningDue.followUp (on), shown under
/// the Spoken greeting's "In the morning, read out what's due today".
@MainActor
enum SpokenDueFollowUp {
    nonisolated static let key = "greet.morningDue.followUp"
    /// How many times the short spoken hint has been said (said the first 2 times).
    nonisolated static let hintsKey = "greet.morningDue.followUp.hints"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// The list as Joey read it, waiting for him to finish speaking.
    private static var heard: [WelcomeDue.Item] = []

    /// Whether this list can be handed to Joey (switches on, and Reminders allowed when there are any).
    static func canHandOver(_ items: [WelcomeDue.Item]) -> Bool {
        guard isOn, ChatCopyDue.isOn, !items.isEmpty else { return false }
        if items.contains(where: \.isReminder), !RemindersStore.shared.joeyMayUse { return false }
        return true
    }

    /// Called by SpokenDue with the list it's about to read out.
    static func remember(_ items: [WelcomeDue.Item]) {
        heard = items
    }

    /// Called by the Spoken greeting once Joey has finished reading the list out loud.
    static func handOver() {
        let items = heard
        heard = []
        guard canHandOver(items) else { return }
        let entries = items.prefix(ChatCopyDue.maxLines).map { item -> ChatCopyDue.Entry in
            let origin: ChatCopyDue.Entry.Origin
            switch item.origin {
            case .task(let id): origin = .task(id)
            case .reminder(let id): origin = .reminder(id)
            }
            return ChatCopyDue.Entry(origin: origin, title: item.title, due: item.due, hasTime: item.hasTime,
                                     place: item.place, overdue: item.overdue)
        }
        ChatCopyDue.adoptSpokenList(Array(entries))
    }

    /// A short spoken hint after the list, the first 2 times, so the words are easy to find.
    static func spokenHint(for items: [WelcomeDue.Item], preview: Bool) -> String? {
        guard canHandOver(items) else { return nil }
        let said = UserDefaults.standard.integer(forKey: hintsKey)
        guard said < 2 else { return nil }
        if !preview { UserDefaults.standard.set(said + 1, forKey: hintsKey) }
        return items.count == 1 ? "Say \u{201C}tick it off\u{201D} when it's done."
            : "Say \u{201C}tick off number 1\u{201D} when one's done."
    }
}

// MARK: - Switch (under "In the morning, read out what's due today")

struct SpokenDueFollowUpToggle: View {
    @AppStorage(SpokenDueFollowUp.key) private var isOn = true
    @AppStorage(ChatCopyDue.key) private var askDue = true
    @ObservedObject private var reminders = RemindersStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Then let me say \u{201C}tick off number 2\u{201D} or \u{201C}move it to tomorrow\u{201D}", isOn: $isOn)
                .help("For 30 minutes after Joey reads the list, Hey Joey can tick off or move what he read, by number or name, without asking \u{201C}what's due today?\u{201D} first.")
            if isOn, let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }

    private var note: String? {
        if !askDue {
            return "Needs \u{201C}Ask Joey what\u{2019}s due today?\u{201D} on in Settings, Joey, \u{201C}Memory and conversation\u{201D}."
        }
        if !reminders.joeyMayUse {
            return "Lists with reminders need \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen."
        }
        return nil
    }
}
