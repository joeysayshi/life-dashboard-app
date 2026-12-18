import SwiftUI

// MARK: - Older photos in the menu bar strip

/// "Bigger look" for older photos in the menu bar strip too (daily feature, 6 Dec, twelfth; the top
/// idea on the list). The menu bar panel's strip of waiting photos (TapIn/MenuBarAnswerStrip.swift)
/// already holds every photo still waiting for "Me" or "Not me", newest first, but it never said
/// which were from this time away and which were older, and the bigger look
/// (TapIn/MenuBarAnswerPeek.swift) could only go to the newest one after each answer. With this on:
///
/// - A small line at the top of the strip says "From this time away: 2 · Older: 5", and once this
///   time away's are all answered it says "This time away's all checked · now the 5 older ones".
///   Older photos in the strip get a small "Older" tag on their picture.
/// - The bigger photo shows where it is: "This time away · 1 of 2" or "Older · 3 of 5", with
///   ‹ and › to step to the next or previous waiting photo. With the keyboard on
///   (TapIn/MenuBarAnswerKeys.swift), ← and → do the same.
/// - After M or N (or the buttons) on a big photo, the next one opens in order, going back in time,
///   so once this time away's are done it carries straight on through the older ones until the
///   whole backlog is cleared.
///
/// "This time away" means photos taken since you last left (TapIn.leftAt). It only reads photos and
/// answers that are already there, answers go through SeenPhotoAnswers like everywhere else, and it
/// only shows while you're home, so nothing shows over the lock. The lock, the password, the face
/// check, the tokens, the alerts and the phone check are untouched; nothing new is stored and
/// nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.answerBacklog (Settings, General,
/// "Menu bar panel", under the bigger look's checkbox). Needs the strip and the bigger look on.
enum MenuBarAnswerBacklog {
    static let key = "tapIn.menuBar.answerBacklog"

    @MainActor
    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && MenuBarAnswerPeek.isOn
    }

    /// True for a photo taken before you last left, so not from this time away.
    @MainActor
    static func isOlder(_ sighting: TapIn.Sighting) -> Bool {
        guard let left = TapIn.shared.leftAt else { return false }
        return sighting.date < left
    }

    /// "This time away · 1 of 2" or "Older · 3 of 5" for one waiting photo.
    @MainActor
    static func position(of sighting: TapIn.Sighting, in waiting: [TapIn.Sighting]) -> String {
        let older = isOlder(sighting)
        let group = waiting.filter { isOlder($0) == older }
        let index = (group.firstIndex { $0.id == sighting.id } ?? 0) + 1
        return "\(older ? "Older" : "This time away") \u{00B7} \(index) of \(group.count)"
    }

    /// The waiting photo one step on (+1, going back in time) or back (-1) from the one open,
    /// wrapping round at the ends. Nil when there's nothing else to go to.
    @MainActor
    static func step(_ by: Int, from current: TapIn.Sighting, in waiting: [TapIn.Sighting]) -> TapIn.Sighting? {
        guard waiting.count > 1, let index = waiting.firstIndex(where: { $0.id == current.id }) else { return nil }
        let next = (index + by + waiting.count) % waiting.count
        return waiting[next]
    }

    /// After the open photo is answered: the next waiting one taken before it, otherwise the newest.
    @MainActor
    static func next(after answered: String, in waiting: [TapIn.Sighting]) -> TapIn.Sighting? {
        guard let done = TapIn.shared.sightings.first(where: { $0.url.lastPathComponent == answered }) else {
            return waiting.first
        }
        return waiting.first { $0.date < done.date } ?? waiting.first
    }

    /// Steps the bigger photo along, if one is open. Used by ‹ › and the arrow keys.
    @MainActor
    static func stepOpen(_ by: Int) -> Bool {
        guard isOn, TapIn.shared.state == .home, MenuBarAnswerStrip.shared.expanded else { return false }
        let waiting = MenuBarAnswerStrip.shared.waiting(TapIn.shared.sightings)
        guard let open = MenuBarAnswerPeek.shared.current(in: waiting),
              let target = step(by, from: open, in: waiting) else { return false }
        MenuBarAnswerPeek.shared.open(target)
        return true
    }
}

// MARK: - In the strip

/// "From this time away: 2 · Older: 5" at the top of the strip, or "This time away's all checked ·
/// now the 5 older ones". Shows nothing when off or when there are no older photos waiting.
struct MenuBarAnswerBacklogLine: View {
    let waiting: [TapIn.Sighting]
    @AppStorage(MenuBarAnswerBacklog.key) private var isOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false

    var body: some View {
        let older = (isOn && peekOn) ? waiting.filter { MenuBarAnswerBacklog.isOlder($0) }.count : 0
        if older > 0 {
            let recent = waiting.count - older
            HStack(spacing: 5) {
                Image(systemName: recent == 0 ? "clock.arrow.circlepath" : "tray.full")
                if recent == 0 {
                    Text("This time away\u{2019}s all checked \u{00B7} now the \(older) older \(older == 1 ? "one" : "ones")")
                } else {
                    Text("From this time away: \(recent) \u{00B7} Older: \(older)")
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help("Older photos are from before you last left. They come after this time away's, so the whole backlog can be cleared here.")
        }
    }
}

/// The small "Older" tag on an older photo's picture in the strip.
struct MenuBarAnswerBacklogTag: View {
    let sighting: TapIn.Sighting
    @AppStorage(MenuBarAnswerBacklog.key) private var isOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false

    var body: some View {
        if isOn && peekOn && MenuBarAnswerBacklog.isOlder(sighting) {
            Text("Older")
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .foregroundStyle(.white)
                .padding(4)
        }
    }
}

// MARK: - On the bigger photo

/// "‹ Older · 3 of 5 ›" over the top left of the bigger photo.
struct MenuBarAnswerBacklogPosition: View {
    let sighting: TapIn.Sighting
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @AppStorage(MenuBarAnswerBacklog.key) private var isOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false

    var body: some View {
        if isOn && peekOn {
            let waiting = MenuBarAnswerStrip.shared.waiting(tapIn.sightings)
            HStack(spacing: 4) {
                if waiting.count > 1 { arrow("chevron.left", by: -1) }
                Text(MenuBarAnswerBacklog.position(of: sighting, in: waiting))
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                if waiting.count > 1 { arrow("chevron.right", by: 1) }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .foregroundStyle(.white)
            .padding(6)
        }
    }

    private func arrow(_ symbol: String, by: Int) -> some View {
        Button {
            _ = MenuBarAnswerBacklog.stepOpen(by)
        } label: {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(by < 0
              ? (keysOn ? "The newer photo before this one (\u{2190})." : "The newer photo before this one.")
              : (keysOn ? "The next photo, going back in time (\u{2192})." : "The next photo, going back in time."))
    }
}

// MARK: - Settings

/// The checkbox under the bigger look's one (Settings, General, "Menu bar panel"). Shown once the
/// strip and the bigger look are on.
struct MenuBarAnswerBacklogSettings: View {
    @AppStorage(MenuBarAnswerBacklog.key) private var isOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && peekOn {
            Toggle("Go on through the older photos too: \u{201C}Older\u{201D} tags, \u{2039} \u{203A} (or \u{2190} \u{2192}) on the bigger photo", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("The strip says how many waiting photos are from this time away and how many are older. On the bigger photo, \u{2039} \u{203A} or the arrow keys step through them, and after each answer the next one going back in time opens, so the whole backlog can be cleared with M and N.")
        }
    }
}
