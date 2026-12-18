import SwiftUI

// MARK: - "Goodnight" on the iPhone's Mac screen (the web page)

/// "Goodnight" on the Mac screen web page (daily feature, 30 Nov, top unticked idea): in the
/// evening a small moon sits in the page's top bar, beside the "✓ 3" Due today button. Tapping it
/// does exactly what the menu bar panel's moon does (TapIn/MenuBarGoodnight.swift), which is the
/// same as saying "Hey Joey, goodnight":
/// - if "Away at bedtime" and its "goodnight starts the countdown" switch are on and it's bedtime,
///   tonight's usual "Leave in…" countdown starts straight away (cancel it from the menu bar);
/// - the Hey Joey banner shows "Goodnight" with tomorrow's first event and what's due.
/// The page then shows a short line saying what happened ("Goodnight · locking at 11:42 pm").
///
/// Two methods, goodnight.get and goodnight.do, are the only extra things a paired browser can ask
/// for, and only while "Goodnight on the Mac screen web page" is on (UserDefaults remote.goodnight,
/// off at first). They go through the same pairing key, replay guard and sealed answers as the
/// screen. It can only ever start the lock (the same way as the tag), never unlocks anything, and
/// does nothing while Tap In is Away. Nothing new is stored or sent anywhere.
/// Settings, iPhone, "Web page": remote.goodnight (off), remote.goodnight.from (21).
@MainActor
enum RemoteGoodnight {
    nonisolated static let key = "remote.goodnight"
    nonisolated static let hourKey = "remote.goodnight.from"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 21 }

    /// From the chosen hour until 4 am (after midnight still counts as tonight, like the moon).
    static func isEvening(_ now: Date = Date()) -> Bool {
        let hour = Day.calendar.component(.hour, from: now)
        return hour >= fromHour || hour < 4
    }

    /// True when tapping the moon would do something: the banner is on, or bedtime can lock.
    private static var wouldDoSomething: Bool {
        HeyJoeyHUD.isOn || (BedtimeGoodnight.isOn && BedtimeAway.shared.isOn)
    }

    /// True when the page should show the moon right now.
    private static var showsNow: Bool {
        isOn && isEvening() && wouldDoSomething && TapIn.shared.state != .away
    }

    /// What the page gets back. When the switch is off only on = false is sent, nothing else.
    struct Answer: Codable, Equatable {
        var on: Bool
        /// Show the moon now (the evening, home, and it would do something).
        var show: Bool = false
        /// What a tap does, for the button's label: "Tomorrow at the top of the screen, then…".
        var hint: String = ""
        /// After goodnight.do: "Goodnight · locking at 11:42 pm".
        var note: String? = nil
    }

    /// The two methods the page uses. Returns nil for any other method.
    static func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "goodnight.get":
            return try JSONValue.from(answer())
        case "goodnight.do":
            guard isOn else { return try JSONValue.from(Answer(on: false)) }
            guard TapIn.shared.state != .away else { throw LinkError("The Mac is already locked.") }
            guard isEvening() else { throw LinkError("It isn't evening on the Mac yet.") }
            guard wouldDoSomething else {
                throw LinkError("Goodnight wouldn't do anything: the Hey Joey banner and bedtime locking are both off on the Mac.")
            }
            MenuBarGoodnight.shared.goodnight()
            var now = answer()
            now.note = MenuBarGoodnight.shared.note ?? "Goodnight"
            return try JSONValue.from(now)
        default:
            return nil
        }
    }

    private static func answer() -> Answer {
        guard isOn else { return Answer(on: false) }
        return Answer(on: true, show: showsNow, hint: hint)
    }

    /// What a tap will do, in a few words.
    private static var hint: String {
        var does: [String] = []
        if HeyJoeyHUD.isOn { does.append("tomorrow at the top of the Mac's screen") }
        if BedtimeGoodnight.isOn && BedtimeAway.shared.isOn {
            does.append(does.isEmpty ? "starts the bedtime countdown if it's bedtime" : "then the bedtime countdown if it's bedtime")
        }
        return "Goodnight: " + does.joined(separator: ", ")
    }
}

// MARK: - Settings

/// The switch, in Settings, iPhone, "Web page", under the Due today ones.
struct RemoteGoodnightSettings: View {
    @AppStorage(RemoteGoodnight.key) private var isOn = false
    @AppStorage(RemoteGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false

    var body: some View {
        Group {
            Toggle("\u{201C}Goodnight\u{201D} moon on the iPhone (the app's Mac tab and the web page) in the evening", isOn: $isOn)
                .help("A moon in the web page's top bar that does the same as \u{201C}Hey Joey, goodnight\u{201D} and the menu bar's moon: tomorrow at the top of the screen, then tonight's bedtime countdown if that's on. Off at first.")
            if isOn {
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
            parts.append("With both off the moon won't show, because it wouldn't do anything.")
        }
        parts.append("Shows until 4 am, only while you're tapped in. It can only lock, never unlock.")
        return parts.joined(separator: " ")
    }
}
