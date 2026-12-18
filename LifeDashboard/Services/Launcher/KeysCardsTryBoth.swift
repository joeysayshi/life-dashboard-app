import SwiftUI
import AppKit

// MARK: - "Try them both" on the ⌘↩ checkbox's grey note

/// A small "Try them both" line at the end of the grey note under "⌘↩ on the Today and welcome rows"
/// in Settings, Search (daily feature, 12 Dec; the top idea on the list that this task can reach).
/// The two "Try it" buttons (Services/Launcher/KeysCardsTryIt.swift and KeysCardsWelcomeTryIt.swift)
/// only show once their own checkboxes are ticked, so they're easy to miss. This line puts two small
/// links right on the note, "Today" and "On the welcome", that do exactly what those buttons do,
/// without ticking anything first.
///
/// It only calls the same two "Try it"s: it switches nothing on, stores nothing beyond its own checkbox,
/// sends nothing anywhere, and follows their rules (nothing while Away; the welcome one only while home).
///
/// Off at first. Mac-only setting in UserDefaults: palette.keysCards.tryBoth (Settings, Search,
/// "Keys cards from the search box", under the second "Try it").
@MainActor
enum KeysCardsTryBoth {
    nonisolated static let key = "palette.keysCards.tryBoth"
}

/// The line itself, shown at the end of the ⌘↩ checkbox's grey note
/// (KeysCardsScreenActionSettings in Services/Launcher/KeysCardsScreenAction.swift).
/// Shows nothing unless its checkbox is on.
struct KeysCardsTryBothLine: View {
    @AppStorage(KeysCardsTryBoth.key) private var isOn = false
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        if isOn {
            HStack(spacing: 6) {
                Image(systemName: "keyboard")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Try them both:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Today") { KeysCardsTryIt.run() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .disabled(tapIn.state == .away)
                    .help("Opens the search box with \u{201C}Today\u{201D} typed. Then press \u{2318}\u{21A9}.")
                Text("\u{00B7}")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Button("On the welcome") { KeysCardsWelcomeTryIt.run() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .disabled(tapIn.state != .home)
                    .help("Shows the welcome and opens the search box over it with \u{201C}welcome\u{201D} typed. Then press \u{2318}\u{21A9}. Only while you're home.")
            }
            .padding(.leading, 20)
        }
    }
}

// MARK: - Settings

/// The checkbox, in Settings, Search, "Keys cards from the search box", right under the second
/// "Try it". Only shown while "⌘↩ on the Today and welcome rows" is on.
struct KeysCardsTryBothSettings: View {
    @AppStorage(KeysCardsScreenAction.key) private var screenAction = false
    @AppStorage(KeysCardsTryBoth.key) private var isOn = false

    var body: some View {
        if screenAction {
            Toggle("A \u{201C}Try them both\u{201D} line on the \u{2318}\u{21A9} note, without ticking the \u{201C}Try it\u{201D}s", isOn: $isOn)
                .help("Adds two small links, \u{201C}Today\u{201D} and \u{201C}On the welcome\u{201D}, to the grey note under the \u{2318}\u{21A9} checkbox. They do what the two \u{201C}Try it\u{201D} buttons do, even when those are switched off.")
                .padding(.leading, 20)
        }
    }
}
