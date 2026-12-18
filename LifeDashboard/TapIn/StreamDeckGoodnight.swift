import SwiftUI
import AppKit

// MARK: - "Goodnight" from the Stream Deck

/// "Goodnight" from the Stream Deck (daily feature, 30 Nov): a second key in the Hey Joey Stream Deck
/// plugin (1.3.0, Tools/HeyJoeyStreamDeck) that does exactly what the menu bar panel's moon does
/// (TapIn/MenuBarGoodnight.swift), which is the same as saying "Hey Joey, goodnight":
/// - if "Away at bedtime" and its "goodnight starts the countdown" switch are on and it's bedtime,
///   tonight's usual "Leave in…" countdown starts straight away;
/// - the Hey Joey banner shows "Goodnight" with tomorrow's first event and what's due.
/// A small bubble then says what happened ("Goodnight · locking at 11:42 pm").
///
/// Stream Deck ignores lifedashboard:// links, so the key goes through Hey Joey's this-Mac-only
/// status listener (Services/HeyJoeyStatus.swift): GET 127.0.0.1:47831/goodnight says whether the
/// key should light up, POST /goodnight/press presses it. Both answer only {"state":…,"did":…},
/// no words or data, and the press has the same web-page guard as the Hey Joey key's.
///
/// It can only ever start the lock (the same way as the tag), never unlocks anything, and does
/// nothing while Tap In is Away. Off at first; while it's off the key stays dim and does nothing.
/// Mac-only settings in UserDefaults: tapIn.streamDeck.goodnight (off),
/// tapIn.streamDeck.goodnight.from (21; 0 = any time), tapIn.streamDeck.goodnight.last (when it last ran).
/// Nothing is stored or sent anywhere else.
@MainActor
enum StreamDeckGoodnight {
    nonisolated static let key = "tapIn.streamDeck.goodnight"
    nonisolated static let hourKey = "tapIn.streamDeck.goodnight.from"
    nonisolated static let lastKey = "tapIn.streamDeck.goodnight.last"

    /// Where the plugin package lives in the project folder.
    static let pluginPath = "Tools/HeyJoeyStreamDeck/HeyJoey.streamDeckPlugin"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 21 }

    /// From the chosen hour until 4 am (after midnight still counts as tonight, like the moon).
    /// "Any time" (0) always counts.
    static func isEvening(_ now: Date = Date()) -> Bool {
        let from = fromHour
        guard from > 0 else { return true }
        let hour = Day.calendar.component(.hour, from: now)
        return hour >= from || hour < 4
    }

    /// True when goodnight would do something: the banner is on, or bedtime can lock.
    private static var wouldDoSomething: Bool {
        HeyJoeyHUD.isOn || (BedtimeGoodnight.isOn && BedtimeAway.shared.isOn)
    }

    /// What the key should show: "ready" (lit moon) or, dimmed, "off" (switch off), "away",
    /// "day" (too early in the evening) or "idle" (nothing for goodnight to do).
    static var state: String {
        if TapIn.shared.state == .away { return "away" }
        if !isOn { return "off" }
        if !isEvening() { return "day" }
        if !wouldDoSomething { return "idle" }
        return "ready"
    }

    /// What pressing the key does. Returns true when goodnight ran.
    @discardableResult
    static func press() -> Bool {
        switch state {
        case "away":
            return false   // While Away the key does nothing at all, quietly.
        case "off":
            LauncherHUD.show("The Stream Deck's Goodnight key is off \u{00B7} Tap In screen, Status", symbol: "moon.zzz")
            return false
        case "day":
            LauncherHUD.show("Goodnight works from \(MenuBarTomorrow.hourLabel(fromHour))", symbol: "moon.zzz")
            return false
        case "idle":
            LauncherHUD.show("Nothing to do: the Hey Joey banner and bedtime goodnight are both off", symbol: "moon.zzz")
            return false
        default:
            UserDefaults.standard.set(Date(), forKey: lastKey)
            MenuBarGoodnight.shared.goodnight()
            LauncherHUD.show(MenuBarGoodnight.shared.note ?? "Goodnight", symbol: "moon.stars.fill")
            return true
        }
    }

    /// The plugin package in the project folder, if it can be found.
    static var pluginURL: URL? {
        guard let folder = SelfUpdate.shared.folder else { return nil }
        let url = folder.appendingPathComponent(pluginPath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under "Goodnight" from Shortcuts and Siri.
struct StreamDeckGoodnightSettings: View {
    @AppStorage(StreamDeckGoodnight.key) private var isOn = false
    @AppStorage(StreamDeckGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Goodnight\u{201D} key on the Stream Deck", isOn: $isOn)
                .toggleStyle(.switch)
                .help("A Goodnight key next to the Hey Joey key: the same as \u{201C}Hey Joey, goodnight\u{201D} and the menu bar's moon. Tomorrow at the top of the screen, then tonight's bedtime countdown if that's on.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Picker("Works from", selection: $fromHour) {
                            Text("any time").tag(0)
                            ForEach(17...23, id: \.self) { hour in
                                Text(MenuBarTomorrow.hourLabel(hour)).tag(hour)
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                        Button("Show the plugin in Finder") { showPlugin() }
                            .controlSize(.small)
                            .disabled(StreamDeckGoodnight.pluginURL == nil)
                            .help("Double-click HeyJoey.streamDeckPlugin to install version 1.3, which has the Goodnight key")
                        Button("Try it") { StreamDeckGoodnight.press() }
                            .controlSize(.small)
                            .help("Does what pressing the key would do right now")
                    }
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = UserDefaults.standard.object(forKey: StreamDeckGoodnight.lastKey) as? Date {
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

    private var note: String {
        var parts: [String] = ["Install the Hey Joey plugin again (version 1.3), then drag \u{201C}Goodnight\u{201D} from the Life Dashboard group in Stream Deck onto a key next to Hey Joey. The moon lights up when pressing it would do something."]
        if hud {
            parts.append("Shows tomorrow in the Hey Joey banner, with your goodnight choices.")
        } else {
            parts.append("\u{201C}Show Joey on screen\u{201D} is off (Settings, Joey, Voice), so there's no banner.")
        }
        if bedtimeGoodnight {
            parts.append("Starts the bedtime countdown when it's bedtime; cancel it from the menu bar as usual.")
        } else {
            parts.append("To lock at bedtime too, switch on \u{201C}Hey Joey, goodnight\u{201D} starts the countdown in the \u{201C}Away at bedtime\u{201D} panel.")
        }
        parts.append("It can only lock, never unlock, and does nothing while you're Away.")
        return parts.joined(separator: " ")
    }
}
