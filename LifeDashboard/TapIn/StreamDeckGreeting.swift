import SwiftUI
import AppKit

// MARK: - "Hear the greeting again" from the Stream Deck

/// "Hear the greeting again" key on the Stream Deck (daily feature, 5 Dec, fifth; the top idea on
/// the list). A fifth key in the Hey Joey Stream Deck plugin (1.6.0, Tools/HeyJoeyStreamDeck),
/// meant to sit beside the Away light:
/// - For the 30 minutes after Joey's Spoken greeting says hello when you tap in, the key lights up
///   (a cyan speaker) with the minutes left under it ("25m").
/// - Pressing it has Joey say the whole greeting once more, word for word, the same as the welcome
///   screen's button, the menu bar panel's line and "Hey Joey, say that again". While he talks it
///   shows a moving waveform, and a press stops him.
/// - Grey the rest of the time: switched off, Away, no greeting this time, it's been more than
///   30 minutes, or he's still saying the greeting itself. A grey press does nothing.
///
/// Stream Deck ignores lifedashboard:// links, so the key goes through Hey Joey's this-Mac-only
/// status listener (Services/HeyJoeyStatus.swift): GET 127.0.0.1:47831/greeting says how the key
/// should look, POST /greeting/press presses it. Both answer only {"state":…,"left":…,"did":…},
/// never the words. The press has the same web-page (Origin) guard as the other keys, and a web
/// page asking GET /greeting just gets "off", so it can't tell whether you're home.
///
/// Read only as far as Tap In goes: the lock, the password, the face check, the tokens, the alerts
/// and the phone check are untouched. It never talks while Away, and leaving while it talks stops
/// it straight away (WelcomeGreetingReplay already does that). The words stay in memory only.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.streamDeck.greeting (off),
/// tapIn.streamDeck.greeting.last (when it was last pressed).
///
/// "Greeting" key shows who was seen (daily feature, 5 Dec, sixth; the top idea on the list). When
/// the greeting said "Someone was seen…", the lit key gets a small orange dot in its corner (plugin
/// 1.7.0), and holding the key for half a second opens Visitor history on the "Not checked" filter,
/// the same place as the menu bar panel's "3 photos to check" line. With the "Not me" labels on,
/// the dot goes once every one of those photos has an answer. The answer only carries a number
/// ("seen":2), never the photos, and a web page still just gets "off". The hold does nothing while
/// Away, so it can never bring a window up over the lock. Off at first:
/// tapIn.streamDeck.greeting.seen (off), tapIn.streamDeck.greeting.seenLast (when it last opened).
@MainActor
enum StreamDeckGreeting {
    nonisolated static let key = "tapIn.streamDeck.greeting"
    nonisolated static let lastKey = "tapIn.streamDeck.greeting.last"
    nonisolated static let seenKey = "tapIn.streamDeck.greeting.seen"
    nonisolated static let seenLastKey = "tapIn.streamDeck.greeting.seenLast"

    nonisolated static var showSeen: Bool { UserDefaults.standard.object(forKey: seenKey) as? Bool ?? false }

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// What the key should show: "ready" (lit speaker), "playing" (waveform, a press stops him),
    /// or, grey, "off" (switch off), "away", "talking" (the greeting itself is still being said)
    /// or "idle" (no greeting to repeat right now).
    static var state: String {
        if TapIn.shared.state == .away { return "away" }
        if !isOn || TapIn.shared.state != .home { return "off" }
        let replay = WelcomeGreetingReplay.shared
        if replay.isReplaying { return "playing" }
        guard replay.isCurrent() else { return "idle" }
        if SpokenGreeting.shared.isGreeting { return "talking" }
        return "ready"
    }

    /// Seconds until the key goes grey again (0 when it isn't lit).
    static var secondsLeft: Int {
        guard state == "ready" || state == "playing",
              let saidAt = WelcomeGreetingReplay.shared.saidAt else { return 0 }
        return max(0, Int(MenuBarGreetingReplay.keepFor - Date().timeIntervalSince(saidAt)))
    }

    /// What pressing the key does. Returns true when it started or stopped the greeting.
    @discardableResult
    static func press() -> Bool {
        switch state {
        case "playing":
            WelcomeGreetingReplay.shared.stop()
            return true
        case "ready":
            UserDefaults.standard.set(Date(), forKey: lastKey)
            // Waits a few seconds for anything else Joey is saying, then says the greeting.
            MenuBarGreetingReplay.play()
            return true
        case "off":
            if TapIn.shared.state == .home {
                LauncherHUD.show("The Stream Deck's greeting key is off \u{00B7} Tap In screen, Status", symbol: "speaker.slash")
            }
            return false
        default:
            return false   // Away, mid-greeting or nothing to repeat: quietly nothing.
        }
    }

    /// How many photos the greeting mentioned that still want a look: the orange dot's number.
    /// 0 (no dot) when the switch is off, the key isn't lit, or nobody was seen. With the "Not me"
    /// labels on, only photos without an answer yet count, so the dot goes once they're all checked.
    static var seenCount: Int {
        guard isOn, showSeen, state == "ready" || state == "playing" else { return 0 }
        let seen = WelcomeGreetingReplay.shared.seenInGreeting
        guard VisitorNotMe.isOn else { return seen.count }
        let answers = SeenPhotoAnswers.shared
        return seen.filter { answers.answer(for: $0) == .unanswered }.count
    }

    /// What holding the key does: Visitor history on "Not checked" while the dot shows.
    /// Returns true when it opened the Tap In screen.
    @discardableResult
    static func hold() -> Bool {
        // Never a window over the lock.
        guard TapIn.shared.state == .home, isOn else { return false }
        guard showSeen else {
            LauncherHUD.show("Holding the greeting key is off \u{00B7} Tap In screen, Status", symbol: "questionmark.circle")
            return false
        }
        guard seenCount > 0 else {
            LauncherHUD.show("Nothing to check from the greeting", symbol: "checkmark.circle.fill")
            return false
        }
        UserDefaults.standard.set(Date(), forKey: seenLastKey)
        // With the "Not me" labels, straight to the "Not checked" filter (the menu bar panel's
        // route); without them, the Tap In screen, where "Seen while you were away" has the photos.
        if VisitorNotMe.isOn, VisitorUnchecked.count(TapIn.shared.sightings) > 0 {
            MenuBarUnchecked.shared.openRequested = true
        }
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
        return true
    }

    /// The small JSON answer for GET /greeting, POST /greeting/press and /greeting/hold. Numbers only.
    static func answer(did: Bool) -> String {
        "{\"state\":\"\(state)\",\"left\":\(secondsLeft),\"seen\":\(seenCount),\"did\":\(did)}"
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the Stream Deck's Away light.
struct StreamDeckGreetingSettings: View {
    @AppStorage(StreamDeckGreeting.key) private var isOn = false
    @AppStorage(StreamDeckGreeting.seenKey) private var showSeen = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @ObservedObject private var greeting = SpokenGreeting.shared
    @ObservedObject private var replay = WelcomeGreetingReplay.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Hear the greeting again\u{201D} key on the Stream Deck", isOn: $isOn)
                .toggleStyle(.switch)
                .help("A key that lights up for 30 minutes after Joey says hello when you tap in. Press it and he says the whole greeting once more; press again to stop him.")
                .onChange(of: isOn) { _, on in
                    if !on, !WelcomeGreetingReplay.keepsWords { WelcomeGreetingReplay.shared.stop() }
                }
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Button("Show the plugin in Finder") { showPlugin() }
                            .controlSize(.small)
                            .disabled(StreamDeckGoodnight.pluginURL == nil)
                            .help("Double-click HeyJoey.streamDeckPlugin to install version 1.7, which has the greeting key and its orange dot")
                        Button(replay.isReplaying ? "Stop" : "Try it") { StreamDeckGreeting.press() }
                            .controlSize(.small)
                            .disabled(!replay.isReplaying && !replay.isCurrent())
                            .help("Does what pressing the key would do right now")
                    }
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Orange dot when someone was seen, hold for the photos", isOn: $showSeen)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("When the greeting says someone was seen while you were out, the lit key shows a small orange dot. Hold the key to open Visitor history on Not checked.")
                    if showSeen {
                        Text(seenNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let last = UserDefaults.standard.object(forKey: StreamDeckGreeting.lastKey) as? Date {
                        Text("Last pressed \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private var seenNote: String {
        var parts = ["When Joey's greeting says \u{201C}Someone was seen\u{201D}, the lit key gets a small orange dot. Hold it for half a second to open Visitor history on Not checked; a quick press still says the greeting again."]
        if notMeOn {
            parts.append("The dot goes once every one of those photos has an answer.")
        } else {
            parts.append("Turn on \u{201C}Not me\u{201D} labels in Visitor history so the dot goes once they're checked, and the hold opens straight on Not checked.")
        }
        if !greeting.awaySummary {
            parts.append("Needs \u{201C}People seen and events missed\u{201D} in the Spoken greeting panel.")
        }
        return parts.joined(separator: " ")
    }

    private var note: String {
        var parts = ["Install the Hey Joey plugin again (version 1.7), then drag \u{201C}Greeting\u{201D} from the Life Dashboard group in Stream Deck onto a key beside Away. It lights up for 30 minutes after Joey says hello, with the minutes left under it; press it to hear the whole greeting again, and again to stop him. Grey the rest of the time, and never while Away."]
        if !greeting.isOn {
            parts.append("Needs Joey's Spoken greeting: turn it on in the Spoken greeting panel on this screen.")
        }
        return parts.joined(separator: " ")
    }

    private func showPlugin() {
        if let url = StreamDeckGoodnight.pluginURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
