import SwiftUI

struct GoalsView: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: Goal? = nil

    private var active: [Goal] {
        store.activeGoals.sorted { a, b in
            (a.targetDate ?? .distantFuture) < (b.targetDate ?? .distantFuture)
        }
    }

    private var achieved: [Goal] {
        store.data.goals
            .filter { $0.isComplete }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    private var subtitle: String {
        if active.isEmpty && achieved.isEmpty { return "Where you're headed, broken into steps." }
        var text = "\(active.count) in progress"
        if !achieved.isEmpty { text += ", \(achieved.count) achieved" }
        return text + "."
    }

    /// Deals goals out across `count` columns, shortest column first.
    private func columns(_ count: Int) -> [[Goal]] {
        var result = Array(repeating: [Goal](), count: max(1, count))
        var heights = Array(repeating: 0, count: max(1, count))
        for goal in active {
            let target = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            result[target].append(goal)
            heights[target] += 5 + goal.milestones.count + (goal.why.isEmpty ? 0 : 1)
        }
        return result
    }

    var body: some View {
        GeometryReader { geo in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Goals", subtitle: subtitle) {
                    Button {
                        editing = Goal(title: "", area: .health, why: "", targetDate: nil, milestones: [],
                                       createdAt: Date(), completedAt: nil)
                    } label: {
                        Label("New goal", systemImage: "plus")
                    }
                }

                if active.isEmpty {
                    Surface {
                        EmptyHint(symbol: "flag", title: "No goals in progress",
                                  message: "Name one thing you want to be true a few months from now, then list the first steps.")
                    }
                }

                HStack(alignment: .top, spacing: Theme.gap) {
                    ForEach(Array(columns(geo.size.width >= 1150 ? 3 : (geo.size.width >= 760 ? 2 : 1)).enumerated()), id: \.offset) { column in
                        VStack(spacing: Theme.gap) {
                            ForEach(column.element) { goal in
                                GoalCard(goal: goal) {
                                    editing = goal
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }

                if !achieved.isEmpty {
                    Panel("Achieved") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(achieved) { goal in
                                HStack(spacing: 10) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .foregroundStyle(goal.area.color)
                                    Text(goal.title)
                                    AreaTag(area: goal.area)
                                    Spacer()
                                    if let date = goal.completedAt {
                                        Text(date.formatted(.dateTime.day().month(.abbreviated).year()))
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .contextMenu {
                                    Button("Reopen") {
                                        var copy = goal
                                        copy.completedAt = nil
                                        store.saveGoal(copy)
                                    }
                                    Button("Delete", role: .destructive) {
                                        store.deleteGoal(goal.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        }
        .pageBackground()
        .sheet(item: $editing) { goal in
            GoalEditor(goal: goal, isNew: !store.data.goals.contains { $0.id == goal.id })
        }
    }
}

// MARK: - Card

private struct GoalCard: View {
    @EnvironmentObject var store: AppStore
    var goal: Goal
    var onEdit: () -> Void
    @State private var newStep = ""

    private func update(_ change: (inout Goal) -> Void) {
        var copy = goal
        change(&copy)
        store.saveGoal(copy)
    }

    private var deadline: (text: String, late: Bool)? {
        guard let days = goal.daysLeft, let date = goal.targetDate else { return nil }
        let day = date.formatted(.dateTime.day().month(.abbreviated))
        if days < 0 { return ("\(-days) days past \(day)", true) }
        if days == 0 { return ("Due today", false) }
        return ("\(days) days left, by \(day)", false)
    }

    var body: some View {
        Surface {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        ProgressRing(progress: goal.progress, color: goal.area.color, lineWidth: 5)
                        Text("\(Int((goal.progress * 100).rounded()))%")
                            .font(.stat(13))
                    }
                    .frame(width: 54, height: 54)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(goal.title)
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            AreaTag(area: goal.area)
                            if let deadline {
                                Text(deadline.text)
                                    .font(.caption)
                                    .foregroundStyle(deadline.late ? Theme.warn : Color.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Menu {
                        Button("Edit…", action: onEdit)
                        Button("Mark as achieved") {
                            update { $0.completedAt = Date() }
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            store.deleteGoal(goal.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                if !goal.why.isEmpty {
                    Text(goal.why)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(goal.milestones) { step in
                        HStack(spacing: 9) {
                            CheckCircle(isOn: step.done, color: goal.area.color, size: 18) {
                                update { draft in
                                    if let index = draft.milestones.firstIndex(where: { $0.id == step.id }) {
                                        draft.milestones[index].done.toggle()
                                    }
                                }
                            }
                            Text(step.title)
                                .strikethrough(step.done)
                                .foregroundStyle(step.done ? Color.secondary : Color.primary)
                            Spacer(minLength: 0)
                        }
                        .contextMenu {
                            Button("Remove step", role: .destructive) {
                                update { draft in
                                    draft.milestones.removeAll { $0.id == step.id }
                                }
                            }
                        }
                    }
                    HStack(spacing: 9) {
                        Image(systemName: "plus")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        TextField("Add a step", text: $newStep)
                            .textFieldStyle(.plain)
                            .onSubmit {
                                let title = newStep.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !title.isEmpty else { return }
                                update { $0.milestones.append(Milestone(title: title, done: false)) }
                                newStep = ""
                            }
                    }
                }

                if !goal.milestones.isEmpty && goal.milestones.allSatisfy({ $0.done }) {
                    Button("Every step is done. Mark as achieved") {
                        update { $0.completedAt = Date() }
                    }
                }
            }
        }
    }
}

// MARK: - Editor

struct GoalEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Goal
    @State private var hasTarget: Bool
    @State private var target: Date
    @State private var steps: String
    var isNew: Bool

    init(goal: Goal, isNew: Bool) {
        _draft = State(initialValue: goal)
        _hasTarget = State(initialValue: goal.targetDate != nil)
        _target = State(initialValue: goal.targetDate ?? Day.adding(90, to: Date()))
        _steps = State(initialValue: goal.milestones.map { $0.title }.joined(separator: "\n"))
        self.isNew = isNew
    }

    /// Turns the text box back into milestones, keeping the done state of steps
    /// whose wording didn't change.
    private func reconciledSteps() -> [Milestone] {
        var remaining = draft.milestones
        var result: [Milestone] = []
        for line in steps.split(whereSeparator: { $0.isNewline }) {
            let title = line.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }
            if let index = remaining.firstIndex(where: { $0.title == title }) {
                result.append(remaining.remove(at: index))
            } else {
                result.append(Milestone(title: title, done: false))
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "New goal" : "Goal") {
                    TextField("Goal", text: $draft.title, prompt: Text("Run 10 km without stopping"))
                    AreaPicker(selection: $draft.area)
                    TextField("Why it matters", text: $draft.why, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section {
                    Toggle("Has a target date", isOn: $hasTarget)
                    if hasTarget {
                        DatePicker("Target", selection: $target, displayedComponents: .date)
                    }
                }
                Section("Steps, one per line") {
                    TextEditor(text: $steps)
                        .font(.body)
                        .frame(minHeight: 110)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add goal" : "Save changes") {
                    var result = draft
                    result.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.why = draft.why.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.targetDate = hasTarget ? target : nil
                    result.milestones = reconciledSteps()
                    store.saveGoal(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 500, height: 540)
    }
}
