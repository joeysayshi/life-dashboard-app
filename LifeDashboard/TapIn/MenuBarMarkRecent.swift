import SwiftUI

// MARK: - "All me" / "None were me" for this time away in the menu bar strip

/// "All me" / "None were me" for this time away in the menu bar strip too (daily feature, 6 Dec,
/// twenty-fourth; the top idea on the list that this task can reach). The welcome's Seen row already
/// has these two links (TapIn/WelcomeSeenMarkAll.swift), and the strip has them for older photos
/// (TapIn/MenuBarMarkOlder.swift). This puts the same pair at the top of the menu bar panel's strip of
/// waiting photos (TapIn/MenuBarAnswerStrip.swift), for this time away's photos:
///   - "This time away:" then a green "All me" answers "Me" for every photo taken since you last left
///     that has no answer yet,
///   - an ember "None were me" answers "Not me" for all of them.
/// With one photo it reads "It was me" / "It wasn't me". Older photos (from before you last left) and
/// photos that already have an answer are left alone; the older ones keep their own links.
///
/// Afterwards the line reads "Marked 2 from this time away “Me” · Undo" for 20 seconds, the same as
/// the older photos' line. Undo takes it back for any photo still marked that way. Which photos were
/// marked is kept in memory only, and forgotten when the strip folds (which it does by itself when
/// you leave).
///
/// Answers go through SeenPhotoAnswers like the buttons under each photo, so they're only labels.
/// Only while you're home. The lock, the password, the face check, the tokens, the alerts and the
/// phone check are untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markRecent (Settings, General,
/// "Menu bar panel", under the strip's "None were me" checkbox for older photos). Needs the strip and
/// the "Not me" labels on; it doesn't need the bigger look, the older photos or the keys.
@MainActor
final class MenuBarMarkRecent: ObservableObject {
    static let shared = MenuBarMarkRecent()
    nonisolated static let key = "tapIn.menuBar.markRecent"

    /// How long the "Marked … · Undo" line stays.
    static let undoSeconds: Double = 20

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && MenuBarAnswerStrip.isOn
    }

    /// File names of the photos the last click marked, for Undo. Memory only.
    @Published private(set) var lastMarked: [String] = []
    /// What the last click marked them. Memory only.
    @Published private(set) var lastAnswer: SeenPhotoAnswers.Answer = .me
    /// When the last click marked them, so Z can undo whichever bulk answer came last
    /// (TapIn/MenuBarMarkRecentKey.swift). Memory only.
    private(set) var markedAt: Date?
    private var clearTask: Task<Void, Never>?

    private init() {}

    /// True for a photo taken since you last left. With no "left" time yet, every photo counts.
    static func isRecent(_ sighting: TapIn.Sighting) -> Bool {
        guard let left = TapIn.shared.leftAt else { return true }
        return sighting.date >= left
    }

    /// This time away's photos still waiting, newest first.
    func waitingRecent() -> [TapIn.Sighting] {
        MenuBarAnswerStrip.shared.waiting(TapIn.shared.sightings).filter { Self.isRecent($0) }
    }

    /// Answers every photo from this time away with no answer yet "Me" or "Not me". Only while home
    /// with the "Not me" labels on.
    func markAll(as answer: SeenPhotoAnswers.Answer) {
        guard answer == .me || answer == .notMe, Self.isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return }
        let list = waitingRecent()
        guard !list.isEmpty else { return }
        let answers = SeenPhotoAnswers.shared
        let names = Set(list.map { $0.url.lastPathComponent })
        withAnimation(.easeOut(duration: 0.18)) {
            for sighting in list { answers.set(answer, for: sighting) }
            lastAnswer = answer
            lastMarked = list.map { $0.url.lastPathComponent }
        }
        markedAt = Date()
        // If one of them was open bigger, the next waiting one opens in its place.
        if let open = MenuBarAnswerPeek.shared.name, names.contains(open) {
            MenuBarAnswerPeek.shared.moveOn(from: open)
        }
        clearTask?.cancel()
        clearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { self?.lastMarked = [] }
        }
    }

    /// Puts the photos the last click marked back to no answer, but only ones still marked that way.
    func undo() {
        defer { forget() }
        guard TapIn.shared.state == .home, !lastMarked.isEmpty else { return }
        let names = Set(lastMarked)
        let answers = SeenPhotoAnswers.shared
        withAnimation(.easeOut(duration: 0.18)) {
            for sighting in TapIn.shared.sightings
            where names.contains(sighting.url.lastPathComponent) && answers.answer(for: sighting) == lastAnswer {
                answers.set(.unanswered, for: sighting)
            }
        }
    }

    /// Lets go of Undo (after 20 seconds, or when the strip folds).
    func forget() {
        clearTask?.cancel()
        markedAt = nil
        withAnimation(.easeOut(duration: 0.18)) { lastMarked = [] }
    }
}

// MARK: - In the strip

/// "This time away: All me · None were me" near the top of the strip, or "Marked 2 from this time
/// away “Me” · Undo" just after. Shows nothing when it's off, while Away, or when none of this time
/// away's photos are waiting (and no Undo is open).
struct MenuBarMarkRecentLine: View {
    let waiting: [TapIn.Sighting]
    @ObservedObject private var model = MenuBarMarkRecent.shared
    @ObservedObject private var tapIn = TapIn.shared
    @AppStorage(MenuBarMarkRecent.key) private var isOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if isOn && stripOn && notMeOn && tapIn.state == .home {
            if !model.lastMarked.isEmpty {
                let count = model.lastMarked.count
                let notMe = model.lastAnswer == .notMe
                let word = notMe ? "Not me" : "Me"
                HStack(spacing: 6) {
                    Image(systemName: notMe ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notMe ? Theme.ember : Theme.good)
                    Text("Marked \(count) from this time away \u{201C}\(word)\u{201D}")
                        .foregroundStyle(.secondary)
                    Button("Undo") { model.undo() }
                        .buttonStyle(.link)
                        .help("Takes the \u{201C}\(word)\u{201D} off the photos this just marked, unless you've changed one since.")
                    // "Z" beside Undo when Z can undo this too (TapIn/MenuBarMarkRecentKey.swift).
                    MenuBarMarkRecentKeyCap()
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .lineLimit(1)
                .transition(.opacity)
            } else {
                let recent = waiting.filter { MenuBarMarkRecent.isRecent($0) }.count
                if recent > 0 {
                    HStack(spacing: 6) {
                        Text("This time away:")
                            .foregroundStyle(.secondary)
                        Button {
                            model.markAll(as: .me)
                        } label: {
                            Label(recent == 1 ? "It was me" : "All me", systemImage: "person.fill.checkmark")
                        }
                        .buttonStyle(.link)
                        .foregroundStyle(Theme.good)
                        .help("Answers \u{201C}Me\u{201D} for \(recent == 1 ? "the 1 photo" : "all \(recent) photos") taken since you last left with no answer yet. Older photos and ones already answered are left alone. Undo for 20 seconds.")
                        Text("\u{00B7}")
                            .foregroundStyle(.tertiary)
                        Button {
                            model.markAll(as: .notMe)
                        } label: {
                            Label(recent == 1 ? "It wasn\u{2019}t me" : "None were me", systemImage: "person.fill.xmark")
                        }
                        .buttonStyle(.link)
                        .foregroundStyle(Theme.ember)
                        .help("Answers \u{201C}Not me\u{201D} for \(recent == 1 ? "the 1 photo" : "all \(recent) photos") taken since you last left with no answer yet. Older photos and ones already answered are left alone. Undo for 20 seconds.")
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .lineLimit(1)
                    .transition(.opacity)
                }
            }
        }
    }
}

// MARK: - Settings

/// The checkbox in Settings, General, "Menu bar panel", under the strip's other checkboxes. Shown
/// once the "photos to check" line and the strip are on.
struct MenuBarMarkRecentSettings: View {
    @AppStorage(MenuBarMarkRecent.key) private var isOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn {
            Toggle("\u{201C}All me\u{201D} and \u{201C}None were me\u{201D} for this time away\u{2019}s photos, at the top of the strip", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("One click answers every photo taken since you last left with no answer yet, with Undo for 20 seconds. Older photos keep their own links. Only labels; the lock and alerts are unchanged.")
        }
    }
}
