import SwiftUI
import AppKit

// MARK: - The usual timer in the Dock icon's menu (13 Dec daily feature)

/// A right-click (or Control-click, or a long press) on the Life Dashboard Dock icon offers
/// "Start the usual: Pasta · 12 min" at the top of the Dock menu when a saved timer is usually
/// started around this time of day, so the usual pasta timer starts straight from the Dock.
///
/// - "Usual" is the same rule as the menu bar icon's right-click menu (JoeyTimerMenuBarIcon.swift),
///   the soft orange ring on the saved-timer chips and the welcome screen's "Pasta timer?"
///   (TapIn/WelcomeAskTimer.swift): started on at least two days in the last four weeks within
///   45 minutes of now, not running and not started in the last three hours.
/// - Below it: a quiet line saying when you usually start it, "Start with 1 minute more" (and less),
///   and "Not today", which is the same as the chips' "No ring today", so it hides the ring on Today,
///   in the panel and in the menu bar icon's menu too.
/// - When nothing is usual around now (or this is off), the Dock menu is exactly what it was before.
///   In "Menu bar only" mode there is no Dock icon, so there's nothing to show.
///
/// Needs "Remember named timers" on, since the usual timer comes from that list. Switch
/// UserDefaults dock.menu.usualTimer (off at first), in Settings, General, "Menu bar panel",
/// under the menu bar icon's right-click switch. Uses only the start times already kept on this
/// Mac; nothing goes online and Tap In isn't touched.
@MainActor
enum JoeyTimerDockMenu {
    nonisolated static let key = "dock.menu.usualTimer"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// The menu handed to the Dock. It's kept here until the next one is made, so its items are
    /// still around when one is chosen. Only touched on the main thread.
    nonisolated(unsafe) static var current: NSMenu?

    /// The saved timer to offer now, or nil. Names closed with "No ring today" are left out.
    static func usual(now: Date = Date()) -> WelcomeAskTimer.Starter? {
        guard isOn, JoeyTimers.isOn else { return nil }
        return WelcomeAskTimer.usual(now: now, skip: JoeyTimerChips.usualClosedToday)
    }

    /// Makes the extra items for the Dock menu in `current`, or sets it to nil to leave the Dock
    /// menu as it always was. Called by AppDelegate.applicationDockMenu each time it opens.
    static func refresh() {
        guard let starter = usual() else {
            current = nil
            return
        }
        let preset = starter.preset
        let name = JoeyTimerChips.shortName(preset)
        let length = JoeyTimers.lengthText(preset.seconds)
        let time = starter.usual.formatted(date: .omitted, time: .shortened)

        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(UsualTimerDockMenuItem(title: "Start the usual: \(name) · \(length)") {
            JoeyTimerChips.start(preset)
        })

        let why = NSMenuItem(title: "Usually around \(time), \(starter.days) days lately", action: nil, keyEquivalent: "")
        why.isEnabled = false
        menu.addItem(why)

        menu.addItem(UsualTimerDockMenuItem(title: "Start with 1 minute more") {
            JoeyTimerChips.start(preset, extra: 60)
        })
        if preset.seconds > 60 {
            menu.addItem(UsualTimerDockMenuItem(title: "Start with 1 minute less") {
                JoeyTimerChips.start(preset, extra: -60)
            })
        }
        // The same as the chips' "No ring today": this timer isn't offered again until tomorrow.
        menu.addItem(UsualTimerDockMenuItem(title: "Not today") {
            JoeyTimerChips.noRingToday(preset)
            LauncherHUD.show("\(name) won't be offered again today", symbol: "moon.zzz")
        })
        current = menu
    }
}

/// A Dock menu item that runs a closure when chosen.
private final class UsualTimerDockMenuItem: NSMenuItem {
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

// MARK: - Settings

/// In Settings, General, "Menu bar panel", under the menu bar icon's right-click switch.
struct JoeyTimerDockMenuSettings: View {
    @AppStorage(JoeyTimerDockMenu.key) private var isOn = false
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false
    @AppStorage(MenuBarMode.key) private var menuBarOnly = false

    var body: some View {
        Toggle("Right-click the Dock icon to start the usual timer (\u{201C}Start the usual: Pasta 12 min\u{201D})", isOn: $isOn)
            .help("When a saved timer is usually started around now (on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of this time), the Dock icon's right-click menu offers to start it at the top. Otherwise the Dock menu is the same as always. \u{201C}Not today\u{201D} there also hides the chips' orange ring for today.")
        if isOn && !presetsOn {
            Text("Needs \u{201C}Remember named timers\u{201D} in Settings, Joey, under \u{201C}Joey can set timers\u{201D}.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        } else if isOn && menuBarOnly {
            Text("There's no Dock icon while \u{201C}Menu bar only\u{201D} is on; the menu bar icon's right-click does the same.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        }
    }
}
