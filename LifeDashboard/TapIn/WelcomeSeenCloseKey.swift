import SwiftUI
import AppKit

// MARK: - Return again to close the welcome

/// A second Return closes the welcome (daily feature, 7 Dec; the top idea on the list that this
/// task can reach). Once Return has put the welcome's Seen photos away (TapIn/WelcomeSeenDoneKey.swift),
/// a small "↩ Close" hint shows where the row was for a few seconds, and pressing Return (or Enter
/// on the number pad) again in that time closes the welcome itself, the same as Esc. So a whole time
/// away can be checked, put away and closed without the mouse: Shift-M or Shift-N, Return, Return.
///
/// It only counts for a few seconds after Return put the row away, so a stray Return later on
/// doesn't close anything. Holding Return down never closes the welcome: the repeats of the first
/// press are swallowed. Like the first Return it never counts while typing in a box (the welcome's
/// key handler hands keys to the box first), never with ⌘, ⌥ or ⌃ held, and never with the bigger
/// look open. Closing the welcome is all it does: the welcome only shows after you've tapped in, so
/// the lock, the password, the face check, the tokens, the alerts and the phone check are untouched,
/// and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos.closeKey (the checkbox on
/// the Tap In screen, "Customise the welcome screen", under "Return for “Done” once every photo has
/// an answer"). Needs that one switched on, since this follows its Return.
@MainActor
final class WelcomeSeenCloseKey: ObservableObject {
    static let shared = WelcomeSeenCloseKey()
    nonisolated static let key = "tapIn.welcome.seenPhotos.closeKey"

    /// How long the second Return works for, and the hint shows.
    static let seconds = 6

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && WelcomeSeenDoneKey.isOn
    }

    /// True for a few seconds after Return put the Seen row away. Memory only.
    @Published private(set) var isArmed = false
    private var timer: Task<Void, Never>? = nil

    private init() {}

    /// Called by WelcomeSeenDoneKey right after Return put the Seen row away.
    func arm() {
        guard Self.isOn else { return }
        timer?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { isArmed = true }
        timer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.seconds))
            guard !Task.isCancelled else { return }
            WelcomeSeenCloseKey.shared.disarm()
        }
    }

    /// Lets go: the time's up, or the welcome went.
    func disarm() {
        timer?.cancel()
        timer = nil
        guard isArmed else { return }
        withAnimation(.easeOut(duration: 0.3)) { isArmed = false }
    }

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), right after Return for
    /// "Done". That handler has already checked it's the welcome window and that you're not typing.
    /// Returns true when Return was used here.
    func handle(_ event: NSEvent) -> Bool {
        // 36 is Return, 76 is Enter on the number pad.
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        guard isArmed else { return false }
        guard Self.isOn, TapIn.shared.state == .home else {
            disarm()
            return false
        }
        let held = event.modifierFlags.intersection([.command, .option, .control])
        guard held.isEmpty else { return false }
        // The bigger look keeps its own keys while it's open.
        if WelcomeBigLook.shared.isOpen { return false }
        // Still holding down the Return that put the row away: swallow it, don't close.
        if event.isARepeat { return true }
        disarm()
        WelcomeWindow.shared.hide()
        return true
    }
}

// MARK: - The hint

/// "Photos put away · ↩ Close", where the Seen row was, while the second Return works.
struct WelcomeSeenCloseHint: View {
    @ObservedObject private var closeKey = WelcomeSeenCloseKey.shared

    var body: some View {
        if closeKey.isArmed {
            HStack(spacing: 8) {
                Label("Photos put away", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.good)
                Text("\u{00B7}")
                    .foregroundStyle(.secondary)
                Button {
                    WelcomeSeenCloseKey.shared.disarm()
                    WelcomeWindow.shared.hide()
                } label: {
                    HStack(spacing: 6) {
                        WelcomeSeenMarkAllKeyCap(key: "\u{21A9}")
                        Text("Close")
                            .font(.callout.weight(.medium))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Return again closes the welcome, like Esc")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The checkbox under "Return for “Done” once every photo has an answer" (TapIn/WelcomeSeenPhotos.swift).
struct WelcomeSeenCloseKeySettings: View {
    @AppStorage(WelcomeSeenCloseKey.key) private var isOn = false

    var body: some View {
        Toggle("Then Return again to close the welcome", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("After Return puts the Seen photos away, a small \u{201C}\u{21A9} Close\u{201D} hint shows for \(WelcomeSeenCloseKey.seconds) seconds, and Return again closes the welcome like Esc. Holding Return down doesn't close it. Never while typing or with the bigger look open.")
    }
}
