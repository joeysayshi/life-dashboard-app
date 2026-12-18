import SwiftUI
import AppKit

// MARK: - "Goodnight" in the ⌘K box

/// "Goodnight" in the ⌘K box (daily feature, 30 Nov, top unticked idea): type "goodnight" (or
/// "night", "bed", "sleep") in the search box in the evening and a "Goodnight" row comes up.
/// Return does exactly what the menu bar panel's moon does (TapIn/MenuBarGoodnight.swift), which is
/// the same as saying "Hey Joey, goodnight":
/// - if "Away at bedtime" and its "goodnight starts the countdown" switch are on and it's bedtime,
///   tonight's usual "Leave in…" countdown starts straight away;
/// - the Hey Joey banner shows "Goodnight" with tomorrow's first event and what's due.
/// A small bubble then says what happened ("Goodnight · locking at 11:42 pm").
///
/// It can only ever start the lock (the same way as the tag), never unlocks anything, and isn't
/// offered while Tap In is Away (the search box refuses then anyway). Off at first.
/// Mac-only settings in UserDefaults: palette.goodnight (off), palette.goodnight.from (21).
/// Nothing is stored or sent anywhere.
@MainActor
enum GoodnightPalette {
    nonisolated static let key = "palette.goodnight"
    nonisolated static let hourKey = "palette.goodnight.from"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 21 }

    /// From the chosen hour until 4 am (after midnight still counts as tonight, like the moon).
    static func isEvening(_ now: Date = Date()) -> Bool {
        let hour = Day.calendar.component(.hour, from: now)
        return hour >= fromHour || hour < 4
    }

    /// True when Return on the row would do something: the banner is on, or bedtime can lock.
    private static var wouldDoSomething: Bool {
        HeyJoeyHUD.isOn || (BedtimeGoodnight.isOn && BedtimeAway.shared.isOn)
    }

    /// The row, when it's switched on, it's the evening and Tap In is home.
    static func paletteCommands() -> [PaletteCommand] {
        guard isOn, isEvening(), wouldDoSomething, TapIn.shared.state != .away else { return [] }
        return [
            PaletteCommand(id: "tapin.goodnight", title: "Goodnight", subtitle: subtitle,
                           symbol: "moon.stars.fill", group: "Actions",
                           keywords: "goodnight good night nite bed bedtime sleep tomorrow tap in away lock hey joey",
                           accessory: "Tap In", verb: "Say Goodnight") {
                // Let the box close first, so the banner and the bubble aren't hidden behind it.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard TapIn.shared.state != .away else { return }
                    MenuBarGoodnight.shared.goodnight()
                    LauncherHUD.show(MenuBarGoodnight.shared.note ?? "Goodnight", symbol: "moon.stars.fill")
                }
            }
        ]
    }

    /// What Return will do, in a few words.
    private static var subtitle: String {
        var does: [String] = []
        if HeyJoeyHUD.isOn { does.append("Tomorrow at the top of the screen") }
        if BedtimeGoodnight.isOn && BedtimeAway.shared.isOn {
            does.append(does.isEmpty ? "Starts the bedtime countdown if it's bedtime" : "then the bedtime countdown if it's bedtime")
        }
        return "Like \u{201C}Hey Joey, goodnight\u{201D}: " + does.joined(separator: ", ")
    }
}

// MARK: - Settings

/// The switch, in Settings, Search, "Tap In from the search box".
struct GoodnightPaletteSettings: View {
    @AppStorage(GoodnightPalette.key) private var isOn = false
    @AppStorage(GoodnightPalette.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Type \u{201C}goodnight\u{201D} to say goodnight", isOn: $isOn)
                .help("A \u{201C}Goodnight\u{201D} row in the evening that does the same as \u{201C}Hey Joey, goodnight\u{201D} and the menu bar's moon: tomorrow at the top of the screen, then tonight's bedtime countdown if that's on.")
            if isOn {
                Group {
                    Picker("Offer it from", selection: $fromHour) {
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
            parts.append("Shows tomorrow in the Hey Joey banner, with your goodnight choices.")
        } else {
            parts.append("\u{201C}Show Joey on screen\u{201D} is off (Settings, Joey, Voice), so there's no banner.")
        }
        if bedtimeGoodnight {
            parts.append("Starts the bedtime countdown when it's bedtime; cancel it from the menu bar as usual.")
        } else {
            parts.append("To lock at bedtime too, switch on \u{201C}Hey Joey, goodnight\u{201D} starts the countdown in the Tap In screen's \u{201C}Away at bedtime\u{201D} panel.")
        }
        if !hud && !bedtimeGoodnight {
            parts.append("With both off the row won't show, because it wouldn't do anything.")
        }
        parts.append("Shows until 4 am. It can only lock, never unlock.")
        return parts.joined(separator: " ")
    }
}
