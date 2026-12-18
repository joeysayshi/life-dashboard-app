import SwiftUI
import AppKit

// MARK: - Keys for the welcome's "older photos to check" link

/// Keys for the welcome screen's "older photos to check" link (daily feature, 6 Dec, twenty-first;
/// the top idea on the list that this task can reach). The menu bar strip and Visitor history
/// already answer a whole backlog with Shift-M and Shift-N (TapIn/MenuBarMarkOlderKeys.swift,
/// TapIn/VisitorMarkOlderKeys.swift); this brings the same keys to the welcome, while the small
/// "2 older photos to check" link is showing (TapIn/WelcomeOlderUnchecked.swift):
///   - Shift-M answers "Me" for every photo the link counts.
///   - Shift-N answers "Not me" for every one of them, for a backlog of real visitors.
///   - Z, while "Marked 5 older photos “Me” · Undo" shows in the link's place, takes it back.
/// The link shows the keys in a small hint ("⇧M All me · ⇧N None were me"), and the Undo line
/// stays for 20 seconds (or until the welcome closes).
///
/// It answers exactly the photos the link counts: no answer yet, and not already in the welcome's
/// Seen row (those can be answered right there). With no Seen row this time, that's every photo
/// still waiting, the same as the link's "3 photos to check". Answers go through SeenPhotoAnswers
/// like everywhere else, so they're only labels; Undo only takes back photos still marked that way.
/// Which photos were marked is kept in memory only, and forgotten when the welcome closes.
///
/// The keys only count on the welcome, while you're home, never while typing in a box, never with
/// ⌘, ⌥ or ⌃ held, and never while the bigger look is open (its own M and N answer the open
/// photo). Plain M, N and Z are left alone, so the evening "n" for Goodnight still works. The
/// welcome only shows after you've tapped in, so the lock, the password, the face check, the
/// tokens, the alerts and the phone check are untouched, and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.olderUnchecked.keys (the checkbox
/// on the Tap In screen, "Customise the welcome screen", under the "2 older photos to check" link
/// switch). Needs that link and the "Not me" labels switched on.
@MainActor
final class WelcomeMarkOlderKeys: ObservableObject {
    static let shared = WelcomeMarkOlderKeys()
    nonisolated static let key = "tapIn.welcome.olderUnchecked.keys"

    /// How long the Undo line stays.
    static let undoSeconds: Double = 20

    static var isOn: Bool {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: key) as? Bool ?? false)
            && (defaults.object(forKey: WelcomeOlderUnchecked.key) as? Bool ?? false)
            && VisitorNotMe.isOn
    }

    /// The photos the welcome's Seen row shows this time, left out like the link leaves them out.
    private var shown: Set<URL> = []
    /// File names of the photos the last key marked, for Undo. Memory only.
    @Published private(set) var lastMarked: [String] = []
    @Published private(set) var lastAnswer: SeenPhotoAnswers.Answer = .me
    @Published private(set) var older = true
    /// When the last key marked them, so Z can tell which came last (TapIn/WelcomeSeenMarkAllKeys.swift).
    private(set) var markedAt: Date? = nil

    private init() {}

    /// Called when the welcome opens, with the photos its Seen row shows.
    func prepare(leavingOut shown: [TapIn.Sighting]) {
        self.shown = Set(shown.map(\.url))
        forget()
    }

    /// The photos the link counts: no answer yet and not in the Seen row, newest first.
    func waiting() -> [TapIn.Sighting] {
        let answers = SeenPhotoAnswers.shared
        return TapIn.shared.sightings
            .filter { !shown.contains($0.url) && answers.answer(for: $0) == .unanswered }
            .sorted { $0.date > $1.date }
    }

    /// Answers every photo the link counts "Me" or "Not me". Returns false when nothing was waiting.
    @discardableResult
    func markAll(as answer: SeenPhotoAnswers.Answer, fromLinks: Bool = false) -> Bool {
        // The keys need their checkbox; the clickable "All me · None were me" links need theirs
        // (TapIn/WelcomeMarkOlderLinks.swift).
        guard fromLinks ? WelcomeMarkOlderLinks.isOn : Self.isOn, TapIn.shared.state == .home, answer == .me || answer == .notMe else { return false }
        let list = waiting()
        guard !list.isEmpty else { return false }
        let answers = SeenPhotoAnswers.shared
        for sighting in list { answers.set(answer, for: sighting) }
        let stamp = Date()
        lastAnswer = answer
        older = !shown.isEmpty
        lastMarked = list.map { $0.url.lastPathComponent }
        markedAt = stamp
        // Undo goes away by itself after a little while.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            if self?.markedAt == stamp { self?.forget() }
        }
        return true
    }

    /// Puts the photos the last key marked back to no answer, but only ones still marked that way.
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

    /// Lets go of Undo (after 20 seconds, or when the welcome closes).
    func forget() {
        lastMarked = []
        markedAt = nil
    }

    // MARK: Keys

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), after the bigger look
    /// and before the other welcome keys. That handler has already checked it's the welcome window
    /// and that you're not typing. Returns true when the key was used here.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, TapIn.shared.state == .home else { return false }
        // Only plain keys (Shift and Caps Lock are fine).
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        guard held.isEmpty else { return false }
        // The bigger look has its own M and N for the open photo.
        if WelcomeBigLook.shared.isOpen { return false }
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = event.modifierFlags.contains(.shift)

        switch key {
        case "m", "n":
            // Plain M and N are left alone (plain "n" is Goodnight in the evening); only Shift counts.
            guard shift else { return false }
            // Only while the link offers it: no Undo showing and a photo waiting.
            guard lastMarked.isEmpty, !waiting().isEmpty else { return false }
            if !event.isARepeat {
                withAnimation(.easeOut(duration: 0.2)) { _ = markAll(as: key == "m" ? .me : .notMe) }
                WelcomeWindow.shared.stayOpen()
            }
            return true
        case "z" where !shift:
            guard !lastMarked.isEmpty else { return false }
            if !event.isARepeat {
                withAnimation(.easeOut(duration: 0.2)) { undo() }
                WelcomeWindow.shared.stayOpen()
            }
            return true
        default:
            return false
        }
    }
}

// MARK: - The hint beside the link

/// "⇧M All me · ⇧N None were me" beside the "2 older photos to check" link, while the keys are on.
struct WelcomeMarkOlderKeysHint: View {
    @AppStorage(WelcomeMarkOlderKeys.key) private var isOn = false

    var body: some View {
        if isOn {
            HStack(spacing: 10) {
                WelcomeMarkOlderKeyPair(key: "\u{21E7}M", title: "All me")
                WelcomeMarkOlderKeyPair(key: "\u{21E7}N", title: "None were me")
            }
            .foregroundStyle(.secondary)
            .help("Shift-M answers \u{201C}Me\u{201D} for every photo this link counts, Shift-N \u{201C}Not me\u{201D}. Z undoes it.")
            .transition(.opacity)
        }
    }
}

/// One key and what it does, in the same little key cap as the welcome's "Space · Look here".
private struct WelcomeMarkOlderKeyPair: View {
    let key: String
    let title: String

    var body: some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(title)
                .font(.callout.weight(.medium))
        }
    }
}

// MARK: - The Undo line in the link's place

/// "Marked 5 older photos “Me” · Undo" where the link was, for 20 seconds after Shift-M or Shift-N.
struct WelcomeMarkOlderUndoLine: View {
    @ObservedObject private var model = WelcomeMarkOlderKeys.shared
    /// The "Z" key cap only shows when the keys are on (the clickable links use this line too).
    @AppStorage(WelcomeMarkOlderKeys.key) private var keysOn = false

    var body: some View {
        let count = model.lastMarked.count
        let notMe = model.lastAnswer == .notMe
        let word = notMe ? "Not me" : "Me"
        let photos = model.older
            ? (count == 1 ? "1 older photo" : "\(count) older photos")
            : (count == 1 ? "1 photo" : "\(count) photos")
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: notMe ? "xmark.circle.fill" : "checkmark.circle.fill")
                Text("Marked \(photos) \u{201C}\(word)\u{201D}")
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(notMe ? Theme.ember : Theme.good)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background((notMe ? Theme.ember : Theme.good).opacity(0.12), in: Capsule())

            Button {
                withAnimation(.easeOut(duration: 0.2)) { model.undo() }
            } label: {
                HStack(spacing: 5) {
                    if keysOn {
                        Text("Z")
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
                    }
                    Text("Undo")
                        .font(.callout.weight(.medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Takes the \u{201C}\(word)\u{201D} off the photos this just marked, unless you've changed one since.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
}

// MARK: - Settings

/// The checkbox under the "2 older photos to check" link switch (TapIn/WelcomeOlderUnchecked.swift).
struct WelcomeMarkOlderKeysSettings: View {
    @AppStorage(WelcomeMarkOlderKeys.key) private var isOn = false

    var body: some View {
        Toggle("Keys for these too: Shift-M all \u{201C}Me\u{201D}, Shift-N all \u{201C}Not me\u{201D}, Z to undo", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("On the welcome, while the link shows, Shift-M or Shift-N answers every photo it counts in one go, and Z undoes it for 20 seconds. Never while typing or with the bigger look open. Only labels; the lock and alerts are unchanged.")
    }
}
