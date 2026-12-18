import SwiftUI

// MARK: - "Goodnight" on the welcome screen

/// "Goodnight" on the welcome screen (daily feature, 30 Nov, top unticked idea in the ideas list; the
/// welcome screen's twin of the menu bar panel's moon in TapIn/MenuBarGoodnight.swift and ⌘K's
/// "goodnight" in Services/Launcher/GoodnightPalette.swift).
///
/// In the evening a small "Goodnight" chip with a moon sits at the end of the welcome screen's
/// Quick actions (or just under the greeting, if Quick actions is hidden). Clicking it, or pressing N,
/// does the same as "Hey Joey, goodnight" through MenuBarGoodnight.goodnight():
/// - if "Away at bedtime" and its "goodnight starts the countdown" switch are on and it's bedtime,
///   tonight's usual "Leave in…" countdown starts straight away (cancel it from the menu bar);
/// - the Hey Joey banner shows "Goodnight" with tomorrow's first event and what's due.
/// The chip then shows what happened for a moment and the welcome screen goes away, so the banner
/// at the top of the screen can be read.
///
/// It can only ever start the lock (the same path as the tag), never unlocks anything, and only
/// shows while home, in the evening and when it would do something. Off at first.
/// Mac-only settings in UserDefaults: welcome.goodnight (off), welcome.goodnight.from (21).
/// Switch on the Tap In screen, "Customise the welcome screen". Nothing is stored or sent anywhere.
enum WelcomeGoodnight {
    static let key = "welcome.goodnight"
    static let hourKey = "welcome.goodnight.from"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 21 }

    /// From the chosen hour until 4 am (after midnight is still tonight, like the menu bar's moon).
    static func isEvening(_ now: Date = Date()) -> Bool {
        let hour = Day.calendar.component(.hour, from: now)
        return hour >= fromHour || hour < 4
    }

    /// Whether clicking would do anything at all: the banner, or the bedtime countdown.
    @MainActor
    static var wouldDoSomething: Bool {
        let hud = UserDefaults.standard.object(forKey: HeyJoeyHUD.key) as? Bool ?? true
        return hud || (BedtimeGoodnight.isOn && BedtimeAway.shared.isOn)
    }

    /// Whether the chip is showing right now (also what the N key checks).
    @MainActor
    static var isShowing: Bool {
        isOn && wouldDoSomething && isEvening() && TapIn.shared.state != .away
    }

    /// What the chip and the N key do: goodnight, then the welcome screen goes after a moment.
    @MainActor
    static func goodnight() {
        MenuBarGoodnight.shared.goodnight()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2200))
            WelcomeWindow.shared.hide()
        }
    }
}

// MARK: - The chip

/// The moon chip. Checks the time once a minute while the welcome screen is up.
struct WelcomeGoodnightChip: View {
    @AppStorage(WelcomeGoodnight.key) private var isOn = false
    @AppStorage(WelcomeGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false
    @ObservedObject private var bedtime = BedtimeAway.shared
    @ObservedObject private var goodnight = MenuBarGoodnight.shared
    @ObservedObject private var tapIn = TapIn.shared
    @State private var hovering = false
    @State private var clicked = false

    var body: some View {
        if isOn, tapIn.state != .away, hud || (bedtimeGoodnight && bedtime.isOn) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                if WelcomeGoodnight.isEvening(context.date) {
                    chip
                }
            }
            .fixedSize()
        }
    }

    private var chip: some View {
        Button {
            guard !clicked else { return }
            clicked = true
            WelcomeGoodnight.goodnight()
        } label: {
            Label {
                Text(clicked ? (goodnight.note ?? "Goodnight") : "Goodnight")
                    .lineLimit(1)
                    .monospacedDigit()
            } icon: {
                Image(systemName: clicked ? "moon.zzz.fill" : "moon.stars.fill")
                    .foregroundStyle(.indigo)
            }
            .font(.body.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule().fill(Color.primary.opacity(hovering ? 0.14 : 0.07))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .animation(.easeOut(duration: 0.2), value: clicked)
        .help(help)
        .accessibilityLabel("Goodnight")
    }

    private var help: String {
        var does: [String] = []
        if hud { does.append("shows tomorrow at the top of the screen") }
        if bedtimeGoodnight && bedtime.isOn { does.append("starts tonight's bedtime countdown if it's bedtime") }
        return "Goodnight, like saying \u{201C}Hey Joey, goodnight\u{201D}: " + does.joined(separator: ", and ") + ". Press N."
    }
}

// MARK: - Settings

/// The switch, inside "Customise the welcome screen" on the Tap In screen.
struct WelcomeGoodnightSettings: View {
    @AppStorage(WelcomeGoodnight.key) private var isOn = false
    @AppStorage(WelcomeGoodnight.hourKey) private var fromHour = 21
    @AppStorage(HeyJoeyHUD.key) private var hud = true
    @AppStorage(BedtimeGoodnight.key) private var bedtimeGoodnight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("A \u{201C}Goodnight\u{201D} button in the evening", systemImage: "moon.stars")
            }
            .help("At the end of Quick actions (or under the greeting if Quick actions is hidden). Does the same as \u{201C}Hey Joey, goodnight\u{201D}; N does it too.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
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
                .padding(.leading, 22)
            }
        }
    }

    private var note: String {
        var parts: [String] = []
        if hud {
            parts.append("Shows tomorrow in the Hey Joey banner, then the welcome screen goes so you can read it.")
        } else {
            parts.append("\u{201C}Show Joey on screen\u{201D} is off (Settings, Joey, Voice), so there's no banner.")
        }
        if bedtimeGoodnight {
            parts.append("Starts the bedtime countdown when it's bedtime; cancel it from the menu bar as usual.")
        } else {
            parts.append("To lock at bedtime too, switch on \u{201C}Hey Joey, goodnight\u{201D} starts the countdown in the \u{201C}Away at bedtime\u{201D} panel.")
        }
        parts.append("Shows until 4 am. Press N for it. It can only lock, never unlock.")
        return parts.joined(separator: " ")
    }
}
