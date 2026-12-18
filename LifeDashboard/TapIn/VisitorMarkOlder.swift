import SwiftUI

// MARK: - "Mark the older ones as Me" in Visitor history

/// "Mark the older ones as Me" (daily feature, 6 Dec, fourteenth; the top idea on the list).
/// Photos from earlier times away that never got a "Me" or "Not me" answer pile up, and stepping
/// through each one is slow when they were nearly all you. With this on, Visitor history shows a
/// small card at the top of the list while photos from before you last left are still unanswered:
/// "5 older photos still to check", with a "Mark the older ones as Me" button that answers all of
/// those "Me" in one go. Afterwards the card says "Marked 5 older photos “Me”" with Undo for two
/// minutes, which takes the answer off again (back to "Not checked") for every one of them still
/// marked "Me".
///
/// "Older" means taken before you last left (TapIn.leftAt), the same split as the menu bar strip's
/// "Older" tags (TapIn/MenuBarAnswerBacklog.swift) and the notification's "5 older". Photos from
/// this time away are never touched, and a photo that already has an answer keeps it.
///
/// Answers go through SeenPhotoAnswers like everywhere else ("Me" is Visitor history's "It was me"
/// mark). Those are only labels: the lock, the password, the face check, the tokens, the alerts and
/// the phone check are untouched, and nothing is sent anywhere. Which photos the last click marked
/// is kept in memory only, for Undo, and forgotten when Visitor history closes. Only while home.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.visitor.markOlder (the checkbox at the
/// bottom of Visitor history's list, shown while "Not me" labels are on).
@MainActor
final class VisitorMarkOlder: ObservableObject {
    static let shared = VisitorMarkOlder()
    nonisolated static let key = "tapIn.visitor.markOlder"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How long Undo stays after marking.
    static let undoSeconds: Double = 120

    /// File names of the photos the last click marked "Me", for Undo. Memory only.
    @Published private(set) var lastMarked: [String] = []
    @Published private(set) var markedAt: Date? = nil
    /// Which answer the last click gave: "Me" from the green button, "Not me" from "None were me"
    /// (TapIn/VisitorMarkOlderNotMe.swift). Undo only takes back photos still marked that way.
    @Published private(set) var lastAnswer: SeenPhotoAnswers.Answer = .me

    private init() {}

    /// Photos from before you last left that still have no answer, newest first.
    func waiting() -> [TapIn.Sighting] {
        let answers = SeenPhotoAnswers.shared
        return TapIn.shared.sightings
            .filter { MenuBarAnswerBacklog.isOlder($0) && answers.answer(for: $0) == .unanswered }
            .sorted { $0.date > $1.date }
    }

    /// Answers every older unanswered photo "Me" (or "Not me" from the "None were me" button). Only
    /// while home with the "Not me" labels on.
    func markAll(as answer: SeenPhotoAnswers.Answer = .me) {
        guard Self.isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return }
        guard answer == .me || answer == .notMe else { return }
        if answer == .notMe && !VisitorMarkOlderNotMe.isOn { return }
        let list = waiting()
        guard !list.isEmpty else { return }
        let answers = SeenPhotoAnswers.shared
        for sighting in list { answers.set(answer, for: sighting) }
        let stamp = Date()
        lastAnswer = answer
        lastMarked = list.map { $0.url.lastPathComponent }
        markedAt = stamp
        // Undo goes away by itself after two minutes.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            if self?.markedAt == stamp { self?.forget() }
        }
    }

    /// Puts the photos the last click marked back to no answer, but only the ones still marked
    /// the way it marked them (an answer changed since then wins).
    func undo() {
        defer { forget() }
        guard TapIn.shared.state == .home, !lastMarked.isEmpty else { return }
        let names = Set(lastMarked)
        let answers = SeenPhotoAnswers.shared
        for sighting in TapIn.shared.sightings
        where names.contains(sighting.url.lastPathComponent) && answers.answer(for: sighting) == lastAnswer {
            answers.set(.unanswered, for: sighting)
        }
    }

    /// Lets go of Undo (after two minutes, or when Visitor history closes).
    func forget() {
        lastMarked = []
        markedAt = nil
    }

    /// "Tuesday 3 December" or "Today", for when you last left.
    static func leftWords() -> String? {
        guard let left = TapIn.shared.leftAt else { return nil }
        let day = VisitorHistory.dayTitle(Calendar.current.startOfDay(for: left))
        return "\(day) at \(left.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - The card at the top of Visitor history's list

/// Shows nothing when it's off, when the "Not me" labels are off, while Away, or when no older
/// photo is waiting (and no Undo is open).
struct VisitorMarkOlderCard: View {
    @ObservedObject private var model = VisitorMarkOlder.shared
    @ObservedObject private var tapIn = TapIn.shared
    // Reading these keeps the count up to date as photos are answered anywhere.
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(VisitorMarkOlder.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if isOn && notMeOn && tapIn.state == .home {
            if !model.lastMarked.isEmpty {
                undoCard
            } else {
                let waiting = model.waiting()
                if !waiting.isEmpty { markCard(waiting) }
            }
        }
    }

    private func markCard(_ waiting: [TapIn.Sighting]) -> some View {
        Surface {
            HStack(spacing: 14) {
                SymbolBadge(symbol: "clock.arrow.circlepath", color: Theme.ember, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(waiting.count == 1 ? "1 older photo still to check" : "\(waiting.count) older photos still to check")
                        .font(.headline)
                    Text(detail(waiting))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // "⇧M All me · ⇧N None were me" when the keys are on (TapIn/VisitorMarkOlderKeys.swift).
                    VisitorMarkOlderKeysHint(undo: false)
                }
                Spacer(minLength: 8)
                // "None were me" beside it, when that's on (TapIn/VisitorMarkOlderNotMe.swift).
                VisitorMarkOlderNotMeButton(count: waiting.count)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { model.markAll() }
                } label: {
                    Label(waiting.count == 1 ? "Mark it as Me" : "Mark the older ones as Me",
                          systemImage: "person.fill.checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.good)
                .help("Answers \u{201C}Me\u{201D} for every photo from before you last left that has no answer yet. Photos from this time away and ones already answered are left alone. Undo for two minutes.")
            }
        }
    }

    private var undoCard: some View {
        Surface {
            HStack(spacing: 14) {
                let notMe = model.lastAnswer == .notMe
                let word = notMe ? "Not me" : "Me"
                SymbolBadge(symbol: notMe ? "xmark" : "checkmark", color: notMe ? Theme.ember : Theme.good, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    let count = model.lastMarked.count
                    Text(count == 1 ? "Marked 1 older photo \u{201C}\(word)\u{201D}" : "Marked \(count) older photos \u{201C}\(word)\u{201D}")
                        .font(.headline)
                    Text("Wrong call? Undo puts them back to \u{201C}Not checked\u{201D} for the next two minutes.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    // "Z Undo" when the keys are on (TapIn/VisitorMarkOlderKeys.swift).
                    VisitorMarkOlderKeysHint(undo: true)
                }
                Spacer(minLength: 8)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { model.undo() }
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .help("Takes the \u{201C}\(model.lastAnswer == .notMe ? "Not me" : "Me")\u{201D} off the photos this just marked, unless you've changed one since.")
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { model.forget() }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Done")
            }
        }
    }

    private func detail(_ waiting: [TapIn.Sighting]) -> String {
        var text = "From before you last left"
        if let left = VisitorMarkOlder.leftWords() { text += " (\(left))" }
        if let oldest = waiting.last?.date {
            text += ", going back to \(VisitorHistory.dayTitle(Calendar.current.startOfDay(for: oldest)))"
        }
        return text + ". If they were all you, answer them in one go."
    }
}

// MARK: - Settings

/// The checkbox at the bottom of Visitor history's list, shown while "Not me" labels are on.
struct VisitorMarkOlderSettings: View {
    @AppStorage(VisitorMarkOlder.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        if notMeOn {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("\u{201C}Mark the older ones as Me\u{201D} when photos from before you last left are still waiting", isOn: $isOn)
                    .toggleStyle(.checkbox)
                    .help("Shows a card at the top of this list with one button that answers \u{201C}Me\u{201D} for every older photo with no answer yet, with Undo for two minutes. Only labels; the lock and alerts are unchanged.")
                if isOn {
                    // Reading answers here keeps the line up to date.
                    let count = tapIn.state == .home ? VisitorMarkOlder.shared.waiting().count : 0
                    Text(count == 0
                         ? "No older photos waiting right now. \u{201C}Older\u{201D} means taken before you last left; this time away\u{2019}s are never touched."
                         : "\(count) older \(count == 1 ? "photo" : "photos") waiting right now: the card is at the top of the list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 20)
                }
            }
        }
    }
}
