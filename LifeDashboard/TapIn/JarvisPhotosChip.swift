import SwiftUI
import AppKit

// MARK: - "Photos to check" in full-screen Joey

/// "Photos to check" in full-screen Joey (daily feature, 5 Dec, ninth; the next idea on the list).
/// The Hey Joey banner (Views/Joey/HeyJoeyHUD.swift) stays hidden while full-screen Joey (JARVIS)
/// is in front, because full-screen Joey shows listening itself, so its orange "3 photos to check"
/// chip (TapIn/HeyJoeyPhotosChip.swift) never showed there. This puts the same orange chip right
/// under the orb in full-screen Joey when you say "Hey Joey" (beside the small orb on the other
/// sections). One click opens the Tap In screen inside full-screen Joey with Visitor history already
/// on the "Not checked" filter, the same route as the banner's chip.
///
/// It stays up while Joey listens, works on it and answers, then fades a few seconds later, like
/// the banner. It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it
/// needs the "Not me" labels in Visitor history (TapIn/VisitorNotMe.swift). Only while you're home:
/// never shown while Away, and a click while Away does nothing. Read only as far as Tap In goes:
/// the lock, the password, the face check, the tokens, the alerts and the phone check are untouched.
/// Nothing is stored or sent anywhere new.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.jarvis.photosChip (off).
@MainActor
final class JarvisPhotosChip: ObservableObject {
    static let shared = JarvisPhotosChip()

    nonisolated static let key = "tapIn.jarvis.photosChip"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How long the chip stays after the last "Hey Joey", once Joey has finished listening and talking.
    private static let linger: TimeInterval = 12
    /// Never up for longer than this after one "Hey Joey", whatever else is going on.
    private static let longest: TimeInterval = 90

    /// True while the chip should show under the orb (full-screen Joey reads this).
    @Published private(set) var awake = false

    private var heardAt = Date.distantPast
    private var watcher: Task<Void, Never>?

    private init() {}

    /// How many photos still want a look: the chip's number. 0 (no chip) when the switch is off,
    /// the "Not me" labels are off, or you're not home.
    static var count: Int {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }

    // MARK: Called by the Hey Joey banner

    /// "Hey Joey" was heard (HeyJoeyHUD.wake). Only does anything while full-screen Joey is open
    /// and in front, which is exactly when the banner keeps itself hidden.
    func heard() {
        guard JarvisPhotosChip.isOn, TapIn.shared.state == .home,
              Jarvis.shared.isOpen, NSApp.isActive,
              JarvisPhotosChip.count > 0 else { return }
        heardAt = Date()
        awake = true
        watch()
    }

    /// Fade the chip now.
    func dismiss() {
        watcher?.cancel()
        watcher = nil
        awake = false
    }

    /// The chip was clicked: Visitor history on "Not checked", inside full-screen Joey.
    func open() {
        dismiss()
        // While Away it does nothing at all: never a window over the lock.
        guard TapIn.shared.state == .home, JarvisPhotosChip.count > 0 else { return }
        // The same route as the banner's chip: a flag the Tap In screen picks up, and the
        // Router, which full-screen Joey turns into its own Screens section.
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
    }

    // MARK: Fading

    /// Checks once a second; the chip goes once Joey is quiet again for a few seconds.
    private func watch() {
        watcher?.cancel()
        watcher = Task { @MainActor [weak self] in
            var quietSince = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                let now = Date()
                let busy = HeyJoey.shared.listeningNow || Assistant.shared.isBusy || VoiceOutput.shared.isSpeaking
                if busy { quietSince = now }
                let quietFor = now.timeIntervalSince(max(quietSince, self.heardAt))
                let gone = TapIn.shared.state != .home || !Jarvis.shared.isOpen || JarvisPhotosChip.count == 0
                if gone || quietFor >= JarvisPhotosChip.linger || now.timeIntervalSince(self.heardAt) >= JarvisPhotosChip.longest {
                    self.awake = false
                    self.watcher = nil
                    return
                }
            }
        }
    }
}

// MARK: - The chip under the orb

/// The chip itself: the same orange as the other "photos to check" links, in full-screen Joey's
/// lettering, on a dark capsule so it reads against the reactor's glow.
struct JarvisPhotosChipView: View {
    @ObservedObject private var chip = JarvisPhotosChip.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(JarvisPhotosChip.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = chip.awake && isOn && notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
        ZStack {
            if count > 0 {
                Button {
                    JarvisPhotosChip.shared.open()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "questionmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(VisitorUnchecked.title(count).uppercased())
                            .font(JarvisStyle.label(10))
                            .tracking(1.5)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(Theme.ember)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(JarvisStyle.ink.opacity(0.85), in: Capsule())
                    .background(Theme.ember.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(Theme.ember.opacity(0.55), lineWidth: 1))
                    .shadow(color: Theme.ember.opacity(0.35), radius: 6)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Opens Visitor history on the \u{201C}Not checked\u{201D} filter, so you can say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} for each one.")
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .fixedSize()
        .animation(.easeInOut(duration: 0.25), value: count)
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel and in Settings, Joey, Voice, both just under
/// "“Photos to check” in the Hey Joey banner".
struct JarvisPhotosChipSettings: View {
    @AppStorage(JarvisPhotosChip.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Photos to check\u{201D} in full-screen Joey", isOn: $isOn)
                .toggleStyle(.switch)
                .help("When you say \u{201C}Hey Joey\u{201D} with full-screen Joey in front and photos from the camera are still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, a small orange chip shows under the orb. Click it for Visitor history on \u{201C}Not checked\u{201D}.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    // Reading answers here keeps the count up to date as photos are answered.
                    let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                    Label(count > 0 ? "Next \u{201C}Hey Joey\u{201D} in full-screen Joey shows \u{00B7} \(VisitorUnchecked.title(count))" : "Nothing to check right now",
                          systemImage: count > 0 ? "questionmark.circle.fill" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(count > 0 ? Theme.ember : .secondary)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        var parts = ["The chip sits under the orb while Joey listens and answers, fades a few seconds after, and never shows while Away. It works even with \u{201C}Show Joey on screen\u{201D} off."]
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        return parts.joined(separator: " ")
    }
}
