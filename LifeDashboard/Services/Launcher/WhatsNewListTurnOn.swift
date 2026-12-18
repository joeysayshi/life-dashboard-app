import SwiftUI
import AppKit

// MARK: - "Turn It On" in the welcome's and menu bar's "What's new" lists

/// The same "Turn It On" as ⌘K's What's New (Services/Launcher/WhatsNewTurnOn.swift), as a small
/// button beside each feature in the welcome screen's "What's new" popover
/// (TapIn/WelcomeNewFeatures.swift) and the menu bar panel's "What's new" list
/// (Services/MenuBarNewFeatures.swift), so a new feature that starts switched off can be tried straight
/// from there (daily feature, 12 Dec).
///
/// It uses the very same careful list of switches as the ⌘K version: only plain on/off switches the log
/// says start off and that really are in the app's code, and never anything to do with Tap In's lock and
/// checks, the phone, cameras, alerts, or anything that goes online or sends something. Once a feature is
/// on, its row says "On" with a "Turn off" link. In the menu bar panel, "Go there" opens the screen it
/// lives on, when the row knows it. The welcome doesn't jump anywhere, so it never pulls you off the
/// welcome screen.
///
/// Reads FEATURES-LOG.md and the app's .swift files off the main thread, only when the log has changed
/// (the scan is shared with the ⌘K version). Sends nothing anywhere.
///
/// Off at first. One Mac-only switch for both lists, UserDefaults whatsNew.listTurnOn: the checkbox sits
/// under "New features added while you were out" on the Tap In screen ("Customise the welcome screen",
/// "Under the greeting") and under the menu bar's new-features line in Settings, General, "Menu bar panel".
enum WhatsNewListTurnOn {
    static let key = "whatsNew.listTurnOn"
}

/// The button beside one feature in a "What's new" list. Shows nothing unless the switch above is on and
/// the feature's log entry names a safe switch the app has.
struct WhatsNewListTurnOnButton: View {
    let entry: WelcomeNewFeatures.Entry
    /// The menu bar panel offers "Go there" once it's on; the welcome doesn't.
    var offersGoThere = false

    @AppStorage(WhatsNewListTurnOn.key) private var isOn = false
    @ObservedObject private var turnOn = WhatsNewTurnOn.shared
    /// What this row last set, so it updates at once (UserDefaults alone doesn't redraw the row).
    @State private var setTo: Bool?
    /// The feature reads its switch at launch, so it shows after the next restart.
    @State private var needsRestart = false

    var body: some View {
        if isOn, let key = turnOn.listSwitchKey(for: entry) {
            let on = setTo ?? WhatsNewTurnOn.isSwitchedOn(key)
            HStack(spacing: 8) {
                if on {
                    Label(needsRestart ? "On \u{00B7} shows after Life Dashboard next restarts" : "On",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                    Button("Turn off") { set(key, on: false) }
                        .buttonStyle(.link)
                        .help("Switches this feature off again.")
                    if offersGoThere, let place = WhatsNewPalette.destination(for: entry.place) {
                        Button("Go there") { WhatsNewPalette.go(to: place) }
                            .buttonStyle(.link)
                            .help("Opens \(place.label), where this feature lives.")
                    }
                } else {
                    Button {
                        set(key, on: true)
                    } label: {
                        Label("Turn It On", systemImage: "power")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("This feature starts switched off. Turns it on, the same as ticking its checkbox.")
                }
            }
            .font(.caption)
            .padding(.top, 2)
        }
    }

    private func set(_ key: String, on: Bool) {
        let live = WhatsNewTurnOn.apply(key, on: on)
        needsRestart = on && !live && !Self.readsAsItGoes(key)
        withAnimation(.easeOut(duration: 0.15)) { setTo = on }
    }

    /// Switches the welcome and these lists read straight from UserDefaults as they draw, so they
    /// change at once without a restart.
    private static func readsAsItGoes(_ key: String) -> Bool {
        key.lowercased().hasPrefix("welcome.") || key.lowercased().hasPrefix("tapin.welcome.")
            || key == WhatsNewListTurnOn.key
    }
}

// MARK: - Settings

/// The checkbox, under "New features added while you were out" on the Tap In screen and under the menu
/// bar's new-features line in Settings, General. Shown only while the line it belongs to is on.
struct WhatsNewListTurnOnSettings: View {
    /// The checkbox of the line this sits under (WelcomeNewFeatures.key or MenuBarNewFeatures.key).
    let parentKey: String
    /// The Tap In screen's checkboxes have icons; Settings' don't.
    var withIcon = false

    @AppStorage(WhatsNewListTurnOn.key) private var isOn = false
    @AppStorage private var parentOn: Bool

    init(parentKey: String, withIcon: Bool = false) {
        self.parentKey = parentKey
        self.withIcon = withIcon
        _parentOn = AppStorage(wrappedValue: false, parentKey)
    }

    private let title = "A \u{201C}Turn It On\u{201D} button in \u{201C}What's new\u{201D} beside features that start switched off"

    var body: some View {
        if parentOn {
            Group {
                if withIcon {
                    Toggle(isOn: $isOn) { Label(title, systemImage: "power") }
                } else {
                    Toggle(title, isOn: $isOn)
                }
            }
            .help("When a feature's entry in FEATURES-LOG.md names its own on/off switch, \u{201C}What's new\u{201D} shows \u{201C}Turn It On\u{201D} beside it (or \u{201C}On\u{201D} with \u{201C}Turn off\u{201D}). One switch for the welcome's and the menu bar's lists. Never offered for Tap In's lock and checks, the phone, cameras, alerts, or anything that goes online.")
            .padding(.leading, 20)
            .onChange(of: isOn) { _, on in
                if on { WhatsNewTurnOn.shared.refresh(force: true) }
            }
        }
    }
}
