import SwiftUI
import EventKit

// MARK: - Model

/// One of your calendars in Apple Calendar.
struct CalendarInfo: Identifiable, Hashable {
    var id: String
    var title: String
    var color: Color
    var account: String
    var canEdit: Bool
}

/// One event (or one day of a repeating event), copied out of EventKit so the screens never
/// hold the live object.
struct WeekEvent: Identifiable, Hashable {
    var id: String
    var eventID: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var color: Color
    var calendarID: String
    var calendarName: String
    var location: String
    var notes: String
    var repeats: Bool
    var canEdit: Bool
    /// Minutes before the start of its first alert, or nil when it has none.
    var alertMinutes: Int?

    /// "9:00 am – 10:30 am", or "All day".
    var timeText: String {
        if isAllDay { return "All day" }
        let from = start.formatted(date: .omitted, time: .shortened)
        let to = end.formatted(date: .omitted, time: .shortened)
        return "\(from) – \(to)"
    }

    /// True when any part of it falls on the day that starts at `dayStart`.
    func touches(_ dayStart: Date) -> Bool {
        let dayEnd = Day.adding(1, to: dayStart)
        if start == end { return start >= dayStart && start < dayEnd }
        return start < dayEnd && end > dayStart
    }
}

/// The alert choices Calendar offers most often.
enum EventAlert: Int, CaseIterable, Identifiable {
    case none = -1
    case atStart = 0
    case five = 5
    case fifteen = 15
    case thirty = 30
    case hour = 60
    case day = 1440

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .atStart: return "At the start"
        case .five: return "5 minutes before"
        case .fifteen: return "15 minutes before"
        case .thirty: return "30 minutes before"
        case .hour: return "1 hour before"
        case .day: return "1 day before"
        }
    }

    var minutes: Int? {
        self == .none ? nil : rawValue
    }

    /// The closest choice to an alert set somewhere else.
    static func from(_ minutes: Int?) -> EventAlert {
        guard let minutes else { return .none }
        if let exact = EventAlert(rawValue: minutes) { return exact }
        let choices: [EventAlert] = [.atStart, .five, .fifteen, .thirty, .hour, .day]
        var best: EventAlert = .fifteen
        var gap = Int.max
        for choice in choices where abs(choice.rawValue - minutes) < gap {
            gap = abs(choice.rawValue - minutes)
            best = choice
        }
        return best
    }
}

/// What the event editor hands back to be saved.
struct EventDraft {
    var title: String
    var location: String
    var notes: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarID: String
    var alert: EventAlert
    /// Only replace the event's alerts when you actually changed the choice, so alerts set in
    /// Calendar (two of them, or by place) stay as they were.
    var alertChanged: Bool
}

// MARK: - Store

/// Your week from Apple Calendar, read and written through EventKit (the same permission the
/// Today screen uses for its agenda). Nothing is read until access is allowed, and changes sync
/// to your iPhone through iCloud the way Calendar always does.
@MainActor
final class CalendarStore: ObservableObject {
    static let shared = CalendarStore()

    @Published private(set) var access: CalendarService.Access = .notAsked
    @Published private(set) var calendars: [CalendarInfo] = []
    /// Every event in the week being shown, all-day ones first.
    @Published private(set) var events: [WeekEvent] = []
    @Published private(set) var problem: String? = nil
    /// The first day of the week being shown.
    @Published private(set) var weekStart: Date = Day.startOfWeek()
    /// Set by ⌘K "New event" so the screen opens the new event sheet.
    @Published var wantsNewEvent = false

    /// Calendars you've unticked, so their events stay off the week view.
    @Published var hidden: Set<String> {
        didSet { UserDefaults.standard.set(Array(hidden).sorted(), forKey: "calendar.hidden") }
    }

    /// Lets Joey put events in your calendar when you ask \(JoeyWords.him). On by default; switch it off on
    /// the Calendar screen.
    @Published var joeyMayAdd: Bool {
        didSet { UserDefaults.standard.set(joeyMayAdd, forKey: "calendar.joey") }
    }

    /// The alert you picked last time, offered again for the next new event.
    var lastAlert: EventAlert {
        get {
            let saved = UserDefaults.standard.object(forKey: "calendar.alert") as? Int ?? EventAlert.fifteen.rawValue
            return EventAlert(rawValue: saved) ?? .fifteen
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "calendar.alert") }
    }

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var dayObserver: NSObjectProtocol?

    private init() {
        hidden = Set(UserDefaults.standard.stringArray(forKey: "calendar.hidden") ?? [])
        joeyMayAdd = UserDefaults.standard.object(forKey: "calendar.joey") as? Bool ?? true
        // Events changed in Calendar or on the iPhone: read them again.
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in CalendarStore.shared.load() }
        }
        // Past midnight: today's highlight and the "now" line move on.
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in CalendarStore.shared.load() }
        }
        updateAccess()
        if access == .granted { load() }
    }

    // MARK: Access

    private func updateAccess() {
        let value: CalendarService.Access
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: value = .granted
        case .notDetermined: value = .notAsked
        default: value = .denied
        }
        if access != value { access = value }
    }

    func requestAccess() async {
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            problem = "Couldn't ask for Calendar access. \(error.localizedDescription)"
        }
        updateAccess()
        // The Today screen's agenda uses the same permission.
        CalendarService.shared.refresh()
        load()
    }

    func openPrivacySettings() {
        MacControl.openPrivacySettings("Privacy_Calendars")
    }

    func openApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }

    /// From ⌘K: show the screen with the new event sheet open.
    func askForNewEvent() {
        Router.shared.pane = .calendar
        wantsNewEvent = true
    }

    // MARK: Moving between weeks

    var days: [Date] {
        (0..<7).map { Day.adding($0, to: weekStart) }
    }

    var isThisWeek: Bool {
        Day.isSameDay(weekStart, Day.startOfWeek())
    }

    func showWeek(of date: Date) {
        let start = Day.startOfWeek(date)
        if !Day.isSameDay(start, weekStart) {
            weekStart = start
            load()
        }
    }

    func nextWeek() { showWeek(of: Day.adding(7, to: weekStart)) }
    func previousWeek() { showWeek(of: Day.adding(-7, to: weekStart)) }
    func goToToday() { showWeek(of: Date()) }

    // MARK: Reading

    /// Reads your calendars and the shown week's events.
    func load() {
        updateAccess()
        guard access == .granted else {
            if !calendars.isEmpty { calendars = [] }
            if !events.isEmpty { events = [] }
            return
        }
        let found: [CalendarInfo] = store.calendars(for: .event).map { calendar in
            let color: NSColor = calendar.color ?? NSColor.systemBlue
            return CalendarInfo(id: calendar.calendarIdentifier, title: calendar.title, color: Color(nsColor: color),
                                account: calendar.source?.title ?? "", canEdit: calendar.allowsContentModifications)
        }
        .sorted { a, b in
            if a.account != b.account { return a.account.localizedCaseInsensitiveCompare(b.account) == .orderedAscending }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        if calendars != found { calendars = found }

        let end = Day.adding(7, to: weekStart)
        let predicate = store.predicateForEvents(withStart: weekStart, end: end, calendars: nil)
        let mapped: [WeekEvent] = store.events(matching: predicate).map { CalendarStore.copy($0) }
        let sorted = mapped.sorted { a, b in
            if a.isAllDay != b.isAllDay { return a.isAllDay }
            return a.start < b.start
        }
        if events != sorted { events = sorted }
    }

    private static func copy(_ event: EKEvent) -> WeekEvent {
        let begin: Date = event.startDate ?? Date()
        let finish: Date = event.endDate ?? begin
        let identifier: String = event.eventIdentifier ?? UUID().uuidString
        let color: NSColor = event.calendar?.color ?? NSColor.systemGray
        var alert: Int? = nil
        let alarms: [EKAlarm] = event.alarms ?? []
        if let first = alarms.first(where: { $0.absoluteDate == nil }) {
            alert = max(0, Int((-first.relativeOffset / 60).rounded()))
        }
        return WeekEvent(
            id: "\(identifier)-\(Int(begin.timeIntervalSince1970))",
            eventID: identifier,
            title: event.title ?? "Untitled",
            start: begin,
            end: finish,
            isAllDay: event.isAllDay,
            color: Color(nsColor: color),
            calendarID: event.calendar?.calendarIdentifier ?? "",
            calendarName: event.calendar?.title ?? "",
            location: event.location ?? "",
            notes: event.notes ?? "",
            repeats: event.hasRecurrenceRules,
            canEdit: event.calendar?.allowsContentModifications ?? false,
            alertMinutes: alert
        )
    }

    /// Events from calendars you haven't unticked.
    var visibleEvents: [WeekEvent] {
        events.filter { !hidden.contains($0.calendarID) }
    }

    func calendar(_ id: String) -> CalendarInfo? {
        calendars.first { $0.id == id }
    }

    /// The calendar new events go into unless you pick another.
    var defaultCalendarID: String? {
        store.defaultCalendarForNewEvents?.calendarIdentifier ?? calendars.first(where: { $0.canEdit })?.id
    }

    func toggle(_ id: String) {
        if hidden.contains(id) {
            hidden.remove(id)
        } else {
            hidden.insert(id)
        }
    }

    /// Hours of timed events in the shown week.
    var bookedHours: Double {
        let weekEnd = Day.adding(7, to: weekStart)
        var total: Double = 0
        for event in visibleEvents where !event.isAllDay {
            let from = max(event.start, weekStart)
            let to = min(event.end, weekEnd)
            if to > from { total += to.timeIntervalSince(from) / 3600 }
        }
        return total
    }

    /// The day with the most events in the shown week.
    var busiestDay: (day: Date, count: Int)? {
        var best: (day: Date, count: Int)? = nil
        let shown = visibleEvents
        for day in days {
            let count = shown.filter { $0.touches(day) }.count
            if count > (best?.count ?? 0) { best = (day: day, count: count) }
        }
        return best
    }

    /// For the Home tile.
    var homeDetail: String {
        guard access == .granted else { return "Your week from Calendar" }
        let agenda = CalendarService.shared
        if let next = agenda.nextEvent() {
            let time = next.start.formatted(date: .omitted, time: .shortened)
            return next.start <= Date() ? "Now: \(next.title)" : "\(time) \(next.title)"
        }
        let count = agenda.events.count
        return count == 0 ? "Nothing else today" : "\(count) today"
    }

    // MARK: Changing

    /// The exact event, or the exact day of a repeating one.
    private func occurrence(_ item: WeekEvent) -> EKEvent? {
        let predicate = store.predicateForEvents(withStart: item.start.addingTimeInterval(-60),
                                                 end: item.end.addingTimeInterval(60), calendars: nil)
        let found: [EKEvent] = store.events(matching: predicate)
        if let match = found.first(where: { $0.eventIdentifier == item.eventID && $0.startDate == item.start }) {
            return match
        }
        return store.event(withIdentifier: item.eventID)
    }

    private func writableCalendar(_ id: String) -> EKCalendar? {
        if !id.isEmpty, let found = store.calendar(withIdentifier: id), found.allowsContentModifications { return found }
        return store.defaultCalendarForNewEvents
    }

    /// Adds a new event (editing nil) or changes one. For a repeating event only that one day
    /// changes, the same as choosing "Only this event" in Calendar.
    @discardableResult
    func save(_ draft: EventDraft, editing: WeekEvent?) -> Bool {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, access == .granted else { return false }

        let event: EKEvent
        if let editing {
            guard let found = occurrence(editing) else {
                problem = "That event isn't in your calendar any more."
                load()
                return false
            }
            event = found
        } else {
            event = EKEvent(eventStore: store)
        }

        event.title = title
        let place = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        event.location = place.isEmpty ? nil : place
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        event.notes = notes.isEmpty ? nil : notes
        event.isAllDay = draft.isAllDay
        if draft.isAllDay {
            let first = Day.start(draft.start)
            let last = max(first, Day.start(draft.end))
            event.startDate = first
            event.endDate = Day.adding(1, to: last).addingTimeInterval(-1)
        } else {
            event.startDate = draft.start
            event.endDate = max(draft.end, draft.start.addingTimeInterval(5 * 60))
        }

        if let target = writableCalendar(draft.calendarID) {
            if editing == nil || target.calendarIdentifier != editing?.calendarID {
                event.calendar = target
            }
        } else if editing == nil {
            problem = "There's no calendar to add to. Make one in the Calendar app first."
            return false
        }

        if editing == nil || draft.alertChanged {
            let alarms: [EKAlarm] = event.alarms ?? []
            for alarm in alarms where alarm.absoluteDate == nil {
                event.removeAlarm(alarm)
            }
            if let minutes = draft.alert.minutes {
                event.addAlarm(EKAlarm(relativeOffset: -Double(minutes) * 60))
            }
        }

        do {
            try store.save(event, span: .thisEvent, commit: true)
            problem = nil
        } catch {
            problem = "Couldn't save to Calendar. \(error.localizedDescription)"
            return false
        }
        // Show the week the event is in.
        weekStart = Day.startOfWeek(event.startDate ?? draft.start)
        load()
        CalendarService.shared.refresh()
        return true
    }

    /// Removes an event. For a repeating event only that one day goes.
    func delete(_ item: WeekEvent) {
        guard let event = occurrence(item) else {
            load()
            return
        }
        do {
            try store.remove(event, span: .thisEvent, commit: true)
            problem = nil
        } catch {
            problem = "Couldn't delete it. \(error.localizedDescription)"
        }
        load()
        CalendarService.shared.refresh()
    }

    // MARK: Joey

    /// Joey's `add_calendar_event` tool.
    func addForJoey(title: String, inDays: Int?, time: String, minutes: Int?, allDay: Bool,
                    location: String, calendarName: String) -> String {
        guard joeyMayAdd else {
            return "The user hasn't let Joey add calendar events. They can allow it at the bottom of the Calendar screen."
        }
        updateAccess()
        guard access == .granted else {
            return "Calendar isn't connected in Life Dashboard yet. The user can connect it on the Calendar screen."
        }
        load()
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "What should the event be called?" }

        let day = Day.adding(max(0, inDays ?? 0), to: Day.start(Date()))
        var start = day
        if !allDay {
            let parts = time.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]),
                  let at = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day) else {
                return "Give a start time as HH:mm (24-hour), or set all_day to true."
            }
            start = at
        }

        var picked: CalendarInfo? = nil
        let wanted = calendarName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !wanted.isEmpty {
            let editable = calendars.filter { $0.canEdit }
            picked = editable.first { $0.title.lowercased() == wanted } ?? editable.first { $0.title.lowercased().contains(wanted) }
            if picked == nil {
                let names = editable.map { $0.title }.joined(separator: ", ")
                return "There's no calendar called \(calendarName). The calendars are: \(names)."
            }
        }

        let length = clamp(minutes ?? 60, 5, 24 * 60)
        let end = allDay ? start : start.addingTimeInterval(Double(length) * 60)
        let draft = EventDraft(title: clean, location: location, notes: "", start: start, end: end, isAllDay: allDay,
                               calendarID: picked?.id ?? "", alert: allDay ? .none : lastAlert, alertChanged: true)
        guard save(draft, editing: nil) else { return problem ?? "Couldn't add it." }

        let calendarTitle = picked?.title ?? defaultCalendarID.flatMap { self.calendar($0)?.title } ?? "Calendar"
        let dayText = Day.relativePhrase(start)
        if allDay {
            return "Added \u{201C}\(clean)\u{201D} to \(calendarTitle), all day \(dayText)."
        }
        let at = start.formatted(date: .omitted, time: .shortened)
        return "Added \u{201C}\(clean)\u{201D} to \(calendarTitle), \(dayText) at \(at) for \(length) minutes."
    }
}

// MARK: - Calendar screen

/// A week at a time from Apple Calendar: every calendar in its own colour, all-day events along
/// the top, the hours below with a line for now. Double-click an empty spot to add an event
/// there, click an event to change or delete it.
struct CalendarView: View {
    @ObservedObject private var service = CalendarStore.shared
    @State private var editing: WeekEvent? = nil
    @State private var creating: NewEventRequest? = nil

    /// Where a new event starts, from a double-click or the New event button.
    struct NewEventRequest: Identifiable {
        let id = UUID()
        var start: Date
        var allDay: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader("Calendar", subtitle: subtitle) {
                if service.access == .granted {
                    HStack(spacing: 4) {
                        Button {
                            service.previousWeek()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .help("Previous week")
                        Button("Today") { service.goToToday() }
                            .disabled(service.isThisWeek)
                        Button {
                            service.nextWeek()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .help("Next week")
                    }
                    Button {
                        service.load()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                Button("Open Calendar") { service.openApp() }
                if service.access == .granted {
                    Button {
                        openNew()
                    } label: {
                        Label("New event", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if let problem = service.problem {
                Surface {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warn)
                }
            }

            switch service.access {
            case .notAsked:
                connectCard
                Spacer(minLength: 0)
            case .denied:
                deniedCard
                Spacer(minLength: 0)
            case .granted:
                HStack(alignment: .top, spacing: Theme.gap) {
                    sidePanel
                        .frame(width: 260)
                    WeekGrid(days: service.days, events: service.visibleEvents,
                             onOpen: { item in editing = item },
                             onNew: { start, allDay in creating = NewEventRequest(start: start, allDay: allDay) })
                        .frame(minHeight: 420)
                }
                .frame(maxHeight: .infinity, alignment: .top)
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Toggle("Let Joey add events when you ask \(JoeyWords.him)", isOn: $service.joeyMayAdd)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Text("Double-click an empty spot to add an event there, or a day's name for an all-day one. Click an event to change it. ⌘K, then \"New event\", from anywhere.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Theme.pagePadding)
        .frame(maxWidth: 1700, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .task {
            service.load()
            if service.wantsNewEvent { openNew() }
        }
        .onChange(of: service.wantsNewEvent) { _, wants in
            if wants { openNew() }
        }
        .sheet(item: $editing) { item in
            EventEditor(item: item, start: item.start, allDay: item.isAllDay,
                        defaultCalendarID: service.defaultCalendarID ?? "", lastAlert: service.lastAlert)
        }
        .sheet(item: $creating) { request in
            EventEditor(item: nil, start: request.start, allDay: request.allDay,
                        defaultCalendarID: service.defaultCalendarID ?? "", lastAlert: service.lastAlert)
        }
    }

    private var subtitle: String {
        switch service.access {
        case .notAsked: return "Your week from Apple Calendar, right here."
        case .denied: return "Calendar access is off."
        case .granted:
            let first = service.weekStart
            let last = Day.adding(6, to: first)
            let range = "\(first.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated).year()))"
            let count = service.visibleEvents.count
            return count == 0 ? "\(range) · nothing on" : "\(range) · \(count) event\(count == 1 ? "" : "s")"
        }
    }

    /// The next whole hour today when looking at this week, otherwise 9 am on the week's first day.
    private func openNew() {
        service.wantsNewEvent = false
        let start: Date
        if service.isThisWeek {
            start = Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
        } else {
            start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: service.weekStart) ?? service.weekStart
        }
        creating = NewEventRequest(start: start, allDay: false)
    }

    // MARK: Not connected

    private var connectCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "calendar", color: Theme.warn, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect Calendar")
                        .font(.headline)
                    Text("See your whole week from the Calendar app, add events with a double-click, and change or delete them. Changes sync to your iPhone through iCloud, the same as in Calendar. If the Today screen already shows your events, this is the same permission.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Connect Calendar") {
                        Task { await service.requestAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var deniedCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "lock.fill", color: Theme.warn, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Calendar access is off")
                        .font(.headline)
                    Text("Allow full access for Life Dashboard in System Settings, under Privacy & Security, Calendars. Then come back here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open System Settings") { service.openPrivacySettings() }
                            .buttonStyle(.borderedProminent)
                        Button("Check again") { service.load() }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: Side panel

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                Surface(padding: 8) {
                    DatePicker("Go to a day", selection: pickedDay, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                }
                calendarsPanel
                weekPanel
            }
        }
        .scrollIndicators(.never)
    }

    /// The little month: picking a day shows its week.
    private var pickedDay: Binding<Date> {
        Binding(
            get: { service.isThisWeek ? Date() : service.weekStart },
            set: { service.showWeek(of: $0) }
        )
    }

    private var calendarsPanel: some View {
        Panel("Calendars", trailing: {
            if !service.hidden.isEmpty {
                Button("Show all") { service.hidden = [] }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }) {
            if service.calendars.isEmpty {
                EmptyHint(symbol: "calendar", title: "No calendars yet", message: "Add one in the Calendar app.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(accounts, id: \.self) { account in
                        if accounts.count > 1 {
                            Text(account.isEmpty ? "On this Mac" : account)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 6)
                                .padding(.bottom, 1)
                        }
                        ForEach(service.calendars.filter { $0.account == account }) { calendar in
                            calendarRow(calendar)
                        }
                    }
                }
            }
        }
    }

    /// Account names in the order the calendars are sorted.
    private var accounts: [String] {
        var seen: [String] = []
        for calendar in service.calendars where !seen.contains(calendar.account) {
            seen.append(calendar.account)
        }
        return seen
    }

    private func calendarRow(_ calendar: CalendarInfo) -> some View {
        let isShown = !service.hidden.contains(calendar.id)
        return Button {
            service.toggle(calendar.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isShown ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(calendar.color)
                Text(calendar.title)
                    .lineLimit(1)
                    .foregroundStyle(isShown ? Color.primary : Color.secondary)
                Spacer(minLength: 4)
                if !calendar.canEdit {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("Read only")
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(calendar.title), \(isShown ? "shown" : "hidden")")
    }

    private var weekPanel: some View {
        let count = service.visibleEvents.count
        let hours = service.bookedHours
        let busiest = service.busiestDay
        return Panel(service.isThisWeek ? "This week" : "That week") {
            VStack(alignment: .leading, spacing: 8) {
                summaryRow("calendar", "\(count) event\(count == 1 ? "" : "s")")
                summaryRow("clock.fill", "\(hours.trimmed) hour\(hours == 1 ? "" : "s") booked")
                if let busiest {
                    summaryRow("flame.fill", "Busiest: \(busiest.day.formatted(.dateTime.weekday(.wide))) (\(busiest.count))")
                }
            }
        }
    }

    private func summaryRow(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(text)
                .font(.callout)
        }
    }
}

// MARK: - Week grid

/// Seven days side by side: day names, an all-day row, then the hours, scrolled to the morning
/// (or to just before now on this week).
private struct WeekGrid: View {
    let days: [Date]
    let events: [WeekEvent]
    let onOpen: (WeekEvent) -> Void
    let onNew: (Date, Bool) -> Void

    private let gutter: CGFloat = 54
    private let hourHeight: CGFloat = 46

    var body: some View {
        GeometryReader { geo in
            let dayWidth = max(70, (geo.size.width - gutter) / CGFloat(max(1, days.count)))
            VStack(spacing: 0) {
                headerRow(dayWidth: dayWidth)
                allDayRow(dayWidth: dayWidth)
                Divider()
                hourScroll(dayWidth: dayWidth)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    // MARK: Day names

    private func headerRow(dayWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { day in
                DayHeading(day: day)
                    .frame(width: dayWidth)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onNew(day, true) }
                    .help("Double-click for an all-day event on \(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }

    // MARK: All-day row

    private func allDay(on day: Date) -> [WeekEvent] {
        events.filter { $0.isAllDay && $0.touches(day) }
    }

    private func allDayRow(dayWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text("all-day")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: gutter - 8, alignment: .trailing)
                .padding(.trailing, 8)
                .padding(.top, 5)
            ForEach(days, id: \.self) { day in
                AllDayCell(items: allDay(on: day), onOpen: onOpen)
                    .frame(width: dayWidth, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onNew(day, true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 4)
    }

    // MARK: Hours

    private func timed(on day: Date) -> [WeekEvent] {
        events.filter { !$0.isAllDay && $0.touches(day) }
    }

    /// Two hours before now on this week; otherwise the earliest event, but no later than 8 am.
    private var firstHour: Int {
        let now = Date()
        if days.contains(where: { Day.isSameDay($0, now) }) {
            return max(0, Calendar.current.component(.hour, from: now) - 2)
        }
        let earliest = events.filter { !$0.isAllDay }.map { Calendar.current.component(.hour, from: $0.start) }.min() ?? 8
        return max(0, min(8, earliest))
    }

    private func hourScroll(dayWidth: CGFloat) -> some View {
        let fullWidth = gutter + dayWidth * CGFloat(days.count)
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    HourLines(columns: days.count, dayWidth: dayWidth, gutter: gutter, hourHeight: hourHeight)
                        .allowsHitTesting(false)
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        DayColumn(day: day, events: timed(on: day), width: dayWidth, hourHeight: hourHeight,
                                  onOpen: onOpen, onNew: onNew)
                            .offset(x: gutter + CGFloat(index) * dayWidth)
                    }
                    NowLine(days: days, dayWidth: dayWidth, gutter: gutter, hourHeight: hourHeight)
                        .allowsHitTesting(false)
                    // Invisible marks, one per hour, to scroll to.
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            Color.clear
                                .frame(width: 1, height: hourHeight)
                                .id(hour)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .frame(width: fullWidth, height: hourHeight * 24, alignment: .topLeading)
            }
            .onAppear {
                let hour = firstHour
                DispatchQueue.main.async {
                    proxy.scrollTo(hour, anchor: .top)
                }
            }
            .onChange(of: days.first) { _, _ in
                let hour = firstHour
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(hour, anchor: .top)
                    }
                }
            }
        }
    }
}

/// "MON" over a big "10", with today's number in a filled circle.
private struct DayHeading: View {
    let day: Date

    var body: some View {
        let isToday = Day.isSameDay(day, Date())
        let isWeekend = Calendar.current.isDateInWeekend(day)
        VStack(spacing: 2) {
            Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(isToday ? Theme.accent : Color.secondary)
            Text(day.formatted(.dateTime.day()))
                .font(.stat(17))
                .foregroundStyle(isToday ? Color.white : (isWeekend ? Color.secondary : Color.primary))
                .frame(width: 32, height: 32)
                .background(Circle().fill(isToday ? Theme.accent : Color.clear))
        }
        .frame(maxWidth: .infinity)
    }
}

/// One day's all-day events, three at most with a "+2 more".
private struct AllDayCell: View {
    let items: [WeekEvent]
    let onOpen: (WeekEvent) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items.prefix(3)) { item in
                AllDayChip(event: item)
                    .onTapGesture { onOpen(item) }
            }
            if items.count > 3 {
                Text("+\(items.count - 3) more")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .help(items.dropFirst(3).map { $0.title }.joined(separator: ", "))
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
    }
}

private struct AllDayChip: View {
    let event: WeekEvent
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(event.color)
                .frame(width: 3, height: 12)
            Text(event.title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(event.color.opacity(hovering ? 0.34 : 0.24))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("\(event.title), all day\(event.calendarName.isEmpty ? "" : " · \(event.calendarName)")")
    }
}

/// Hour lines and labels down the left, and a line between days.
private struct HourLines: View {
    let columns: Int
    let dayWidth: CGFloat
    let gutter: CGFloat
    let hourHeight: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<24, id: \.self) { hour in
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: dayWidth * CGFloat(columns), height: 1)
                    .offset(x: gutter, y: CGFloat(hour) * hourHeight)
                if hour > 0 {
                    Text(label(hour))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: gutter - 8, alignment: .trailing)
                        .offset(x: 0, y: CGFloat(hour) * hourHeight - 7)
                }
            }
            ForEach(0..<columns, id: \.self) { index in
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 1, height: hourHeight * 24)
                    .offset(x: gutter + CGFloat(index) * dayWidth)
            }
        }
        .frame(width: gutter + dayWidth * CGFloat(columns), height: hourHeight * 24, alignment: .topLeading)
    }

    private func label(_ hour: Int) -> String {
        let date = Day.start(Date()).addingTimeInterval(Double(hour) * 3600)
        return date.formatted(.dateTime.hour())
    }
}

/// A red line across today at the current time, moving every minute.
private struct NowLine: View {
    let days: [Date]
    let dayWidth: CGFloat
    let gutter: CGFloat
    let hourHeight: CGFloat

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 60)) { context in
            line(now: context.date)
        }
    }

    @ViewBuilder
    private func line(now: Date) -> some View {
        if let index = days.firstIndex(where: { Day.isSameDay($0, now) }) {
            let y = CGFloat(Day.fraction(now, of: now)) * hourHeight * 24
            let x = gutter + CGFloat(index) * dayWidth
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Theme.warn)
                    .frame(width: dayWidth, height: 2)
                    .offset(x: x, y: y - 1)
                Circle()
                    .fill(Theme.warn)
                    .frame(width: 9, height: 9)
                    .offset(x: x - 4.5, y: y - 4.5)
            }
            .frame(width: x + dayWidth, height: y + 6, alignment: .topLeading)
        }
    }
}

// MARK: - One day's hours

private struct PlacedEvent: Identifiable {
    var event: WeekEvent
    var start: Date
    var end: Date
    var column: Int
    var columns: Int
    var id: String { event.id }
}

private enum WeekLayout {
    /// Cuts each event to the day, then sets events that overlap side by side, the way Calendar does.
    static func place(_ events: [WeekEvent], on day: Date) -> [PlacedEvent] {
        let dayEnd = Day.adding(1, to: day)
        var clipped: [PlacedEvent] = []
        for event in events {
            let from = max(event.start, day)
            let to = min(max(event.end, from.addingTimeInterval(20 * 60)), dayEnd)
            clipped.append(PlacedEvent(event: event, start: from, end: to, column: 0, columns: 1))
        }
        clipped.sort { a, b in
            if a.start != b.start { return a.start < b.start }
            return a.end > b.end
        }

        var result: [PlacedEvent] = []
        var group: [PlacedEvent] = []
        var columnEnds: [Date] = []
        var groupEnd = Date.distantPast

        for var item in clipped {
            // Nothing in the group still running: it's finished, give its events their widths.
            if !group.isEmpty && item.start >= groupEnd {
                let count = max(1, columnEnds.count)
                for var done in group {
                    done.columns = count
                    result.append(done)
                }
                group = []
                columnEnds = []
            }
            if let free = columnEnds.firstIndex(where: { $0 <= item.start }) {
                item.column = free
                columnEnds[free] = item.end
            } else {
                item.column = columnEnds.count
                columnEnds.append(item.end)
            }
            groupEnd = group.isEmpty ? item.end : max(groupEnd, item.end)
            group.append(item)
        }
        let count = max(1, columnEnds.count)
        for var done in group {
            done.columns = count
            result.append(done)
        }
        return result
    }
}

private struct DayColumn: View {
    let day: Date
    let events: [WeekEvent]
    let width: CGFloat
    let hourHeight: CGFloat
    let onOpen: (WeekEvent) -> Void
    let onNew: (Date, Bool) -> Void

    var body: some View {
        let placed = WeekLayout.place(events, on: day)
        let isToday = Day.isSameDay(day, Date())
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(isToday ? Theme.accent.opacity(0.04) : Color.clear)
                .allowsHitTesting(false)
            // Half-hour spots: double-click one to start an event there.
            VStack(spacing: 0) {
                ForEach(0..<48, id: \.self) { slot in
                    Color.clear
                        .frame(width: width, height: hourHeight / 2)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { onNew(slotStart(slot), false) }
                }
            }
            ForEach(placed) { item in
                block(item)
            }
        }
        .frame(width: width, height: hourHeight * 24, alignment: .topLeading)
    }

    private func slotStart(_ slot: Int) -> Date {
        Calendar.current.date(bySettingHour: slot / 2, minute: (slot % 2) * 30, second: 0, of: day)
            ?? day.addingTimeInterval(Double(slot) * 1800)
    }

    private func block(_ item: PlacedEvent) -> some View {
        let columnWidth = width / CGFloat(max(1, item.columns))
        let x = CGFloat(item.column) * columnWidth
        let top = CGFloat(item.start.timeIntervalSince(day) / 3600) * hourHeight
        let length = CGFloat(item.end.timeIntervalSince(item.start) / 3600) * hourHeight
        let height = max(18, length - 2)
        return EventBlock(event: item.event, height: height)
            .frame(width: max(12, columnWidth - 3), height: height)
            .offset(x: x + 1, y: top + 1)
            .onTapGesture { onOpen(item.event) }
    }
}

/// One timed event in its calendar's colour: title, then the time and place when there's room.
private struct EventBlock: View {
    let event: WeekEvent
    let height: CGFloat
    @State private var hovering = false

    var body: some View {
        let isPast = event.end < Date()
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(event.color.opacity(isPast ? 0.14 : (hovering ? 0.36 : 0.26)))
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(event.color.opacity(isPast ? 0.5 : 1))
                .frame(width: 3)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(height > 44 ? 2 : 1)
                if height > 34 {
                    Text(event.start.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if height > 62 && !event.location.isEmpty {
                    Label(event.location, systemImage: "mappin.and.ellipse")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(isPast ? Color.secondary : Color.primary)
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .padding(.top, height > 24 ? 4 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(helpText)
        .accessibilityAddTraits(.isButton)
    }

    private var helpText: String {
        var text = "\(event.title), \(event.timeText)"
        if !event.location.isEmpty { text += ", \(event.location)" }
        if !event.calendarName.isEmpty { text += " · \(event.calendarName)" }
        return text
    }
}

// MARK: - Event sheet

/// Adds a new event (item nil) or changes one: title, place, all day or times, calendar, alert
/// and notes. Events from calendars you can't change (holidays, birthdays, subscriptions) open
/// read-only.
private struct EventEditor: View {
    let item: WeekEvent?
    @ObservedObject private var service = CalendarStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var location: String
    @State private var notes: String
    @State private var isAllDay: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var calendarID: String
    @State private var alert: EventAlert
    private let originalAlert: EventAlert
    @State private var confirmingDelete = false

    init(item: WeekEvent?, start: Date, allDay: Bool, defaultCalendarID: String, lastAlert: EventAlert) {
        self.item = item
        if let item {
            _title = State(initialValue: item.title)
            _location = State(initialValue: item.location)
            _notes = State(initialValue: item.notes)
            _isAllDay = State(initialValue: item.isAllDay)
            _start = State(initialValue: item.start)
            // All-day events end at the last moment of their last day (or midnight after it).
            let lastDay = Day.start(max(item.start, item.end.addingTimeInterval(-1)))
            _end = State(initialValue: item.isAllDay ? lastDay : item.end)
            _calendarID = State(initialValue: item.calendarID)
            let current = EventAlert.from(item.alertMinutes)
            _alert = State(initialValue: current)
            originalAlert = current
        } else {
            _title = State(initialValue: "")
            _location = State(initialValue: "")
            _notes = State(initialValue: "")
            _isAllDay = State(initialValue: allDay)
            _start = State(initialValue: start)
            _end = State(initialValue: allDay ? start : start.addingTimeInterval(3600))
            _calendarID = State(initialValue: defaultCalendarID)
            let first: EventAlert = allDay ? .none : lastAlert
            _alert = State(initialValue: first)
            originalAlert = first
        }
    }

    private var canEdit: Bool {
        item?.canEdit ?? true
    }

    private var heading: String {
        if item == nil { return "New event" }
        return canEdit ? "Edit event" : "Event"
    }

    private var editableCalendars: [CalendarInfo] {
        service.calendars.filter { $0.canEdit }
    }

    private var isValid: Bool {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return isAllDay ? Day.start(end) >= Day.start(start) : end > start
    }

    private var timeProblem: String? {
        if isAllDay { return Day.start(end) < Day.start(start) ? "It ends before it starts." : nil }
        return end <= start ? "It ends before it starts." : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(heading)
                    .font(.display(22))
                Spacer()
                if let item {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(item.color)
                            .frame(width: 8, height: 8)
                        Text(item.calendarName)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Group {
                TextField("Title", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                TextField("Location", text: $location)
                    .textFieldStyle(.roundedBorder)

                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text("Time").foregroundStyle(.secondary)
                        Toggle("All day", isOn: $isAllDay.animation(.easeOut(duration: 0.15)))
                            .toggleStyle(.checkbox)
                    }
                    GridRow {
                        Text("Starts").foregroundStyle(.secondary)
                        DatePicker("Starts", selection: $start, displayedComponents: dateParts)
                            .labelsHidden()
                            .fixedSize()
                    }
                    GridRow {
                        Text("Ends").foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            DatePicker("Ends", selection: $end, displayedComponents: dateParts)
                                .labelsHidden()
                                .fixedSize()
                            if let timeProblem {
                                Text(timeProblem)
                                    .font(.caption)
                                    .foregroundStyle(Theme.warn)
                            } else if !isAllDay {
                                Text(lengthText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    GridRow {
                        Text("Calendar").foregroundStyle(.secondary)
                        Picker("Calendar", selection: $calendarID) {
                            if !canEdit, let item {
                                Text(item.calendarName).tag(item.calendarID)
                            }
                            ForEach(editableCalendars) { calendar in
                                Label {
                                    Text(calendar.title)
                                } icon: {
                                    Image(systemName: "circle.fill").foregroundStyle(calendar.color)
                                }
                                .tag(calendar.id)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    GridRow {
                        Text("Alert").foregroundStyle(.secondary)
                        Picker("Alert", selection: $alert) {
                            ForEach(EventAlert.allCases) { choice in
                                Text(choice.title).tag(choice)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }

                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
            }
            .disabled(!canEdit)

            if item?.repeats == true && canEdit {
                Label("This event repeats. Changes here apply to this day only.", systemImage: "repeat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !canEdit {
                Label("\(item?.calendarName ?? "This calendar") can't be changed. Open Calendar to see more.", systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if alert != .none {
                Text("You'll get an alert on your Mac and iPhone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if item != nil && canEdit {
                    Button("Delete", role: .destructive) { confirmingDelete = true }
                }
                Button("Open Calendar") { service.openApp() }
                Spacer()
                Button(canEdit ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if canEdit {
                    Button(item == nil ? "Add" : "Save", action: save)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isValid)
                }
            }
        }
        .padding(22)
        .frame(width: 520)
        // Moving the start keeps the event the same length.
        .onChange(of: start) { old, new in
            end = end.addingTimeInterval(new.timeIntervalSince(old))
        }
        .confirmationDialog("Delete \u{201C}\(title)\u{201D}?", isPresented: $confirmingDelete) {
            Button("Delete event", role: .destructive) {
                if let item { service.delete(item) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(item?.repeats == true
                 ? "Only this day of the repeating event is removed, from Calendar on all your devices."
                 : "It's removed from Calendar on all your devices.")
        }
    }

    private var dateParts: DatePickerComponents {
        isAllDay ? [.date] : [.date, .hourAndMinute]
    }

    /// "1 hr 30 min".
    private var lengthText: String {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    private func save() {
        let draft = EventDraft(title: title, location: location, notes: notes, start: start, end: end,
                               isAllDay: isAllDay, calendarID: calendarID, alert: alert,
                               alertChanged: alert != originalAlert)
        if item == nil && !isAllDay { service.lastAlert = alert }
        if service.save(draft, editing: item) { dismiss() }
    }
}
