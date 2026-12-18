import SwiftUI

// MARK: - "All me" / "None were me" over the welcome's Seen photos

/// "All me" and "None were me" for this time away's Seen photos on the welcome (daily feature,
/// 6 Dec, twenty-third; the top idea on the list that this task can reach). The welcome's
/// "2 older photos to check" link already has these two links (TapIn/WelcomeMarkOlderLinks.swift);
/// this puts the same pair in the Seen row's header, for when every photo from this time away was
/// you (or wasn't), so they don't have to be answered one by one:
///   - green "All me" answers "Me" for every photo from this time away still without an answer,
///   - ember "None were me" answers "Not me" for all of them.
/// With one photo it reads "It was me" / "It wasn't me". When some are already answered it reads
/// "The rest were me" / "The rest weren't me", and answers you already gave are left as they are.
/// It counts every photo from this time away, including the "+2 more" ones past the first six.
///
/// Afterwards the links turn into "Marked 3 photos “Me” · Undo" for 20 seconds; Undo takes it back
/// for any photo still marked that way. Which photos were marked is kept in memory only, and
/// forgotten when the row goes away.
///
/// Answers go through SeenPhotoAnswers like the buttons under each photo, so they're only labels.
/// Only while you're home; each click keeps the welcome up for another two minutes. The welcome only
/// shows after you've tapped in, so the lock, the password, the face check, the tokens, the alerts
/// and the phone check are untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos.allLinks (the checkbox
/// on the Tap In screen, "Customise the welcome screen", under "Ask “Me / Not me” under each photo").
/// Needs the Seen photos and the "Me / Not me" buttons switched on.
@MainActor
final class WelcomeSeenMarkAll: ObservableObject {
    static let shared = WelcomeSeenMarkAll()
    nonisolated static let key = "tapIn.welcome.seenPhotos.allLinks"

    /// How long the Undo line stays.
    static let undoSeconds: Double = 20

    static var isOn: Bool {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: key) as? Bool ?? false)
            && WelcomeSeenPhotos.isOn
            && SeenPhotoAnswers.isOn
    }

    /// File names of the photos the last click marked, for Undo. Memory only.
    @Published private(set) var lastMarked: [String] = []
    @Published private(set) var lastAnswer: SeenPhotoAnswers.Answer = .me
    /// When the last click (or Shift-M / Shift-N) marked them, so Z can tell which came last.
    private(set) var markedAt: Date? = nil

    private init() {}

    /// The photos from this time away that have no answer yet.
    func waiting(in sightings: [TapIn.Sighting]) -> [TapIn.Sighting] {
        let answers = SeenPhotoAnswers.shared
        return sightings.filter { answers.answer(for: $0) == .unanswered }
    }

    /// Answers every unanswered photo from this time away "Me" or "Not me".
    func markAll(_ sightings: [TapIn.Sighting], as answer: SeenPhotoAnswers.Answer) {
        guard Self.isOn, TapIn.shared.state == .home, answer == .me || answer == .notMe else { return }
        let list = waiting(in: sightings)
        guard !list.isEmpty else { return }
        let answers = SeenPhotoAnswers.shared
        for sighting in list { answers.set(answer, for: sighting) }
        let stamp = Date()
        lastAnswer = answer
        lastMarked = list.map { $0.url.lastPathComponent }
        markedAt = stamp
        // Undo goes away by itself after a little while.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            if self?.markedAt == stamp { self?.forget() }
        }
    }

    /// Puts the photos the last click marked back to no answer, but only ones still marked that way.
    func undo(_ sightings: [TapIn.Sighting]) {
        defer { forget() }
        guard TapIn.shared.state == .home, !lastMarked.isEmpty else { return }
        let names = Set(lastMarked)
        let answers = SeenPhotoAnswers.shared
        for sighting in sightings
        where names.contains(sighting.url.lastPathComponent) && answers.answer(for: sighting) == lastAnswer {
            answers.set(.unanswered, for: sighting)
        }
    }

    /// Lets go of Undo (after 20 seconds, or when the row goes away).
    func forget() {
        lastMarked = []
        markedAt = nil
    }
}

// MARK: - The links in the Seen row's header

/// "All me · None were me" in the Seen row's header, or "Marked 3 photos “Me” · Undo" right after.
/// Shows nothing when it's off or every photo is already answered.
struct WelcomeSeenMarkAllRow: View {
    /// Every photo from this time away, newest first (not only the six shown).
    let sightings: [TapIn.Sighting]

    @ObservedObject private var model = WelcomeSeenMarkAll.shared
    /// Redraws when a photo is answered under its thumbnail.
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @AppStorage(WelcomeSeenMarkAll.key) private var isOn = false
    @AppStorage(SeenPhotoAnswers.key) private var ask = false
    /// Shift-M / Shift-N / Z key caps (TapIn/WelcomeSeenMarkAllKeys.swift).
    @AppStorage(WelcomeSeenMarkAllKeys.key) private var keysOn = false
    /// The older photos' keys go first while they're waiting; redraws when that changes.
    @ObservedObject private var olderKeys = WelcomeMarkOlderKeys.shared

    /// The key caps show only when Shift-M / Shift-N would act here right now.
    private var showsKeys: Bool { keysOn && !WelcomeSeenMarkAllKeys.shared.olderGoFirst }

    var body: some View {
        // Undo is let go of when the Seen row goes away (TapIn/WelcomeSeenPhotos.swift).
        if isOn && ask {
            if !model.lastMarked.isEmpty {
                undoLine
            } else if waitingCount > 0 {
                links(waiting: waitingCount)
            }
        }
    }

    private var waitingCount: Int { model.waiting(in: sightings).count }

    private func links(waiting: Int) -> some View {
        // "The rest" once some photos already have an answer.
        let rest = waiting < sightings.count
        let meTitle = waiting == 1 ? (rest ? "The last one was me" : "It was me") : (rest ? "The rest were me" : "All me")
        let notMeTitle = waiting == 1 ? (rest ? "The last one wasn\u{2019}t me" : "It wasn\u{2019}t me") : (rest ? "The rest weren\u{2019}t me" : "None were me")
        let photos = waiting == 1 ? "the 1 photo" : "all \(waiting) photos"
        return HStack(spacing: 8) {
            Button {
                mark(.me)
            } label: {
                HStack(spacing: 5) {
                    if showsKeys { WelcomeSeenMarkAllKeyCap(key: "\u{21E7}M") }
                    Label(meTitle, systemImage: "person.fill.checkmark")
                }
            }
            .buttonStyle(.link)
            .foregroundStyle(Theme.good)
            .help("Answers \u{201C}Me\u{201D} for \(photos) from this time away still without an answer. Undo for 20 seconds.")

            Text("\u{00B7}")
                .foregroundStyle(.tertiary)

            Button {
                mark(.notMe)
            } label: {
                HStack(spacing: 5) {
                    if showsKeys { WelcomeSeenMarkAllKeyCap(key: "\u{21E7}N") }
                    Label(notMeTitle, systemImage: "person.fill.xmark")
                }
            }
            .buttonStyle(.link)
            .foregroundStyle(Theme.ember)
            .help("Answers \u{201C}Not me\u{201D} for \(photos) from this time away still without an answer. Undo for 20 seconds.")
        }
        .font(.callout.weight(.medium))
        .lineLimit(1)
        .fixedSize()
        .transition(.opacity)
    }

    private var undoLine: some View {
        let count = model.lastMarked.count
        let notMe = model.lastAnswer == .notMe
        let word = notMe ? "Not me" : "Me"
        let photos = count == 1 ? "1 photo" : "\(count) photos"
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: notMe ? "xmark.circle.fill" : "checkmark.circle.fill")
                Text("Marked \(photos) \u{201C}\(word)\u{201D}")
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(notMe ? Theme.ember : Theme.good)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background((notMe ? Theme.ember : Theme.good).opacity(0.12), in: Capsule())

            Button {
                withAnimation(.easeOut(duration: 0.2)) { model.undo(sightings) }
                WelcomeWindow.shared.stayOpen()
            } label: {
                HStack(spacing: 5) {
                    // Z undoes it too while the keys are on (TapIn/WelcomeSeenMarkAllKeys.swift).
                    if keysOn { WelcomeSeenMarkAllKeyCap(key: "Z") }
                    Text("Undo")
                        .font(.callout.weight(.medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Takes the \u{201C}\(word)\u{201D} off the photos this just marked, unless you've changed one since.")
        }
        .lineLimit(1)
        .fixedSize()
        .transition(.opacity)
    }

    @MainActor
    private func mark(_ answer: SeenPhotoAnswers.Answer) {
        withAnimation(.easeOut(duration: 0.2)) {
            model.markAll(sightings, as: answer)
        }
        WelcomeWindow.shared.stayOpen()
    }
}

// MARK: - Settings

/// The checkbox under "Ask “Me / Not me” under each photo" (TapIn/WelcomeSeenPhotos.swift).
struct WelcomeSeenMarkAllSettings: View {
    @AppStorage(WelcomeSeenMarkAll.key) private var isOn = false

    var body: some View {
        Toggle("\u{201C}All me\u{201D} and \u{201C}None were me\u{201D} over the photos, to answer them all in one go", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("Two small links in the Seen photos' header on the welcome: green \u{201C}All me\u{201D} answers \u{201C}Me\u{201D} for every photo from this time away still without an answer, ember \u{201C}None were me\u{201D} answers \u{201C}Not me\u{201D}, with Undo for 20 seconds. Only labels; the lock and alerts are unchanged.")
    }
}
