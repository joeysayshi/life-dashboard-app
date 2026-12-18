import SwiftUI
import AppKit

// MARK: - "Goodnight" starts Away at bedtime

/// "Goodnight" also starts Away at bedtime (daily feature, 30 Nov, Joey's ask): when "Away at bedtime"
/// is on and it's past bedtime, "Hey Joey, goodnight" (or "night Joey", "I'm off to bed"…, the same
/// words as HeyJoeyGoodnight) starts tonight's countdown straight away, instead of waiting for the Mac
/// to be left alone. The countdown is the usual "Leave in…" one, so it can be cancelled from the menu
/// bar, and it's at least a minute so the goodnight banner and voice can finish first. Tonight then
/// counts as done, exactly as if bedtime had locked it.
///
/// If the goodnight banner is on, it gets a "Locking at 11:42 pm · cancel from the menu bar" line and
/// Joey says "Locking up in 5 minutes." at the end; if not, Joey just says that line.
/// It can only ever start the lock (BedtimeAway → TapInMenuBar → TapIn.leave(), the same as the tag);
/// it never unlocks anything and does nothing while Tap In is Away. Off at first.
/// Mac-only settings in UserDefaults: bedtime.goodnight (off), bedtime.goodnight.early (0 = from bedtime).
/// Nothing is stored or sent anywhere.
@MainActor
enum BedtimeGoodnight {
    nonisolated static let key = "bedtime.goodnight"
    nonisolated static let earlyKey = "bedtime.goodnight.early"

    private static var defaults: UserDefaults { .standard }
    static var isOn: Bool { defaults.object(forKey: key) as? Bool ?? false }
    /// Minutes before bedtime that "goodnight" already counts (0, 30 or 60).
    static var early: Int { defaults.object(forKey: earlyKey) as? Int ?? 0 }

    /// Called by HeyJoey with the goodnight words, before the goodnight banner. True when it
    /// started tonight's countdown.
    static func handle(_ said: String) -> Bool {
        guard isOn, TapIn.shared.state != .away, HeyJoeyGoodnight.matches(said) else { return false }
        return BedtimeAway.shared.startFromGoodnight(early: early) != nil
    }

    /// For the goodnight banner while a bedtime countdown runs: "Locking at 11:42 pm · cancel from the menu bar".
    static func bannerLine() -> String? {
        guard BedtimeAway.shared.isBedtimeLeave, let at = TapInMenuBar.shared.leaveAt else { return nil }
        return "Locking at \(at.formatted(date: .omitted, time: .shortened)) \u{00B7} cancel from the menu bar"
    }

    /// "Locking up in 5 minutes." while a bedtime countdown runs.
    static func spokenLine() -> String? {
        guard BedtimeAway.shared.isBedtimeLeave, let at = TapInMenuBar.shared.leaveAt else { return nil }
        let minutes = max(1, Int((at.timeIntervalSinceNow / 60).rounded()))
        return minutes == 1 ? "Locking up in a minute." : "Locking up in \(minutes) minutes."
    }

    /// When the goodnight banner is off: Joey just says the lock line.
    static func confirm() {
        guard let line = spokenLine() else { return }
        Task { @MainActor in
            guard TapIn.shared.state != .away else { return }
            await VoiceOutput.shared.speak("Goodnight. " + line)
        }
    }
}

// MARK: - Settings

/// The switch, in the "Away at bedtime" panel on the Tap In screen, under "Wait until I've stopped using the Mac".
struct BedtimeGoodnightSettings: View {
    @AppStorage(BedtimeGoodnight.key) private var isOn = false
    @AppStorage(BedtimeGoodnight.earlyKey) private var early = 0
    @AppStorage(HeyJoeyGoodnight.key) private var banner = false
    @ObservedObject private var hey = HeyJoey.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle("\u{201C}Hey Joey, goodnight\u{201D} starts the countdown straight away", isOn: $isOn)
                    .help("Also \u{201C}night Joey\u{201D}, \u{201C}I\u{2019}m off to bed\u{201D} or \u{201C}goodnight\u{201D} to end a conversation. Once it's bedtime, it doesn't wait for you to leave the Mac alone. Cancel it from the menu bar as usual.")
                if isOn {
                    Picker("From", selection: $early) {
                        Text("bedtime").tag(0)
                        Text("30 min before").tag(30)
                        Text("1 hour before").tag(60)
                    }
                    .fixedSize()
                }
            }
            if isOn {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var note: String {
        if !hey.isOn { return "Hey Joey is off, so this waits until it's on (Settings, Joey, Voice)." }
        let how = banner ? "The goodnight banner shows when it locks." : "Joey says when it locks."
        return "It counts down at least a minute, so you can still cancel it. \(how) Coming back in still needs the tag, your password or the other usual ways."
    }
}
