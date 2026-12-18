import SwiftUI
import AppKit

// MARK: - "Me" and "Not me" with the keyboard in the menu bar panel

/// "Me" and "Not me" with a keyboard (daily feature, 6 Dec, seventh; Joey's top idea on the list).
/// While the menu bar panel's strip of waiting photos is folded open (TapIn/MenuBarAnswerStrip.swift),
/// M answers the first photo "Me", N answers it "Not me" and Z undoes the last answer, so a run of
/// photos can be cleared without the mouse. The first photo gets a thin ring so it's clear which one
/// the keys will answer, and a small "M Me · N Not me · Z Undo" line sits under the strip.
///
/// The keys only count while the strip itself is showing in the menu bar panel and that panel is the
/// window in front: anywhere else in the app (or while typing in a box) M, N and Z do what they
/// always do. With ⌘, ⌥ or ⌃ held they're left alone too. The keys go through exactly the same
/// answers as the buttons (MenuBarAnswerStrip.answer and .undo), so they only work while you're home,
/// never overwrite an answer given elsewhere, and Undo only puts a photo back if it hasn't been changed
/// since. The lock, the password, the face check, the tokens, the alerts and the phone check are
/// untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.answerKeys (Settings, General,
/// "Menu bar panel", under "Answer “Me” or “Not me” right in the menu bar panel").
@MainActor
final class MenuBarAnswerKeys {
    static let shared = MenuBarAnswerKeys()

    nonisolated static let key = "tapIn.menuBar.answerKeys"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The menu bar panel's window while the strip is showing in it. Weak, so a closed panel is let go.
    private weak var window: NSWindow?
    private var monitor: Any?

    private init() {}

    /// The strip appeared in a window: listen for M, N and Z there.
    func attach(_ window: NSWindow) {
        self.window = window
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { MenuBarAnswerKeys.shared.handle(event) }
            // A key used for an answer stops here; everything else carries on as normal.
            return handled ? nil : event
        }
    }

    /// The strip went away: stop listening.
    func detach() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window = nil
    }

    /// Returns true when the key was used for an answer.
    private func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, let window, event.window === window, window.isKeyWindow else { return false }
        // Only plain keys (Shift and Caps Lock are fine), and never while typing in a box.
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        guard held.isEmpty, !event.isARepeat else { return false }
        if window.firstResponder is NSText { return false }
        // Escape makes a bigger photo small again (TapIn/MenuBarAnswerPeek.swift).
        if event.keyCode == 53 {
            guard MenuBarAnswerStrip.shared.expanded, MenuBarAnswerPeek.shared.name != nil else { return false }
            MenuBarAnswerPeek.shared.close()
            return true
        }
        // ← and → step the bigger photo through the waiting ones (TapIn/MenuBarAnswerBacklog.swift).
        if event.keyCode == 123 || event.keyCode == 124 {
            return MenuBarAnswerBacklog.stepOpen(event.keyCode == 123 ? -1 : 1)
        }
        guard let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1 else { return false }

        let strip = MenuBarAnswerStrip.shared
        guard strip.expanded, TapIn.shared.state == .home else { return false }
        let waiting = strip.waiting(TapIn.shared.sightings)
        // The photo open bigger, if any, otherwise the first (TapIn/MenuBarAnswerPeek.swift).
        let target = MenuBarAnswerPeek.shared.current(in: waiting) ?? waiting.first
        // Z for this time away's "All me" / "None were me" when that came last (TapIn/MenuBarMarkRecentKey.swift).
        // Asked first, so it isn't skipped for an older bulk answer given before it.
        if MenuBarMarkRecentKey.handle(key: key, shift: event.modifierFlags.contains(.shift)) { return true }
        // Shift-M / Shift-N for this time away's photos, once no older photo is waiting for that key
        // (TapIn/MenuBarMarkRecentShiftKeys.swift). Asked before the older photos' keys, which keep them while older ones wait.
        if MenuBarMarkRecentShiftKeys.handle(key: key, shift: event.modifierFlags.contains(.shift), waiting: waiting) { return true }
        // Shift-M for "All older ones were me", and Z to undo it (TapIn/MenuBarMarkOlderKeys.swift).
        if MenuBarMarkOlderKeys.handle(key: key, shift: event.modifierFlags.contains(.shift)) { return true }
        // Shift-N for "All older ones were not me", and Z to undo it (TapIn/MenuBarMarkOlderNotMeKey.swift).
        if MenuBarMarkOlderNotMeKey.handle(key: key, shift: event.modifierFlags.contains(.shift)) { return true }
        switch key {
        case "m", "n":
            guard let target else { return false }
            strip.answer(key == "m" ? .me : .notMe, for: target)
            return true
        case " ":
            guard MenuBarAnswerPeek.isOn, let target else { return false }
            MenuBarAnswerPeek.shared.toggle(target)
            return true
        case "z":
            guard strip.last != nil else { return false }
            strip.undo()
            return true
        default:
            return false
        }
    }
}

/// An invisible view inside the strip that tells MenuBarAnswerKeys which window the strip is in.
struct MenuBarAnswerKeysCatcher: NSViewRepresentable {
    final class Catcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            MainActor.assumeIsolated {
                if let window { MenuBarAnswerKeys.shared.attach(window) } else { MenuBarAnswerKeys.shared.detach() }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher(frame: .zero) }
    func updateNSView(_ nsView: Catcher, context: Context) {}
    static func dismantleNSView(_ nsView: Catcher, coordinator: ()) {
        MainActor.assumeIsolated { MenuBarAnswerKeys.shared.detach() }
    }
}

/// The small "M Me · N Not me · Z Undo" line under the strip.
struct MenuBarAnswerKeysHint: View {
    /// Adds "Space Bigger" when the bigger look is on (TapIn/MenuBarAnswerPeek.swift).
    var space = false
    /// Adds "← → Step" while a bigger photo is open with the older photos on (TapIn/MenuBarAnswerBacklog.swift).
    var arrows = false
    /// The waiting photos, for "⇧M All older" (TapIn/MenuBarMarkOlderKeys.swift).
    var waiting: [TapIn.Sighting] = []

    var body: some View {
        HStack(spacing: 8) {
            pair("M", "Me")
            pair("N", "Not me")
            pair("Z", "Undo")
            if space { pair("Space", "Bigger") }
            if arrows { pair("\u{2190} \u{2192}", "Step") }
            // "⇧M All older" while an older photo is waiting (TapIn/MenuBarMarkOlderKeys.swift).
            MenuBarMarkOlderKeysHint(waiting: waiting)
            // "⇧N Older not me" while an older photo is waiting (TapIn/MenuBarMarkOlderNotMeKey.swift).
            MenuBarMarkOlderNotMeKeyHint(waiting: waiting)
            // "⇧M All me · ⇧N None were me" for this time away (TapIn/MenuBarMarkRecentShiftKeys.swift).
            MenuBarMarkRecentShiftKeysHint(waiting: waiting)
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .help("Answers the first photo (the one with the ring). Only while this panel is in front.")
    }

    private func pair(_ letter: String, _ title: String) -> some View {
        HStack(spacing: 3) {
            Text(letter)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
            Text(title)
        }
    }
}

// MARK: - Settings

/// The checkbox under "Answer “Me” or “Not me” right in the menu bar panel" (Settings, General,
/// "Menu bar panel"). Shown once that one is on.
struct MenuBarAnswerKeysSettings: View {
    @AppStorage(MenuBarAnswerKeys.key) private var isOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn {
            Toggle("Keyboard in the strip: M for \u{201C}Me\u{201D}, N for \u{201C}Not me\u{201D}, Z to undo", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("While the strip of waiting photos is open in the menu bar panel, M and N answer the first photo and Z undoes the last answer. Anywhere else the keys work as normal.")
        }
    }
}
