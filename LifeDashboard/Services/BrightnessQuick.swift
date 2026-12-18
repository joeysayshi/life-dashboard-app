import SwiftUI
import Combine

// MARK: - Quick brightness changes

/// "Dim for the evening", "Dim for the night", "Day brightness" and "Back on schedule": quick ways to
/// use Brightness by time of day without opening the Control screen. They show as buttons under the
/// brightness slider on the welcome screen (switch in the Control screen's "Brightness by time of day"
/// panel) and as commands in ⌘K. A hold lasts until the schedule next goes as dim or dimmer, or the
/// morning; "Back on schedule" ends it early. Nothing goes online; Tap In is not touched.
extension BrightnessSchedule {

    /// What a part of the day's button says: "Dim for the evening", or "Day brightness" for the bright one.
    func quickTitle(for period: Period, titleCase: Bool = false) -> String {
        let current = DisplayBrightness.shared.level
        if period.id == 0 || period.level > current + 0.02 {
            return titleCase ? "\(period.name) Brightness" : "\(period.name) brightness"
        }
        return titleCase ? "Dim for the \(period.name)" : "Dim for the \(period.name.lowercased())"
    }

    /// The small line under a quick button or command: how bright, and until when.
    func quickDetail(for period: Period, now: Date = Date()) -> String {
        let percent = Self.percent(period.level)
        guard isOn else { return "Sets the display to \(percent)" }
        let end = holdEnd(for: period, after: now)
        let today = Calendar.current.isDate(end.date, inSameDayAs: now)
        return "\(percent) until \(end.period.name) at \(Self.time(end.date))\(today ? "" : " tomorrow")"
    }

    // MARK: ⌘K

    /// "Dim for the Evening", "Dim for the Night", "Day Brightness", "Back on Schedule" and
    /// "Brightness by Time of Day" in the search box.
    static func paletteCommands() -> [PaletteCommand] {
        let schedule = BrightnessSchedule.shared
        let keywords = "brightness display screen studio dim dimmer darker brighter evening night day schedule time"
        var list: [PaletteCommand] = []
        if DisplayBrightness.shared.available {
            for period in schedule.periods {
                let holding = schedule.held?.id == period.id
                list.append(PaletteCommand(id: "brightness.hold.\(period.id)",
                                           title: schedule.quickTitle(for: period, titleCase: true),
                                           subtitle: holding ? "Holding now: \(schedule.headline())" : schedule.quickDetail(for: period),
                                           symbol: period.symbol, group: "Display", keywords: keywords,
                                           accessory: "Brightness", verb: "Set", keepsOpen: false) {
                    BrightnessSchedule.shared.hold(period.id)
                })
            }
            if schedule.isOn, schedule.pausedUntil != nil {
                let now = Date()
                list.append(PaletteCommand(id: "brightness.resume", title: "Back on Schedule",
                                           subtitle: "\(schedule.period(at: now).name) now, \(Self.percent(schedule.level(at: now)))",
                                           symbol: "arrow.clockwise", group: "Display",
                                           keywords: keywords + " resume normal back undo",
                                           accessory: "Brightness", verb: "Resume") {
                    BrightnessSchedule.shared.backOnSchedule()
                })
            }
        }
        list.append(PaletteCommand(id: "brightness.schedule", title: "Brightness by Time of Day",
                                   subtitle: schedule.isOn ? schedule.headline() : "Off: switch it on on the Control screen",
                                   symbol: "sun.horizon.fill", group: "Display", keywords: keywords + " settings",
                                   accessory: "Brightness", verb: "Open") {
            Router.shared.pane = .control
            TapIn.openMainWindow()
        })
        return list
    }
}

// MARK: - Welcome screen

/// Under the brightness slider on the welcome screen: what the schedule is doing, and buttons for
/// the other parts of the day ("Dim for the evening") and "Back on schedule".
/// Only shows when Brightness by time of day is on and its "Quick buttons" switch is on.
struct WelcomeBrightnessRow: View {
    @ObservedObject private var schedule = BrightnessSchedule.shared
    @ObservedObject private var display = DisplayBrightness.shared
    @State private var now = Date()
    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        if schedule.isOn, schedule.showOnWelcome, display.available {
            VStack(alignment: .leading, spacing: 8) {
                Label(schedule.headline(now: now), systemImage: schedule.held?.symbol ?? schedule.period(at: now).symbol)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(choices) { period in
                        WelcomeBrightnessChip(title: schedule.quickTitle(for: period),
                                              detail: schedule.quickDetail(for: period, now: now),
                                              symbol: period.symbol) {
                            schedule.hold(period.id)
                            now = Date()
                        }
                    }
                    if schedule.pausedUntil != nil {
                        WelcomeBrightnessChip(title: "Back on schedule",
                                              detail: "\(schedule.period(at: now).name), \(BrightnessSchedule.percent(schedule.level(at: now)))",
                                              symbol: "arrow.clockwise") {
                            schedule.backOnSchedule()
                            now = Date()
                        }
                    }
                }
            }
            .frame(maxWidth: 460, alignment: .leading)
            .onReceive(clock) { now = $0 }
        }
    }

    /// The parts of the day worth a button: not the one the display is already on.
    private var choices: [BrightnessSchedule.Period] {
        let onNow = schedule.held?.id ?? (schedule.pausedUntil == nil ? schedule.period(at: now).id : -1)
        return schedule.periods.filter { $0.id != onNow }
    }
}

private struct WelcomeBrightnessChip: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.callout)
                    .foregroundStyle(hovering ? Theme.accent : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.1 : 0.04))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help("\(title): \(detail)")
        .accessibilityLabel("\(title), \(detail)")
    }
}
