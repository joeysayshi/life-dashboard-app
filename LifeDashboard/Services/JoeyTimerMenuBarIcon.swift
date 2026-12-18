import SwiftUI
import AppKit

// MARK: - The usual timer from the menu bar icon (13 Dec daily feature)

/// A right-click (or Control-click) on the Life Dashboard menu bar icon offers
/// "Start the usual: Pasta · 12 min" when a saved timer is usually started around this time of day,
/// so the usual pasta timer starts without opening the panel or the main window.
///
/// - "Usual" is the same rule as the soft orange ring on the saved-timer chips and the welcome
///   screen's "Pasta timer?" (TapIn/WelcomeAskTimer.swift): started on at least two days in the
///   last four weeks within 45 minutes of now, not running and not started in the last three hours.
/// - The small menu also has "Start with 1 minute more" and "Not today". "Not today" is the same as
///   the chips' "No ring today", so it hides the ring on Today and in the panel too.
/// - When nothing is usual around now (or this is off), a right-click does exactly what it did before.
///   A left click always opens the panel as usual.
///
/// Needs "Remember named timers" on, since the usual timer comes from that list. Switch
/// UserDefaults menubar.icon.usualTimer (off at first), in Settings, General, "Menu bar panel",
/// under the saved-timer chips. Uses only the start times already kept on this Mac; nothing goes
/// online and Tap In isn't touched.
@MainActor
final class JoeyTimerMenuBarIcon {
    static let shared = JoeyTimerMenuBarIcon()

    nonisolated static let key = "menubar.icon.usualTimer"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    private var monitor: Any?

    private init() {
        // Listens for right-clicks in this app's own windows only; everything that isn't a
        // right-click on the menu bar icon carries on untouched.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            let handled = MainActor.assumeIsolated { JoeyTimerMenuBarIcon.shared.handle(event) }
            return handled ? nil : event
        }
    }

    /// The saved timer to offer now, or nil. Names closed with "No ring today" are left out.
    static func usual(now: Date = Date()) -> WelcomeAskTimer.Starter? {
        guard isOn, JoeyTimers.isOn else { return nil }
        return WelcomeAskTimer.usual(now: now, skip: JoeyTimerChips.usualClosedToday)
    }

    /// Returns true when the click was used to show the little menu.
    private func handle(_ event: NSEvent) -> Bool {
        // Either the usual timer or snoozing a running one (JoeyTimerMenuBarSnooze, below) needs to be on.
        guard Self.isOn || JoeyTimerMenuBarSnooze.isOn else { return false }
        // A right-click, or a Control-click (the Mac's other way to right-click).
        let isRight = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isRight else { return false }
        // Only on the menu bar icon itself, never inside the panel or any other window.
        guard let window = event.window, String(describing: type(of: window)) == "NSStatusBarWindow",
              let view = window.contentView else { return false }
        // Running timers first (soonest first, at most three), then the usual timer if there is one.
        let running = JoeyTimerMenuBarSnooze.running()
        let starter = Self.usual()
        guard !running.isEmpty || starter != nil else { return false }

        let popup = starter.map { self.menu(for: $0) } ?? NSMenu()
        popup.autoenablesItems = false
        var live: [(NSMenuItem, JoeyTimers.Item)] = []
        if !running.isEmpty {
            if starter != nil { popup.insertItem(.separator(), at: 0) }
            live = JoeyTimerMenuBarSnooze.insert(running, into: popup)
        }

        // Keep "Pasta · 3:12 left" counting down while the menu is open. The menu runs its own
        // loop until it closes, so the ticker is scheduled for that loop too and stopped after.
        var ticker: Timer?
        if !live.isEmpty {
            let headings = live
            let tick = Timer(timeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { JoeyTimerMenuBarSnooze.refresh(headings) }
            }
            RunLoop.main.add(tick, forMode: .common)
            ticker = tick
        }
        NSMenu.popUpContextMenu(popup, with: event, for: view)
        ticker?.invalidate()
        return true
    }

    /// "Start the usual: Pasta · 12 min", a quiet line saying when you usually start it,
    /// one minute more, and Not today.
    private func menu(for starter: WelcomeAskTimer.Starter) -> NSMenu {
        let preset = starter.preset
        let name = JoeyTimerChips.shortName(preset)
        let length = JoeyTimers.lengthText(preset.seconds)
        let time = starter.usual.formatted(date: .omitted, time: .shortened)

        let menu = NSMenu()
        menu.autoenablesItems = false

        let start = UsualTimerIconMenuItem(title: "Start the usual: \(name) · \(length)") {
            JoeyTimerChips.start(preset)
        }
        start.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        menu.addItem(start)

        let why = NSMenuItem(title: "Usually around \(time), \(starter.days) days lately", action: nil, keyEquivalent: "")
        why.isEnabled = false
        menu.addItem(why)

        menu.addItem(.separator())
        menu.addItem(UsualTimerIconMenuItem(title: "Start with 1 minute more") {
            JoeyTimerChips.start(preset, extra: 60)
        })
        if preset.seconds > 60 {
            menu.addItem(UsualTimerIconMenuItem(title: "Start with 1 minute less") {
                JoeyTimerChips.start(preset, extra: -60)
            })
        }
        menu.addItem(.separator())
        // The same as the chips' "No ring today": this timer isn't offered again until tomorrow.
        menu.addItem(UsualTimerIconMenuItem(title: "Not today") {
            JoeyTimerChips.noRingToday(preset)
            LauncherHUD.show("\(name) won't be offered again today", symbol: "moon.zzz")
        })
        return menu
    }
}

/// A menu item that runs a closure when chosen.
private final class UsualTimerIconMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(title: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        isEnabled = true
    }

    required init(coder: NSCoder) {
        fatalError("Not used")
    }

    @objc private func choose() {
        MainActor.assumeIsolated { run() }
    }
}

// MARK: - Snooze a running timer from the menu bar icon (13 Dec daily feature)

/// While one of Joey's timers is running, a right-click (or Control-click) on the menu bar icon
/// shows it at the top of the little menu as "Pasta · 3:12 left" (counting down while the menu is
/// open), with "1 more minute", "5 more minutes" and "Cancel Pasta timer". Up to three running
/// timers show, soonest first. If the usual timer is offered too, it comes underneath.
///
/// The extra minutes work like "+1 min" on the Today screen: the same timer runs longer, its ring
/// grows, and the saved length isn't changed. With nothing running (or this off), a right-click
/// does what it did before. Switch UserDefaults menubar.icon.snoozeTimer (off at first), in
/// Settings, General, "Menu bar panel", under the usual-timer switch. Nothing goes online and
/// Tap In isn't touched.
@MainActor
enum JoeyTimerMenuBarSnooze {
    nonisolated static let key = "menubar.icon.snoozeTimer"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// The most running timers listed in the menu.
    static let most = 3

    /// The running timers to show, soonest first, or none when this is off.
    static func running(now: Date = Date()) -> [JoeyTimers.Item] {
        guard isOn else { return [] }
        return Array(JoeyTimers.shared.items.filter { $0.ends > now }
            .sorted { JoeyTimers.left($0, now: now) < JoeyTimers.left($1, now: now) }.prefix(most))
    }

    /// "Pasta · 3:12 left".
    static func heading(_ item: JoeyTimers.Item, now: Date = Date()) -> String {
        let left = JoeyTimers.left(item, now: now)
        guard left > 0 else { return "\(JoeyTimers.title(item)) · done" }
        // A paused timer (Services/JoeyTimerPause.swift) keeps its time and says so.
        if item.paused != nil { return "\(JoeyTimers.title(item)) · \(JoeyTimers.clock(left)) left · paused" }
        return "\(JoeyTimers.title(item)) · \(JoeyTimers.clock(left)) left"
    }

    /// Puts each running timer's heading and buttons at the top of the menu. Returns the headings
    /// so they can be kept counting down.
    static func insert(_ items: [JoeyTimers.Item], into menu: NSMenu) -> [(NSMenuItem, JoeyTimers.Item)] {
        var headings: [(NSMenuItem, JoeyTimers.Item)] = []
        var index = 0
        func put(_ item: NSMenuItem) {
            menu.insertItem(item, at: index)
            index += 1
        }
        for (number, item) in items.enumerated() {
            if number > 0 { put(.separator()) }
            let head = NSMenuItem(title: heading(item), action: nil, keyEquivalent: "")
            head.isEnabled = false
            head.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
            head.toolTip = item.paused == nil ? "Ends at \(item.ends.formatted(date: .omitted, time: .shortened))" : "Paused"
            put(head)
            headings.append((head, item))

            let name = JoeyTimers.title(item)
            put(UsualTimerIconMenuItem(title: "1 more minute") {
                add(60, to: item, name: name)
            })
            put(UsualTimerIconMenuItem(title: "5 more minutes") {
                add(300, to: item, name: name)
            })
            // Pause or carry on (Services/JoeyTimerPause.swift; while that's on, or for a paused timer).
            if JoeyTimerPause.isOn || item.paused != nil {
                put(UsualTimerIconMenuItem(title: item.paused == nil ? "Pause \(name)" : "Resume \(name)") {
                    JoeyTimerPause.toggle(item, hud: true)
                })
            }
            put(UsualTimerIconMenuItem(title: "Cancel \(name)") {
                // Looked up again in case it rang while the menu was open.
                guard let now = JoeyTimers.shared.items.first(where: { $0.id == item.id }) else { return }
                JoeyTimers.shared.cancel(now)
                LauncherHUD.show("\(name) cancelled", symbol: "xmark.circle")
            })
        }
        return headings
    }

    /// Adds time to a timer that's still running and says when it now ends.
    private static func add(_ seconds: TimeInterval, to item: JoeyTimers.Item, name: String) {
        guard JoeyTimers.shared.items.contains(where: { $0.id == item.id }) else {
            LauncherHUD.show("\(name) has already finished", symbol: "timer")
            return
        }
        JoeyTimers.shared.addTime(item, seconds: seconds)
        let latest = JoeyTimers.shared.items.first(where: { $0.id == item.id })
        let when = latest?.paused != nil ? ", still paused"
            : latest.map { ", ends at \($0.ends.formatted(date: .omitted, time: .shortened))" } ?? ""
        LauncherHUD.show("\(name): \(JoeyTimers.lengthText(seconds)) more\(when)", symbol: "plus.circle")
    }

    /// Updates the headings once a second while the menu is open.
    static func refresh(_ headings: [(NSMenuItem, JoeyTimers.Item)]) {
        let now = Date()
        for (menuItem, item) in headings {
            // Use the latest end time, so it stays right if time was added elsewhere.
            let latest = JoeyTimers.shared.items.first(where: { $0.id == item.id })
            menuItem.title = latest.map { heading($0, now: now) } ?? "\(JoeyTimers.title(item)) · done"
        }
    }
}

/// In Settings, General, "Menu bar panel", under the usual-timer switch.
struct JoeyTimerMenuBarSnoozeSettings: View {
    @AppStorage(JoeyTimerMenuBarSnooze.key) private var isOn = false

    var body: some View {
        Toggle("Right-click the menu bar icon to add time to a running timer (\u{201C}Pasta \u{00B7} 3:12 left\u{201D}, 1 or 5 more minutes, Cancel)", isOn: $isOn)
            .help("While one of Joey's timers is running, a right-click or Control-click on the menu bar icon shows it with the time left, \u{201C}1 more minute\u{201D}, \u{201C}5 more minutes\u{201D} and Cancel. Up to three running timers show, soonest first. With nothing running, a right-click does what it always did.")
            .onChange(of: isOn) { _, on in
                // Make sure the listener is running as soon as it's switched on.
                if on { _ = JoeyTimerMenuBarIcon.shared }
            }
    }
}

// MARK: - Settings

/// In Settings, General, "Menu bar panel", under the saved-timer chips.
struct JoeyTimerMenuBarIconSettings: View {
    @AppStorage(JoeyTimerMenuBarIcon.key) private var isOn = false
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false

    var body: some View {
        Toggle("Right-click the menu bar icon to start the usual timer (\u{201C}Start the usual: Pasta 12 min\u{201D})", isOn: $isOn)
            .help("When a saved timer is usually started around now (on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of this time), a right-click or Control-click on the menu bar icon offers to start it. Otherwise a right-click does what it always did. \u{201C}Not today\u{201D} in that menu also hides the chips' orange ring for today.")
            .onChange(of: isOn) { _, on in
                // Make sure the listener is running as soon as it's switched on.
                if on { _ = JoeyTimerMenuBarIcon.shared }
            }
        if isOn && !presetsOn {
            Text("Needs \u{201C}Remember named timers\u{201D} in Settings, Joey, under \u{201C}Joey can set timers\u{201D}.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        }
        // Snoozing a running timer from the same right-click (JoeyTimerMenuBarSnooze, above).
        JoeyTimerMenuBarSnoozeSettings()
    }
}
