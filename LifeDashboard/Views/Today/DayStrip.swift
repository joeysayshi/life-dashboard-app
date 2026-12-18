import SwiftUI

/// The whole day on one line: a band of sky from midnight to midnight coloured by the
/// real sunrise and sunset, a marker for now, calendar events underneath and focus
/// blocks along the band's lower edge.
struct DayStrip: View {
    var events: [AgendaEvent]
    var sessions: [FocusSession]
    var sunrise: Date?
    var sunset: Date?

    private let labelRow: CGFloat = 18
    private let bandHeight: CGFloat = 30
    private let laneHeight: CGFloat = 22
    private let hourRow: CGFloat = 18

    private struct Placed: Identifiable {
        var event: AgendaEvent
        var lane: Int
        var id: String { event.id }
    }

    private var timed: [AgendaEvent] {
        events.filter { !$0.isAllDay }
    }

    /// Stacks overlapping events into up to three lanes.
    private var placed: [Placed] {
        var laneEnds: [Date] = []
        var result: [Placed] = []
        for event in timed.sorted(by: { $0.start < $1.start }) {
            var lane = laneEnds.firstIndex { $0 <= event.start } ?? laneEnds.count
            if lane >= 3 { lane = 2 }
            if lane == laneEnds.count {
                laneEnds.append(event.end)
            } else {
                laneEnds[lane] = max(laneEnds[lane], event.end)
            }
            result.append(Placed(event: event, lane: lane))
        }
        return result
    }

    private var laneCount: Int {
        max(1, (placed.map { $0.lane }.max() ?? 0) + 1)
    }

    private var height: CGFloat {
        labelRow + bandHeight + 8 + CGFloat(laneCount) * laneHeight + hourRow
    }

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { context in
            GeometryReader { geo in
                strip(width: geo.size.width, now: context.date)
            }
            .frame(height: height)
        }
    }

    private func fraction(_ date: Date, _ now: Date) -> CGFloat {
        CGFloat(clamp(Day.fraction(date, of: now), 0, 1))
    }

    private func strip(width: CGFloat, now: Date) -> some View {
        let nowX = fraction(now, now) * width
        let bandTop = labelRow
        let lanesTop = bandTop + bandHeight + 8
        let lanesHeight = CGFloat(laneCount) * laneHeight
        let sunriseX = sunrise.map { fraction($0, now) * width }
        let sunsetX = sunset.map { fraction($0, now) * width }

        return ZStack(alignment: .topLeading) {
            // Sky
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(stops: skyStops(now: now), startPoint: .leading, endPoint: .trailing))
                .frame(width: width, height: bandHeight)
                .offset(y: bandTop)

            // Focus blocks, along the lower edge of the sky
            ForEach(sessions) { session in
                let startX = fraction(session.start, now) * width
                let endX = fraction(session.start.addingTimeInterval(Double(session.minutes) * 60), now) * width
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: max(4, endX - startX), height: 4)
                    .offset(x: startX, y: bandTop + bandHeight - 8)
                    .help("\(session.minutes) min focus\(session.label.isEmpty ? "" : ": \(session.label)")")
            }

            // Hour grid
            ForEach([3, 6, 9, 12, 15, 18, 21], id: \.self) { hour in
                let x = width * CGFloat(hour) / 24
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 1, height: lanesHeight + 4)
                    .offset(x: x, y: lanesTop - 2)
                Text(hourLabel(hour, now: now))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 60)
                    .offset(x: x - 30, y: lanesTop + lanesHeight + 3)
            }

            // Events
            if placed.isEmpty {
                Text(events.isEmpty ? "Nothing on the calendar" : "All-day events only")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .background(Theme.panel)
                    .offset(x: 8, y: lanesTop + 3)
            }
            ForEach(placed) { item in
                let startX = fraction(item.event.start, now) * width
                let endX = fraction(item.event.end, now) * width
                let eventWidth = max(6, endX - startX)
                EventChip(event: item.event, width: eventWidth, isPast: item.event.end < now)
                    .frame(width: eventWidth, height: laneHeight - 4)
                    .offset(x: startX, y: lanesTop + CGFloat(item.lane) * laneHeight + 2)
            }

            // Sunrise and sunset marks
            if let sunriseX, abs(sunriseX - nowX) > 46 {
                Image(systemName: "sunrise.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .offset(x: sunriseX - 10, y: 2)
                    .help("Sunrise \(sunrise?.formatted(date: .omitted, time: .shortened) ?? "")")
            }
            if let sunsetX, abs(sunsetX - nowX) > 46 {
                Image(systemName: "sunset.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .offset(x: sunsetX - 10, y: 2)
                    .help("Sunset \(sunset?.formatted(date: .omitted, time: .shortened) ?? "")")
            }

            // Now
            Capsule()
                .fill(Color.primary)
                .frame(width: 2, height: bandHeight + 8 + lanesHeight + 6)
                .offset(x: nowX - 1, y: bandTop - 3)
            Circle()
                .fill(Color.white)
                .frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
                .offset(x: nowX - 6, y: bandTop + bandHeight / 2 - 6)
            Text(now.formatted(date: .omitted, time: .shortened))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .frame(width: 70)
                .offset(x: clamp(nowX - 35, -8, width - 62), y: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today's timeline")
    }

    private func hourLabel(_ hour: Int, now: Date) -> String {
        let date = Day.start(now).addingTimeInterval(Double(hour) * 3600)
        return date.formatted(.dateTime.hour())
    }

    /// Night, dawn, day, dusk, night — pinned to the real sunrise and sunset when known.
    private func skyStops(now: Date) -> [Gradient.Stop] {
        let riseAt = clamp(sunrise.map { Day.fraction($0, of: now) } ?? 0.25, 0.15, 0.40)
        let setAt = clamp(sunset.map { Day.fraction($0, of: now) } ?? 0.75, 0.60, 0.90)
        let night = Color(red: 0.07, green: 0.09, blue: 0.24)
        let deep = Color(red: 0.20, green: 0.17, blue: 0.42)
        let dawn = Color(red: 0.98, green: 0.63, blue: 0.44)
        let morning = Color(red: 0.56, green: 0.79, blue: 0.96)
        let noon = Color(red: 0.31, green: 0.63, blue: 0.94)
        let dusk = Color(red: 0.96, green: 0.49, blue: 0.45)
        return [
            Gradient.Stop(color: night, location: 0),
            Gradient.Stop(color: deep, location: CGFloat(riseAt - 0.07)),
            Gradient.Stop(color: dawn, location: CGFloat(riseAt)),
            Gradient.Stop(color: morning, location: CGFloat(riseAt + 0.07)),
            Gradient.Stop(color: noon, location: CGFloat((riseAt + setAt) / 2)),
            Gradient.Stop(color: morning, location: CGFloat(setAt - 0.07)),
            Gradient.Stop(color: dusk, location: CGFloat(setAt)),
            Gradient.Stop(color: deep, location: CGFloat(setAt + 0.05)),
            Gradient.Stop(color: night, location: CGFloat(min(0.995, setAt + 0.10))),
            Gradient.Stop(color: night, location: 1)
        ]
    }
}

private struct EventChip: View {
    var event: AgendaEvent
    var width: CGFloat
    var isPast: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(event.color.opacity(isPast ? 0.22 : 0.32))
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(event.color.opacity(isPast ? 0.6 : 1))
                .frame(width: 3)
            if width > 54 {
                Text(event.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(isPast ? Color.secondary : Color.primary)
                    .padding(.leading, 7)
                    .padding(.trailing, 4)
            }
        }
        .help("\(event.title), \(event.start.formatted(date: .omitted, time: .shortened)) to \(event.end.formatted(date: .omitted, time: .shortened))")
    }
}
