import SwiftUI
import AppKit

// MARK: - "Try it" for ⌘↩ "Show Its Keys Card"

/// A one-click "Try it" under "⌘↩ on the Today and welcome rows" in Settings, Search (daily feature,
/// 12 Dec; the top idea on the list that this task can reach). It brings the main window forward and
/// opens the search box with "Today" already typed, so the "Show Its Keys Card ⌘↩" action
/// (Services/Launcher/KeysCardsScreenAction.swift) can be seen along the bottom of the box straight
/// away. Pressing ⌘↩ there does the rest, the same as always.
///
/// It only types a word into the box: it switches nothing on, stores nothing beyond its own checkbox,
/// sends nothing anywhere, and does nothing while Tap In is Away.
///
/// Off at first. Mac-only setting in UserDefaults: palette.keysCards.tryIt (Settings, Search,
/// "Keys cards from the search box", under the ⌘↩ checkbox).
@MainActor
enum KeysCardsTryIt {
    nonisolated static let key = "palette.keysCards.tryIt"

    /// The word typed into the box.
    static let word = "Today"

    /// Waiting to be typed into the box the next time it opens, and when it was asked for.
    private static var pending: (text: String, at: Date)? = nil

    /// Called by the box as it opens (Views/CommandPalette.swift). Only fills it if "Try it" was
    /// clicked in the last few seconds, so a later ⌘K always opens empty as before.
    static func takePending() -> String? {
        defer { pending = nil }
        guard let pending, Date().timeIntervalSince(pending.at) < 5 else { return nil }
        return pending.text
    }

    /// Brings the main window forward and opens its search box with "Today" typed.
    static func run() {
        guard TapIn.shared.state != .away else { NSSound.beep(); return }
        let palette = CommandPalette.shared
        // If the box is already open (here or floating over another app), close it so it opens fresh.
        let wasOpen = palette.isShowing
        if wasOpen { palette.close() }
        pending = (word, Date())
        // The box lives in the classic window, so bring that one forward (not full-screen Joey).
        TapIn.showClassicWindow()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: wasOpen ? 500_000_000 : 350_000_000)
            guard TapIn.shared.state != .away else { pending = nil; return }
            palette.isFloating = false
            pending = (word, Date())
            if !palette.isShowing { palette.toggle() }
        }
    }
}

// MARK: - Settings

/// The checkbox and the "Try it" button, in Settings, Search, "Keys cards from the search box",
/// right under "⌘↩ on the Today and welcome rows". Only shown while that one is on.
struct KeysCardsTryItSettings: View {
    @AppStorage(KeysCardsScreenAction.key) private var screenAction = false
    @AppStorage(KeysCardsTryIt.key) private var isOn = false

    var body: some View {
        if screenAction {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("A \u{201C}Try it\u{201D} button here that opens the box with \u{201C}Today\u{201D} typed", isOn: $isOn)
                    .help("One click brings the main window forward and opens the search box with \u{201C}Today\u{201D} already typed, so you can see \u{201C}Show Its Keys Card \u{2318}\u{21A9}\u{201D} along the bottom and press \u{2318}\u{21A9}.")
                if isOn {
                    HStack(spacing: 8) {
                        Button {
                            KeysCardsTryIt.run()
                        } label: {
                            Label("Try It", systemImage: "keyboard")
                        }
                        .controlSize(.small)
                        Text("Then press \u{2318}\u{21A9} on \u{201C}Today\u{201D}.")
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
