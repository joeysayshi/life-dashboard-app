import SwiftUI
import Combine

// MARK: - "All older ones were me" in the menu bar strip

/// "Mark the older ones as Me" in the menu bar strip too (daily feature, 6 Dec, fifteenth; the top
/// idea on the list). When the menu bar panel's strip of waiting photos says "Older: 5"
/// (TapIn/MenuBarAnswerBacklog.swift), a small "All older ones were me" link now sits under that
/// line. One click answers "Me" for every photo from before you last left that still has no answer,
/// the same as the card in Visitor history (TapIn/VisitorMarkOlder.swift), without opening the main
/// window. Afterwards the line reads "Marked 5 older photos “Me” · Undo", like the strip's own Undo
/// line, for 20 seconds (a little longer than the strip's 8, since it covers more than one photo).
/// Undo takes the "Me" off again for every one of them still marked "Me" (an answer changed since
/// then wins).
///
/// "Older" means taken before you last left (TapIn.leftAt), the same split as the strip's "Older"
/// tags. Photos from this time away are never touched, and a photo that already has an answer keeps
/// it. Answers go through SeenPhotoAnswers like everywhere else, so they're only labels: the lock,
/// the password, the face check, the tokens, the alerts and the phone check are untouched, and
/// nothing is sent anywhere. Which photos were marked is kept in memory only, for Undo, and
/// forgotten when the strip folds (which it does by itself when you leave). Only while home.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markOlder (Settings, General,
/// "Menu bar panel", under the older photos' checkbox). Needs the strip's older photos on.
@MainActor
final class MenuBarMarkOlder: ObservableObject {
    static let shared = MenuBarMarkOlder()
    nonisolated static let key = "tapIn.menuBar.markOlder"

    /// How long the "Marked … · Undo" line stays.
    static let undoSeconds: Double = 20

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && MenuBarAnswerBacklog.isOn
    }

    /// File names of the photos the last click marked "Me", for Undo. Memory only.
    @Published private(set) var lastMarked: [String] = []
    /// What the last click (or key) marked them: "Me" from the link and Shift-M, "Not me" from
    /// Shift-N (TapIn/MenuBarMarkOlderNotMeKey.swift). Memory only.
    @Published private(set) var lastAnswer: SeenPhotoAnswers.Answer = .me
    /// When the last click (or Shift-M) marked them, so Z can undo whichever came last
    /// (TapIn/MenuBarMarkOlderKeys.swift). Memory only.
    private(set) var markedAt: Date?
    private var clearTask: Task<Void, Never>?

    private init() {}

    /// The older photos still waiting, newest first.
    func waitingOlder() -> [TapIn.Sighting] {
        MenuBarAnswerStrip.shared.waiting(TapIn.shared.sightings)
            .filter { MenuBarAnswerBacklog.isOlder($0) }
    }

    /// Answers every older unanswered photo "Me" (or "Not me" for Shift-N). Only while home with the
    /// "Not me" labels on.
    func markAll(as answer: SeenPhotoAnswers.Answer = .me) {
        guard answer != .unanswered, Self.isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return }
        let list = waitingOlder()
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

    /// Puts the photos the last click marked back to no answer, but only the ones still marked the
    /// same way ("Me", or "Not me" after Shift-N).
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

/// Under "From this time away: 2 · Older: 5": the "All older ones were me" link, or the
/// "Marked 5 older photos “Me” · Undo" line just after. Shows nothing when it's off, while Away,
/// or when no older photo is waiting (and no Undo is open).
struct MenuBarMarkOlderLine: View {
    let waiting: [TapIn.Sighting]
    @ObservedObject private var model = MenuBarMarkOlder.shared
    @ObservedObject private var tapIn = TapIn.shared
    @AppStorage(MenuBarMarkOlder.key) private var isOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if isOn && backlogOn && peekOn && notMeOn && tapIn.state == .home {
            if !model.lastMarked.isEmpty {
                let count = model.lastMarked.count
                // "Me" from the link or Shift-M, "Not me" from Shift-N (TapIn/MenuBarMarkOlderNotMeKey.swift).
                let notMe = model.lastAnswer == .notMe
                let word = notMe ? "Not me" : "Me"
                HStack(spacing: 6) {
                    Image(systemName: notMe ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notMe ? Theme.ember : Theme.good)
                    Text(count == 1 ? "Marked 1 older photo \u{201C}\(word)\u{201D}" : "Marked \(count) older photos \u{201C}\(word)\u{201D}")
                        .foregroundStyle(.secondary)
                    Button("Undo") { model.undo() }
                        .buttonStyle(.link)
                        .help("Takes the \u{201C}\(word)\u{201D} off the photos this just marked, unless you've changed one since.")
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .lineLimit(1)
                .transition(.opacity)
            } else {
                let older = waiting.filter { MenuBarAnswerBacklog.isOlder($0) }.count
                if older > 0 {
                    HStack(spacing: 6) {
                        Button {
                            model.markAll()
                        } label: {
                            Label(older == 1 ? "The older one was me" : "All older ones were me",
                                  systemImage: "person.fill.checkmark")
                        }
                        .buttonStyle(.link)
                        .foregroundStyle(Theme.good)
                        .help("Answers \u{201C}Me\u{201D} for \(older == 1 ? "the 1 photo" : "all \(older) photos") from before you last left with no answer yet. This time away\u{2019}s photos and ones already answered are left alone. Undo for 20 seconds.")
                        // "None were me" beside it, for a backlog of real visitors (TapIn/MenuBarMarkOlderNotMeLink.swift), off at first.
                        MenuBarMarkOlderNotMeLinkButton(older: older)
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

/// The checkbox under the older photos' one (Settings, General, "Menu bar panel"). Shown once the
/// strip, the bigger look and the older photos are on.
struct MenuBarMarkOlderSettings: View {
    @AppStorage(MenuBarMarkOlder.key) private var isOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && peekOn && backlogOn {
            Toggle("\u{201C}All older ones were me\u{201D} link under \u{201C}Older: 5\u{201D}, to answer them in one go", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("One click answers \u{201C}Me\u{201D} for every photo from before you last left that has no answer yet, with Undo for 20 seconds. Only labels; the lock and alerts are unchanged.")
        }
    }
}
