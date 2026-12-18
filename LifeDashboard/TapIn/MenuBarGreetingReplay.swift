import SwiftUI

// MARK: - "Hear the greeting again" in the menu bar panel

/// "Hear the greeting again" in the menu bar panel (daily feature, 5 Dec, fourth; the top idea on
/// the list). After Joey's Spoken greeting says hello when you tap in, the menu bar panel's Tap In
/// row shows a small line for the next 30 minutes:
///
///   (speaker) Hear the greeting again · said at 9:02 am        [play]
///
/// One click has Joey say the whole greeting once more, word for word, the same as the welcome
/// screen's button (TapIn/WelcomeGreetingReplay.swift) and "Hey Joey, say that again"
/// (TapIn/GreetingAgain.swift). It becomes "Stop" while he's talking. It stays hidden while the
/// greeting itself is still being spoken, waits a few seconds for Joey to finish anything else he's
/// saying, and goes away when you leave or 30 minutes after he said hello.
///
/// Read only: the lock, the password, the face check, the tokens, the alerts and the phone check
/// are untouched. It never shows while Away, and leaving while it talks stops it straight away.
/// The words stay in memory only, as before; nothing is stored or sent anywhere new.
///
/// The Stream Deck half of this idea needs a new key in the Hey Joey plugin, so it's left on the
/// ideas list for another day.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.greetingReplay (Settings, General,
/// "Menu bar panel", and the Tap In screen's Status panel under the Goodnight moon).
@MainActor
enum MenuBarGreetingReplay {
    nonisolated static let key = "tapIn.menuBar.greetingReplay"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How long the line stays after Joey said hello (the same 30 minutes as the welcome button).
    static let keepFor: TimeInterval = 30 * 60

    /// Joey says the whole greeting once more, after anything still talking has finished.
    static func play() {
        guard TapIn.shared.state == .home, WelcomeGreetingReplay.shared.isCurrent() else { return }
        Task { @MainActor in
            // Up to 4 seconds for a reply or the photos line to finish.
            for _ in 0..<16 {
                if !VoiceOutput.shared.isSpeaking, !SpokenGreeting.shared.isGreeting,
                   !WelcomeSpokenPhotos.shared.isRepeating { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard TapIn.shared.state == .home else { return }
            WelcomeGreetingReplay.shared.replay()
        }
    }

    /// "12 min left" for the little note on the line.
    static func left(after saidAt: Date, now: Date) -> String {
        let minutes = max(1, Int((keepFor - now.timeIntervalSince(saidAt)) / 60))
        return "\(minutes) min left"
    }
}

// MARK: - The line on the Tap In row

/// The small line under the menu bar panel's Tap In row. Shows nothing when it's switched off,
/// while Away, when Joey didn't say hello this time, or while he's still saying it.
/// Checks the time every 30 seconds while the panel is open, so it goes on time.
struct MenuBarGreetingReplayLine: View {
    @ObservedObject private var replay = WelcomeGreetingReplay.shared
    @ObservedObject private var greeting = SpokenGreeting.shared
    @ObservedObject private var tapIn = TapIn.shared
    @AppStorage(MenuBarGreetingReplay.key) private var isOn = false
    @State private var hovering = false

    var body: some View {
        if isOn, tapIn.state == .home {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if replay.isCurrent(now: context.date), let saidAt = replay.saidAt,
                   !greeting.isGreeting || replay.isReplaying {
                    line(saidAt: saidAt, now: context.date)
                }
            }
        }
    }

    private func line(saidAt: Date, now: Date) -> some View {
        Button {
            if replay.isReplaying { replay.stop() } else { MenuBarGreetingReplay.play() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: replay.isReplaying ? "waveform" : "speaker.wave.2.fill")
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(replay.isReplaying ? "Joey is saying the greeting" : "Hear the greeting again")
                        .lineLimit(1)
                    Text("Said at \(saidAt.formatted(date: .omitted, time: .shortened)) \u{00B7} \(MenuBarGreetingReplay.left(after: saidAt, now: now))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                Image(systemName: replay.isReplaying ? "stop.fill" : "play.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(hovering ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help(replay.isReplaying ? "Stop Joey saying the greeting." : "Joey says the whole greeting once more, word for word.")
        .accessibilityLabel(replay.isReplaying ? "Stop the greeting" : "Hear the greeting again")
        .transition(.opacity)
    }
}

// MARK: - Settings

/// The switch, in Settings, General, "Menu bar panel", and on the Tap In screen's Status panel.
struct MenuBarGreetingReplaySettings: View {
    @AppStorage(MenuBarGreetingReplay.key) private var isOn = false
    @ObservedObject private var greeting = SpokenGreeting.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\u{201C}Hear the greeting again\u{201D} on the Tap In row", isOn: $isOn)
                .help("For 30 minutes after Joey's spoken greeting, the menu bar panel's Tap In row has a line that makes him say the whole thing once more, word for word.")
                .onChange(of: isOn) { _, on in
                    if !on, !WelcomeGreetingReplay.keepsWords { WelcomeGreetingReplay.shared.stop() }
                }
            if isOn {
                Text(greeting.isOn
                     ? "Shows for 30 minutes after Joey says hello when you tap in, and never while Away."
                     : "Needs Joey's Spoken greeting: turn it on in the Spoken greeting panel on the Tap In screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}
