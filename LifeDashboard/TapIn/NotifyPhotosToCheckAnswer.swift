import SwiftUI
import AppKit
import UserNotifications

// MARK: - "Me" and "Not me" right on the "Photos to check" notification

/// The button identifiers, so the notification delegate (Views/HabitNudge.swift) can tell them apart.
let photosToCheckMe = "tapIn.photosToCheck.me"
let photosToCheckNotMe = "tapIn.photosToCheck.notMe"

/// "Me" and "Not me" on the "Photos to check" notification (daily feature, 6 Dec, third; Joey's
/// next idea on the list). When only one photo is waiting, the quiet notification a few minutes
/// after tapping in (TapIn/NotifyPhotosToCheck.swift) gets two buttons of its own, "Me" and
/// "Not me", that answer that photo straight from the banner, without opening the app. They are
/// the same answers as the buttons under each photo (TapIn/SeenPhotoAnswers.swift): "Me" is
/// Visitor history's "It was me" mark and "Not me" is the "Not me" label. With two or more photos
/// waiting the banner stays as it was, since one pair of buttons can't say which photo they mean.
///
/// The notification carries the photo's file name only, so the answer goes to exactly the photo it
/// showed (with "Show the newest photo on the notification" on, that's the picture on the banner).
/// It never overwrites an answer you already gave in the app, and it does nothing while Away.
/// Both answers are only labels: the lock, the password, the face check, the tokens, the alerts and
/// the phone check are untouched, and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.notify.photosToCheck.answer (off).
enum NotifyPhotosToCheckAnswer {
    static let key = "tapIn.notify.photosToCheck.answer"
    /// Where the photo's file name goes in the notification's userInfo.
    static let photoKey = "photo"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The one photo waiting, when the switch is on, you're home and exactly one has no answer.
    @MainActor
    static var single: TapIn.Sighting? {
        guard isOn, NotifyPhotosToCheck.count == 1 else { return nil }
        return NotifyPhotosToCheckThumbnail.newest
    }

    /// "Me" and "Not me". Neither brings the app forward: answering is all they do.
    static var actions: [UNNotificationAction] {
        [UNNotificationAction(identifier: photosToCheckMe, title: "Me", options: []),
         UNNotificationAction(identifier: photosToCheckNotMe, title: "Not me", options: [])]
    }

    /// The photo's file name from a clicked notification.
    static func photoName(_ userInfo: [AnyHashable: Any]) -> String? {
        userInfo[photoKey] as? String
    }

    /// "Me" or "Not me" on the notification: answers that one photo.
    @MainActor
    static func answer(_ answer: SeenPhotoAnswers.Answer, photo name: String?) {
        let notice = NotifyPhotosToCheck.shared
        let said = answer == .me ? "\u{201C}Me\u{201D}" : "\u{201C}Not me\u{201D}"
        // While Away it does nothing at all.
        guard TapIn.shared.state == .home else {
            notice.note("\(said) on the notification was ignored: not while Away.")
            return
        }
        guard let name, let sighting = TapIn.shared.sightings.first(where: { $0.url.lastPathComponent == name }) else {
            notice.note("\(said) on the notification at \(clock(Date())): that photo isn't in Visitor history any more.")
            return
        }
        let answers = SeenPhotoAnswers.shared
        // An answer already given in the app wins: the notification never changes it.
        guard answers.answer(for: sighting) == .unanswered else {
            notice.note("\(said) on the notification at \(clock(Date())): that photo already had an answer, so it was left as it was.")
            return
        }
        answers.set(answer, for: sighting)
        // With one notification per photo (TapIn/NotifyPhotosToCheckEach.swift), only this photo's
        // goes; the others stay until they're answered too.
        if NotifyPhotosToCheckEach.has(name) {
            NotifyPhotosToCheckEach.remove(name)
            if NotifyPhotosToCheck.count == 0 { notice.putAway() }
        } else {
            notice.putAway()
        }
        notice.note("Answered \(said) from the notification at \(clock(Date())), for the photo from \(clock(sighting.date)).")
        // "Marked … · Undo" for a minute, when that checkbox is on (TapIn/NotifyPhotosToCheckUndo.swift).
        NotifyPhotosToCheckUndo.shared.offer(answer, for: sighting)
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Settings

/// The checkbox, under "Show the newest photo on the notification" on the Tap In screen's Status panel.
struct NotifyPhotosToCheckAnswerSettings: View {
    @AppStorage(NotifyPhotosToCheckAnswer.key) private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\u{201C}Me\u{201D} and \u{201C}Not me\u{201D} on the notification when only one photo is waiting", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("Answer the one waiting photo straight from the notification, without opening Life Dashboard.")
            if isOn {
                Text("Same answers as under each photo. Only when exactly one photo is waiting; with more, click the notification as before. It never changes an answer you already gave, and does nothing while Away. Hover over the notification for the buttons (they may sit under Options). Turn on \u{201C}Show the newest photo\u{201D} too to see which photo you're answering.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
                // One notification per photo when two or three are waiting (TapIn/NotifyPhotosToCheckEach.swift).
                NotifyPhotosToCheckEachSettings()
                    .padding(.leading, 20)
                // "Undo" for a minute after answering (TapIn/NotifyPhotosToCheckUndo.swift).
                NotifyPhotosToCheckUndoSettings()
                    .padding(.leading, 20)
            }
        }
    }
}
