import SwiftUI
import AppKit

// MARK: - "Leave" from the Stream Deck

/// "Leave" from the Stream Deck (daily feature, 30 Nov): a third key in the Hey Joey Stream Deck
/// plugin (1.4.0, Tools/HeyJoeyStreamDeck), beside Goodnight, that does what the menu bar panel's
/// Leave button does (TapIn/TapInMenuBar.swift):
/// - press it and the Mac locks straight away and watches the desk, like tapping the tag on your way out;
/// - hold it (about half a second) and the usual "Leave in…" countdown starts instead (5 minutes at
///   first; pick 1, 5, 15 or 30), so you can tidy up and walk off. Hold it again to stay after all.
/// While a countdown is running the key shows a clock and the time left, and a press locks at once.
///
/// Stream Deck ignores lifedashboard:// links, so the key goes through Hey Joey's this-Mac-only
/// status listener (Services/HeyJoeyStatus.swift): GET 127.0.0.1:47831/leave says how the key
/// should look, POST /leave/press presses it and POST /leave/hold is the long press. They answer
/// only {"state":…,"left":…,"did":…} (left = seconds until a waiting leave locks), no words or
/// data, and the presses have the same web-page guard as the Hey Joey key's.
///
/// It can only ever lock (the same TapIn.leave() as the tag), never unlocks anything, and does
/// nothing while Tap In is off or Away. Off at first; while it's off the key stays dim and does nothing.
/// Mac-only settings in UserDefaults: tapIn.streamDeck.leave (off), tapIn.streamDeck.leave.minutes
/// (5, for the hold), tapIn.streamDeck.leave.last (when it last ran). Nothing is stored or sent anywhere else.
@MainActor
enum StreamDeckLeave {
    nonisolated static let key = "tapIn.streamDeck.leave"
    nonisolated static let minutesKey = "tapIn.streamDeck.leave.minutes"
    nonisolated static let lastKey = "tapIn.streamDeck.leave.last"

    /// The "Leave in…" times the hold can use, the same as the menu bar's little clock menu.
    static let choices = [1, 5, 15, 30]

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var minutes: Int {
        let saved = UserDefaults.standard.object(forKey: minutesKey) as? Int ?? 5
        return choices.contains(saved) ? saved : 5
    }

    /// What the key should show: "ready" (lit lock), "waiting" (a "Leave in…" is counting down)
    /// or, dimmed, "off" (the switch or Tap In is off) or "away" (already locked).
    static var state: String {
        if !TapIn.shared.isOn { return "off" }
        if TapIn.shared.state == .away { return "away" }
        if !isOn { return "off" }
        if TapInMenuBar.shared.leaveAt != nil { return "waiting" }
        return "ready"
    }

    /// Seconds until a waiting "Leave in…" locks the Mac (0 when nothing is waiting).
    static var secondsLeft: Int {
        guard state == "waiting", let at = TapInMenuBar.shared.leaveAt else { return 0 }
        return max(0, Int(at.timeIntervalSinceNow.rounded(.up)))
    }

    /// A short press: lock now. Returns true when the Mac was locked.
    @discardableResult
    static func press() -> Bool {
        guard ready() else { return false }
        UserDefaults.standard.set(Date(), forKey: lastKey)
        TapInMenuBar.shared.leaveNow()
        return true
    }

    /// A long press: start "Leave in…", or, if one is already counting down, stay after all.
    @discardableResult
    static func hold() -> Bool {
        guard ready() else { return false }
        UserDefaults.standard.set(Date(), forKey: lastKey)
        if TapInMenuBar.shared.leaveAt != nil {
            TapInMenuBar.shared.cancelLeave()
            LauncherHUD.show("Staying after all \u{00B7} the countdown is off", symbol: "xmark.circle.fill")
        } else {
            let wait = Self.minutes
            TapInMenuBar.shared.leave(inMinutes: wait)
            LauncherHUD.show("Leaving in \(wait) min \u{00B7} press to lock now, hold to stay", symbol: "clock.fill")
        }
        return true
    }

    /// True when the key may act; otherwise says why in a small bubble (quietly nothing while Away).
    private static func ready() -> Bool {
        if !TapIn.shared.isOn {
            LauncherHUD.show("Tap In is off, so there's nothing to lock", symbol: "lock.slash")
            return false
        }
        if TapIn.shared.state == .away { return false }   // Already locked: do nothing at all.
        if !isOn {
            LauncherHUD.show("The Stream Deck's Leave key is off \u{00B7} Tap In screen, Status", symbol: "lock.slash")
            return false
        }
        return true
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the Stream Deck's Goodnight key.
struct StreamDeckLeaveSettings: View {
    @AppStorage(StreamDeckLeave.key) private var isOn = false
    @AppStorage(StreamDeckLeave.minutesKey) private var minutes = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Leave\u{201D} key on the Stream Deck", isOn: $isOn)
                .toggleStyle(.switch)
                .help("A Leave key beside Goodnight: press it to lock the Mac straight away, like Leave in the menu bar; hold it to leave in a few minutes.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Picker("Hold it to leave in", selection: $minutes) {
                            ForEach(StreamDeckLeave.choices, id: \.self) { minutes in
                                Text("\(minutes) min").tag(minutes)
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                        Button("Show the plugin in Finder") { showPlugin() }
                            .controlSize(.small)
                            .disabled(StreamDeckGoodnight.pluginURL == nil)
                            .help("Double-click HeyJoey.streamDeckPlugin to install version 1.4, which has the Leave key")
                    }
                    Text("Install the Hey Joey plugin again (version 1.4), then drag \u{201C}Leave\u{201D} from the Life Dashboard group in Stream Deck onto a key beside Goodnight. Press it to lock now; hold it to leave in \(minutes) min (the key shows the time left, a press then locks at once, and holding it again stays). It can only lock, never unlock, and does nothing while you're Away.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = UserDefaults.standard.object(forKey: StreamDeckLeave.lastKey) as? Date {
                        Text("Last pressed \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private func showPlugin() {
        if let url = StreamDeckGoodnight.pluginURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
