import SwiftUI

/// A small countdown to the next calendar event beside the menu bar icon ("📅 25m"),
/// and a "Next up" line in the menu bar panel. Both are off until switched on in
/// Settings, General, "Menu bar panel". Reads today's events from CalendarService only.
enum MenuBarNextEvent {
    static let iconKey = "menuBar.nextEvent"        // countdown beside the icon (off)
    static let windowKey = "menuBar.nextEventWithin" // only within this many minutes (60)
    static let panelKey = "menuBar.nextEventRow"     // "Next up" line in the panel (off)

    /// The next timed event that hasn't started yet, today.
    @MainActor
    static func next(now: Date) -> AgendaEvent? {
        CalendarService.shared.events.first { !$0.isAllDay && $0.start > now }
    }

    /// "25m", "1h 5m".
    static func short(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}

/// Beside the menu bar icon: a calendar glyph and the minutes until the next event,
/// only when it starts within the chosen window.
struct MenuBarNextEventView: View {
    @AppStorage(MenuBarNextEvent.iconKey) private var isOn = false
    @AppStorage(MenuBarNextEvent.windowKey) private var within = 60
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        if isOn {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let event = MenuBarNextEvent.next(now: context.date),
                   event.start.timeIntervalSince(context.date) <= Double(within) * 60 {
                    HStack(spacing: 1) {
                        Image(systemName: "calendar")
                        Text(MenuBarNextEvent.short(event.start.timeIntervalSince(context.date)))
                            .monospacedDigit()
                    }
                    .accessibilityLabel("\(event.title) in \(MenuBarNextEvent.short(event.start.timeIntervalSince(context.date)))")
                }
            }
        }
    }
}

/// In the menu bar panel: "Next up: Dentist at 3:00 pm, in 25m".
struct MenuBarNextEventRow: View {
    @AppStorage(MenuBarNextEvent.panelKey) private var isOn = false
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        if isOn {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let event = MenuBarNextEvent.next(now: context.date) {
                    HStack(spacing: 6) {
                        Circle().fill(event.color).frame(width: 7, height: 7)
                        Text("Next up: ").foregroundStyle(.secondary)
                            + Text(event.title).fontWeight(.medium)
                        Spacer(minLength: 4)
                        Text("\(event.start.formatted(date: .omitted, time: .shortened)) · in \(MenuBarNextEvent.short(event.start.timeIntervalSince(context.date)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.callout)
                    .lineLimit(1)
                    .help(event.location.isEmpty ? event.calendarName : "\(event.calendarName) · \(event.location)")
                }
            }
        }
    }
}

/// The switches, in Settings, General, "Menu bar panel".
struct MenuBarNextEventSettings: View {
    @AppStorage(MenuBarNextEvent.iconKey) private var isOn = false
    @AppStorage(MenuBarNextEvent.windowKey) private var within = 60
    @AppStorage(MenuBarNextEvent.panelKey) private var row = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Countdown to your next calendar event beside the menu bar icon", isOn: $isOn)
                .help("A calendar glyph and the minutes left, e.g. 25m. Uses today's events from Calendar on this Mac.")
            if isOn {
                Picker("Show it when the event is within", selection: $within) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                    Text("Any time today").tag(24 * 60)
                }
                .frame(maxWidth: 360)
            }
            Toggle("\"Next up\" line in the panel with the next event and how long until it", isOn: $row)
        }
    }
}
