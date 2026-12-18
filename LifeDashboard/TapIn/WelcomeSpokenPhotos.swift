import SwiftUI

// MARK: - "Photos to check" stays on the welcome screen after Joey says it

/// "Photos to check" on the lock screen's way out (daily feature, 5 Dec; the top idea on the list).
/// When Joey's Spoken greeting has just said "2 photos to check from last night"
/// (TapIn/SpokenPhotosToCheck.swift), a small orange chip sits on the welcome screen's greeting
/// line, so the number stays on screen after he stops talking:
///
///   (speaker) 2 photos to check  ↗      (repeat) Hear it again
///
/// - The count is live: it drops as photos are answered (here, in the Seen row or in Visitor
///   history) and the chip goes away when none are left.
/// - Clicking the count closes the welcome and opens Visitor history on the "Not checked" filter,
///   the same route as the menu bar panel's line (TapIn/MenuBarUnchecked.swift).
/// - "Hear it again" has Joey say the photos line once more, worked out afresh so it has the
///   right number. While he's talking it becomes "Stop".
/// - It only shows for this tap in: once you leave (or 30 minutes after he said it) it's gone.
///
/// It counts the same photos as the "Not checked" filter (SeenPhotoAnswers says .unanswered), so it
/// needs the "Not me" labels in Visitor history (TapIn/VisitorNotMe.swift), and it only ever shows
/// after Joey has spoken, which only happens once you've tapped in. Read only: the lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and the
/// photos are never sent anywhere; only the count goes to Joey's voice, like his replies.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.spokenPhotos (on the Tap In
/// screen, "Customise the welcome screen", under the "2 older photos to check" link).
@MainActor
final class WelcomeSpokenPhotos: ObservableObject {
    static let shared = WelcomeSpokenPhotos()
    nonisolated static let key = "tapIn.welcome.spokenPhotos"

    /// How long the chip stays after Joey said the line, at most.
    private static let keepFor: TimeInterval = 30 * 60

    /// When Joey last said the photos line, and how long you'd been out then (for "Hear it again").
    @Published private(set) var saidAt: Date? = nil
    private var awayFor: TimeInterval? = nil
    /// True while "Hear it again" is speaking.
    @Published private(set) var isRepeating = false
    private var repeating: Task<Void, Never>?

    private init() {}

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Called by the Spoken greeting just as it says the photos line (TapIn/SpokenGreeting.swift).
    func noteSaid(awayFor: TimeInterval?) {
        guard Self.isOn else { return }
        saidAt = Date()
        self.awayFor = awayFor
    }

    /// Whether the chip belongs on screen right now (before counting the photos).
    func isCurrent(now: Date = Date()) -> Bool {
        guard Self.isOn, let saidAt, TapIn.shared.state == .home else { return false }
        // Said after you left last time, and not too long ago.
        if let leftAt = TapIn.shared.leftAt, saidAt < leftAt { return false }
        return now.timeIntervalSince(saidAt) < Self.keepFor
    }

    /// Joey says the photos line again, with the number as it is now.
    func hearAgain() {
        guard TapIn.shared.state == .home, !isRepeating else { return }
        // Never talk over Joey answering, the greeting itself, or Hey Joey listening.
        guard !VoiceOutput.shared.isSpeaking, !VoiceInput.shared.isListening,
              !SpokenGreeting.shared.isGreeting else { return }
        isRepeating = true
        let awayFor = self.awayFor
        repeating = Task { @MainActor in
            let words = SpokenPhotosToCheck.line(awayFor: awayFor, preview: true, ignoreTime: true)
                ?? "No photos left to check."
            await VoiceOutput.shared.speak(words)
            for _ in 0..<160 {
                guard VoiceOutput.shared.isSpeaking, !Task.isCancelled else { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            self.isRepeating = false
        }
    }

    func stop() {
        repeating?.cancel()
        repeating = nil
        if isRepeating { VoiceOutput.shared.stop() }
        isRepeating = false
    }
}

/// The chip on the welcome screen's greeting line. Shows nothing when it's switched off, when the
/// "Not me" labels are off, when Joey hasn't said the photos line this time, or when every photo
/// is answered.
struct WelcomeSpokenPhotosChip: View {
    let close: () -> Void
    @ObservedObject private var spoken = WelcomeSpokenPhotos.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(WelcomeSpokenPhotos.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @State private var hoveringCount = false
    @State private var hoveringAgain = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = isOn && notMeOn && spoken.isCurrent() ? VisitorUnchecked.count(tapIn.sightings) : 0
        if count > 0 {
            HStack(spacing: 8) {
                Button(action: open) {
                    HStack(spacing: 6) {
                        Image(systemName: "speaker.wave.2.fill")
                        Text(VisitorUnchecked.title(count))
                            .contentTransition(.numericText())
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .opacity(hoveringCount ? 1 : 0.6)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.ember.opacity(hoveringCount ? 0.18 : 0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.15)) { hoveringCount = inside }
                }
                .help("What Joey just said. Closes the welcome and opens Visitor history on the \u{201C}Not checked\u{201D} filter.")

                Button {
                    if spoken.isRepeating { spoken.stop() } else { spoken.hearAgain() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: spoken.isRepeating ? "stop.fill" : "arrow.counterclockwise")
                        Text(spoken.isRepeating ? "Stop" : "Hear it again")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.ember.opacity(hoveringAgain ? 0.14 : 0.06), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.15)) { hoveringAgain = inside }
                }
                .help("Joey says how many photos are left to check once more.")
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.ember)
            .animation(.easeOut(duration: 0.2), value: count)
            .transition(.opacity)
        }
    }

    /// Same route as the menu bar panel's line: a flag the Tap In screen picks up.
    private func open() {
        spoken.stop()
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        close()
        TapIn.openMainWindow()
    }
}

/// The switch on the Tap In screen, "Customise the welcome screen", under the older photos one.
struct WelcomeSpokenPhotosSettings: View {
    @AppStorage(WelcomeSpokenPhotos.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(SpokenPhotosToCheck.onKey) private var spokenOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Label("Keep Joey's \u{201C}photos to check\u{201D} on screen, with Hear it again", systemImage: "speaker.wave.2")
            }
            .help("When Joey's greeting has just said how many photos are left to check, the number stays on the greeting line, with a button to hear it again.")
            if isOn, !notMeOn {
                Text("Needs \u{201C}Not me\u{201D} labels, in Visitor history on the Tap In screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
            } else if isOn, !spokenOn {
                Text("Shows after Joey says it: turn on \u{201C}Say how many photos are left to check\u{201D} in the Spoken greeting panel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
