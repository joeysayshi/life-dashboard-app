import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import UserNotifications

// MARK: - "Me" and "Not me" for two or three photos

/// One notification per photo when two or three are waiting (daily feature, 6 Dec, fifth; Joey's
/// next idea on the list). "Me" and "Not me" on the "Photos to check" notification
/// (TapIn/NotifyPhotosToCheckAnswer.swift) only work when exactly one photo is waiting, since one
/// pair of buttons can't say which photo they mean. With this on, when two or three photos are
/// waiting, the quiet notification after tapping in (TapIn/NotifyPhotosToCheck.swift) comes as one
/// notification per photo instead of one count: "Photo to check · 1 of 3", each with the time it was
/// taken, its own "Me" and "Not me" buttons and (with "Show the newest photo on the notification"
/// on) its own small picture. They're grouped together in Notification Centre. With four or more
/// waiting it stays one count, so Notification Centre doesn't fill up.
///
/// Each notification carries only its photo's file name, so each answer goes to exactly that photo,
/// through the same code as the single photo's buttons (it never overwrites an answer already given
/// in the app, does nothing while Away, and offers Undo when that's on). Answering one takes only
/// that one away; the rest stay. Answering a photo in the app takes its notification away too, and
/// leaving takes them all away, so none sits over the lock. The pictures are small copies made on
/// this Mac, the same way as the single picture; the originals are never touched. Both answers are
/// only labels: the lock, the password, the face check, the tokens, the alerts and the phone check
/// are untouched, and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.notify.photosToCheck.each (off). Needs
/// "Me" and "Not me" on the notification (tapIn.notify.photosToCheck.answer) on too.
@MainActor
enum NotifyPhotosToCheckEach {
    nonisolated static let key = "tapIn.notify.photosToCheck.each"

    /// The most photos that get a notification each; more than this and it's one count.
    static let most = 3

    /// Keeps them together in Notification Centre.
    private static let thread = "tapIn.photosToCheck"
    private static let idPrefix = "tapIn.photosToCheck.photo."

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The notifications showing now, by photo file name. In memory only.
    private static var showing: Set<String> = []

    /// The photos to post one each for, oldest first (so the newest ends up on top), or nil when the
    /// switch is off, "Me" and "Not me" are off, or the count isn't two or three.
    static func photos(count: Int) -> [TapIn.Sighting]? {
        guard isOn, NotifyPhotosToCheckAnswer.isOn, TapIn.shared.state == .home,
              count >= 2, count <= most else { return nil }
        let answers = SeenPhotoAnswers.shared
        let waiting = TapIn.shared.sightings
            .filter { answers.answer(for: $0) == .unanswered }
            .sorted { $0.date < $1.date }
        guard waiting.count >= 2, waiting.count <= most else { return nil }
        return waiting
    }

    /// One notification per photo. `sound` goes on the first one only.
    static func post(_ photos: [TapIn.Sighting], sound: Bool, subtitle: String?) {
        var requests: [UNNotificationRequest] = []
        for (index, sighting) in photos.enumerated() {
            let name = sighting.url.lastPathComponent
            let content = UNMutableNotificationContent()
            content.title = "Photo to check \u{00B7} \(index + 1) of \(photos.count)"
            // "· Older" for a photo from before you last left, with that switch on (TapIn/NotifyPhotosToCheckOlder.swift).
            if NotifyPhotosToCheckOlder.tagsOlder(sighting) { content.title += " \u{00B7} Older" }
            var body = "From the camera at \(clock(sighting.date))"
            if !Day.isSameDay(sighting.date, Date()) {
                body += " \(sighting.date.formatted(.dateTime.weekday(.wide)))"
            }
            body += ". Hover to answer \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} for this one, or click to open Visitor history."
            content.body = body
            if let subtitle { content.subtitle = subtitle }
            content.categoryIdentifier = photosToCheckCategory
            content.threadIdentifier = thread
            content.userInfo = [NotifyPhotosToCheckAnswer.photoKey: name]
            if sound && index == 0 { content.sound = .default }
            if let attachment = attachment(for: sighting) { content.attachments = [attachment] }
            requests.append(UNNotificationRequest(identifier: idPrefix + name, content: content, trigger: nil))
            showing.insert(name)
        }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run {
                    NotifyPhotosToCheck.shared.note("Couldn't show it: notifications for Life Dashboard are turned off in System Settings, Notifications.")
                }
                return
            }
            // "Me" and "Not me" first, then "Open" and "Later" while that switch is on.
            await NotifyPhotosToCheckButtons.registerCategory(answers: true)
            // One at a time, oldest first, so the newest lands on top.
            for request in requests {
                try? await center.add(request)
            }
        }
    }

    /// True when this photo has a notification of its own showing.
    static func has(_ name: String) -> Bool { showing.contains(name) }

    /// Takes one photo's notification away (it was answered).
    static func remove(_ name: String) {
        guard showing.remove(name) != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [idPrefix + name])
        center.removePendingNotificationRequests(withIdentifiers: [idPrefix + name])
    }

    /// Takes them all away (leaving, Later, every photo answered, or a count banner replacing them).
    static func removeAll() {
        guard !showing.isEmpty else { return }
        let ids = showing.map { idPrefix + $0 }
        showing.removeAll()
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// Answers changed in the app: takes away the notification of any photo that now has an answer.
    static func tidy() {
        guard !showing.isEmpty else { return }
        let answers = SeenPhotoAnswers.shared
        for sighting in TapIn.shared.sightings where showing.contains(sighting.url.lastPathComponent) {
            if answers.answer(for: sighting) != .unanswered {
                remove(sighting.url.lastPathComponent)
            }
        }
        // A photo that's gone from Visitor history altogether goes too.
        let names = Set(TapIn.shared.sightings.map { $0.url.lastPathComponent })
        for name in showing where !names.contains(name) {
            remove(name)
        }
    }

    // MARK: The picture

    /// This photo as a small picture, only while "Show the newest photo on the notification" is on.
    private static func attachment(for sighting: TapIn.Sighting) -> UNNotificationAttachment? {
        guard NotifyPhotosToCheckThumbnail.isOn,
              let image = NotifyPhotosToCheckThumbnail.smallCopy(of: sighting.url) else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LifeDashboard-PhotosToCheck", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(UUID().uuidString + ".jpg")
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        // macOS moves the file into Notification Centre's store; if it won't take it, tidy our copy up.
        do {
            return try UNNotificationAttachment(identifier: "photo", url: file,
                                                options: [UNNotificationAttachmentOptionsTypeHintKey: UTType.jpeg.identifier])
        } catch {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Settings

/// The checkbox, under "“Me” and “Not me” on the notification when only one photo is waiting" on the
/// Tap In screen's Status panel.
struct NotifyPhotosToCheckEachSettings: View {
    @AppStorage(NotifyPhotosToCheckEach.key) private var isOn = false
    @AppStorage(NotifyPhotosToCheckThumbnail.key) private var thumbnailOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("One notification per photo when two or three are waiting", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("Instead of one count, each waiting photo gets its own notification with its own \u{201C}Me\u{201D} and \u{201C}Not me\u{201D}, up to three.")
            if isOn {
                Text("Each one says when its photo was taken and has its own \u{201C}Me\u{201D} and \u{201C}Not me\u{201D}; answering one takes only that one away. They're grouped together in Notification Centre. With four or more waiting it stays one count. " +
                     (thumbnailOn ? "Each shows its own small picture." : "Turn on \u{201C}Show the newest photo\u{201D} to see each one's picture."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}
