import SwiftUI

// MARK: - Row

struct TaskRow: View {
    @EnvironmentObject var store: AppStore
    var task: TaskItem
    var onEdit: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 9) {
            CheckCircle(isOn: task.isDone, color: task.area?.color ?? Theme.accent) {
                store.toggleTask(task.id)
            }
            Text(task.title)
                .strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
                .lineLimit(2)
            Spacer(minLength: 6)
            if let due = task.due, !task.isDone, !task.isDueToday {
                Text(Day.relativeLabel(due))
                    .font(.caption)
                    .foregroundStyle(task.isOverdue ? Theme.warn : Color.secondary)
            }
            // A note icon on tasks with notes (Views/TasksMore.swift).
            if !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Image(systemName: "note.text")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .help(task.notes)
            }
            if let area = task.area {
                Circle()
                    .fill(area.color)
                    .frame(width: 7, height: 7)
                    .help(area.title)
            }
            if !task.isDone {
                Button {
                    var copy = task
                    copy.isPriority.toggle()
                    store.saveTask(copy)
                } label: {
                    Image(systemName: task.isPriority ? "star.fill" : "star")
                        .font(.system(size: 12))
                        .foregroundStyle(task.isPriority ? Theme.ember : Color.primary.opacity(0.3))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(task.isPriority ? "Remove star" : "Star to keep it on today's list")
                .accessibilityLabel(task.isPriority ? "Remove star" : "Star")
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            if let onEdit {
                Button("Edit…") { onEdit() }
            }
            Menu("Due") {
                Button("Today") { setDue(Date()) }
                Button("Tomorrow") { setDue(Day.adding(1, to: Date())) }
                Button("In 2 days") { setDue(Day.adding(2, to: Date())) }
                Button("This weekend") { setDue(TasksMore.thisWeekend()) }
                Button("Next week") { setDue(Day.adding(7, to: Date())) }
                Button("No date") { setDue(nil) }
            }
            Menu("Area") {
                Button("None") { setArea(nil) }
                ForEach(LifeArea.allCases) { area in
                    Button(area.title) { setArea(area) }
                }
            }
            Button("Duplicate") {
                if var copy = store.addTask(task.title, due: task.due, area: task.area, priority: task.isPriority) {
                    copy.notes = task.notes
                    store.saveTask(copy)
                }
            }
            Button("Copy Title") { Paste.copy(task.title) }
            Divider()
            Button("Delete", role: .destructive) {
                store.deleteTask(task.id)
            }
        }
    }

    private func setDue(_ date: Date?) {
        var copy = task
        copy.due = date
        store.saveTask(copy)
    }

    private func setArea(_ area: LifeArea?) {
        var copy = task
        copy.area = area
        store.saveTask(copy)
    }
}

// MARK: - Screen

struct TasksView: View {
    @EnvironmentObject var store: AppStore

    enum DueChoice: String, CaseIterable, Identifiable {
        case noDate = "No date"
        case today = "Today"
        case tomorrow = "Tomorrow"
        case nextWeek = "Next week"

        var id: String { rawValue }

        var date: Date? {
            switch self {
            case .noDate: return nil
            case .today: return Date()
            case .tomorrow: return Day.adding(1, to: Date())
            case .nextWeek: return Day.adding(7, to: Date())
            }
        }
    }

    @State private var draft = ""
    @State private var draftDue: DueChoice = .today
    @State private var draftArea: LifeArea? = nil
    @State private var filter: LifeArea? = nil
    @State private var editing: TaskItem? = nil
    @State private var showAllCompleted = false
    /// The search field in the header (Views/TasksMore.swift).
    @State private var search = ""

    private var openTasks: [TaskItem] {
        store.data.tasks.filter { !$0.isDone && (filter == nil || $0.area == filter) && TasksMore.matches($0, search) }
    }

    private var overdue: [TaskItem] {
        openTasks.filter { $0.isOverdue }.sorted { ($0.due ?? .distantPast) < ($1.due ?? .distantPast) }
    }

    private var dueToday: [TaskItem] {
        openTasks.filter { $0.isDueToday }.sorted { $0.isPriority && !$1.isPriority }
    }

    private var upcoming: [TaskItem] {
        let today = Day.start(Date())
        return openTasks
            .filter { task in
                guard let due = task.due else { return false }
                return Day.start(due) > today
            }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    private var someday: [TaskItem] {
        openTasks.filter { $0.due == nil }.sorted { a, b in
            if a.isPriority != b.isPriority { return a.isPriority }
            return a.createdAt > b.createdAt
        }
    }

    private var completed: [TaskItem] {
        store.data.tasks
            .filter { $0.isDone && (filter == nil || $0.area == filter) && TasksMore.matches($0, search) }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    private var subtitle: String {
        let count = openTasks.count
        if count == 0 { return "Nothing open." }
        var text = "\(count) open"
        if !overdue.isEmpty { text += ", \(overdue.count) overdue" }
        if !dueToday.isEmpty { text += ", \(dueToday.count) due today" }
        return text + "."
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader("Tasks", subtitle: subtitle) {
                        TextField("Search tasks", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .help("Shows only tasks whose title or notes have these words")
                        OptionalAreaPicker(title: "Show", noneLabel: "All areas", selection: $filter)
                            .labelsHidden()
                            .frame(width: 150)
                            .help("Filter by life area")
                    }
                    addBar
                    if geo.size.width >= 980 {
                        HStack(alignment: .top, spacing: Theme.gap) {
                            VStack(spacing: Theme.gap) { datedSections }
                            VStack(spacing: Theme.gap) { undatedSections }
                        }
                    } else {
                        VStack(spacing: Theme.gap) {
                            datedSections
                            undatedSections
                        }
                    }
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1300, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .pageBackground()
        .sheet(item: $editing) { task in
            TaskEditor(task: task) { updated in
                store.saveTask(updated)
            }
        }
    }

    private var addBar: some View {
        Surface(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                TextField("Add a task", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .onSubmit(add)
                Picker("Due", selection: $draftDue) {
                    ForEach(DueChoice.allCases) { choice in
                        Text(choice.rawValue).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
                OptionalAreaPicker(selection: $draftArea)
                    .labelsHidden()
                    .frame(width: 130)
                Button("Add", action: add)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func add() {
        // "Call the bank tomorrow" is due tomorrow, titled "Call the bank" (Views/TasksMore.swift).
        let read = TasksMore.split(draft)
        if store.addTask(read.title, due: read.due ?? draftDue.date, area: draftArea) != nil {
            draft = ""
        }
    }

    @ViewBuilder
    private var datedSections: some View {
        if !overdue.isEmpty {
            section("Overdue", tasks: overdue)
        }
        section("Today", tasks: dueToday, empty: "Nothing due today.")
        section("Upcoming", tasks: upcoming, empty: "Nothing scheduled ahead.")
    }

    @ViewBuilder
    private var undatedSections: some View {
        section("Someday", tasks: someday, empty: "Tasks without a date wait here.")
        if !completed.isEmpty {
            Panel("Done") {
                Text("\(completed.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } content: {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(showAllCompleted ? completed : Array(completed.prefix(8))) { task in
                        TaskRow(task: task, onEdit: { editing = task })
                    }
                    if completed.count > 8 {
                        Button(showAllCompleted ? "Show fewer" : "Show all \(completed.count)") {
                            showAllCompleted.toggle()
                        }
                        .buttonStyle(.link)
                    }
                }
            }
        }
    }

    private func section(_ title: String, tasks: [TaskItem], empty: String = "") -> some View {
        Panel(title) {
            if !tasks.isEmpty {
                HStack(spacing: 10) {
                    // Overdue: move them all to today in one go (Views/TasksMore.swift).
                    if title == "Overdue" {
                        Button("Move all to today") {
                            for task in tasks {
                                var copy = task
                                copy.due = Date()
                                store.saveTask(copy)
                            }
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                    Text("\(tasks.count)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contextMenu {
                            Button("Copy as a List") { TasksMore.copyList(title, tasks) }
                        }
                        .help("Right-click to copy these as a list")
                }
            }
        } content: {
            if tasks.isEmpty {
                Text(empty)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(tasks) { task in
                        TaskRow(task: task, onEdit: { editing = task })
                    }
                }
            }
        }
    }
}

// MARK: - Editor

struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TaskItem
    @State private var hasDue: Bool
    @State private var due: Date
    var onSave: (TaskItem) -> Void

    init(task: TaskItem, onSave: @escaping (TaskItem) -> Void) {
        _draft = State(initialValue: task)
        _hasDue = State(initialValue: task.due != nil)
        _due = State(initialValue: task.due ?? Date())
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Task") {
                    TextField("Title", text: $draft.title)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section {
                    OptionalAreaPicker(selection: $draft.area)
                    Toggle("Has a due date", isOn: $hasDue)
                    if hasDue {
                        DatePicker("Due", selection: $due, displayedComponents: .date)
                    }
                    Toggle("Starred", isOn: $draft.isPriority)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save changes") {
                    var result = draft
                    result.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.due = hasDue ? due : nil
                    onSave(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 460, height: 400)
    }
}
