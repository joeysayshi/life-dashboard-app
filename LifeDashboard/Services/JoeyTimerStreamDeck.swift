import SwiftUI
import AppKit

// MARK: - The usual timer on the Stream Deck (13 Dec daily feature)

/// A "Usual timer" key in the Hey Joey Stream Deck plugin (1.9.0, Tools/HeyJoeyStreamDeck):
/// - When a saved timer is usually started around now, the key lights up in timer orange with its
///   name and length under the stopwatch ("Pasta" / "12m"). One press starts it, the same as the
///   chips, the menu bar icon's and the Dock icon's "Start the usual".
/// - Holding the key for half a second is "Not today", the same as the chips' "No ring today", so
///   that timer isn't offered again until tomorrow (on the key, the chips, the menu bar icon or the Dock).
/// - While one of Joey's timers runs, the key shows the one ending soonest with its time left
///   ("Pasta" / "9:58") on a stopwatch with a filled face (switch "countdown", on).
///   Pressing it then just shows that timer at the top of the screen.
/// - Otherwise the key is blank and grey: nothing usual around now, the switch is off, or you're Away.
///
/// "Usual" is the same rule as everywhere else (TapIn/WelcomeAskTimer.swift): started on at least
/// two days in the last four weeks within 45 minutes of now, not running and not started in the
/// last three hours.
///
/// Stream Deck ignores lifedashboard:// links, so the key goes through Hey Joey's this-Mac-only
/// status listener (Services/HeyJoeyStatus.swift): GET 127.0.0.1:47831/timer says what to show,
/// POST /timer/press and POST /timer/hold press it. Only Stream Deck's own page gets the real
/// answer; a web page always sees {"state":"off"}, so it can't read a timer's name.
///
/// Needs "Remember named timers" on. Mac-only settings in UserDefaults: streamDeck.usualTimer (off),
/// streamDeck.usualTimer.countdown (on), streamDeck.usualTimer.last (when it last started one).
/// Uses only the start times already kept on this Mac; nothing goes online and Tap In isn't touched.
@MainActor
enum JoeyTimerStreamDeck {
    nonisolated static let key = "streamDeck.usualTimer"
    nonisolated static let countdownKey = "streamDeck.usualTimer.countdown"
    nonisolated static let lastKey = "streamDeck.usualTimer.last"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    static var showsCountdown: Bool { UserDefaults.standard.object(forKey: countdownKey) as? Bool ?? true }

    /// The saved timer to offer now, or nil. Names closed with "Not today" are left out.
    static func usual(now: Date = Date()) -> WelcomeAskTimer.Starter? {
        guard isOn, JoeyTimers.isOn else { return nil }
        return WelcomeAskTimer.usual(now: now, skip: JoeyTimerChips.usualClosedToday)
    }

    /// The running timer ending soonest, when the countdown is on.
    static func running(now: Date = Date()) -> JoeyTimers.Item? {
        guard isOn, showsCountdown else { return nil }
        return JoeyTimers.shared.items.filter { $0.ends > now }.min { $0.ends < $1.ends }
    }

    /// A name short enough for a key: "Pasta", "Laundr…" for "laundry timer".
    static func keyName(_ text: String) -> String {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(" timer") { name = String(name.dropLast(6)) }
        if name.isEmpty { return "Timer" }
        name = name.prefix(1).uppercased() + name.dropFirst()
        return name.count > 7 ? String(name.prefix(6)) + "\u{2026}" : name
    }

    /// "12m", "1h 30m" or "45s" for the key's second line.
    static func keyLength(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let hours = total / 3600, minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }

    /// What the key shows: state "ready" (usual timer, lit), "running" (countdown), or, blank and
    /// grey, "idle" (nothing usual now), "off" (switch off or saved timers off) or "away".
    static func answer(did: Bool = false) -> String {
        var state = "idle"
        var title = ""
        if TapIn.shared.state == .away {
            state = "away"
        } else if !isOn || !JoeyTimerPresets.isOn {
            state = "off"
        } else if let item = running() {
            state = "running"
            title = keyName(item.label) + "\n" + JoeyTimers.clock(JoeyTimers.left(item))
        } else if let starter = usual() {
            state = "ready"
            title = keyName(starter.preset.name) + "\n" + keyLength(starter.preset.seconds)
        }
        let body: [String: Any] = ["state": state, "title": title, "did": did]
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"state\":\"off\",\"title\":\"\",\"did\":false}"
        }
        return text
    }

    /// A quick press: starts the usual timer, or shows the running one. Returns true when it did something.
    @discardableResult
    static func press() -> Bool {
        if TapIn.shared.state == .away { return false }   // While Away the key does nothing at all.
        guard isOn else {
            LauncherHUD.show("The Stream Deck's usual timer key is off \u{00B7} Settings, General", symbol: "timer")
            return false
        }
        guard JoeyTimerPresets.isOn else {
            LauncherHUD.show("Switch on \u{201C}Remember named timers\u{201D} in Settings, Joey", symbol: "timer")
            return false
        }
        if let item = running() {
            LauncherHUD.show("\(JoeyTimers.title(item)) \u{00B7} \(JoeyTimers.clock(JoeyTimers.left(item))) left\(item.paused == nil ? "" : " \u{00B7} paused")", symbol: "timer")
            return true
        }
        guard let starter = usual() else {
            LauncherHUD.show("No timer is usual around now", symbol: "timer")
            return false
        }
        UserDefaults.standard.set(Date(), forKey: lastKey)
        JoeyTimerChips.start(starter.preset)
        return true
    }

    /// A long press: "Not today" for the usual timer. Returns true when it hid one.
    @discardableResult
    static func hold() -> Bool {
        guard TapIn.shared.state != .away, let starter = usual() else { return false }
        JoeyTimerChips.noRingToday(starter.preset)
        LauncherHUD.show("\(JoeyTimerChips.shortName(starter.preset)) won't be offered again today", symbol: "moon.zzz")
        return true
    }
}

// MARK: - Settings

/// In Settings, General, "Menu bar panel", under the Dock icon's right-click switch.
struct JoeyTimerStreamDeckSettings: View {
    @AppStorage(JoeyTimerStreamDeck.key) private var isOn = false
    @AppStorage(JoeyTimerStreamDeck.countdownKey) private var countdown = true
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false

    var body: some View {
        Toggle("A Stream Deck key that starts the usual timer (\u{201C}Pasta 12m\u{201D}, blank when nothing is usual)", isOn: $isOn)
            .help("A Usual timer key in the Hey Joey Stream Deck plugin. It lights up with the saved timer you usually start around now (on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of this time); press to start it, hold for \u{201C}Not today\u{201D}. Otherwise it stays blank.")
        if isOn {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Show a running timer's time left on the key", isOn: $countdown)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                HStack(spacing: 10) {
                    Button("Show the plugin in Finder") { showPlugin() }
                        .controlSize(.small)
                        .disabled(StreamDeckGoodnight.pluginURL == nil)
                        .help("Double-click HeyJoey.streamDeckPlugin to install version 1.9, which has the Usual timer key")
                    Button("Try it") { JoeyTimerStreamDeck.press() }
                        .controlSize(.small)
                        .help("Does what pressing the key would do right now")
                }
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let last = UserDefaults.standard.object(forKey: JoeyTimerStreamDeck.lastKey) as? Date {
                    Text("Last started from the key \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 20)
        }
    }

    private func showPlugin() {
        if let url = StreamDeckGoodnight.pluginURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private var note: String {
        var parts = ["Install the Hey Joey plugin again (version 1.9), then drag \u{201C}Usual timer\u{201D} from the Life Dashboard group in Stream Deck onto a key. Press it to start the timer, hold it for \u{201C}Not today\u{201D}."]
        if !presetsOn {
            parts.append("Needs \u{201C}Remember named timers\u{201D} in Settings, Joey, under \u{201C}Joey can set timers\u{201D}.")
        }
        parts.append("It stays blank while you're Away.")
        return parts.joined(separator: " ")
    }
}
