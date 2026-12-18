import SwiftUI
import AppKit
import Combine
import ImageIO

// MARK: - A bigger look before answering in the menu bar strip

/// A bigger look before answering (daily feature, 6 Dec, eighth; the top idea on the list). In the
/// menu bar panel's strip of waiting photos (TapIn/MenuBarAnswerStrip.swift), clicking a small photo
/// opens it larger right there in the panel, above the strip, so you can tell whether it was you
/// before pressing "Me" or "Not me". With the keyboard on (TapIn/MenuBarAnswerKeys.swift), Space does
/// the same for the photo with the ring, Escape makes it small again, and M and N answer the photo
/// that's open. After an answer the next waiting photo opens in its place, so a run can be gone
/// through one big photo at a time. Click the big photo (or the ×) to fold it back.
///
/// It only shows photos already in the strip, through the same answers as everywhere else, so it
/// only works while you're home and folds away when you leave, so nothing shows over the lock. The
/// bigger picture (about 720 pixels) is made in memory with ImageIO from the photo already in the
/// Sightings folder; the original is never moved or changed. The lock, the password, the face check,
/// the tokens, the alerts and the phone check are untouched, and nothing is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.answerPeek (Settings, General,
/// "Menu bar panel", under "Answer “Me” or “Not me” right in the menu bar panel").
@MainActor
final class MenuBarAnswerPeek: ObservableObject {
    static let shared = MenuBarAnswerPeek()

    nonisolated static let key = "tapIn.menuBar.answerPeek"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The file name of the photo shown bigger, if any. In memory only.
    @Published private(set) var name: String? = nil

    /// Bigger pictures already made, by file, in memory only.
    @Published private(set) var bigs: [URL: NSImage] = [:]

    private var watching: AnyCancellable?

    private init() {
        // Read-only: forgets everything when you leave, never changes Tap In's state.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .sink { [weak self] state in
                guard state != .home else { return }
                Task { @MainActor in self?.forget() }
            }
    }

    /// The photo shown bigger, if it's still waiting for an answer.
    func current(in waiting: [TapIn.Sighting]) -> TapIn.Sighting? {
        guard Self.isOn, let name else { return nil }
        return waiting.first { $0.url.lastPathComponent == name }
    }

    /// A small photo was clicked (or Space pressed): open it bigger, or fold it back if it's open.
    func toggle(_ sighting: TapIn.Sighting) {
        guard Self.isOn, TapIn.shared.state == .home else { return }
        let file = sighting.url.lastPathComponent
        withAnimation(.easeOut(duration: 0.18)) { name = (name == file) ? nil : file }
    }

    /// Opens one photo bigger (‹ › and the arrow keys, TapIn/MenuBarAnswerBacklog.swift).
    func open(_ sighting: TapIn.Sighting) {
        guard Self.isOn, TapIn.shared.state == .home else { return }
        withAnimation(.easeOut(duration: 0.18)) { name = sighting.url.lastPathComponent }
    }

    /// Folds the bigger photo back into the strip.
    func close() {
        guard name != nil else { return }
        withAnimation(.easeOut(duration: 0.18)) { name = nil }
    }

    /// The strip folded up or you left: let go of everything.
    func forget() {
        name = nil
        bigs = [:]
    }

    /// The open photo was just answered: open the next waiting one in its place, or fold back.
    func moveOn(from answered: String) {
        guard name == answered else { return }
        let waiting = MenuBarAnswerStrip.shared.waiting(TapIn.shared.sightings)
        // With the older photos on, carry on going back in time (TapIn/MenuBarAnswerBacklog.swift).
        let next = MenuBarAnswerBacklog.isOn
            ? MenuBarAnswerBacklog.next(after: answered, in: waiting)
            : waiting.first
        withAnimation(.easeOut(duration: 0.18)) { name = next?.url.lastPathComponent }
    }

    /// Makes the bigger picture of one photo, once.
    func loadBig(_ url: URL) async {
        guard bigs[url] == nil else { return }
        let image = await Task.detached(priority: .userInitiated) { Self.bigImage(url) }.value
        if let image { bigs[url] = NSImage(cgImage: image, size: .zero) }
    }

    /// About 720 pixels on the long side, read with ImageIO so the full photo isn't loaded.
    nonisolated static func bigImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

// MARK: - The bigger photo in the strip

/// The open photo, as wide as the strip, with its time and "Me" / "Not me" beside it.
struct MenuBarAnswerPeekView: View {
    let sighting: TapIn.Sighting
    @ObservedObject private var peek = MenuBarAnswerPeek.shared
    @ObservedObject private var strip = MenuBarAnswerStrip.shared
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                // The small picture stands in until the bigger one is ready.
                if let image = peek.bigs[sighting.url] ?? strip.thumbs[sighting.url] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.8), lineWidth: 2)
            )
            // "‹ Older · 3 of 5 ›" when the older photos are on (TapIn/MenuBarAnswerBacklog.swift).
            .overlay(alignment: .topLeading) {
                MenuBarAnswerBacklogPosition(sighting: sighting)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    peek.close()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                }
                .buttonStyle(.plain)
                .padding(6)
                .help(keysOn ? "Make it small again (Escape)." : "Make it small again.")
            }
            .contentShape(Rectangle())
            .onTapGesture { peek.close() }
            .help("Click to make it small again.")

            HStack(spacing: 6) {
                Text(sighting.date.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Me") { strip.answer(.me, for: sighting) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.good)
                    .help("It was me: the same mark as in Visitor history.")
                Button("Not me") { strip.answer(.notMe, for: sighting) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.ember)
                    .help("Not me: keeps a \u{201C}Not me\u{201D} label on this photo.")
            }
        }
        .task(id: sighting.url) {
            await peek.loadBig(sighting.url)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
    }
}

// MARK: - Settings

/// The checkbox under "Answer “Me” or “Not me” right in the menu bar panel" (Settings, General,
/// "Menu bar panel"). Shown once that one is on.
struct MenuBarAnswerPeekSettings: View {
    @AppStorage(MenuBarAnswerPeek.key) private var isOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn {
            Toggle("Click a waiting photo to see it bigger first (Space for the one with the ring)", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("In the strip of waiting photos, clicking a photo shows it larger right in the panel, with \u{201C}Me\u{201D} and \u{201C}Not me\u{201D} beside it. With the keyboard on, Space opens the photo with the ring and Escape makes it small again.")
        }
    }
}
