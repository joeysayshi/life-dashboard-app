import SwiftUI
import AppKit

// MARK: - The "Keys" card on the Today screen

/// A "Keys" card on the Today screen (daily feature, 12 Dec; the top idea on the list). The welcome
/// already has one (TapIn/WelcomeKeysCard.swift); this gives Today its own, so both screens explain
/// their keys the same way. Press ? on the Today screen (outside a typing box) and a small card lists
/// the keys that work there right now: ⌘K for search, ⌘0 to ⌘9 for the screens, the timer and Joey
/// shortcuts, and Shift-1, Shift-2 … for "I did it" on the Missed yesterday block, but only while
/// those keys are switched on and there's a habit listed to tick.
///
/// A second ?, Esc or a click closes the card. Any other key closes it and then does its usual job
/// (so Shift-1 still ticks the first missed habit).
///
/// It's only a list: it reads the same switches the keys do and changes none of them. Nothing is
/// stored or sent, and whether the card is open is memory only. Tap In is untouched.
///
/// Off at first. Mac-only setting in UserDefaults: today.keysCard (Settings, General, "Habits",
/// under the Missed yesterday keys).
@MainActor
final class TodayKeysCard: ObservableObject {
    static let shared = TodayKeysCard()

    nonisolated static let key = "today.keysCard"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// Whether the card is showing. Memory only.
    @Published private(set) var isOpen = false

    /// The invisible view on the Today screen. Weak, so a screen that goes away is let go.
    private weak var catcher: NSView?
    private var monitor: Any?

    private init() {}

    /// Opens the card from a click (the "?" cap in the header, Views/Today/TodayKeysCardButton.swift).
    func open() {
        guard Self.isOn, !isOpen else { return }
        withAnimation(.easeOut(duration: 0.18)) { isOpen = true }
    }

    func close() {
        guard isOpen else { return }
        withAnimation(.easeOut(duration: 0.15)) { isOpen = false }
    }

    // MARK: Listening

    /// The Today screen appeared in a window: listen for ? there.
    func attach(_ view: NSView) {
        catcher = view
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { TodayKeysCard.shared.handle(event) }
            // A key used here stops here; everything else carries on as normal.
            return handled ? nil : event
        }
    }

    /// The Today screen went away (or the card was switched off): stop listening and close the card.
    func detach(_ view: NSView?) {
        // Only the copy that is listening can stop it (a second copy going away leaves it be).
        if let view, let catcher, view !== catcher { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        catcher = nil
        isOpen = false
    }

    /// Returns true when the key was used here.
    private func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn else {
            isOpen = false
            return false
        }
        // Only on the Today screen in the window in front, and never while typing in a box.
        guard let catcher, let window = catcher.window, event.window === window, window.isKeyWindow,
              !catcher.isHiddenOrHasHiddenAncestor else { return false }
        if window.firstResponder is NSText { return false }
        // With ⌘, ⌥ or ⌃ held the key isn't for the card (Shift is fine: "?" needs it).
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            close()
            return false
        }
        let question = event.characters == "?"

        if isOpen {
            close()
            // Esc or a second ?: just the card.
            if event.keyCode == 53 || question { return true }
            // Any other key closes the card and then does its usual job.
            return false
        }

        guard question, !event.isARepeat else { return false }
        withAnimation(.easeOut(duration: 0.18)) { isOpen = true }
        return true
    }
}

/// An invisible view on the Today screen that tells TodayKeysCard which window it's in.
struct TodayKeysCardCatcher: NSViewRepresentable {
    final class Catcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let inWindow = window != nil
            MainActor.assumeIsolated {
                if inWindow { TodayKeysCard.shared.attach(self) } else { TodayKeysCard.shared.detach(self) }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher(frame: .zero) }
    func updateNSView(_ nsView: Catcher, context: Context) {}
    static func dismantleNSView(_ nsView: Catcher, coordinator: ()) {
        MainActor.assumeIsolated { TodayKeysCard.shared.detach(nsView) }
    }
}

// MARK: - Over the Today screen

/// Sits on top of the Today screen (Views/Today/TodayView.swift). Listens only while switched on;
/// shows nothing unless the card is open.
struct TodayKeysCardOverlay: View {
    @EnvironmentObject var store: AppStore

    @ObservedObject private var card = TodayKeysCard.shared
    @ObservedObject private var missedKeys = TodayMissedYesterdayKeys.shared
    @AppStorage(TodayKeysCard.key) private var isOn = false
    @AppStorage(HabitMissedYesterday.dismissedKey) private var dismissed = ""

    private struct Row: Identifiable {
        let keys: [String]
        let text: String
        var id: String { text }
    }

    var body: some View {
        ZStack {
            if isOn {
                TodayKeysCardCatcher()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
            if isOn, card.isOpen {
                // A click anywhere around the card closes it.
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { card.close() }

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Keys")
                            .font(.display(22))
                        Spacer(minLength: 8)
                        Text("What works on Today right now")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rows) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                HStack(spacing: 4) {
                                    ForEach(row.keys, id: \.self) { key in
                                        WelcomeSeenMarkAllKeyCap(key: key)
                                    }
                                }
                                .frame(width: 96, alignment: .leading)
                                Text(row.text)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Text("Any other key closes this card and does its usual job. Switch this card off in Settings, General, \u{201C}Habits\u{201D}.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(width: 480, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner + 4, style: .continuous)
                        .fill(Theme.window)
                        .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
                )
                .contentShape(Rectangle())
                .onTapGesture { card.close() }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
    }

    /// The keys that work on Today right now, the Today screen's own first.
    private var rows: [Row] {
        var rows: [Row] = []

        // Shift-number for "I did it" on Missed yesterday (Views/Today/TodayMissedYesterdayKeys.swift):
        // only the numbers whose habit is still listed, the same as the caps beside each row.
        if TodayMissedYesterdayKeys.isOn {
            let missed = Set(TodayMissedYesterday.missed(store, dismissed: dismissed).map(\.habit.id))
            let numbers = missedKeys.order.enumerated()
                .filter { missed.contains($0.element) && $0.offset < 9 }
                .map { $0.offset + 1 }
            if let first = numbers.first, let last = numbers.last {
                rows.append(Row(keys: [first == last ? "\u{21E7}\(first)" : "\u{21E7}\(first)\u{2013}\(last)"],
                                text: "\u{201C}I did it\u{201D} for a habit missed yesterday"))
            }
        }

        // The app's own menu shortcuts (LifeDashboardApp.swift), which work on every screen.
        rows.append(Row(keys: ["\u{2318}K"], text: "Search and commands"))
        // The search box's ways back to this card, while switched on (Views/Today/TodayKeysCardPaletteLine.swift).
        for line in TodayKeysCardPaletteLine.lines {
            rows.append(Row(keys: line.keys, text: line.text))
        }
        let screens = Pane.allCases.compactMap { pane -> String? in
            guard let key = pane.shortcut else { return nil }
            return "\u{2318}\(key.character) \(pane.title)"
        }
        if !screens.isEmpty {
            rows.append(Row(keys: ["\u{2318}0\u{2013}9"], text: "Go to a screen: " + screens.joined(separator: ", ")))
        }
        rows.append(Row(keys: ["\u{21E7}\u{2318}T"], text: "Start or pause the focus timer"))
        rows.append(Row(keys: ["\u{21E7}\u{2318}J"], text: "Talk to Joey"))
        rows.append(Row(keys: ["\u{2325}\u{2318}J"], text: "Full-screen Joey"))
        rows.append(Row(keys: ["\u{2318}."], text: "Stop Joey"))
        rows.append(Row(keys: ["\u{2318},"], text: "Settings"))
        rows.append(Row(keys: ["?"], text: "Again: close this card"))
        rows.append(Row(keys: ["Esc"], text: "Close this card"))
        return rows
    }
}

// MARK: - Settings

/// The checkbox in Settings, General, "Habits", under the Missed yesterday keys.
struct TodayKeysCardSettings: View {
    @AppStorage(TodayKeysCard.key) private var isOn = false

    var body: some View {
        Toggle("Press ? on the Today screen for a card of the keys that work there right now", isOn: $isOn)
            .help("On the Today screen, ? (outside a typing box) shows a small card listing the keys that work there right now, including Shift-1, Shift-2 … for \u{201C}I did it\u{201D} while those are on. Press ? again, Esc, or click to close it. Only a list; nothing is changed or stored.")
    }
}
