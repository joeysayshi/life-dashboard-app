import SwiftUI

// MARK: - New and older photos on the "Photos to check" notification

/// "Older" photos on the notification too (daily feature, 6 Dec, thirteenth; the top idea on the
/// list). The quiet "Photos to check" notification after tapping in (TapIn/NotifyPhotosToCheck.swift)
/// counts every photo still waiting for "Me" or "Not me", including ones left over from earlier times
/// away, so "7 photos to check" could mean seven new ones or two new and five old. With this on, the
/// banner says which: "2 from last night, 5 older, newest at 11:40 pm". When none are new it says
/// "All 5 are older, from before you last left". With one notification per photo
/// (TapIn/NotifyPhotosToCheckEach.swift), an older photo's title gets "· Older" on the end.
///
/// "New" means taken since you last left (TapIn.leftAt), the same split as the menu bar strip's
/// "From this time away: 2 · Older: 5" (TapIn/MenuBarAnswerBacklog.swift). How the new ones are
/// named depends on when you left: "from today", "from last night" (left after 5 pm yesterday or
/// before 5 am today), "from yesterday", or "from this time away" for anything longer. When nothing
/// older is waiting, the banner reads as before.
///
/// It only counts photos and answers that are already there: nothing new is stored and nothing is
/// sent anywhere. The banner is still only posted while you're home and goes when you leave. The
/// lock, the password, the face check, the tokens, the alerts and the phone check are untouched.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.notify.photosToCheck.older (off).
@MainActor
enum NotifyPhotosToCheckOlder {
    nonisolated static let key = "tapIn.notify.photosToCheck.older"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How many waiting photos are from this time away and how many are older.
    static func split() -> (new: Int, older: Int) {
        let answers = SeenPhotoAnswers.shared
        let waiting = TapIn.shared.sightings.filter { answers.answer(for: $0) == .unanswered }
        let older = waiting.filter { MenuBarAnswerBacklog.isOlder($0) }.count
        return (waiting.count - older, older)
    }

    /// "2 from last night, 5 older" for the banner, or nil when the switch is off, you're not home,
    /// the "Not me" labels are off, or nothing older is waiting (then the banner reads as before).
    static func line() -> String? {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return nil }
        return describe(split())
    }

    /// The words for a split, whatever the switch says (the settings preview uses it too).
    static func describe(_ split: (new: Int, older: Int)) -> String? {
        guard split.older > 0 else { return nil }
        if split.new == 0 {
            return split.older == 1 ? "It\u{2019}s an older one, from before you last left"
                                    : "All \(split.older) are older, from before you last left"
        }
        return "\(split.new) \(newWords()), \(split.older) older"
    }

    /// True for a photo from before you last left, for the "· Older" tag on one-per-photo notifications.
    static func tagsOlder(_ sighting: TapIn.Sighting) -> Bool {
        isOn && MenuBarAnswerBacklog.isOlder(sighting)
    }

    /// How to name the photos from this time away, from when you left.
    static func newWords(now: Date = Date()) -> String {
        guard let left = TapIn.shared.leftAt else { return "from this time away" }
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: left)
        if calendar.isDate(left, inSameDayAs: now) {
            return hour < 5 ? "from last night" : "from today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(left, inSameDayAs: yesterday) {
            return hour >= 17 ? "from last night" : "from yesterday"
        }
        return "from this time away"
    }
}

// MARK: - Settings

/// The checkbox, under the "Me" and "Not me" ones in the quiet notification's settings on the Tap In
/// screen's Status panel. Shows what the banner would say right now.
struct NotifyPhotosToCheckOlderSettings: View {
    @AppStorage(NotifyPhotosToCheckOlder.key) private var isOn = false
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Say how many are new and how many older (\u{201C}2 from last night, 5 older\u{201D})", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("When photos from earlier times away are still waiting too, the notification says how many are from this time away and how many are older, so a glance shows how much is new.")
            if isOn {
                // Reading answers here keeps the preview up to date as photos are answered.
                let split = tapIn.state == .home ? NotifyPhotosToCheckOlder.split() : (new: 0, older: 0)
                Text(preview(split))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }

    private func preview(_ split: (new: Int, older: Int)) -> String {
        if split.new + split.older == 0 {
            return "Nothing waiting right now. \u{201C}New\u{201D} means taken since you last left; when nothing older is waiting, the notification reads as before."
        }
        if let words = NotifyPhotosToCheckOlder.describe(split) {
            return "Right now it would say: \u{201C}\(words)\u{201D}. With one notification per photo, older ones get \u{201C}\u{00B7} Older\u{201D} in their title."
        }
        return "Right now all \(split.new) waiting \(split.new == 1 ? "is" : "are") from this time away, so the notification reads as before."
    }
}
