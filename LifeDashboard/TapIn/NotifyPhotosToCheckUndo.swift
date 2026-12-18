import SwiftUI
import AppKit
import Combine
import UserNotifications

// MARK: - "Undo" after answering from the "Photos to check" notification

/// The category and button identifiers, so the notification delegate (Views/HabitNudge.swift) can tell them apart.
let photosToCheckUndoCategory = "tapIn.photosToCheck.undoCategory"
let photosToCheckUndo = "tapIn.photosToCheck.undo"

/// "Undo" after answering from the notification (daily feature, 6 Dec, fourth; Joey's next idea on
/// the list). When "Me" or "Not me" is hit on the "Photos to check" notification
/// (TapIn/NotifyPhotosToCheckAnswer.swift), a small quiet follow-up banner says
/// "Marked “Not me”" with an "Undo" button, for one minute, in case the wrong button was hit.
/// Undo puts the photo back to "no answer yet", exactly like clicking the chosen answer again
/// under the photo in Visitor history (TapIn/SeenPhotoAnswers.swift), and (with its own checkbox,
/// on) shows the "Photos to check" notification once more so the right answer can be given.
///
/// What was answered is kept in memory only, for that one minute. Undo only works on the same
/// photo, only while you're home, and only if the answer hasn't been changed in the app since
/// (the app always wins). Leaving takes the banner away and forgets it, so it never shows over the
/// lock. Both answers are only labels: the lock, the password, the face check, the tokens, the
/// alerts and the phone check are untouched, and nothing is sent anywhere.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.notify.photosToCheck.undo (off),
/// tapIn.notify.photosToCheck.undo.showAgain (on).
@MainActor
final class NotifyPhotosToCheckUndo: ObservableObject {
    static let shared = NotifyPhotosToCheckUndo()

    nonisolated static let key = "tapIn.notify.photosToCheck.undo"
    nonisolated static let showAgainKey = "tapIn.notify.photosToCheck.undo.showAgain"
    /// Where the photo's file name goes in the follow-up banner's userInfo.
    nonisolated static let photoKey = "photo"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    nonisolated static var showAgain: Bool { UserDefaults.standard.object(forKey: showAgainKey) as? Bool ?? true }

    /// How long Undo stays open, in seconds ("for a minute").
    static let seconds: Double = 60

    /// The one follow-up banner it ever shows, so a new one replaces the old.
    private static let requestID = "tapIn.photosToCheck.undo"

    /// The answer just given from the notification, kept in memory for the minute.
    private struct Given {
        let photo: String
        let answer: SeenPhotoAnswers.Answer
        let until: Date
    }
    private var given: Given?

    /// When Undo closes, for the settings line. Nil when nothing can be undone.
    @Published private(set) var openUntil: Date?

    private var expiry: Task<Void, Never>?
    private var watching: AnyCancellable?

    private init() {
        // Leaving forgets the answer and takes the banner away (Tap In is only read).
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { state in
                Task { @MainActor in
                    if state != .home { NotifyPhotosToCheckUndo.shared.clear() }
                }
            }
    }

    // MARK: After an answer

    /// "Me" or "Not me" was just given from the notification: the "Marked … · Undo" banner for a minute.
    func offer(_ answer: SeenPhotoAnswers.Answer, for sighting: TapIn.Sighting) {
        guard Self.isOn, TapIn.shared.state == .home, answer != .unanswered else { return }
        let name = sighting.url.lastPathComponent
        let until = Date().addingTimeInterval(Self.seconds)
        given = Given(photo: name, answer: answer, until: until)
        openUntil = until

        let content = UNMutableNotificationContent()
        content.title = "Marked \(Self.said(answer))"
        content.body = "For the photo from \(Self.clock(sighting.date)). Wrong button? Hover and hit Undo within a minute."
        content.categoryIdentifier = photosToCheckUndoCategory
        content.userInfo = [Self.photoKey: name]
        // Always quiet: it's only a receipt.
        Task {
            await NotifyPhotosToCheckUndo.registerCategory()
            try? await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: NotifyPhotosToCheckUndo.requestID, content: content, trigger: nil))
        }

        expiry?.cancel()
        expiry = Task { @MainActor in
            try? await Task.sleep(for: .seconds(NotifyPhotosToCheckUndo.seconds))
            guard !Task.isCancelled else { return }
            NotifyPhotosToCheckUndo.shared.clear()
        }
    }

    /// "Undo" on the follow-up banner: the photo goes back to "no answer yet".
    func undo(photo name: String?) {
        let notice = NotifyPhotosToCheck.shared
        // While Away it does nothing at all.
        guard TapIn.shared.state == .home else {
            notice.note("Undo on the notification was ignored: not while Away.")
            clear()
            return
        }
        // A few seconds' grace, for a click right as the minute runs out.
        guard let given, let name, given.photo == name, Date() <= given.until.addingTimeInterval(5) else {
            notice.note("Undo at \(Self.clock(Date())) came too late, so the answer was kept. Change it under the photo in Visitor history.")
            clear()
            return
        }
        guard let sighting = TapIn.shared.sightings.first(where: { $0.url.lastPathComponent == name }) else {
            notice.note("Undo at \(Self.clock(Date())): that photo isn't in Visitor history any more.")
            clear()
            return
        }
        let answers = SeenPhotoAnswers.shared
        // Changed in the app since? The app wins, so Undo leaves it alone.
        guard answers.answer(for: sighting) == given.answer else {
            notice.note("Undo at \(Self.clock(Date())): the answer had already been changed in the app, so it was left as it was.")
            clear()
            return
        }
        answers.set(.unanswered, for: sighting)
        let said = Self.said(given.answer)
        clear()
        // The "Photos to check" notification once more, so the right answer can be given.
        if Self.showAgain { notice.reshow() }
        notice.note("Undid \(said) at \(Self.clock(Date())): the photo from \(Self.clock(sighting.date)) is waiting for an answer again.")
    }

    /// Forgets the answer and takes the follow-up banner away.
    func clear() {
        expiry?.cancel()
        expiry = nil
        given = nil
        openUntil = nil
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.requestID])
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestID])
    }

    // MARK: The button

    /// Adds the "Undo" category to whatever's registered, without replacing the others.
    nonisolated static func registerCategory() async {
        let center = UNUserNotificationCenter.current()
        var all = await center.notificationCategories().filter { $0.identifier != photosToCheckUndoCategory }
        let undo = UNNotificationAction(identifier: photosToCheckUndo, title: "Undo", options: [])
        all.insert(UNNotificationCategory(identifier: photosToCheckUndoCategory, actions: [undo], intentIdentifiers: [], options: []))
        center.setNotificationCategories(all)
    }

    /// The photo's file name from a clicked follow-up banner.
    nonisolated static func photoName(_ userInfo: [AnyHashable: Any]) -> String? {
        userInfo[photoKey] as? String
    }

    private static func said(_ answer: SeenPhotoAnswers.Answer) -> String {
        answer == .me ? "\u{201C}Me\u{201D}" : "\u{201C}Not me\u{201D}"
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Settings

/// The checkbox, under "“Me” and “Not me” on the notification" on the Tap In screen's Status panel.
struct NotifyPhotosToCheckUndoSettings: View {
    @AppStorage(NotifyPhotosToCheckUndo.key) private var isOn = false
    @AppStorage(NotifyPhotosToCheckUndo.showAgainKey) private var showAgain = true
    @ObservedObject private var undo = NotifyPhotosToCheckUndo.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\u{201C}Undo\u{201D} for a minute after answering from the notification", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("After \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} on the notification, a quiet banner says what was marked, with an Undo button, for one minute.")
            if isOn {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Show the notification again after Undo", isOn: $showAgain)
                        .toggleStyle(.checkbox)
                        .help("So you can give the right answer straight away.")
                    if let until = undo.openUntil {
                        Label("Undo open until \(until.formatted(date: .omitted, time: .standard))", systemImage: "arrow.uturn.backward.circle")
                            .font(.caption)
                            .foregroundStyle(Theme.ember)
                    }
                    Text("A quiet \u{201C}Marked \u{201C}Not me\u{201D}\u{201D} banner with Undo (hover for it). Undo puts the photo back to no answer, the same as clicking the answer again under the photo. It never changes an answer you've changed in the app since, and does nothing while Away.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }
}
