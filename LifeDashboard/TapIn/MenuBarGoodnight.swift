import SwiftUI
import AppKit

// MARK: - "Goodnight" from the menu bar panel

/// "Goodnight" from the menu bar panel (daily feature, 30 Nov, top unticked idea): in the evening a
/// small moon button sits beside Leave in the menu bar panel's Tap In row. Clicking it does the same
/// as saying "Hey Joey, goodnight", for when you don't want to talk:
/// - if "Away at bedtime" and its "goodnight starts the countdown" switch are on and it's bedtime
///   (TapIn/BedtimeGoodnight.swift), tonight's usual "Leave in…" countdown starts straight away;
/// - the Hey Joey banner shows "Goodnight" with tomorrow's first event and what's due
///   (Views/Joey/HeyJoeyGoodnight.swift), said out loud and with the screen sleeping after if those
///   goodnight switches are on. When "Show Joey on screen" is off, Joey just says the lock line.
///
/// It can only ever start the lock (BedtimeAway → TapInMenuBar → TapIn.leave(), the same as the tag);
/// it never unlocks anything and isn't shown while Tap In is Away. Off at first.
/// Mac-only settings in UserDefaults: tapIn.menuBar.goodnight (off), tapIn.menuBar.goodnight.from (21).
/// Nothing is stored or sent anywhere.
@MainActor
final class MenuBarGoodnight: ObservableObject {
    static let shared = MenuBarGoodnight()

    nonisolated static let key = "tapIn.menuBar.goodnight"
    nonisolated static let hourKey = "tapIn.menuBar.goodnight.from"

    /// A short line under the row for a few seconds after the moon is clicked.
    @Published private(set) var note: String? = nil

    private var noteToken = 0

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 21 }

    /// From the chosen hour until 4 am (the same "after midnight is still tonight" rule as the goodnight banner).
    static func isEvening(_ now: Date = Date()) -> Bool {
        let hour = Day.calendar.component(.hour, from: now)
        return hour >= fromHour || hour < 4
    }

    /// What clicking the moon does.
    func goodnight() {
        guard TapIn.shared.state != .away else { return }
        // Bedtime first, so the banner can say when it locks (same order as HeyJoey).
        var minutes: Int? = nil
        if BedtimeGoodnight.isOn {
            minutes = BedtimeAway.shared.startFromGoodnight(early: BedtimeGoodnight.early)
        }
        if HeyJoeyHUD.isOn {
            HeyJoeyGoodnight.start()
        } else if minutes != nil {
            BedtimeGoodnight.confirm()
        }
        NSSound(named: "Bottle")?.play()
        show(noteText(locking: minutes != nil))
    }

    private func noteText(locking: Bool) -> String {
        if locking, let at = TapInMenuBar.shared.leaveAt {
            return "Goodnight \u{00B7} locking at \(at.formatted(date: .omitted, time: .shortened))"
        }
        if HeyJoeyHUD.isOn {
            if BedtimeGoodnight.isOn, BedtimeAway.shared.isOn, TapInMenuBar.shared.leaveAt == nil {
                return "Goodnight \u{00B7} not bedtime yet, so nothing's locking"
            }
            return "Goodnight \u{00B7} tomorrow is at the top of the screen"
        }
        return "Not bedtime yet, so nothing's locking"
    }

    private func show(_ text: String) {
        noteToken += 1
        let mine = noteToken
        note = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if mine == self.noteToken { self.note = nil }
        }
    }
}

// MARK: - The moon button

/// The moon beside Leave in the menu bar panel's Tap In row. Shows only in the evening, while the
/// switch is on and clicking it would do something. Checks the time once a minute while the panel is open.
struct MenuBarGoodnightButton: View {
    @AppStorage(MenuBarGoodnight.key) private var isOn = false
    @AppStorage(MenuBarGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false
    @ObservedObject private var bedtime = BedtimeAway.shared
    @ObservedObject private var goodnight = MenuBarGoodnight.shared

    var body: some View {
        if isOn, hud || (bedtimeGoodnight && bedtime.isOn) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                if MenuBarGoodnight.isEvening(context.date) {
                    Button {
                        goodnight.goodnight()
                    } label: {
                        Image(systemName: "moon.stars.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(help)
                }
            }
            .fixedSize()
        }
    }

    private var help: String {
        var does: [String] = []
        if hud { does.append("shows tomorrow at the top of the screen") }
        if bedtimeGoodnight && bedtime.isOn { does.append("starts tonight's bedtime countdown if it's bedtime") }
        return "Goodnight, like saying \u{201C}Hey Joey, goodnight\u{201D}: " + does.joined(separator: ", and ")
    }
}

/// The short line under the Tap In row after the moon is clicked.
struct MenuBarGoodnightNote: View {
    @ObservedObject private var goodnight = MenuBarGoodnight.shared

    var body: some View {
        if let note = goodnight.note {
            Label {
                Text(note)
                    .lineLimit(1)
                    .monospacedDigit()
            } icon: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(.indigo)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The switch, in Settings, General, "Menu bar panel", and on the Tap In screen's Status panel.
struct MenuBarGoodnightSettings: View {
    @AppStorage(MenuBarGoodnight.key) private var isOn = false
    @AppStorage(MenuBarGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(HeyJoeyGoodnight.key) private var banner = false
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Goodnight\u{201D} moon beside Leave in the evening", isOn: $isOn)
                .help("Does the same as \u{201C}Hey Joey, goodnight\u{201D}: tomorrow's first event and what's due at the top of the screen, then tonight's bedtime countdown if that's on. For when you don't want to talk.")
            if isOn {
                Group {
                    Picker("Show it from", selection: $fromHour) {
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
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        var parts: [String] = []
        if hud {
            parts.append("Shows tomorrow in the Hey Joey banner" + (banner ? ", with your goodnight choices (say it, sleep the screen)." : "."))
        } else {
            parts.append("\u{201C}Show Joey on screen\u{201D} is off (Settings, Joey, Voice), so there's no banner.")
        }
        if bedtimeGoodnight {
            parts.append("Starts the bedtime countdown when it's bedtime; cancel it from the menu bar as usual.")
        } else {
            parts.append("To lock at bedtime too, switch on \u{201C}Hey Joey, goodnight\u{201D} starts the countdown in the Tap In screen's \u{201C}Away at bedtime\u{201D} panel.")
        }
        parts.append("Shows until 4 am. It can only lock, never unlock.")
        return parts.joined(separator: " ")
    }
}
