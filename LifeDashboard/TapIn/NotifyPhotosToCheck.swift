import SwiftUI
import AppKit
import Combine
import UserNotifications

// MARK: - "Photos to check" as a quiet Mac notification

/// The notification category for "photos to check", so the delegate (Views/HabitNudge.swift) can tell it apart.
let photosToCheckCategory = "tapIn.photosToCheck"

/// "Photos to check" as a quiet Mac notification (daily feature, 5 Dec, thirteenth; the next idea on
/// the list). A few minutes after you tap in, if some of the camera's photos still have no "Me" or
/// "Not me" answer, one Notification Centre banner says "3 photos to check". Clicking it opens the
/// Tap In screen with Visitor history on the "Not checked" filter, the same route as the menu bar
/// panel's line and the desktop buddy's badge. Once per tap in, never more: if you answer them all
/// before the wait is up, nothing comes. The banner is taken away again when every photo is answered
/// or when you leave, so it doesn't sit in Notification Centre out of date.
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs the
/// "Not me" labels (TapIn/VisitorNotMe.swift). Only the count and the time of the newest photo go in
/// the banner (a small picture of the newest only with its own switch). Only while you're home: a click while Away does nothing, so it never
/// brings a window up over the lock. Read only as far as Tap In goes: the lock, the password, the
/// face check, the tokens, the alerts and the phone check are untouched. Nothing is sent anywhere.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.notify.photosToCheck (off),
/// tapIn.notify.photosToCheck.minutes (5), tapIn.notify.photosToCheck.sound (off),
/// tapIn.notify.photosToCheck.last (what happened last time, for the settings line).
/// The newest photo as a small picture on the banner is its own switch (TapIn/NotifyPhotosToCheckThumbnail.swift).
/// "Me" and "Not me" on the banner when only one photo is waiting is another (TapIn/NotifyPhotosToCheckAnswer.swift).
@MainActor
final class NotifyPhotosToCheck: ObservableObject {
    static let shared = NotifyPhotosToCheck()

    nonisolated static let key = "tapIn.notify.photosToCheck"
    nonisolated static let minutesKey = "tapIn.notify.photosToCheck.minutes"
    nonisolated static let soundKey = "tapIn.notify.photosToCheck.sound"
    nonisolated static let lastKey = "tapIn.notify.photosToCheck.last"

    /// How long after tapping in it waits, in minutes.
    static let choices = [2, 5, 10, 15, 30]

    /// The one notification it ever shows, so a new one replaces the old.
    private static let requestID = "tapIn.photosToCheck"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    private static var minutes: Int {
        let value = UserDefaults.standard.object(forKey: minutesKey) as? Int ?? 5
        return max(1, min(60, value))
    }
    private static var sound: Bool { UserDefaults.standard.object(forKey: soundKey) as? Bool ?? false }

    /// What happened last time, for the settings line.
    @Published private(set) var last: String?

    private var watching: AnyCancellable?
    private var answersWatch: AnyCancellable?
    /// The wait after this tap in. Cancelled when you leave.
    private var waiting: Task<Void, Never>?
    /// True while a banner from this tap in may still be in Notification Centre.
    private var showing = false

    private init() {
        last = UserDefaults.standard.string(forKey: Self.lastKey)
        // Coming home starts the wait; leaving cancels it and takes the banner away (Tap In is only read).
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { state in
                Task { @MainActor in
                    if state == .home {
                        NotifyPhotosToCheck.shared.arrived()
                    } else {
                        NotifyPhotosToCheck.shared.left()
                    }
                }
            }
        // Answering photos: once none are left, the banner goes from Notification Centre.
        answersWatch = SeenPhotoAnswers.shared.objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { _ in
                Task { @MainActor in NotifyPhotosToCheck.shared.answersChanged() }
            }
    }

    /// How many photos still want a look. 0 when the "Not me" labels are off or you're not home.
    static var count: Int {
        guard VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }

    /// When the newest unanswered photo was taken.
    private static var newest: Date? {
        let answers = SeenPhotoAnswers.shared
        return TapIn.shared.sightings
            .filter { answers.answer(for: $0) == .unanswered }
            .map(\.date)
            .max()
    }

    // MARK: Coming and going

    private func arrived() {
        waiting?.cancel()
        // A new tap in: any "Later" from last time is forgotten (TapIn/NotifyPhotosToCheckButtons.swift).
        NotifyPhotosToCheckButtons.shared.reset()
        guard Self.isOn else { return }
        let wait = Self.minutes
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Double(wait * 60)))
            guard !Task.isCancelled else { return }
            NotifyPhotosToCheck.shared.timeUp()
        }
    }

    private func left() {
        waiting?.cancel()
        waiting = nil
        // Leaving cancels a "Later" too, so it never asks over the lock.
        NotifyPhotosToCheckButtons.shared.reset()
        takeAway()
    }

    /// The wait after tapping in is over: one banner if photos are still waiting.
    private func timeUp() {
        waiting = nil
        guard Self.isOn, TapIn.shared.state == .home else { return }
        let count = Self.count
        guard count > 0 else {
            note("Last tap in \(Self.clock(Date())): nothing to check, so no notification.")
            return
        }
        post(count, trial: false)
    }

    private func answersChanged() {
        // A photo answered in the app takes its own notification away (TapIn/NotifyPhotosToCheckEach.swift).
        NotifyPhotosToCheckEach.tidy()
        guard showing, Self.count == 0 else { return }
        takeAway()
    }

    /// Takes the banner out of Notification Centre.
    private func takeAway() {
        guard showing else { return }
        showing = false
        // The one-per-photo notifications go too (TapIn/NotifyPhotosToCheckEach.swift).
        NotifyPhotosToCheckEach.removeAll()
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.requestID])
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestID])
    }

    // MARK: The notification

    /// "Try it" in the settings: the banner now, with the count as it is.
    func tryIt() {
        guard TapIn.shared.state == .home else {
            note("Not while Away.")
            return
        }
        post(Self.count, trial: true)
    }

    private func post(_ count: Int, trial: Bool, again: Bool = false, subtitle: String? = nil) {
        // Two or three waiting, with that checkbox on: one notification per photo instead of one
        // count, each with its own "Me" and "Not me" (TapIn/NotifyPhotosToCheckEach.swift).
        if let photos = NotifyPhotosToCheckEach.photos(count: count) {
            let center = UNUserNotificationCenter.current()
            center.removeDeliveredNotifications(withIdentifiers: [Self.requestID])
            NotifyPhotosToCheckEach.removeAll()
            showing = true
            NotifyPhotosToCheckEach.post(photos, sound: Self.sound,
                                         subtitle: subtitle ?? (again ? "Asking once more, as you said Later" : nil))
            let photoNote = ", one notification each" + (NotifyPhotosToCheckThumbnail.isOn ? " with its photo" : "")
            note(trial ? "Sent a test at \(Self.clock(Date()))\(photoNote)." :
                         "Last one \(Self.clock(Date())) today: \(VisitorUnchecked.title(count))\(photoNote).")
            if again { note("Asked once more at \(Self.clock(Date())): \(VisitorUnchecked.title(count)), one notification each.") }
            return
        }
        // A count banner replaces any one-per-photo ones still showing.
        NotifyPhotosToCheckEach.removeAll()
        let content = UNMutableNotificationContent()
        content.title = count > 0 ? VisitorUnchecked.title(count) : "No photos to check"
        // "2 from last night, 5 older" when older photos are waiting too and that switch is on
        // (TapIn/NotifyPhotosToCheckOlder.swift).
        let split = count > 0 ? NotifyPhotosToCheckOlder.line() : nil
        if count > 0 {
            var body = split ?? "From the camera while you were away"
            if let newest = Self.newest {
                body += (split == nil ? ", the newest at " : ", newest at ") + Self.clock(newest)
                if !Day.isSameDay(newest, Date()) {
                    body += " \(newest.formatted(.dateTime.weekday(.wide)))"
                }
            }
            body += ". Click to say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}."
            content.body = body
        } else {
            content.body = "Every photo has an answer. This is how it will look when some don't."
        }
        content.categoryIdentifier = photosToCheckCategory
        // "Me" and "Not me" when exactly one photo is waiting (TapIn/NotifyPhotosToCheckAnswer.swift):
        // the notification carries that photo's file name, so the answer goes to the right one.
        let single = count == 1 ? NotifyPhotosToCheckAnswer.single : nil
        if let single {
            content.userInfo = [NotifyPhotosToCheckAnswer.photoKey: single.url.lastPathComponent]
            content.body = content.body.replacingOccurrences(
                of: "Click to say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}.",
                with: "Hover to answer \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} right here, or click to open it.")
        }
        let withAnswers = single != nil
        if again { content.subtitle = "Asking once more, as you said Later" }
        if let subtitle { content.subtitle = subtitle }
        if Self.sound { content.sound = .default }
        // The newest photo as a small picture when that switch is on (TapIn/NotifyPhotosToCheckThumbnail.swift).
        var withPhoto = false
        if count > 0, let attachment = NotifyPhotosToCheckThumbnail.attachment() {
            content.attachments = [attachment]
            withPhoto = true
        }
        showing = true
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run {
                    NotifyPhotosToCheck.shared.note("Couldn't show it: notifications for Life Dashboard are turned off in System Settings, Notifications.")
                }
                return
            }
            // "Open" and "Later" buttons when that switch is on (TapIn/NotifyPhotosToCheckButtons.swift).
            // "Me" and "Not me" first when only one photo is waiting (TapIn/NotifyPhotosToCheckAnswer.swift).
            await NotifyPhotosToCheckButtons.registerCategory(answers: withAnswers)
            try? await center.add(UNNotificationRequest(identifier: Self.requestID, content: content, trigger: nil))
        }
        let photoNote = (split.map { " (\($0))" } ?? "") + (withPhoto ? ", with the newest photo" : "") + (withAnswers ? ", with \u{201C}Me\u{201D} and \u{201C}Not me\u{201D}" : "")
        note(trial ? "Sent a test at \(Self.clock(Date()))\(photoNote)." :
                     "Last one \(Self.clock(Date())) today: \(VisitorUnchecked.title(count))\(photoNote).")
        if again { note("Asked once more at \(Self.clock(Date())): \(VisitorUnchecked.title(count)).") }
    }

    /// Clicking the banner: Visitor history on "Not checked", the same route as the menu bar panel's line.
    func open() {
        // While Away it does nothing at all: never a window over the lock.
        guard TapIn.shared.state == .home else { return }
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
    }

    /// "Later" is up (TapIn/NotifyPhotosToCheckButtons.swift): the banner once more, only if you're
    /// still home and photos are still waiting.
    func askAgain() {
        guard Self.isOn, TapIn.shared.state == .home else { return }
        let count = Self.count
        guard count > 0 else {
            note("Later was up at \(Self.clock(Date())): nothing left to check, so no notification.")
            return
        }
        post(count, trial: false, again: true)
    }

    /// "Undo" after answering from the banner (TapIn/NotifyPhotosToCheckUndo.swift): the banner once
    /// more, so the right answer can be given. Only while home and photos are still waiting.
    func reshow() {
        guard Self.isOn, TapIn.shared.state == .home else { return }
        let count = Self.count
        guard count > 0 else { return }
        post(count, trial: false, subtitle: "Undone: give it the right answer")
    }

    /// "Later" on the banner: takes it out of Notification Centre.
    func putAway() {
        takeAway()
    }

    func note(_ text: String) {
        last = text
        UserDefaults.standard.set(text, forKey: Self.lastKey)
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel under the desktop buddy's "photos to check" ones.
struct NotifyPhotosToCheckSettings: View {
    @AppStorage(NotifyPhotosToCheck.key) private var isOn = false
    @AppStorage(NotifyPhotosToCheck.minutesKey) private var minutes = 5
    @AppStorage(NotifyPhotosToCheck.soundKey) private var sound = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(NotifyPhotosToCheckThumbnail.key) private var thumbnailOn = false
    @ObservedObject private var notice = NotifyPhotosToCheck.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Photos to check\u{201D} as a quiet Mac notification after I tap in", isOn: $isOn)
                .toggleStyle(.switch)
                .help("A few minutes after you tap in, if photos from the camera are still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, one notification says how many. Clicking it opens Visitor history on Not checked.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Picker("Wait after tapping in", selection: $minutes) {
                            ForEach(NotifyPhotosToCheck.choices, id: \.self) { minutes in
                                Text("\(minutes) min").tag(minutes)
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                        Toggle("Sound", isOn: $sound)
                            .toggleStyle(.checkbox)
                        Button("Try it") { notice.tryIt() }
                            .controlSize(.small)
                            .disabled(tapIn.state != .home)
                            .help("Shows the notification now, with the count as it is")
                    }
                    // "Open" and "Later" buttons on the notification (TapIn/NotifyPhotosToCheckButtons.swift).
                    NotifyPhotosToCheckButtonsSettings()
                    // The newest photo on the notification (TapIn/NotifyPhotosToCheckThumbnail.swift).
                    NotifyPhotosToCheckThumbnailSettings()
                    // "Me" and "Not me" on the notification (TapIn/NotifyPhotosToCheckAnswer.swift).
                    NotifyPhotosToCheckAnswerSettings()
                    // New and older photos told apart on the notification (TapIn/NotifyPhotosToCheckOlder.swift).
                    NotifyPhotosToCheckOlderSettings()
                    // Reading answers here keeps the count up to date as photos are answered.
                    let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                    Label(count > 0 ? "Waiting now \u{00B7} \(VisitorUnchecked.title(count))" : "Nothing to check right now",
                          systemImage: count > 0 ? "bell.badge.fill" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(count > 0 ? Theme.ember : .secondary)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = notice.last {
                        Text(last)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        var parts = ["Once per tap in, \(minutes) min after, and only if photos are still waiting. Click it for Visitor history on Not checked. It goes from Notification Centre once they're all answered or when you leave. " +
                     (thumbnailOn ? "It shows the count and a small picture of the newest photo." : "Only the count is shown, never the photos.")]
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        return parts.joined(separator: " ")
    }
}
