import SwiftUI
import AppKit

// MARK: - "Try it" for ⌘↩ on "Show the welcome screen"

/// A second "Try it" in Settings, Search, "Keys cards from the search box" (daily feature, 12 Dec; the
/// top idea on the list that this task can reach). The first one (Services/Launcher/KeysCardsTryIt.swift)
/// opens the box with "Today" typed. This one brings up the welcome screen and floats the search box
/// over it with "welcome" typed, the same box the search-from-anywhere shortcut shows over the welcome,
/// so "Show the welcome screen" is right there with "Show Its Keys Card ⌘↩" along the bottom of the box
/// (Services/Launcher/KeysCardsScreenAction.swift). Pressing ⌘↩ there does the rest, the same as always.
///
/// It only shows the welcome and types a word into the box: it switches nothing on, stores nothing
/// beyond its own checkbox, sends nothing anywhere, and does nothing unless Tap In is home (never while
/// Away). The welcome goes away by itself after two minutes, as it always does.
///
/// Off at first. Mac-only setting in UserDefaults: palette.keysCards.tryItWelcome (Settings, Search,
/// "Keys cards from the search box", under the first "Try it").
@MainActor
enum KeysCardsWelcomeTryIt {
    nonisolated static let key = "palette.keysCards.tryItWelcome"

    /// The word typed into the box.
    static let word = "welcome"

    /// Waiting to be typed into the box the next time it opens, and when it was asked for.
    private static var pending: (text: String, at: Date)? = nil

    /// Called by the box as it opens (Views/CommandPalette.swift). Only fills it if this "Try it" was
    /// clicked in the last few seconds, so a later ⌘K always opens empty as before.
    static func takePending() -> String? {
        defer { pending = nil }
        guard let pending, Date().timeIntervalSince(pending.at) < 5 else { return nil }
        return pending.text
    }

    /// Shows the welcome screen, then floats the search box over it with "welcome" typed.
    static func run() {
        guard TapIn.shared.state == .home else { NSSound.beep(); return }
        let palette = CommandPalette.shared
        // If the box is already open (here or floating over another app), close it so it opens fresh.
        if palette.isShowing { palette.close() }
        WelcomeWindow.shared.show(awayFor: nil)
        // Let the welcome fade in and take the keys first, so the box sits on top of it.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard TapIn.shared.state == .home, WelcomeWindow.shared.isShowing, !palette.isShowing else { return }
            pending = (word, Date())
            GlobalSearch.shared.openFloating()
        }
    }
}

// MARK: - Settings

/// The checkbox and the second "Try it" button, in Settings, Search, "Keys cards from the search box",
/// right under the first "Try it". Only shown while "⌘↩ on the Today and welcome rows" is on.
struct KeysCardsWelcomeTryItSettings: View {
    @AppStorage(KeysCardsScreenAction.key) private var screenAction = false
    @AppStorage(KeysCardsWelcomeTryIt.key) private var isOn = false

    var body: some View {
        if screenAction {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("A second \u{201C}Try it\u{201D} that opens the box over the welcome with \u{201C}welcome\u{201D} typed", isOn: $isOn)
                    .help("One click shows the welcome screen and opens the search box over it with \u{201C}welcome\u{201D} already typed, so you can pick \u{201C}Show the welcome screen\u{201D} and press \u{2318}\u{21A9} to see its Keys card.")
                if isOn {
                    HStack(spacing: 8) {
                        Button {
                            KeysCardsWelcomeTryIt.run()
                        } label: {
                            Label("Try It on the Welcome", systemImage: "sparkles")
                        }
                        .controlSize(.small)
                        Text("Then press \u{2318}\u{21A9} on \u{201C}Show the welcome screen\u{201D}. Only while you're home.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 20)
                }
            }
            .padding(.leading, 20)
        }
    }
}
