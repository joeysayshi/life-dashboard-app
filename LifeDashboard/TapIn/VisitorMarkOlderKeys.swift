import SwiftUI
import AppKit

// MARK: - "Mark the older ones" with the keyboard in Visitor history

/// "None were me" with the keyboard in Visitor history too (daily feature, 6 Dec, twentieth; the top
/// idea on the list that this task can reach). The menu bar strip already has Shift-M, Shift-N and Z
/// for its older photos (TapIn/MenuBarMarkOlderKeys.swift, TapIn/MenuBarMarkOlderNotMeKey.swift);
/// this brings the same keys to Visitor history's "5 older photos still to check" card
/// (TapIn/VisitorMarkOlder.swift). While that card is showing:
///   - Shift-M answers "Me" for every older photo, exactly like "Mark the older ones as Me".
///   - Shift-N answers "Not me" for every older photo, exactly like "None were me" (only when that
///     button is switched on, TapIn/VisitorMarkOlderNotMe.swift).
///   - Z, while the "Marked 5 older photos …" card shows its Undo, undoes it like the Undo button.
/// The card shows the keys in a small hint line ("⇧M All me · ⇧N None were me", then "Z Undo").
///
/// It goes through VisitorMarkOlder.markAll(as:) and .undo(), so the same rules hold: only while
/// home, only photos from before you last left that have no answer yet, Undo only takes back ones
/// still marked that way, and it's all just labels. The keys only count while the Visitor history
/// sheet is the window in front, never while typing in a box, never with ⌘, ⌥ or ⌃ held, and never
/// while the bigger look is open (its own M and N answer the open photo there). The lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and nothing
/// new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.visitor.markOlderKeys (the checkbox at the
/// bottom of Visitor history's list, under "Mark the older ones as Me"'s and "None were me"'s,
/// shown once "Mark the older ones as Me" is on).
@MainActor
final class VisitorMarkOlderKeys {
    static let shared = VisitorMarkOlderKeys()
    nonisolated static let key = "tapIn.visitor.markOlderKeys"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && VisitorMarkOlder.isOn && VisitorNotMe.isOn
    }

    /// The Visitor history sheet's window while it's showing. Weak, so a closed sheet is let go.
    private weak var window: NSWindow?
    private var monitor: Any?

    private init() {}

    /// The sheet appeared in a window: listen for Shift-M, Shift-N and Z there.
    func attach(_ window: NSWindow) {
        self.window = window
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { VisitorMarkOlderKeys.shared.handle(event) }
            // A key used here stops here; everything else carries on as normal.
            return handled ? nil : event
        }
    }

    /// The sheet went away (or the keys were switched off): stop listening.
    func detach() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window = nil
    }

    /// Returns true when the key was used here.
    private func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, let window, event.window === window, window.isKeyWindow else { return false }
        guard TapIn.shared.state == .home else { return false }
        // Only plain keys (Shift and Caps Lock are fine), and never while typing in a box.
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        guard held.isEmpty else { return false }
        if window.firstResponder is NSText { return false }
        // The bigger look has its own M and N for the open photo.
        if VisitorBigLook.shared.url != nil { return false }
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = event.modifierFlags.contains(.shift)
        let model = VisitorMarkOlder.shared

        switch key {
        case "m", "n":
            // Plain M and N are left alone; only Shift counts here.
            guard shift else { return false }
            // Only while the card offers it: no Undo open and an older photo waiting.
            guard model.lastMarked.isEmpty, !model.waiting().isEmpty else { return false }
            let answer: SeenPhotoAnswers.Answer = key == "m" ? .me : .notMe
            if answer == .notMe && !VisitorMarkOlderNotMe.isOn { return false }
            if !event.isARepeat {
                withAnimation(.easeOut(duration: 0.2)) { model.markAll(as: answer) }
            }
            return true
        case "z" where !shift:
            guard !model.lastMarked.isEmpty else { return false }
            if !event.isARepeat {
                withAnimation(.easeOut(duration: 0.2)) { model.undo() }
            }
            return true
        default:
            return false
        }
    }
}

/// An invisible view in the Visitor history sheet that tells VisitorMarkOlderKeys which window it's in.
struct VisitorMarkOlderKeysCatcher: NSViewRepresentable {
    final class Catcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            MainActor.assumeIsolated {
                if let window { VisitorMarkOlderKeys.shared.attach(window) } else { VisitorMarkOlderKeys.shared.detach() }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher(frame: .zero) }
    func updateNSView(_ nsView: Catcher, context: Context) {}
    static func dismantleNSView(_ nsView: Catcher, coordinator: ()) {
        MainActor.assumeIsolated { VisitorMarkOlderKeys.shared.detach() }
    }
}

// MARK: - The hint on the card

/// "⇧M All me · ⇧N None were me" on the mark card, or "Z Undo" on the undo card. Shows nothing
/// when the keys are off.
struct VisitorMarkOlderKeysHint: View {
    /// True on the "Marked 5 older photos …" card.
    let undo: Bool
    @AppStorage(VisitorMarkOlderKeys.key) private var isOn = false
    @AppStorage(VisitorMarkOlderNotMe.key) private var notMeButtonOn = false

    var body: some View {
        if isOn {
            HStack(spacing: 10) {
                if undo {
                    pair("Z", "Undo")
                } else {
                    pair("\u{21E7}M", "All me")
                    if notMeButtonOn { pair("\u{21E7}N", "None were me") }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
            .help(undo
                  ? "Z undoes it, like the Undo button."
                  : "Shift-M answers \u{201C}Me\u{201D} for every older photo with no answer yet\(notMeButtonOn ? ", Shift-N \u{201C}Not me\u{201D}" : ""). Z undoes it.")
            .transition(.opacity)
        }
    }

    private func pair(_ key: String, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(title)
        }
    }
}

// MARK: - Settings

/// The checkbox at the bottom of Visitor history's list, shown once "Mark the older ones as Me" is on.
struct VisitorMarkOlderKeysSettings: View {
    @AppStorage(VisitorMarkOlderKeys.key) private var isOn = false
    @AppStorage(VisitorMarkOlder.key) private var markOlderOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if notMeOn && markOlderOn {
            Toggle("Keys for the older photos: Shift-M all \u{201C}Me\u{201D}, Shift-N all \u{201C}Not me\u{201D} (with \u{201C}None were me\u{201D} on), Z to undo", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("While the \u{201C}older photos still to check\u{201D} card is showing, Shift-M and Shift-N do the same as its buttons, and Z undoes them. Only in this window, never while typing or with the bigger look open. Only labels; the lock and alerts are unchanged.")
        }
    }
}
