import SwiftUI
import Combine

/// Today on the Mac's dashboard: the list, habits, check-in, focus timer and agenda.
struct TodayScreen: View {
    /// Opens Joey, listening (the core).
    var talk: () -> Void = {}
    @StateObject private var feed = Feed<TodayDTO>("today.get", every: 4)
    @ObservedObject private var store = PhoneStore.shared
    @ObservedObject private var account = PhoneAccount.shared
    @ObservedObject private var calendar = PhoneCalendar.shared
    @ObservedObject private var nav = JoeyNav.shared
    @EnvironmentObject var client: LinkClient
    @State private var newTask = ""
    @State private var tomorrowTask = ""
    @State private var editingTask: EditID?
    @State private var addingHabit = false

    struct EditID: Identifiable { let id: String }
    @State private var opened = Date()
    @FocusState private var addingTask: Bool

    /// Signed in to the account: tasks, habits and check-in are the synced copy on this phone,
    /// so they work with the Mac off. Otherwise they come from the Mac, as before.
    private var fromAccount: Bool { account.isSignedIn && store.hasCopy }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if client.isPaired { ConnectionStrip() }
                    MissionControl(today: feed.value, talk: talk)
                    if fromAccount {
                        let _ = store.version
                        if let today = feed.value { FocusCard(focus: today.focus, feed: feed) }
                        tasks(store.taskCards, toggle: { task in
                            Haptics.tap()
                            store.toggleTask(task.id)
                        }, add: { store.addTask($0) }, delete: { store.deleteTask($0.id) },
                           star: { store.setPriority($0.id, !$0.priority) },
                           later: { task in
                               if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) {
                                   Haptics.success()
                                   store.moveTask(task.id, to: tomorrow)
                               }
                           }, edit: { editingTask = EditID(id: $0.id) })
                        if Calendar.current.component(.hour, from: Date()) >= 18 { tomorrowCard }
                        if client.isPaired { MacTimersCard() }
                        habits(store.habitCards, toggle: { habit in
                            Haptics.tap()
                            store.toggleHabit(habit.id)
                        }, yesterday: { habit in
                            Haptics.tap()
                            store.toggleYesterday(habit.id)
                        }, wasDoneYesterday: { store.doneYesterday($0.id) },
                           addHabit: { addingHabit = true },
                           stop: { store.archiveHabit($0.id) })
                        CheckInCard(checkIn: store.checkIn) { key, value in
                            let field = key == "sleep" ? "sleepHours" : key
                            if key == "mood" || key == "energy" || key == "water" || key == "coffee" {
                                store.setDay([field: value.map { Int($0) }])
                            } else {
                                store.setDay([field: value])
                            }
                        }
                        journalLink
                        if let today = feed.value {
                            agenda(today)
                        } else {
                            phoneAgenda
                        }
                        if let problem = store.problem {
                            Text(problem).font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if let today = feed.value {
                        header(today)
                        FocusCard(focus: today.focus, feed: feed)
                        tasks(today.tasks, toggle: toggleTask, add: { title in
                            Task { await feed.send("task.add", ["title": .string(title)]) }
                        }, delete: { task in
                            Task { await feed.send("task.delete", ["id": .string(task.id)]) }
                        })
                        habits(today.habits) { habit in
                            Haptics.tap()
                            feed.adjust { today in
                                if let index = today.habits.firstIndex(where: { $0.id == habit.id }) {
                                    today.habits[index].done.toggle()
                                }
                            }
                            Task { await feed.send("habit.toggle", ["id": .string(habit.id)]) }
                        }
                        CheckInCard(checkIn: today.checkIn) { key, value in
                            feed.adjust { CheckInCard.apply(key, value, to: &$0.checkIn) }
                            let sent: JSONValue = value.map { .number($0) } ?? .null
                            Task { await feed.send("checkin.set", [key: sent]) }
                        }
                        agenda(today)
                    } else if account.isSignedIn {
                        // Signed in but the account's copy hasn't arrived yet.
                        PatientLoading(since: opened, usual: 15, what: "Getting your list")
                    } else if client.isPaired {
                        Loading(problem: feed.hasLoaded ? feed.problem : nil)
                    } else {
                        Hint(symbol: "person.crop.circle.badge.checkmark", title: "Sign in to use this without the \(Words.computer)",
                             message: "Sign in to your Life Dashboard account in More, Settings, Account, and your tasks, habits and journal work from anywhere.")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .pageWash()
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await feed.refresh()
                await store.sync()
                await calendar.refresh()
                await PhoneWeather.shared.refresh()
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .polling(feed)
        .onChange(of: nav.addRequests) { _, _ in focusAdd() }
        .sheet(item: $editingTask) { TaskEditor(id: $0.id) }
        .sheet(isPresented: $addingHabit) { NewHabitSheet() }
        .onAppear { if nav.pendingAdd { focusAdd() } }
        .task {
            await calendar.refresh()
            await PhoneWeather.shared.refreshIfNeeded()
            store.publishWidget()
        }
    }

    /// Today's events from the iPhone's own Calendar, when the Mac isn't answering.
    @ViewBuilder
    private var phoneAgenda: some View {
        if calendar.allowed {
            Card(title: "Agenda") {
                if calendar.events.isEmpty {
                    Text("Nothing on the calendar today.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(calendar.events) { event in
                    HStack(alignment: .top, spacing: 12) {
                        Text(event.allDay ? "All day" : TimeText.time(event.start))
                            .font(.stat(14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 70, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                            if !event.location.isEmpty {
                                Text(event.location).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    // MARK: Header

    private func greeting(_ name: String) -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 18 ? "Good afternoon" : "Good evening")
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? part : "\(part), \(trimmed)"
    }

    private func header(_ today: TodayDTO) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(greeting(LookStore.name.isEmpty ? today.name : LookStore.name))
                .font(.display(30))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                if let weather = today.weather {
                    Label {
                        Text("\(Int(weather.temperature.rounded()))° \(weather.summary.lowercased()) in \(weather.city)")
                    } icon: {
                        Image(systemName: weather.symbol)
                            .symbolRenderingMode(.multicolor)
                    }
                }
                if let unread = today.unread, unread > 0 {
                    Label("\(unread) unread", systemImage: "envelope.fill")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let playing = today.nowPlaying {
                Label(playing, systemImage: "music.note")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.top, 12)
    }

    // MARK: Tasks

    private func tasks(_ list: [TaskDTO], toggle: @escaping (TaskDTO) -> Void, add: @escaping (String) -> Void,
                       delete: @escaping (TaskDTO) -> Void, star: ((TaskDTO) -> Void)? = nil,
                       later: ((TaskDTO) -> Void)? = nil, edit: ((TaskDTO) -> Void)? = nil) -> some View {
        let left = list.filter { !$0.done }.count
        return Card(title: "Today's list", trailing: list.isEmpty ? nil : (left == 0 ? "All done" : "\(left) left")) {
            if list.isEmpty {
                Text("Nothing due. Add what matters most today.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(list) { task in
                Button {
                    toggle(task)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        CheckMark(isOn: task.done)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title)
                                .strikethrough(task.done)
                                .foregroundStyle(task.done ? Color.secondary : Color.primary)
                                .multilineTextAlignment(.leading)
                            if task.overdue {
                                Text("Due \(task.due.lowercased())")
                                    .font(.caption)
                                    .foregroundStyle(Palette.warn)
                            }
                        }
                        Spacer(minLength: 0)
                        if task.priority && !task.done {
                            Image(systemName: "star.fill")
                                .font(.footnote)
                                .foregroundStyle(Palette.ember)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let edit {
                        Button {
                            edit(task)
                        } label: {
                            Label("Edit\u{2026}", systemImage: "pencil")
                        }
                    }
                    if let star, !task.done {
                        Button {
                            star(task)
                        } label: {
                            Label(task.priority ? "Remove star" : "Star it", systemImage: task.priority ? "star.slash" : "star")
                        }
                    }
                    if let later, !task.done {
                        Button {
                            later(task)
                        } label: {
                            Label("Move to tomorrow", systemImage: "arrow.turn.up.right")
                        }
                    }
                    Button(role: .destructive) {
                        delete(task)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .foregroundStyle(.secondary)
                    .frame(width: 26)
                TextField("Add something for today", text: $newTask)
                    .focused($addingTask)
                    .submitLabel(.done)
                    .onSubmit {
                        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty else { return }
                        newTask = ""
                        Haptics.success()
                        add(title)
                    }
            }
        }
    }

    /// "Add a task" from Control Center or the Action Button: the add box, keyboard up.
    private func focusAdd() {
        nav.pendingAdd = false
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            addingTask = true
        }
    }

    /// A row into the journal, with the start of today's note once there is one.
    private var journalLink: some View {
        let note = store.day()["note"] as? String ?? ""
        return NavigationLink {
            JournalScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "book.closed.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Journal").font(.headline).foregroundStyle(Color.primary)
                    Text(note.isEmpty ? "How did today go?" : note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .glassCard(18)
        }
        .buttonStyle(PressScale())
    }

    /// In the evening: what's due tomorrow, and a box to add to it.
    private var tomorrowCard: some View {
        let list = store.tomorrowCards
        return Card(title: "Tomorrow", trailing: list.isEmpty ? nil : "\(list.count)") {
            if list.isEmpty {
                Text("Nothing yet. Plan tomorrow before bed.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(list) { task in
                HStack(spacing: 12) {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                    Text(task.title)
                    Spacer(minLength: 0)
                    if task.priority { Image(systemName: "star.fill").font(.footnote).foregroundStyle(Palette.ember) }
                }
                .contextMenu {
                    Button {
                        store.moveTask(task.id, to: Date())
                    } label: {
                        Label("Do it today instead", systemImage: "arrow.uturn.left")
                    }
                    Button(role: .destructive) {
                        store.deleteTask(task.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .foregroundStyle(.secondary)
                    .frame(width: 26)
                TextField("Add something for tomorrow", text: $tomorrowTask)
                    .submitLabel(.done)
                    .onSubmit {
                        let title = tomorrowTask.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty, let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) else { return }
                        tomorrowTask = ""
                        Haptics.success()
                        store.addTask(title, due: tomorrow)
                    }
            }
        }
    }

    private func toggleTask(_ task: TaskDTO) {
        Haptics.tap()
        feed.adjust { today in
            if let index = today.tasks.firstIndex(where: { $0.id == task.id }) {
                today.tasks[index].done.toggle()
            }
        }
        Task { await feed.send("task.toggle", ["id": .string(task.id)]) }
    }

    // MARK: Habits

    private func habits(_ list: [HabitDTO], toggle: @escaping (HabitDTO) -> Void, yesterday: ((HabitDTO) -> Void)? = nil,
                        wasDoneYesterday: @escaping (HabitDTO) -> Bool = { _ in false },
                        addHabit: (() -> Void)? = nil, stop: ((HabitDTO) -> Void)? = nil) -> some View {
        let done = list.filter { $0.done }.count
        return Card(title: "Habits", trailing: list.isEmpty ? nil : "\(done) of \(list.count)") {
            if list.isEmpty {
                Text("No habits are scheduled for today.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(list) { habit in
                Button {
                    toggle(habit)
                } label: {
                    HStack(spacing: 12) {
                        CheckMark(isOn: habit.done, color: Palette.good)
                        Image(systemName: habit.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        Text(habit.name)
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 0)
                        if habit.streak > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "flame.fill")
                                    .foregroundStyle(Palette.ember)
                                Text("\(habit.streak)")
                                    .font(.stat(14))
                                    .foregroundStyle(Color.primary)
                            }
                            .font(.footnote)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let yesterday {
                        Button {
                            yesterday(habit)
                        } label: {
                            Label(wasDoneYesterday(habit) ? "Untick yesterday" : "I did it yesterday too",
                                  systemImage: wasDoneYesterday(habit) ? "arrow.uturn.backward" : "checkmark.circle")
                        }
                    }
                    if let stop {
                        Button(role: .destructive) {
                            stop(habit)
                        } label: {
                            Label("Stop this habit", systemImage: "archivebox")
                        }
                    }
                }
            }
            if let addHabit {
                Button {
                    Haptics.tap()
                    addHabit()
                } label: {
                    Label("New habit", systemImage: "plus")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Agenda

    @ViewBuilder
    private func agenda(_ today: TodayDTO) -> some View {
        if today.calendarConnected || !today.reminders.isEmpty {
            Card(title: "Agenda") {
                if today.events.isEmpty && today.reminders.isEmpty {
                    Text("Nothing on the calendar today.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(today.events) { event in
                    HStack(alignment: .top, spacing: 12) {
                        Text(event.allDay ? "All day" : TimeText.time(event.start))
                            .font(.stat(14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 70, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                            if !event.location.isEmpty {
                                Text(event.location)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                ForEach(today.reminders) { reminder in
                    Button {
                        Haptics.tap()
                        Task { await feed.send("reminder.complete", ["id": .string(reminder.id)]) }
                    } label: {
                        HStack(spacing: 12) {
                            CheckMark(isOn: false, size: 22)
                            Text(reminder.title)
                                .foregroundStyle(Color.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Text(reminder.list)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Focus

private struct FocusCard: View {
    var focus: FocusDTO
    @ObservedObject var feed: Feed<TodayDTO>

    /// When `focus` arrived, so the clock can keep counting between updates.
    @State private var received = Date()
    @State private var now = Date()
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var remaining: Double {
        guard focus.status == "running" else { return focus.remaining }
        return max(0, focus.remaining - now.timeIntervalSince(received))
    }

    private var progress: Double {
        guard focus.status != "idle", focus.total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / focus.total))
    }

    private var isBreak: Bool { focus.phase == "break" }

    var body: some View {
        Card {
            HStack(spacing: 16) {
                ZStack {
                    Ring(progress: progress, color: isBreak ? Palette.good : .accentColor, lineWidth: 7)
                    Text(TimeText.clock(remaining))
                        .font(.stat(19))
                }
                .frame(width: 92, height: 92)

                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.headline)
                    Text(focus.minutesToday == 0 ? "No focus time yet today" : "\(focus.minutesToday) min focused today")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button(primaryLabel) {
                            Haptics.tap()
                            Task { await feed.send("focus.do", ["action": .string("toggle")]) }
                        }
                        .buttonStyle(.borderedProminent)
                        if focus.status != "idle" {
                            Button(isBreak ? "Skip" : "Finish") {
                                Task { await feed.send("focus.do", ["action": .string(isBreak ? "skipBreak" : "finish")]) }
                            }
                            .buttonStyle(.bordered)
                        } else if isBreak {
                            Button("Skip break") {
                                Task { await feed.send("focus.do", ["action": .string("skipBreak")]) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .onChange(of: focus) { _, _ in
            received = Date()
            now = Date()
        }
        .onReceive(tick) { date in
            if focus.status == "running" { now = date }
        }
    }

    private var title: String {
        switch focus.status {
        case "running": return isBreak ? "On a break" : "Focusing"
        case "paused": return "Paused"
        default: return isBreak ? "Break time" : "Ready when you are"
        }
    }

    private var primaryLabel: String {
        switch focus.status {
        case "running": return "Pause"
        case "paused": return "Resume"
        default: return isBreak ? "Start break" : "Start focus"
        }
    }
}

// MARK: - Check-in

private struct CheckInCard: View {
    var checkIn: CheckInDTO
    /// Sets one field ("mood", "energy", "water", "coffee", "sleep"); nil clears it.
    var set: (String, Double?) -> Void

    /// The same change on a copy shown before the Mac confirms it.
    static func apply(_ key: String, _ value: Double?, to checkIn: inout CheckInDTO) {
        switch key {
        case "mood": checkIn.mood = value.map { Int($0) }
        case "energy": checkIn.energy = value.map { Int($0) }
        case "water": checkIn.water = Int(value ?? 0)
        case "coffee": checkIn.coffee = Int(value ?? 0)
        case "sleep": checkIn.sleep = value
        default: break
        }
    }

    private let moodSymbols = ["cloud.heavyrain.fill", "cloud.drizzle.fill", "cloud.fill", "cloud.sun.fill", "sun.max.fill"]
    private let moodNames = ["Rough", "Low", "Okay", "Good", "Great"]

    var body: some View {
        Card(title: "Check-in") {
            row("Mood") {
                HStack(spacing: 6) {
                    ForEach(1...5, id: \.self) { value in
                        Button {
                            pick("mood", checkIn.mood == value ? nil : value)
                        } label: {
                            Image(systemName: moodSymbols[value - 1])
                                .symbolRenderingMode(checkIn.mood == value ? .multicolor : .monochrome)
                                .foregroundStyle(checkIn.mood == value ? Color.primary : Color.secondary.opacity(0.6))
                                .frame(width: 40, height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(checkIn.mood == value ? Color.accentColor.opacity(0.18) : Palette.track.opacity(0.6))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(moodNames[value - 1])
                    }
                }
            }
            row("Energy") {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(1...5, id: \.self) { value in
                        Button {
                            pick("energy", checkIn.energy == value ? nil : value)
                        } label: {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(value <= (checkIn.energy ?? 0) ? Palette.ember : Palette.track)
                                .frame(width: 30, height: CGFloat(10 + value * 5))
                                .frame(height: 36, alignment: .bottom)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Energy \(value) of 5")
                    }
                }
            }
            row("Water") {
                counter(checkIn.water, target: checkIn.waterTarget, symbol: "drop.fill", color: Palette.water, key: "water")
            }
            row("Coffee") {
                counter(checkIn.coffee, target: 4, symbol: "cup.and.saucer.fill", color: Palette.coffee, key: "coffee")
            }
            row("Sleep") {
                HStack(spacing: 10) {
                    if let sleep = checkIn.sleep {
                        Text("\(sleep.trimmed) h")
                            .font(.stat(17))
                        Stepper("Sleep", value: Binding(
                            get: { sleep },
                            set: { newValue in
                                set("sleep", min(16, max(0, newValue)))
                            }
                        ), in: 0...16, step: 0.5)
                        .labelsHidden()
                    } else {
                        Button("Log last night") {
                            set("sleep", checkIn.sleepTarget)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            if let steps = checkIn.steps {
                row("Steps") {
                    HStack(spacing: 6) {
                        Image(systemName: "figure.walk")
                            .foregroundStyle(.secondary)
                        Text(steps.formatted())
                            .font(.stat(17))
                    }
                }
            }
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func pick(_ key: String, _ value: Int?) {
        Haptics.tap()
        set(key, value.map(Double.init))
    }

    /// A row of icons: tap the nth to set the count to n, tap it again to step back one.
    private func counter(_ count: Int, target: Int, symbol: String, color: Color, key: String) -> some View {
        let shown = min(10, max(target, count + 1))
        return HStack(spacing: 3) {
            ForEach(1...max(1, shown), id: \.self) { index in
                Button {
                    let next = count == index ? index - 1 : index
                    Haptics.tap()
                    set(key, Double(next))
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 15))
                        .foregroundStyle(index <= count ? color : Color.primary.opacity(0.2))
                        .frame(width: 22, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if count > 10 {
                Text("\(count)")
                    .font(.stat(13))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count)")
    }
}
