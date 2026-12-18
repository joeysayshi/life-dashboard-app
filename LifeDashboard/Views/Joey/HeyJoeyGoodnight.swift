import SwiftUI
import AppKit

// MARK: - "Hey Joey, goodnight": tomorrow in the banner

/// "Hey Joey, goodnight" (daily feature, 30 Nov, the Hey Joey banner's twin of the evening Tomorrow
/// lines on the welcome screen, Today screen and lock screen): say "Hey Joey, goodnight" (or "night
/// Joey", "I'm off to bed"…), or just "goodnight" to end a conversation, and the banner at the top of
/// the screen shows tomorrow for a few seconds: "Goodnight · Tomorrow · Dentist at 9:00 am, then 2 more
/// · 3 due: Call the dentist, Buy milk and 1 more". So the last thing you see before bed is tomorrow.
///
/// It's an instant command: nothing goes to the AI, and nothing is changed. After midnight (until
/// 4 am) "tomorrow" means the day that has just started. Joey can say it out loud too ("Goodnight.
/// Tomorrow: Dentist at 9:00 am, then 2 more. 3 things due."), and can put the screen to sleep once
/// the banner has gone (off at first). Saying "Hey Joey" again before then cancels the sleep.
///
/// Off at first. Needs "Show Joey on screen" on (it uses the same banner) and never shows while Tap In
/// is Away. Reads tasks from AppStore.shared, reminders from RemindersStore and events from
/// CalendarService, and reminders and events only when Life Dashboard already has access (it never
/// asks). Nothing is stored or sent anywhere.
/// Switches in Settings, Joey, Voice, under "Show Joey on screen": UserDefaults heyjoey.goodnight (off),
/// heyjoey.goodnight.say (on), heyjoey.goodnight.sleep (off), heyjoey.goodnight.seconds (8).
@MainActor
enum HeyJoeyGoodnight {
    nonisolated static let key = "heyjoey.goodnight"
    nonisolated static let sayKey = "heyjoey.goodnight.say"
    nonisolated static let sleepKey = "heyjoey.goodnight.sleep"
    nonisolated static let secondsKey = "heyjoey.goodnight.seconds"

    private static var defaults: UserDefaults { .standard }
    static var isOn: Bool { defaults.object(forKey: key) as? Bool ?? false }
    static var sayIt: Bool { defaults.object(forKey: sayKey) as? Bool ?? true }
    static var sleepAfter: Bool { defaults.object(forKey: sleepKey) as? Bool ?? false }
    static var seconds: Int { defaults.object(forKey: secondsKey) as? Int ?? 8 }

    /// What the banner shows.
    struct Card: Equatable {
        /// "Dentist at 9:00 am, then 2 more" or "Mum's birthday, all day"; nil when nothing's on.
        var eventText: String?
        var eventColor: Color?
        /// Open tasks and reminders due tomorrow, in the menu bar's order.
        var due: [String]
        /// "Locking at 11:42 pm · cancel from the menu bar" while a bedtime countdown runs (TapIn/BedtimeGoodnight.swift).
        var lockText: String? = nil

        var isClear: Bool { eventText == nil && due.isEmpty }

        /// "3 due: Call the dentist, Buy milk and 1 more".
        var dueWords: String? {
            guard !due.isEmpty else { return nil }
            let names = due.prefix(2).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            var text = "\(due.count) due: " + names.joined(separator: ", ")
            let more = due.count - names.count
            if more > 0 { text += " and \(more) more" }
            return text
        }
    }

    /// Bumped on every goodnight, so an older one never puts the screen to sleep.
    private static var token = 0

    /// The ways of saying it. "Joey", "Jarvis" or "mate" on the end are fine too.
    static let phrases: Set<String> = [
        "goodnight", "good night", "night", "night night", "nighty night", "nite", "g'night", "gnight",
        "goodnight then", "good night then", "night then",
        "i'm going to bed", "im going to bed", "going to bed", "i'm off to bed", "im off to bed", "off to bed",
        "i'm heading to bed", "im heading to bed", "heading to bed", "time for bed", "bedtime", "bed time"
    ]

    /// True for "goodnight", "good night Joey", "I'm off to bed"… and nothing longer, so
    /// "goodnight moon on Spotify" still goes to Joey as before.
    static func matches(_ said: String) -> Bool {
        var plain = said.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z' ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        for start in ["ok ", "okay ", "right ", "alright ", "well "] where plain.hasPrefix(start) {
            plain = String(plain.dropFirst(start.count))
        }
        for end in [" joey", " jarvis", " mate", " buddy"] where plain.hasSuffix(end) {
            plain = String(plain.dropLast(end.count))
        }
        return phrases.contains(plain)
    }

    /// Called by HeyJoey with what was said after "Hey Joey" (or as a conversation's last words).
    /// Returns true when it showed tomorrow, so the words aren't sent to Joey.
    static func handle(_ said: String) -> Bool {
        guard isOn, HeyJoeyHUD.isOn, TapIn.shared.state != .away, matches(said) else { return false }
        start()
        return true
    }

    /// Shows the card straight away from what's already on this Mac, then again once Reminders has
    /// its latest; says it if that's on, and sleeps the screen afterwards if that's on.
    static func start(preview: Bool = false) {
        token += 1
        let mine = token
        let day = reference(now: Date())
        let card = makeCard(now: day)
        let speech = spoken(card)
        let say = sayIt && !preview
        // Long enough to read it, and to hear it when he says it.
        let linger = Double(seconds) + (say ? Double(speech.count) / 14 : 0)
        HeyJoeyHUD.shared.showGoodnight(card, for: linger)
        Task { @MainActor in
            var latest = card
            let store = RemindersStore.shared
            if store.access == .granted {
                await store.load()
                let fresh = makeCard(now: day)
                if fresh != latest, mine == token {
                    latest = fresh
                    HeyJoeyHUD.shared.updateGoodnight(fresh)
                }
            }
            if say, mine == token, TapIn.shared.state != .away {
                await VoiceOutput.shared.speak(spoken(latest))
            }
        }
        guard sleepAfter, !preview else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((linger + 0.6) * 1_000_000_000))
            while VoiceOutput.shared.isSpeaking { try? await Task.sleep(nanoseconds: 300_000_000) }
            // Not if "Hey Joey" was said again since (the banner then shows something else), or you went Away.
            guard mine == token, HeyJoeyHUD.shared.goodnight != nil, TapIn.shared.state != .away else { return }
            await MacActions.sleepDisplay()
        }
    }

    /// After midnight (until 4 am) "tomorrow" is the day that has just started.
    static func reference(now: Date) -> Date {
        Day.calendar.component(.hour, from: now) < 4 ? now.addingTimeInterval(-6 * 3600) : now
    }

    /// Tomorrow's first event and what's due, from what's already on this Mac.
    static func makeCard(now: Date) -> Card {
        let events = WelcomeTomorrow.tomorrowEvents(now: now)
        let reminders = RemindersStore.shared
        let items = MenuBarTomorrow.items(tasks: AppStore.shared.data.tasks,
                                          reminders: reminders.access == .granted ? reminders.pending : [],
                                          withTasks: true, withReminders: true, now: now)
        return Card(eventText: WelcomeTomorrow.eventWords(events), eventColor: events.first?.color,
                    due: items.map(\.title), lockText: BedtimeGoodnight.bannerLine())
    }

    /// "Goodnight. Tomorrow: Dentist at 9:00 am, then 2 more. 3 things due." (Never says "Joey",
    /// which Hey Joey would hear as "stop".)
    static func spoken(_ card: Card) -> String {
        let said = spokenTomorrow(card)
        // "Goodnight" at bedtime: "… Locking up in 5 minutes."
        guard card.lockText != nil, let lock = BedtimeGoodnight.spokenLine() else { return said }
        return said + " " + lock
    }

    private static func spokenTomorrow(_ card: Card) -> String {
        guard !card.isClear else { return "Goodnight. Nothing on for tomorrow yet." }
        var parts: [String] = []
        if let event = card.eventText { parts.append(event + ".") }
        if !card.due.isEmpty { parts.append(card.due.count == 1 ? "One thing due." : "\(card.due.count) things due.") }
        return "Goodnight. Tomorrow: " + parts.joined(separator: " ")
    }
}

// MARK: - The card in the banner

/// Shown in the Hey Joey banner under "Goodnight".
struct HeyJoeyGoodnightCardView: View {
    let card: HeyJoeyGoodnight.Card

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label {
                Text("Tomorrow").fontWeight(.semibold)
            } icon: {
                Image(systemName: "sunrise")
                    .foregroundStyle(.orange)
            }
            .font(.title3)
            if let eventText = card.eventText {
                HStack(spacing: 7) {
                    Circle()
                        .fill(card.eventColor ?? .accentColor)
                        .frame(width: 8, height: 8)
                    Text(eventText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            if let dueWords = card.dueWords {
                HStack(spacing: 7) {
                    Image(systemName: "checklist")
                        .foregroundStyle(.secondary)
                    Text(dueWords)
                        .lineLimit(2)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if card.isClear {
                Text("Nothing on yet. Sleep well.")
                    .foregroundStyle(.secondary)
            }
            if let lockText = card.lockText {
                // "Goodnight" at bedtime (TapIn/BedtimeGoodnight.swift): when Away goes up.
                HStack(spacing: 7) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(.indigo)
                    Text(lockText)
                        .lineLimit(1)
                        .monospacedDigit()
                }
            }
        }
        .font(.callout)
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }
}

// MARK: - Settings

/// The switches, in Settings, Joey, Voice, under "Show Joey on screen".
struct HeyJoeyGoodnightSettings: View {
    @AppStorage(HeyJoeyGoodnight.key) private var isOn = false
    @AppStorage(HeyJoeyGoodnight.sayKey) private var say = true
    @AppStorage(HeyJoeyGoodnight.sleepKey) private var sleep = false
    @AppStorage(HeyJoeyGoodnight.secondsKey) private var seconds = 8

    var body: some View {
        Toggle("\u{201C}Hey Joey, goodnight\u{201D} shows tomorrow's first event and what's due", isOn: $isOn)
            .help("Also \u{201C}night Joey\u{201D}, \u{201C}I\u{2019}m off to bed\u{201D}, or \u{201C}goodnight\u{201D} to end a conversation. The banner at the top of the screen shows tomorrow for a few seconds; nothing goes to the AI.")
        if isOn {
            Picker("Show it for", selection: $seconds) {
                Text("5 seconds").tag(5)
                Text("8 seconds").tag(8)
                Text("12 seconds").tag(12)
            }
            .fixedSize()
            Toggle("Say it out loud too (\u{201C}Goodnight. Tomorrow: Dentist at 9:00 am…\u{201D})", isOn: $say)
            Toggle("Then put the screen to sleep", isOn: $sleep)
                .help("Once the banner has gone. Saying \u{201C}Hey Joey\u{201D} again before then cancels it. Only the display sleeps; nothing is locked or changed.")
            Button("Show me now") { HeyJoeyGoodnight.start(preview: true) }
            Text("Reads Calendar, Tasks and Reminders on this Mac (only when they're already allowed); nothing is stored or sent anywhere. After midnight, \u{201C}tomorrow\u{201D} is the day that has just started.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
