import SwiftUI
import AppKit

// MARK: - "Goodnight" from Shortcuts and Siri

/// "Goodnight" from Shortcuts and Siri (daily feature, 30 Nov): opening the link
/// lifedashboard://goodnight does exactly what the menu bar panel's moon does
/// (TapIn/MenuBarGoodnight.swift), which is the same as saying "Hey Joey, goodnight":
/// - if "Away at bedtime" and its "goodnight starts the countdown" switch are on and it's bedtime,
///   tonight's usual "Leave in…" countdown starts straight away;
/// - the Hey Joey banner shows "Goodnight" with tomorrow's first event and what's due.
/// A small bubble then says what happened ("Goodnight · locking at 11:42 pm").
///
/// So a Shortcut with one "Open URLs" action can say goodnight: run it from the Shortcuts menu,
/// call it "Goodnight" so "Hey Siri, goodnight" on the Mac runs it, or start it from a Sleep Focus
/// automation. It doesn't bring a window up.
///
/// It can only ever start the lock (the same way as the tag), never unlocks anything, and does
/// nothing while Tap In is Away. Off at first; while it's off the link does nothing.
/// Mac-only settings in UserDefaults: tapIn.shortcut.goodnight (off),
/// tapIn.shortcut.goodnight.from (21; 0 = any time), tapIn.shortcut.goodnight.last (when it last ran).
/// Nothing is stored or sent anywhere else.
@MainActor
enum ShortcutGoodnight {
    nonisolated static let key = "tapIn.shortcut.goodnight"
    nonisolated static let hourKey = "tapIn.shortcut.goodnight.from"
    nonisolated static let lastKey = "tapIn.shortcut.goodnight.last"

    /// The link to put in the Shortcut.
    static let link = "lifedashboard://goodnight"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 21 }

    /// True for lifedashboard://goodnight.
    nonisolated static func matches(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "lifedashboard" && url.host?.lowercased() == "goodnight"
    }

    /// From the chosen hour until 4 am (after midnight still counts as tonight, like the moon).
    /// "Any time" (0) always counts.
    static func isEvening(_ now: Date = Date()) -> Bool {
        let from = fromHour
        guard from > 0 else { return true }
        let hour = Day.calendar.component(.hour, from: now)
        return hour >= from || hour < 4
    }

    /// True when goodnight would do something: the banner is on, or bedtime can lock.
    private static var wouldDoSomething: Bool {
        HeyJoeyHUD.isOn || (BedtimeGoodnight.isOn && BedtimeAway.shared.isOn)
    }

    /// What opening the link does.
    static func open() {
        // While Away the link does nothing at all, quietly.
        guard TapIn.shared.state != .away else { return }
        guard isOn else {
            LauncherHUD.show("Goodnight from Shortcuts is off \u{00B7} Tap In screen, Status", symbol: "moon.zzz")
            return
        }
        guard isEvening() else {
            LauncherHUD.show("Goodnight works from \(MenuBarTomorrow.hourLabel(fromHour))", symbol: "moon.zzz")
            return
        }
        guard wouldDoSomething else {
            LauncherHUD.show("Nothing to do: the Hey Joey banner and bedtime goodnight are both off", symbol: "moon.zzz")
            return
        }
        UserDefaults.standard.set(Date(), forKey: lastKey)
        MenuBarGoodnight.shared.goodnight()
        LauncherHUD.show(MenuBarGoodnight.shared.note ?? "Goodnight", symbol: "moon.stars.fill")
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the menu bar moon's.
struct ShortcutGoodnightSettings: View {
    @AppStorage(ShortcutGoodnight.key) private var isOn = false
    @AppStorage(ShortcutGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Goodnight\u{201D} from Shortcuts and Siri", isOn: $isOn)
                .toggleStyle(.switch)
                .help("Opening \(ShortcutGoodnight.link) does the same as \u{201C}Hey Joey, goodnight\u{201D} and the menu bar's moon: tomorrow at the top of the screen, then tonight's bedtime countdown if that's on.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(ShortcutGoodnight.link)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        Button(copied ? "Copied" : "Copy link") { copy() }
                            .controlSize(.small)
                        Button("Open Shortcuts") { openShortcuts() }
                            .controlSize(.small)
                            .help("Starts a new shortcut in the Shortcuts app")
                    }
                    Picker("Works from", selection: $fromHour) {
                        Text("any time").tag(0)
                        ForEach(17...23, id: \.self) { hour in
                            Text(MenuBarTomorrow.hourLabel(hour)).tag(hour)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = UserDefaults.standard.object(forKey: ShortcutGoodnight.lastKey) as? Date {
                        Text("Last used \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ShortcutGoodnight.link, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }

    private func openShortcuts() {
        if let url = URL(string: "shortcuts://create-shortcut") {
            NSWorkspace.shared.open(url)
        }
    }

    private var note: String {
        var parts: [String] = ["In Shortcuts, make a shortcut with one \u{201C}Open URLs\u{201D} action and paste the link. Name it \u{201C}Goodnight\u{201D} and \u{201C}Hey Siri, goodnight\u{201D} runs it, or start it from a Sleep Focus automation."]
        if hud {
            parts.append("Shows tomorrow in the Hey Joey banner, with your goodnight choices.")
        } else {
            parts.append("\u{201C}Show Joey on screen\u{201D} is off (Settings, Joey, Voice), so there's no banner.")
        }
        if bedtimeGoodnight {
            parts.append("Starts the bedtime countdown when it's bedtime; cancel it from the menu bar as usual.")
        } else {
            parts.append("To lock at bedtime too, switch on \u{201C}Hey Joey, goodnight\u{201D} starts the countdown in the \u{201C}Away at bedtime\u{201D} panel.")
        }
        parts.append("It can only lock, never unlock, and does nothing while you're Away.")
        return parts.joined(separator: " ")
    }
}
