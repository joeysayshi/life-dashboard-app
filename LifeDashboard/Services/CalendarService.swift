import SwiftUI
import EventKit

struct AgendaEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var color: Color
    var calendarName: String
    var location: String
}

struct AgendaReminder: Identifiable, Hashable {
    var id: String
    var title: String
    var due: Date?
    var listName: String
    var color: Color
}

/// Today's events and due reminders from the Mac's Calendar and Reminders.
/// Nothing is read until access is granted from the Today screen or Settings.
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    enum Access {
        case notAsked, granted, denied
    }

    @Published var events: [AgendaEvent] = []
    @Published var reminders: [AgendaReminder] = []
    @Published var eventAccess: Access = .notAsked
    @Published var reminderAccess: Access = .notAsked

    private let store = EKEventStore()
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
        observers.append(center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
        refresh()
    }

    private func access(for type: EKEntityType) -> Access {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    @MainActor
    func requestEvents() async {
        _ = try? await store.requestFullAccessToEvents()
        refresh()
    }

    @MainActor
    func requestReminders() async {
        _ = try? await store.requestFullAccessToReminders()
        refresh()
    }

    /// Call on the main thread.
    func refresh() {
        let newEventAccess = access(for: .event)
        let newReminderAccess = access(for: .reminder)
        if eventAccess != newEventAccess { eventAccess = newEventAccess }
        if reminderAccess != newReminderAccess { reminderAccess = newReminderAccess }

        if newEventAccess == .granted {
            let start = Day.start(Date())
            let end = Day.adding(1, to: start)
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let found = store.events(matching: predicate)
            let mapped: [AgendaEvent] = found.map { event in
                let begin: Date = event.startDate ?? start
                let finish: Date = event.endDate ?? begin
                let identifier: String = event.eventIdentifier ?? UUID().uuidString
                let calendarColor: NSColor = event.calendar?.color ?? NSColor.systemGray
                return AgendaEvent(
                    id: "\(identifier)-\(Int(begin.timeIntervalSince1970))",
                    title: event.title ?? "Untitled",
                    start: begin,
                    end: finish,
                    isAllDay: event.isAllDay,
                    color: Color(nsColor: calendarColor),
                    calendarName: event.calendar?.title ?? "",
                    location: event.location ?? ""
                )
            }
            let sorted = mapped.sorted { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                return a.start < b.start
            }
            if events != sorted { events = sorted }
        } else if !events.isEmpty {
            events = []
        }

        if newReminderAccess == .granted {
            fetchReminders()
        } else if !reminders.isEmpty {
            reminders = []
        }
    }

    private func fetchReminders() {
        let end = Day.adding(1, to: Day.start(Date()))
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        _ = store.fetchReminders(matching: predicate) { [weak self] found in
            let list: [EKReminder] = found ?? []
            let mapped: [AgendaReminder] = list.map { reminder in
                var due: Date? = nil
                if let components = reminder.dueDateComponents {
                    due = Calendar.current.date(from: components)
                }
                let listColor: NSColor = reminder.calendar?.color ?? NSColor.systemGray
                return AgendaReminder(
                    id: reminder.calendarItemIdentifier,
                    title: reminder.title ?? "Untitled",
                    due: due,
                    listName: reminder.calendar?.title ?? "",
                    color: Color(nsColor: listColor)
                )
            }
            let sorted = mapped.sorted { ($0.due ?? .distantPast) < ($1.due ?? .distantPast) }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.reminders != sorted { self.reminders = sorted }
            }
        }
    }

    /// Marks a reminder complete in Reminders.
    func complete(_ reminder: AgendaReminder) {
        guard let item = store.calendarItem(withIdentifier: reminder.id) as? EKReminder else { return }
        item.isCompleted = true
        do {
            try store.save(item, commit: true)
            reminders.removeAll { $0.id == reminder.id }
        } catch {
            refresh()
        }
    }

    /// Events from now until `days` days ahead, for Joey. Empty when Calendar isn't connected.
    func upcoming(days: Int) -> [AgendaEvent] {
        guard access(for: .event) == .granted else { return [] }
        let start = Date()
        let end = Day.adding(max(1, days), to: Day.start(start))
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .map { event in
                let begin: Date = event.startDate ?? start
                let identifier: String = event.eventIdentifier ?? UUID().uuidString
                let calendarColor: NSColor = event.calendar?.color ?? NSColor.systemGray
                return AgendaEvent(
                    id: "\(identifier)-\(Int(begin.timeIntervalSince1970))",
                    title: event.title ?? "Untitled",
                    start: begin,
                    end: event.endDate ?? begin,
                    isAllDay: event.isAllDay,
                    color: Color(nsColor: calendarColor),
                    calendarName: event.calendar?.title ?? "",
                    location: event.location ?? ""
                )
            }
            .sorted { $0.start < $1.start }
    }

    /// The next event that hasn't finished yet.
    func nextEvent(after date: Date = Date()) -> AgendaEvent? {
        events.first { !$0.isAllDay && $0.end > date }
    }
}
