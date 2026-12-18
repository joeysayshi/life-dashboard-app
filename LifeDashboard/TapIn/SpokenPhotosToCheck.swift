import SwiftUI

// MARK: - Joey says how many photos are left to check when you tap in

/// "Photos to check" in the morning briefing (daily feature, 4 Dec, fourth; the top idea on the list).
/// When you tap in and some of the camera's photos still have no "Me" or "Not me" answer, the Spoken
/// greeting adds one short line, right after "Someone was seen twice while you were out":
/// "2 photos to check from last night, and 1 older one." The first couple of times, when Joey can
/// open them ("Joey can tell me about photos to check", TapIn/JoeyPhotosToCheck.swift), he adds how
/// to ask: "Say “Hey Joey, open the photos to check” to go through them."
///
/// "From last night" when you left the day before (or in the small hours) and it's still morning;
/// otherwise "from while you were out". Older unanswered photos are counted too, unless that's
/// switched off. At first it's only said in the morning (before noon), like the morning read-out.
///
/// It's part of the Spoken greeting (TapIn/SpokenGreeting.swift), so the greeting's own rules still
/// apply: it only speaks after you've tapped in, never while Away, it's off when the greeting is off,
/// it respects quiet hours and "only when I've been out at least…", and it stops if you leave.
/// It counts the same photos as the "Not checked" filter (SeenPhotoAnswers says .unanswered), so it
/// needs the "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift).
/// Read only: it never changes the face check, the alerts, the lock, the tokens or the phone check,
/// and the photos are never sent anywhere; only the count goes to Joey's voice, like his replies.
///
/// Off at first. Mac-only settings in UserDefaults greet.photosToCheck.* (Tap In screen, Spoken
/// greeting panel, under the evening "tomorrow" one).
@MainActor
enum SpokenPhotosToCheck {
    nonisolated static let onKey = "greet.photosToCheck"
    nonisolated static let morningKey = "greet.photosToCheck.morningOnly"
    nonisolated static let olderKey = "greet.photosToCheck.older"
    nonisolated private static let hintsKey = "greet.photosToCheck.hints"

    /// Registers the defaults once, before anything reads them.
    private static let registered: Void = {
        UserDefaults.standard.register(defaults: [
            onKey: false, morningKey: true, olderKey: true,
        ])
    }()

    private static var defaults: UserDefaults {
        _ = registered
        return UserDefaults.standard
    }

    static var isOn: Bool { defaults.bool(forKey: onKey) }
    /// Only say it when tapping in before noon.
    static var morningOnly: Bool { defaults.bool(forKey: morningKey) }
    /// Count older unanswered photos too ("and 1 older one").
    static var withOlder: Bool { defaults.bool(forKey: olderKey) }

    /// Before noon.
    static func isMorning(_ now: Date = Date()) -> Bool {
        Calendar.current.component(.hour, from: now) < 12
    }

    /// The words for this tap in, or nil when there's nothing to say (off, afternoon, "Not me" labels
    /// off, Away, or every photo answered). `ignoreTime` is for "Hear it", which works any time.
    static func line(awayFor: TimeInterval?, now: Date = Date(), preview: Bool = false,
                     ignoreTime: Bool = false) -> String? {
        guard isOn || ignoreTime else { return nil }
        // Only once you're home: nothing about the photos is ever said while Away.
        guard TapIn.shared.state == .home, VisitorNotMe.isOn else { return nil }
        if !ignoreTime, morningOnly, !isMorning(now) { return nil }

        let answers = SeenPhotoAnswers.shared
        let waiting = TapIn.shared.sightings.filter { answers.answer(for: $0) == .unanswered && $0.date <= now }
        guard !waiting.isEmpty else { return nil }

        let since = awayFor.map { now.addingTimeInterval(-$0) }
        let recent = since.map { start in waiting.filter { $0.date >= start }.count } ?? 0
        let older = waiting.count - recent

        var text: String
        if let since, recent > 0 {
            text = photos(recent) + " to check " + period(since: since, now: now)
            if withOlder, older > 0 { text += ", and \(older) older \(older == 1 ? "one" : "ones")" }
            text += "."
        } else if withOlder {
            text = older == 1 ? "One older photo still to check." : "\(older) older photos still to check."
        } else {
            return nil
        }
        if let hint = spokenHint(preview: preview) { text += " " + hint }
        return text
    }

    /// "One photo" or "3 photos".
    private static func photos(_ count: Int) -> String {
        count == 1 ? "One photo" : "\(count) photos"
    }

    /// "from last night" after a night away (left yesterday or in the small hours, back before noon),
    /// otherwise "from while you were out".
    private static func period(since: Date, now: Date) -> String {
        let calendar = Calendar.current
        let leftOvernight = !calendar.isDate(since, inSameDayAs: now) || calendar.component(.hour, from: since) < 5
        return isMorning(now) && leftOvernight ? "from last night" : "from while you were out"
    }

    /// How to open them, the first 2 times, when Joey is allowed to open them.
    private static func spokenHint(preview: Bool) -> String? {
        guard JoeyPhotosToCheck.isOn else { return nil }
        let said = defaults.integer(forKey: hintsKey)
        guard said < 2 else { return nil }
        if !preview { defaults.set(said + 1, forKey: hintsKey) }
        return "Say \u{201C}Hey Joey, open the photos to check\u{201D} to go through them."
    }

    /// A few words for the switch.
    static func description() -> String {
        var text = "When you tap in and some of the camera's photos have no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer, Joey says how many, like \u{201C}2 photos to check from last night.\u{201D}"
        text += morningOnly ? " Only before noon." : " Any time of day."
        text += " Never while Away; only the count is spoken."
        return text
    }
}

// MARK: - Switches (Tap In screen, Spoken greeting panel)

struct SpokenPhotosToCheckSettings: View {
    @ObservedObject private var greet = SpokenGreeting.shared
    @AppStorage(SpokenPhotosToCheck.onKey) private var isOn = false
    @AppStorage(SpokenPhotosToCheck.morningKey) private var morningOnly = true
    @AppStorage(SpokenPhotosToCheck.olderKey) private var older = true
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(JoeyPhotosToCheck.key) private var joeyOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Say how many photos are left to check", isOn: $isOn)
                .help("When some of the camera's photos have no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer yet, the Spoken greeting adds one line, like \u{201C}2 photos to check from last night.\u{201D}")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 28) {
                        Toggle("Only in the morning (before noon)", isOn: $morningOnly)
                        Toggle("Count older ones too", isOn: $older)
                            .help("Also says \u{201C}and 1 older one\u{201D} for photos from earlier times away that are still unanswered.")
                        Spacer(minLength: 8)
                        Button {
                            if greet.isGreeting { greet.stop() } else { greet.previewPhotosToCheck() }
                        } label: {
                            if greet.isGreeting {
                                Label("Stop", systemImage: "stop.fill")
                            } else {
                                Label("Hear it", systemImage: "play.fill")
                            }
                        }
                        .help("Hear Joey say the photos line right now, whatever the time")
                        .disabled(!notMeOn)
                    }
                    if !notMeOn {
                        Text("Needs \u{201C}Not me\u{201D} labels: tick it in Visitor history (\u{201C}Seen while you were away\u{201D} on this screen).")
                            .font(.caption)
                            .foregroundStyle(Theme.ember)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !joeyOn {
                        Text("Turn on \u{201C}Joey can tell me about photos to check\u{201D} in the Status panel and Joey will also say how to open them.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(SpokenPhotosToCheck.description())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }
}
