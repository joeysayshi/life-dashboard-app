import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import UserNotifications

// MARK: - The newest photo on the "Photos to check" notification

/// The newest photo as a small thumbnail on the "Photos to check" notification (daily feature, 6 Dec,
/// second; the next idea on the list). The quiet notification a few minutes after tapping in
/// (TapIn/NotifyPhotosToCheck.swift) gets a small picture of the newest photo that still has no
/// "Me" or "Not me" answer, so a glance at the banner shows whether it was just you.
///
/// The picture is a small copy (about 400 pixels on its longest side) made from the photo already
/// kept in the Sightings folder, written to this Mac's temporary folder and handed to macOS, which
/// moves it into Notification Centre's own store. The original photo is never touched or moved.
/// It stays on this Mac: local notifications don't go to the phone or anywhere else. The banner is
/// only ever posted while you're home, and it's taken away when you leave, so the picture never
/// sits over the lock.
///
/// Read only as far as Tap In goes: the lock, the password, the face check, the tokens, the alerts
/// and the phone check are untouched. Nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.notify.photosToCheck.thumbnail (off).
enum NotifyPhotosToCheckThumbnail {
    static let key = "tapIn.notify.photosToCheck.thumbnail"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How big the copy is on its longest side, in pixels.
    private static let size = 400

    /// The newest photo that still has no answer.
    @MainActor
    static var newest: TapIn.Sighting? {
        let answers = SeenPhotoAnswers.shared
        return TapIn.shared.sightings
            .filter { answers.answer(for: $0) == .unanswered }
            .max { $0.date < $1.date }
    }

    /// The picture for the notification, or nil when the switch is off, you're not home, nothing is
    /// waiting or the photo can't be read (then the banner simply goes without it, as before).
    @MainActor
    static func attachment() -> UNNotificationAttachment? {
        guard isOn, TapIn.shared.state == .home, let sighting = newest,
              let thumbnail = smallCopy(of: sighting.url) else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LifeDashboard-PhotosToCheck", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(UUID().uuidString + ".jpg")
        guard write(thumbnail, to: file) else { return nil }
        // macOS moves the file into Notification Centre's store; if it won't take it, tidy our copy up.
        do {
            return try UNNotificationAttachment(identifier: "newestPhoto", url: file,
                                                options: [UNNotificationAttachmentOptionsTypeHintKey: UTType.jpeg.identifier])
        } catch {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }

    /// A small copy of the photo, made straight from the file without loading it full size.
    static func smallCopy(of url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func write(_ image: CGImage, to file: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}

// MARK: - Settings

/// The checkbox, under the "Open" and "Later" one in the quiet notification's settings on the Tap In
/// screen's Status panel. Shows the picture it would use right now.
struct NotifyPhotosToCheckThumbnailSettings: View {
    @AppStorage(NotifyPhotosToCheckThumbnail.key) private var isOn = false
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @State private var preview: NSImage? = nil
    @State private var previewURL: URL? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Show the newest photo on the notification", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("A small picture of the newest photo still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, so a glance at the notification shows whether it was you.")
            if isOn {
                // Reading answers here keeps the preview on the newest unanswered photo.
                let newest = tapIn.state == .home ? NotifyPhotosToCheckThumbnail.newest : nil
                HStack(alignment: .top, spacing: 10) {
                    if let preview {
                        Image(nsImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .help("The photo the next notification would show")
                    }
                    Text(newest == nil
                         ? "Nothing waiting right now, so the next notification would go without a picture."
                         : "The next notification shows this one, the newest still waiting. The picture stays on this Mac and goes from Notification Centre with the notification. If your Mac shows notification previews on the lock screen, it would show there too while you're home.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
                .task(id: newest?.url) { load(newest?.url) }
            }
        }
    }

    private func load(_ url: URL?) {
        guard url != previewURL else { return }
        previewURL = url
        guard let url, let image = NotifyPhotosToCheckThumbnail.smallCopy(of: url) else {
            preview = nil
            return
        }
        preview = NSImage(cgImage: image, size: .zero)
    }
}
