import SwiftUI

// MARK: - Free time today and what to wear (overnight, 12–13 Dec)

/// Free time: the gaps of half an hour or more between now and the end of your day (6 pm, or 10 pm
/// once it's past 6) that have nothing on the calendar, with a "Focus" button on a gap that starts
/// now. Read from the calendar events Today already has (only with Calendar access). Switch
/// today.freeTime (off), in Settings, General, "Today screen extras".
///
/// What to wear: a few words from today's forecast under the weather at the top of Today
/// ("T-shirt weather", "Bring a jacket", "Take an umbrella"), and Joey answers "what should I wear?"
/// instantly. Switch today.wearHint (off).
enum TodayFreeTime {
    static let key = "today.freeTime"
    static let wearKey = "today.wearHint"

    struct Gap: Identifiable, Hashable {
        var start: Date
        var end: Date
        var id: Date { start }
        var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    }

    /// Gaps of 30 minutes or more from now to the end of the day.
    static func gaps(events: [AgendaEvent], now: Date = Date()) -> [Gap] {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: now)
        let endHour = hour >= 18 ? 22 : 18
        guard hour < 22, let dayEnd = cal.date(bySettingHour: endHour, minute: 0, second: 0, of: now) else { return [] }
        let busy = events
            .filter { !$0.isAllDay && $0.end > now && $0.start < dayEnd }
            .map { (max($0.start, now), min($0.end, dayEnd)) }
            .sorted { $0.0 < $1.0 }
        var gaps: [Gap] = []
        var cursor = now
        for (start, end) in busy {
            if start.timeIntervalSince(cursor) >= 30 * 60 { gaps.append(Gap(start: cursor, end: start)) }
            cursor = max(cursor, end)
        }
        if dayEnd.timeIntervalSince(cursor) >= 30 * 60 { gaps.append(Gap(start: cursor, end: dayEnd)) }
        return gaps
    }

    static func length(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h\(minutes % 60 == 0 ? "" : " \(minutes % 60) min")" : "\(minutes) min"
    }

    /// A few words on what to wear, from the temperature now, today's high and the chance of rain.
    static func wear(now temperature: Double, high: Double?, low: Double?, rain: Int?) -> String {
        var parts: [String] = []
        let warmest = high ?? temperature
        let coolest = min(low ?? temperature, temperature)
        switch warmest {
        case 30...: parts.append("Hot: light clothes and sunscreen")
        case 24..<30: parts.append("T-shirt weather")
        case 18..<24: parts.append(coolest < 14 ? "T-shirt, with a layer for later" : "Light layers")
        case 10..<18: parts.append("Bring a jacket")
        default: parts.append("Coat weather")
        }
        if let rain, rain >= 50 { parts.append("take an umbrella") }
        else if let rain, rain >= 30 { parts.append("maybe an umbrella") }
        return parts.joined(separator: ", ")
    }
}

/// The Today panel.
struct TodayFreeTimePanel: View {
    @EnvironmentObject var agenda: CalendarService
    @ObservedObject private var timer = FocusTimer.shared

    var body: some View {
        if agenda.eventAccess == .granted {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let gaps = TodayFreeTime.gaps(events: agenda.events, now: context.date)
                Panel("Free time") {
                    if !gaps.isEmpty {
                        Text(TodayFreeTime.length(gaps.reduce(0) { $0 + $1.minutes }) + " in all")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } content: {
                    if gaps.isEmpty {
                        Text("No gaps of half an hour or more left today.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(gaps.prefix(5)) { gap in
                                HStack(spacing: 8) {
                                    let startsNow = gap.start.timeIntervalSince(context.date) < 60
                                    Text(startsNow ? "Now" : gap.start.formatted(date: .omitted, time: .shortened))
                                        .font(.callout.weight(.medium))
                                        .frame(minWidth: 64, alignment: .leading)
                                    Text("to \(gap.end.formatted(date: .omitted, time: .shortened))")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 6)
                                    Text(TodayFreeTime.length(gap.minutes))
                                        .font(.stat(13))
                                        .monospacedDigit()
                                    if startsNow, timer.status == .idle {
                                        let block = min(gap.minutes, 50)
                                        Button("Focus \(block)") { FocusTimer.shared.start(minutes: block) }
                                            .controlSize(.small)
                                            .help("Start a \(block)-minute focus block now")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
