import SwiftUI
import EventKit
import Combine

/// What About You reads, each turned into a short plain-text note for the learning pass.
/// Nothing here runs unless its switch on the About You screen is on.
enum AboutSources {
    private static let eventStore = EKEventStore()

    // MARK: Calendar

    /// The last two weeks and the next week from Apple Calendar, one line per event.
    /// Uses the Calendar permission the Today and Calendar screens already ask for.
    @MainActor
    static func calendarSummary() -> String? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -14, to: Day.start(now)) ?? now
        let end = Calendar.current.date(byAdding: .day, value: 8, to: Day.start(now)) ?? now
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = eventStore.events(matching: predicate)
            .filter { event in
                // Birthdays and public holidays say nothing about him.
                let type = event.calendar?.type
                return type != .birthday && !(event.calendar?.title.lowercased().contains("holiday") ?? false)
            }
            .sorted { ($0.startDate ?? now) < ($1.startDate ?? now) }
            .prefix(180)
        guard !events.isEmpty else { return nil }

        let day = DateFormatter()
        day.dateFormat = "EEE d MMM"
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        var lines: [String] = ["Calendar from \(day.string(from: start)) to \(day.string(from: end)) (today is \(day.string(from: now))):"]
        for event in events {
            let begin = event.startDate ?? now
            let finish = event.endDate ?? begin
            var title = event.title ?? "Untitled"
            if title.count > 80 { title = String(title.prefix(80)) + "…" }
            var line = "- \(day.string(from: begin)) "
            line += event.isAllDay ? "all day" : "\(time.string(from: begin))–\(time.string(from: finish))"
            line += ": \(title)"
            if let calendar = event.calendar?.title, !calendar.isEmpty { line += " [\(calendar)]" }
            if event.hasRecurrenceRules { line += " (repeats)" }
            if let location = event.location, !location.isEmpty { line += " @ \(location.prefix(50))" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Gmail

    /// Senders, subjects and the short preview Gmail shows, for mail since the last look (a week at most).
    /// Uses the read-only Google sign-in the Mail screen already has. Never full message bodies.
    static func gmailDigest(since: Date?) async throws -> String? {
        let gmail = GmailService.shared
        guard gmail.isConnected else { return nil }
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        let from = max(since ?? weekAgo, weekAgo)
        let after = Int(from.timeIntervalSince1970)

        let received = try await gmail.fetch(query: "in:inbox -category:promotions -category:social -category:forums after:\(after)", limit: 30)
        let sent = try await gmail.fetch(query: "in:sent after:\(after)", limit: 20)
        guard !received.isEmpty || !sent.isEmpty else { return nil }

        let day = DateFormatter()
        day.dateFormat = "EEE d MMM"
        func clip(_ text: String, _ limit: Int) -> String {
            let flat = text.replacingOccurrences(of: "\n", with: " ")
            return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
        }
        var lines: [String] = []
        if !received.isEmpty {
            lines.append("Email he received (sender, subject, preview):")
            for message in received {
                let when = message.date.map { day.string(from: $0) } ?? ""
                lines.append("- \(when) from \(message.from): \(clip(message.subject, 90)) | \(clip(message.snippet, 140))")
            }
        }
        if !sent.isEmpty {
            lines.append("Email he sent (subject, preview):")
            for message in sent {
                let when = message.date.map { day.string(from: $0) } ?? ""
                lines.append("- \(when): \(clip(message.subject, 90)) | \(clip(message.snippet, 140))")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Mac use

    /// The last week of Mac use: when the day started and ended, the apps he spent most time in,
    /// and the Life Dashboard screens he opened.
    static func usageSummary(_ days: [AboutUsageDay]) -> String? {
        let recent = days.filter { !$0.appSeconds.isEmpty }.suffix(8)
        guard !recent.isEmpty else { return nil }
        let day = DateFormatter()
        day.dateFormat = "EEE d MMM"
        let time = DateFormatter()
        time.dateFormat = "HH:mm"

        var lines: [String] = ["How he used his Mac (active time only, while he was home):"]
        for entry in recent {
            var line = "- \(day.string(from: entry.day)): "
            if let first = entry.first, let last = entry.last {
                line += "active \(time.string(from: first))–\(time.string(from: last)). "
            }
            let apps = entry.appSeconds.sorted { $0.value > $1.value }.prefix(6)
                .map { "\($0.key) \(hours($0.value))" }
            line += "Apps: " + apps.joined(separator: ", ")
            let screens = entry.screens.sorted { $0.value > $1.value }.prefix(5)
                .map { "\($0.key) ×\($0.value)" }
            if !screens.isEmpty { line += ". Life Dashboard screens: " + screens.joined(separator: ", ") }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static func hours(_ seconds: Double) -> String {
        if seconds < 3600 { return "\(Int((seconds / 60).rounded()))m" }
        return String(format: "%.1fh", seconds / 3600)
    }
}

/// Notes which app is in front once a minute while you're actually using the Mac (input in the
/// last two minutes, and Tap In not Away), plus which Life Dashboard screens you open.
/// Only app names and times are kept, on this Mac.
@MainActor
final class AboutUsageTracker {
    private(set) var today: AboutUsageDay?
    /// Called with the day so far every ten minutes, and with the finished day at midnight.
    var onDayChanged: (@MainActor (AboutUsageDay) -> Void)?

    private var timer: Timer?
    private var paneWatch: AnyCancellable?
    private var ticks = 0

    var isRunning: Bool { timer != nil }

    func start(today saved: AboutUsageDay?) {
        guard timer == nil else { return }
        if let saved, Calendar.current.isDateInToday(saved.day) {
            today = saved
        } else {
            today = AboutUsageDay(day: Day.start(Date()))
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        paneWatch = Router.shared.$pane
            .removeDuplicates()
            .sink { [weak self] pane in
                guard let pane, pane != .home else { return }
                Task { @MainActor in self?.noteScreen(pane.title) }
            }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        paneWatch = nil
        if let today { onDayChanged?(today) }
    }

    func reset() {
        today = isRunning ? AboutUsageDay(day: Day.start(Date())) : nil
    }

    /// Nothing to do: the day so far is handed over every ten minutes and when asked for.
    func flush() {}

    private func rollOverIfNeeded() {
        let now = Date()
        if let current = today, Calendar.current.isDate(current.day, inSameDayAs: now) { return }
        if let finished = today { onDayChanged?(finished) }
        today = AboutUsageDay(day: Day.start(now))
    }

    private func tick() {
        rollOverIfNeeded()
        guard TapIn.shared.state != .away else { return }
        let anyInput = CGEventType(rawValue: ~0) ?? .null
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        guard idle < 120 else { return }
        guard let name = NSWorkspace.shared.frontmostApplication?.localizedName, !name.isEmpty else { return }
        let now = Date()
        today?.appSeconds[name, default: 0] += 60
        if today?.first == nil { today?.first = now }
        today?.last = now
        ticks += 1
        if ticks % 10 == 0, let today { onDayChanged?(today) }
    }

    private func noteScreen(_ title: String) {
        rollOverIfNeeded()
        guard TapIn.shared.state != .away else { return }
        today?.screens[title, default: 0] += 1
    }
}
