import SwiftUI
import EventKit

// MARK: - What happened while you were out

/// A short summary for the welcome screen of what happened while Tap In was Away:
/// how many times the camera saw someone, and calendar events that started while you
/// were gone. Read only, worked out on this Mac, nothing goes online.
struct AwaySummary {
    var sightings: [TapIn.Sighting] = []
    var missedEvents: [AgendaEvent] = []
    /// A small copy of the newest sighting's photo, loaded once.
    var latestPhoto: NSImage? = nil

    var isQuiet: Bool { sightings.isEmpty && missedEvents.isEmpty }

    /// Its own event store (same Calendar permission as the rest of the app), so it can
    /// look further back than today.
    private static let eventStore = EKEventStore()

    /// What happened between `start` and now. Looks back at most three days.
    @MainActor
    static func since(_ start: Date) -> AwaySummary {
        let now = Date()
        let from = max(start, now.addingTimeInterval(-3 * 24 * 3600))
        var summary = AwaySummary()
        summary.sightings = TapIn.shared.sightings
            .filter { $0.date >= from && $0.date <= now }
            .sorted { $0.date > $1.date }
        summary.latestPhoto = summary.sightings.first.flatMap { NSImage(contentsOf: $0.url) }
        if CalendarService.shared.eventAccess == .granted {
            let predicate = eventStore.predicateForEvents(withStart: from, end: now, calendars: nil)
            summary.missedEvents = eventStore.events(matching: predicate)
                // Only things that started while you were out; all-day events aren't "missed".
                .filter { !$0.isAllDay && ($0.startDate ?? now) >= from && ($0.startDate ?? now) < now }
                .map { event in
                    let begin: Date = event.startDate ?? from
                    let identifier: String = event.eventIdentifier ?? UUID().uuidString
                    return AgendaEvent(
                        id: "\(identifier)-\(Int(begin.timeIntervalSince1970))",
                        title: event.title ?? "Untitled",
                        start: begin,
                        end: event.endDate ?? begin,
                        isAllDay: false,
                        color: Color(nsColor: event.calendar?.color ?? NSColor.systemGray),
                        calendarName: event.calendar?.title ?? "",
                        location: event.location ?? ""
                    )
                }
                .sorted { $0.start < $1.start }
        }
        return summary
    }
}

/// The row of small chips under "You were out for…" on the welcome screen.
/// Clicking one closes the welcome and opens the right screen.
struct WelcomeAwaySummaryRow: View {
    let summary: AwaySummary
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if summary.isQuiet {
                Label("All quiet while you were out", systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            } else {
                if !summary.sightings.isEmpty {
                    AwayChip(tint: Theme.ember, help: sightingHelp) {
                        HStack(spacing: 8) {
                            if let image = summary.latestPhoto {
                                Image(nsImage: image)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 22, height: 22)
                                    .clipShape(Circle())
                            } else {
                                Image(systemName: "eye.fill")
                            }
                            Text(sightingText)
                        }
                    } action: {
                        open(.tapIn)
                    }
                }
                if !summary.missedEvents.isEmpty {
                    AwayChip(tint: Theme.accent, help: eventHelp) {
                        Label(eventText, systemImage: "calendar.badge.exclamationmark")
                            .lineLimit(1)
                    } action: {
                        open(.calendar)
                    }
                }
            }
        }
    }

    private func open(_ pane: Pane) {
        Router.shared.pane = pane
        close()
        TapIn.openMainWindow()
    }

    private var sightingText: String {
        let count = summary.sightings.count
        return count == 1 ? "Someone was seen once" : "Someone was seen \(count) times"
    }

    private var sightingHelp: String {
        guard let latest = summary.sightings.first else { return "" }
        return "Last seen at \(latest.date.formatted(date: .omitted, time: .shortened)). Click to see the photos on the Tap In screen."
    }

    private var eventText: String {
        let events = summary.missedEvents
        if events.count == 1, let event = events.first {
            return "You missed \(event.title) at \(event.start.formatted(date: .omitted, time: .shortened))"
        }
        return "You missed \(events.count) events"
    }

    private var eventHelp: String {
        summary.missedEvents.prefix(8)
            .map { "\($0.start.formatted(date: .omitted, time: .shortened))  \($0.title)" }
            .joined(separator: "\n")
    }
}

private struct AwayChip<Content: View>: View {
    let tint: Color
    let help: String
    @ViewBuilder let content: () -> Content
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content()
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(tint.opacity(hovering ? 0.28 : 0.16)))
                .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
    }
}
