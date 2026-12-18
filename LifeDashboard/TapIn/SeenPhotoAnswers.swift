import SwiftUI

// MARK: - "It was me" or "Not me" on each welcome photo

/// "It was me / Not me" on the welcome photos (daily feature, 2 Dec; Joey's idea). When the
/// welcome shows who the camera saw while you were out (TapIn/WelcomeSeenPhotos.swift), each
/// photo gets two small buttons under it, "Me" and "Not me", so every one can be answered with a
/// single click, without opening it. Once all of them are answered the row says so ("All checked
/// · 2 were you, 1 wasn't") and "Done" puts it away.
///
/// - "Me" is the same "It was me" mark as in Visitor history (VisitorHistory, tapIn.itWasMe).
/// - "Not me" is a label too: it remembers the photo's file name (tapIn.notMe), shows a "Not me"
///   badge on the photo, and takes off an "It was me" mark if there was one.
/// - Clicking the chosen answer again takes it off.
///
/// The Stream Deck's Away key is already grey the moment you tap in (it only turns red while
/// you're Away), so answering doesn't need to touch it. Both answers are only labels: they never
/// change the face check, the alerts, the lock, the tokens or the phone check, and nothing is sent
/// anywhere.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.welcome.seenPhotos.ask (the switch,
/// under "Photos of who was seen, first thing" on the Tap In screen) and tapIn.notMe (the photos
/// you said weren't you).
@MainActor
final class SeenPhotoAnswers: ObservableObject {
    static let shared = SeenPhotoAnswers()
    nonisolated static let key = "tapIn.welcome.seenPhotos.ask"
    nonisolated static let notMeKey = "tapIn.notMe"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    enum Answer {
        case me, notMe, unanswered
    }

    /// File names of photos you said weren't you.
    @Published private(set) var notMe: Set<String>

    private init() {
        notMe = Set(UserDefaults.standard.stringArray(forKey: Self.notMeKey) ?? [])
    }

    func answer(for sighting: TapIn.Sighting) -> Answer {
        if VisitorHistory.shared.isMine(sighting) { return .me }
        if notMe.contains(sighting.url.lastPathComponent) { return .notMe }
        return .unanswered
    }

    /// Sets the answer for one photo. "Me" goes through Visitor history's "It was me" mark.
    func set(_ answer: Answer, for sighting: TapIn.Sighting) {
        let history = VisitorHistory.shared
        let name = sighting.url.lastPathComponent
        let isMine = history.isMine(sighting)
        switch answer {
        case .me:
            if !isMine { history.toggleMine(sighting) }
            notMe.remove(name)
        case .notMe:
            if isMine { history.toggleMine(sighting) }
            notMe.insert(name)
        case .unanswered:
            if isMine { history.toggleMine(sighting) }
            notMe.remove(name)
        }
        UserDefaults.standard.set(Array(notMe).sorted(), forKey: Self.notMeKey)
    }

    /// "2 were you, 1 wasn't", for the row's title once everything is answered.
    func summary(of sightings: [TapIn.Sighting]) -> String {
        let mine = sightings.filter { answer(for: $0) == .me }.count
        let others = sightings.filter { answer(for: $0) == .notMe }.count
        var parts: [String] = []
        if mine > 0 { parts.append(mine == 1 ? "1 was you" : "\(mine) were you") }
        if others > 0 { parts.append(others == 1 ? "1 wasn't" : "\(others) weren't") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - The two buttons under a photo

/// "Me" and "Not me" under one welcome photo. The chosen one is filled in.
struct SeenPhotoAnswerButtons: View {
    let answer: SeenPhotoAnswers.Answer
    let choose: (SeenPhotoAnswers.Answer) -> Void

    var body: some View {
        HStack(spacing: 6) {
            chip("Me", value: .me, tint: Theme.good,
                 help: "It was me: the same mark as in Visitor history. Click again to take it off.")
            chip("Not me", value: .notMe, tint: Theme.ember,
                 help: "Not me: keeps a \u{201C}Not me\u{201D} label on this photo. Click again to take it off.")
        }
        .frame(width: 128)
    }

    private func chip(_ title: String, value: SeenPhotoAnswers.Answer, tint: Color, help: String) -> some View {
        let chosen = answer == value
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { choose(chosen ? .unanswered : value) }
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(Capsule().fill(chosen ? tint.opacity(0.18) : Color.primary.opacity(0.06)))
                .overlay(Capsule().strokeBorder(chosen ? tint : Color.clear, lineWidth: 1))
                .foregroundStyle(chosen ? tint : Color.secondary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Settings

/// The checkbox under "Photos of who was seen, first thing" (TapIn/WelcomeSeenPhotos.swift).
struct SeenPhotoAnswersSettings: View {
    @AppStorage(SeenPhotoAnswers.key) private var isOn = false

    var body: some View {
        Toggle("Ask \u{201C}Me / Not me\u{201D} under each photo", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("One click under each photo says whether it was you. \u{201C}Me\u{201D} is the same mark as in Visitor history; both are only labels and never change the lock or alerts.")
    }
}
