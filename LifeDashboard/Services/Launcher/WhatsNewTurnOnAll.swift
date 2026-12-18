import SwiftUI
import AppKit

// MARK: - "Turn On All" in ⌘K's What's New

/// "Turn On All" at the top of the ⌘K box's "What's New" list (daily feature, 12 Dec; builds on
/// Services/Launcher/WhatsNewTurnOn.swift). When several of the features in the list start switched
/// off and have a switch "Turn It On" can find, one row at the top, "Turn On All", switches every one
/// of them on at once, so you can try a whole morning's worth of new features without going row by row.
///
/// Which ones: the features under "Since you left" (or, when nothing is new, the ones under "Earlier"),
/// narrowed by whatever you've typed in the list, and only those still off. The row says how many and
/// names the first few. It only shows when there are at least two, since one is just "Turn It On".
///
/// It uses exactly the same careful list as "Turn It On": only plain on/off switches the log says start
/// off and that really are in the app's code, and never anything to do with Tap In's lock and checks,
/// the phone, cameras, alerts, or anything that goes online or sends something. It doesn't go to any
/// screen afterwards; it shows one message saying how many were turned on. Each can be switched off
/// again with ⌘K on its own row ("Turn It Off").
///
/// Needs "Turn It On" switched on (it shares its scan of the log). Sends nothing anywhere.
/// Off at first: UserDefaults palette.whatsNew.turnOnAll (Settings, Search, "Updates from the search
/// box", under the "Turn It On" checkbox).
enum WhatsNewTurnOnAll {
    static let key = "palette.whatsNew.turnOnAll"
    /// "Several": the row only shows when at least this many features are still off.
    static let fewest = 2

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// The row for the top of the list, or nil while switched off or fewer than two are still off.
    /// `sinceYouLeft` only changes the wording.
    @MainActor
    static func row(for entries: [WelcomeNewFeatures.Entry], sinceYouLeft: Bool) -> PaletteCommand? {
        guard isOn else { return nil }
        let turnOn = WhatsNewTurnOn.shared
        var keys: [String] = []
        var names: [String] = []
        for entry in entries {
            // switchKey is nil unless "Turn It On" is on and the entry names a safe switch the app has.
            guard let key = turnOn.switchKey(for: entry), key != Self.key,
                  !WhatsNewTurnOn.isSwitchedOn(key), !keys.contains(key) else { continue }
            keys.append(key)
            names.append(WelcomeNewFeatures.clip(entry.headline, to: 36))
        }
        guard keys.count >= fewest else { return nil }

        let count = keys.count
        let which = sinceYouLeft ? "new since you left" : "in this list"
        let shownNames = names.prefix(2).joined(separator: ", ")
        let more = count > 2 ? " and \(count - 2) more" : ""
        return PaletteCommand(id: "whatsNew.turnOnAll", title: "Turn On All \(count)",
                              subtitle: "\(count) features \(which) start switched off: \(shownNames)\(more)",
                              symbol: "power", group: "Turn On All",
                              keywords: "turn on all switch enable every new",
                              accessory: "\(count) off", verb: "Turn Them On", remember: false) {
            var allLive = true
            for key in keys where !WhatsNewTurnOn.isSwitchedOn(key) {
                if !WhatsNewTurnOn.apply(key, on: true) { allLive = false }
            }
            let what = "Turned on \(count) features"
            LauncherHUD.show(allLive ? what
                                     : what + ". Any not showing yet will after Life Dashboard next restarts",
                             symbol: "power.circle.fill")
        }
    }
}

// MARK: - Settings

/// The checkbox, under "Turn It On" in Settings, Search, "Updates from the search box".
struct WhatsNewTurnOnAllSettings: View {
    @AppStorage(WhatsNewTurnOnAll.key) private var isOn = false

    var body: some View {
        Toggle("A \u{201C}Turn On All\u{201D} row at the top when several new features start switched off", isOn: $isOn)
            .help("When two or more features under \u{201C}Since you left\u{201D} start switched off, a row at the top of \u{201C}What's New\u{201D} turns them all on at once. Uses the same careful list as \u{201C}Turn It On\u{201D}: never Tap In's lock and checks, the phone, cameras, alerts, or anything that goes online.")
            .padding(.leading, 20)
    }
}
