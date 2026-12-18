import SwiftUI
import AppKit
import Combine
import ImageIO

// MARK: - "Me" and "Not me" from the menu bar panel

/// "Me" and "Not me" from the menu bar panel (daily feature, 6 Dec, sixth; the top idea on the
/// list). When the menu bar panel's Tap In row shows "3 photos to check" (TapIn/MenuBarUnchecked.swift),
/// clicking that line now folds open a small strip of the waiting photos right there in the panel,
/// newest first, up to three at a time, each with its time and "Me" and "Not me" under it. Answered
/// photos drop out of the strip and the next one slides in, so they can all be gone through without
/// opening the main window. "Open Visitor history" at the bottom still goes to the full list on
/// "Not checked", and a short "Marked “Not me” · Undo" line stays for a few seconds after each answer.
///
/// The buttons are the same answers as under each photo everywhere else (TapIn/SeenPhotoAnswers.swift):
/// "Me" is Visitor history's "It was me" mark and "Not me" is the "Not me" label. Undo only puts a
/// photo back if its answer hasn't been changed since. It only works while you're home: the strip
/// folds itself up when you leave, so nothing shows over the lock. Small pictures are made in memory
/// from the photos already in the Sightings folder; the originals are never moved or changed. The
/// lock, the password, the face check, the tokens, the alerts and the phone check are untouched,
/// and nothing is stored beyond the existing labels or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.answerStrip (under "“Photos to
/// check” on the Tap In row" in Settings, General, "Menu bar panel", and in Visitor history's header).
@MainActor
final class MenuBarAnswerStrip: ObservableObject {
    static let shared = MenuBarAnswerStrip()

    nonisolated static let key = "tapIn.menuBar.answerStrip"
    /// How many photos the strip shows at once (the panel is 340 points wide).
    static let shown = 3
    /// How long the "Marked … · Undo" line stays.
    static let undoSeconds: Double = 8

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// Whether the strip is folded open. In memory only.
    @Published var expanded = false

    /// The answer just given, for the Undo line.
    struct LastAnswer: Equatable {
        var name: String
        var answer: SeenPhotoAnswers.Answer
        var date: Date
    }
    @Published private(set) var last: LastAnswer? = nil

    /// Small pictures already made, by file, in memory only.
    @Published private(set) var thumbs: [URL: NSImage] = [:]

    private var watching: AnyCancellable?
    private var clearLast: Task<Void, Never>?

    private init() {
        // Read-only: folds the strip up when you leave, never changes Tap In's state.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .sink { [weak self] state in
                guard state != .home else { return }
                Task { @MainActor in self?.fold() }
            }
    }

    /// The line was clicked: fold open or shut.
    func toggle() {
        withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
        if !expanded { last = nil }
    }

    func fold() {
        expanded = false
        last = nil
        clearLast?.cancel()
        thumbs = [:]
        // The bigger look goes too (TapIn/MenuBarAnswerPeek.swift).
        MenuBarAnswerPeek.shared.forget()
        // And the "Marked 5 older photos “Me” · Undo" line (TapIn/MenuBarMarkOlder.swift).
        MenuBarMarkOlder.shared.forget()
        // And this time away's "Marked 2 from this time away “Me” · Undo" line (TapIn/MenuBarMarkRecent.swift).
        MenuBarMarkRecent.shared.forget()
    }

    /// The photos still waiting for an answer, newest first.
    func waiting(_ sightings: [TapIn.Sighting]) -> [TapIn.Sighting] {
        let answers = SeenPhotoAnswers.shared
        return sightings
            .filter { answers.answer(for: $0) == .unanswered }
            .sorted { $0.date > $1.date }
    }

    /// "Me" or "Not me" under a photo in the strip. Only while home.
    func answer(_ answer: SeenPhotoAnswers.Answer, for sighting: TapIn.Sighting) {
        guard TapIn.shared.state == .home else { return }
        let answers = SeenPhotoAnswers.shared
        // Only a photo that is still waiting: an answer given elsewhere in the meantime wins.
        guard answers.answer(for: sighting) == .unanswered else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            answers.set(answer, for: sighting)
            last = LastAnswer(name: sighting.url.lastPathComponent, answer: answer, date: Date())
        }
        // If that photo was open bigger, the next waiting one opens in its place (TapIn/MenuBarAnswerPeek.swift).
        MenuBarAnswerPeek.shared.moveOn(from: sighting.url.lastPathComponent)
        clearLast?.cancel()
        clearLast = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { self?.last = nil }
        }
    }

    /// Puts the last answer back to no answer, if it hasn't been changed since.
    func undo() {
        guard TapIn.shared.state == .home, let last else { return }
        let answers = SeenPhotoAnswers.shared
        if let sighting = TapIn.shared.sightings.first(where: { $0.url.lastPathComponent == last.name }),
           answers.answer(for: sighting) == last.answer {
            withAnimation(.easeOut(duration: 0.18)) { answers.set(.unanswered, for: sighting) }
        }
        clearLast?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { self.last = nil }
    }

    /// Makes a small picture of one photo, once.
    func loadThumb(_ url: URL) async {
        guard thumbs[url] == nil else { return }
        let image = await Task.detached(priority: .utility) { Self.smallImage(url) }.value
        if let image { thumbs[url] = NSImage(cgImage: image, size: .zero) }
    }

    /// About 240 pixels on the long side, read with ImageIO so the full photo isn't loaded.
    nonisolated static func smallImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

// MARK: - The strip in the menu bar panel

/// Shown under the "3 photos to check" line while it's folded open. Shows nothing when it's switched
/// off, when the line or the "Not me" labels are off, while Away, or when folded shut.
struct MenuBarAnswerStripView: View {
    let openScreen: () -> Void
    @ObservedObject private var strip = MenuBarAnswerStrip.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(MenuBarAnswerStrip.key) private var isOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    // M, N and Z for the first photo (TapIn/MenuBarAnswerKeys.swift), off at first.
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false
    // A bigger look at one photo before answering (TapIn/MenuBarAnswerPeek.swift), off at first.
    @ObservedObject private var peek = MenuBarAnswerPeek.shared
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    // "All older ones were me" under the older photos' line (TapIn/MenuBarMarkOlder.swift), off at first.
    @ObservedObject private var markOlder = MenuBarMarkOlder.shared
    // "This time away: All me · None were me" (TapIn/MenuBarMarkRecent.swift), off at first.
    @ObservedObject private var markRecent = MenuBarMarkRecent.shared

    var body: some View {
        // Reading answers and history here keeps the strip up to date as photos are answered.
        let showing = isOn && lineOn && notMeOn && tapIn.state == .home && strip.expanded
        let waiting = showing ? strip.waiting(tapIn.sightings) : []
        // The photo open bigger, if any; the ring and M / N go to it (TapIn/MenuBarAnswerPeek.swift).
        let peeked = peekOn ? peek.current(in: waiting) : nil
        if showing, !waiting.isEmpty || strip.last != nil || !markOlder.lastMarked.isEmpty || !markRecent.lastMarked.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                // "From this time away: 2 · Older: 5" (TapIn/MenuBarAnswerBacklog.swift), off at first.
                MenuBarAnswerBacklogLine(waiting: waiting)
                // "This time away: All me · None were me", then "Marked 2 from this time away “Me” · Undo" (TapIn/MenuBarMarkRecent.swift).
                MenuBarMarkRecentLine(waiting: waiting)
                // "All older ones were me", then "Marked 5 older photos “Me” · Undo" (TapIn/MenuBarMarkOlder.swift).
                MenuBarMarkOlderLine(waiting: waiting)
                if let peeked {
                    MenuBarAnswerPeekView(sighting: peeked)
                        .id(peeked.id)
                }
                if !waiting.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(waiting.prefix(MenuBarAnswerStrip.shown)) { sighting in
                            MenuBarAnswerThumb(sighting: sighting, isNext: sighting.id == (peeked?.id ?? (keysOn ? waiting.first?.id : nil)))
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    Label("All checked", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.good)
                }
                if let last = strip.last {
                    HStack(spacing: 6) {
                        Text(last.answer == .me ? "Marked \u{201C}Me\u{201D}" : "Marked \u{201C}Not me\u{201D}")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Undo") { strip.undo() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help("Puts that photo back to no answer.")
                        Spacer(minLength: 0)
                    }
                    .transition(.opacity)
                }
                // "M Me · N Not me · Z Undo" when the keys are on (TapIn/MenuBarAnswerKeys.swift).
                // Also while "Marked 5 older photos “Me” · Undo" shows, since Z undoes that (TapIn/MenuBarMarkOlderKeys.swift).
                if keysOn && (!waiting.isEmpty || strip.last != nil || !markOlder.lastMarked.isEmpty) {
                    MenuBarAnswerKeysHint(space: peekOn, arrows: peeked != nil && MenuBarAnswerBacklog.isOn, waiting: waiting)
                }
                HStack(spacing: 6) {
                    if waiting.count > MenuBarAnswerStrip.shown {
                        Text("\(waiting.count - MenuBarAnswerStrip.shown) more after these")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button {
                        MenuBarUnchecked.shared.openRequested = true
                        strip.fold()
                        openScreen()
                    } label: {
                        Label("Open Visitor history", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("Opens Visitor history on the \u{201C}Not checked\u{201D} filter.")
                }
            }
            .padding(8)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            // Lets M, N and Z answer while the strip is showing (TapIn/MenuBarAnswerKeys.swift).
            .background {
                if keysOn { MenuBarAnswerKeysCatcher().frame(width: 0, height: 0) }
            }
            .transition(.opacity)
        }
    }
}

/// One small photo with its time and "Me" / "Not me" under it.
private struct MenuBarAnswerThumb: View {
    let sighting: TapIn.Sighting
    /// The photo M and N will answer, when the keys are on: gets a thin ring.
    var isNext = false
    @ObservedObject private var strip = MenuBarAnswerStrip.shared
    // Click for a bigger look (TapIn/MenuBarAnswerPeek.swift), off at first.
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                if let image = strip.thumbs[sighting.url] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "person.crop.rectangle")
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 92, height: 69)
            // "Older" for a photo from before you last left (TapIn/MenuBarAnswerBacklog.swift).
            .overlay(alignment: .bottomLeading) { MenuBarAnswerBacklogTag(sighting: sighting) }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isNext ? Theme.accent.opacity(0.8) : Color.primary.opacity(0.1), lineWidth: isNext ? 2 : 1)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if peekOn { MenuBarAnswerPeek.shared.toggle(sighting) }
            }
            .help(peekOn
                  ? "\(sighting.date.formatted(date: .complete, time: .shortened)) · Click to see it bigger."
                  : sighting.date.formatted(date: .complete, time: .shortened))
            Text(timeText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 4) {
                chip("Me", tint: Theme.good, help: "It was me: the same mark as in Visitor history.") {
                    strip.answer(.me, for: sighting)
                }
                chip("Not me", tint: Theme.ember, help: "Not me: keeps a \u{201C}Not me\u{201D} label on this photo.") {
                    strip.answer(.notMe, for: sighting)
                }
            }
            .frame(width: 92)
        }
        .task(id: sighting.url) {
            await strip.loadThumb(sighting.url)
        }
    }

    private func chip(_ title: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(Capsule().fill(tint.opacity(0.12)))
                .foregroundStyle(tint)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// "2:14 pm", or "Yesterday 11:02 pm" for a longer time away.
    private var timeText: String {
        let time = sighting.date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(sighting.date) { return time }
        if Calendar.current.isDateInYesterday(sighting.date) { return "Yesterday \(time)" }
        return sighting.date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

// MARK: - Settings

/// The checkbox under "“Photos to check” on the Tap In row" (Settings, General, "Menu bar panel")
/// and under "Count in the menu bar" in Visitor history's header. Shown once that one is on.
struct MenuBarAnswerStripSettings: View {
    /// Visitor history's header is a single row, so it uses a shorter name.
    var short = false
    @AppStorage(MenuBarAnswerStrip.key) private var isOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn {
            Toggle(short ? "Answer in the menu bar" : "Answer \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} right in the menu bar panel", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("Clicking \u{201C}3 photos to check\u{201D} in the menu bar panel opens a small strip of the waiting photos with \u{201C}Me\u{201D} and \u{201C}Not me\u{201D} under each, instead of opening the main window. Both are only labels and never change the lock or alerts.")
        }
    }
}
