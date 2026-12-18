import SwiftUI

// Editing on the phone (18 Dec): a task's title, notes, day and star, and new habits. Both write
// into the synced copy (PhoneStore) in the Mac's shape, so they show on the Mac within a minute.

/// Hold a task on Today, Edit.
struct TaskEditor: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var hasDay = true
    @State private var due = Date()
    @State private var priority = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Task", text: $title, axis: .vertical)
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...8)
                }
                Section {
                    Toggle("Starred", isOn: $priority)
                    Toggle("On a day", isOn: $hasDay.animation())
                    if hasDay {
                        DatePicker("Day", selection: $due, displayedComponents: .date)
                        HStack(spacing: 8) {
                            quick("Today", 0)
                            quick("Tomorrow", 1)
                            quick("Next week", 7)
                        }
                    }
                }
                Section {
                    Button("Delete task", role: .destructive) {
                        PhoneStore.shared.deleteTask(id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        PhoneStore.shared.updateTask(id, title: clean, notes: notes, due: hasDay ? due : nil, priority: priority)
                        Haptics.success()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func quick(_ label: String, _ days: Int) -> some View {
        Button(label) {
            Haptics.select()
            due = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        }
        .buttonStyle(.bordered)
        .font(.subheadline)
    }

    private func load() {
        guard let task = PhoneStore.shared.tasks.first(where: { $0.id == id }) else { return }
        title = task.title
        notes = task.notes
        hasDay = task.due != nil
        due = task.due ?? Date()
        priority = task.priority
    }
}

/// "New habit" at the bottom of Today's Habits.
struct NewHabitSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "checkmark.circle"
    @State private var area = "health"
    @State private var weekdays: Set<Int> = [1, 2, 3, 4, 5, 6, 7]

    private static let symbols = ["checkmark.circle", "figure.walk", "book.fill", "moon.fill", "drop.fill", "dumbbell.fill",
                                  "leaf.fill", "brain.head.profile", "pencil", "music.note", "fork.knife", "bed.double.fill"]
    private static let areas = [("health", "Health"), ("mind", "Mind"), ("work", "Work"), ("money", "Money"),
                                ("people", "People"), ("play", "Play")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's the habit?", text: $name)
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Self.symbols, id: \.self) { item in
                            Button {
                                Haptics.select()
                                symbol = item
                            } label: {
                                Image(systemName: item)
                                    .font(.title3)
                                    .frame(width: 40, height: 40)
                                    .background(Circle().fill(symbol == item ? Color.accentColor.opacity(0.25) : Color.clear))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item)
                        }
                    }
                }
                Section("Days") {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            let on = weekdays.contains(day)
                            Button {
                                Haptics.select()
                                if on { weekdays.remove(day) } else { weekdays.insert(day) }
                            } label: {
                                Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 36, height: 36)
                                    .background(Circle().fill(on ? Color.accentColor : Color.primary.opacity(0.08)))
                                    .foregroundStyle(on ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1] + (on ? ", on" : ", off"))
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                Section("Area") {
                    Picker("Area", selection: $area) {
                        ForEach(Self.areas, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("New habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        PhoneStore.shared.addHabit(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                   symbol: symbol, area: area, weekdays: weekdays)
                        Haptics.success()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || weekdays.isEmpty)
                }
            }
        }
    }
}
