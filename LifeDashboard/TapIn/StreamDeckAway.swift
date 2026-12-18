import SwiftUI
import AppKit

// MARK: - "Away" on the Stream Deck

/// "Away" on the Stream Deck (daily feature, 30 Nov): a fourth key in the Hey Joey Stream Deck
/// plugin (1.5.0, Tools/HeyJoeyStreamDeck), beside Leave, that only shows how things are while
/// you're out, so a glance at the desk says the Mac is locked and the camera watching:
/// - a blue padlock with an eye: Away, locked, and the camera is watching;
/// - a blue padlock on its own: Away and locked, but "Watch while away" is off;
/// - a red padlock with "!": someone was seen while you were out (turn this off if you'd rather not);
/// - a dim grey padlock: you're home, or the switch or Tap In is off.
/// Under the padlock the key can show how long you've been out ("12m", "1h 05m").
///
/// It is read-only. Pressing it does nothing on the Mac (the key just flashes a tick while Away),
/// there is no press route at all, and it can never unlock anything: unlocking stays with the tag,
/// your face and the password, exactly as before.
///
/// Stream Deck ignores lifedashboard:// links, so the key asks Hey Joey's this-Mac-only status
/// listener (Services/HeyJoeyStatus.swift): GET 127.0.0.1:47831/away answers only
/// {"state":…,"for":…,"seen":…} (seconds away and how many people were seen since you left), no
/// words, names or photos. A web page in a browser gets {"state":"off"} only (the same Origin guard
/// as the Hey Joey key's press), so a site can't learn whether you're home.
///
/// Off at first; while it's off the key stays dim. Mac-only settings in UserDefaults:
/// tapIn.streamDeck.away (off), tapIn.streamDeck.away.seen (on: red when someone was seen),
/// tapIn.streamDeck.away.time (on: how long you've been out under the padlock).
/// Nothing is stored or sent anywhere else.
@MainActor
enum StreamDeckAway {
    nonisolated static let key = "tapIn.streamDeck.away"
    nonisolated static let seenKey = "tapIn.streamDeck.away.seen"
    nonisolated static let timeKey = "tapIn.streamDeck.away.time"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var showSeen: Bool { UserDefaults.standard.object(forKey: seenKey) as? Bool ?? true }
    static var showTime: Bool { UserDefaults.standard.object(forKey: timeKey) as? Bool ?? true }

    /// What the key should show: "away" (locked, camera watching), "locked" (locked, camera off),
    /// "seen" (someone was seen since you left) or, dimmed, "home" or "off".
    static var state: String {
        if !isOn || !TapIn.shared.isOn { return "off" }
        if TapIn.shared.state != .away { return "home" }
        if showSeen && seenCount > 0 { return "seen" }
        return TapIn.shared.watchWhileAway ? "away" : "locked"
    }

    /// Seconds since you left (0 at home, or when the time is switched off).
    static var secondsAway: Int {
        guard showTime, isOn, TapIn.shared.isOn, TapIn.shared.state == .away,
              let left = TapIn.shared.leftAt else { return 0 }
        return max(0, Int(Date().timeIntervalSince(left)))
    }

    /// How many people the camera saw since you left (0 at home, or when that's switched off).
    static var seenCount: Int {
        guard showSeen, isOn, TapIn.shared.isOn, TapIn.shared.state == .away,
              let left = TapIn.shared.leftAt else { return 0 }
        return TapIn.shared.sightings.filter { $0.date >= left }.count
    }

    /// The small JSON answer for GET /away. Numbers and one word only.
    static var answer: String {
        "{\"state\":\"\(state)\",\"for\":\(secondsAway),\"seen\":\(seenCount)}"
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the Stream Deck's Leave key.
struct StreamDeckAwaySettings: View {
    @AppStorage(StreamDeckAway.key) private var isOn = false
    @AppStorage(StreamDeckAway.seenKey) private var showSeen = true
    @AppStorage(StreamDeckAway.timeKey) private var showTime = true
    @AppStorage(WelcomeSeenPhotos.key) private var seenPhotos = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Away\u{201D} light on the Stream Deck", isOn: $isOn)
                .toggleStyle(.switch)
                .help("A key that lights up while you're Away, so a glance shows the Mac is locked and the camera watching. It only shows; it never unlocks.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Turn red if someone was seen while I was out", isOn: $showSeen)
                        .toggleStyle(.checkbox)
                    // The same switch as on "Customise the welcome screen" (TapIn/WelcomeSeenPhotos.swift).
                    Toggle("When it's red, show who was seen first thing when I tap in", isOn: $seenPhotos)
                        .toggleStyle(.checkbox)
                        .help("The welcome screen shows their photos right under the greeting. Click one to see it bigger.")
                    Toggle("Show how long I've been out", isOn: $showTime)
                        .toggleStyle(.checkbox)
                    Button("Show the plugin in Finder") { showPlugin() }
                        .controlSize(.small)
                        .disabled(StreamDeckGoodnight.pluginURL == nil)
                        .help("Double-click HeyJoey.streamDeckPlugin to install version 1.5, which has the Away key")
                    Text("Install the Hey Joey plugin again (version 1.5), then drag \u{201C}Away\u{201D} from the Life Dashboard group in Stream Deck onto a key beside Leave. Blue with an eye: locked and the camera watching. Blue on its own: locked, camera off. Red: someone was seen. Grey: you're home. Pressing it does nothing, and it can never unlock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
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
