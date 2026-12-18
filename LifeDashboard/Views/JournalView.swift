import SwiftUI

struct JournalView: View {
    @EnvironmentObject var store: AppStore
    @State private var date = Date()
    @ObservedObject private var voice = VoiceNotes.shared

    private var isToday: Bool { Day.isSameDay(date, Date()) }

    /// Days with something written or a mood logged, newest first.
    private var recent: [Date] {
        Day.last(120).reversed().filter { store.log($0).hasJournal }
    }

    var body: some View {
        let log = store.logBinding(date)
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader("Journal", subtitle: date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())) {
                        HStack(spacing: 8) {
                            Button {
                                date = Day.adding(-1, to: date)
                            } label: {
                                Image(systemName: "chevron.left")
                            }
                            .help("Previous day")
                            Button("Today") {
                                date = Date()
                            }
                            .disabled(isToday)
                            Button {
                                date = Day.adding(1, to: date)
                            } label: {
                                Image(systemName: "chevron.right")
                            }
                            .disabled(isToday)
                            .help("Next day")
                            DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                                .labelsHidden()
                        }
                    }

                    if geo.size.width >= 900 {
                        HStack(alignment: .top, spacing: Theme.gap) {
                            editor(log)
                            VStack(spacing: Theme.gap) {
                                // What you wrote on this date before, and a search (Views/JournalMore.swift).
                                JournalOnThisDayPanel(date: date) { date = $0 }
                                history
                                JournalSearchPanel { date = $0 }
                            }
                            .frame(width: 330)
                        }
                    } else {
                        VStack(spacing: Theme.gap) {
                            editor(log)
                            JournalOnThisDayPanel(date: date) { date = $0 }
                            history
                            JournalSearchPanel { date = $0 }
                        }
                    }
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1300, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .pageBackground()
        // Opened from another screen on a particular day (the weekly review's "Open Journal").
        .onAppear { if let day = JournalJump.take() { date = day } }
    }

    private func editor(_ log: Binding<DayLog>) -> some View {
        VStack(spacing: Theme.gap) {
            Panel("How the day went") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                    GridRow {
                        Text("Mood").foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            MoodPicker(value: log.mood)
                            if let mood = log.wrappedValue.mood {
                                Text(Mood.name(mood))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    GridRow {
                        Text("Energy").foregroundStyle(.secondary)
                        LevelPicker(value: log.energy)
                    }
                    GridRow {
                        Text("Sleep").foregroundStyle(.secondary)
                        SleepControl(hours: log.sleepHours, target: store.data.settings.sleepTarget)
                    }
                }
            }
            Panel("Notes") {
                // Time stamp, copy the day, export (Views/JournalMore.swift).
                JournalNotesButtons(log: log, date: date)
            } content: {
                ZStack(alignment: .topLeading) {
                    if log.wrappedValue.note.isEmpty {
                        // Today's writing prompt (Views/JournalMore.swift; switch journal.prompts, on).
                        JournalPromptHint(date: date)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: log.note)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 280)
                }
                JournalWordCount(text: log.wrappedValue.note)
            }
            if voice.isOn {
                JournalVoicePanel(date: date)
            }
            Panel("One good thing") {
                TextField("Something you're glad about today", text: log.gratitude, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
            }
        }
    }

    private var history: some View {
        Panel("Recent days") {
            if recent.isEmpty {
                Text("Days you write about show up here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(recent.prefix(40), id: \.self) { day in
                        let entry = store.log(day)
                        let selected = Day.isSameDay(day, date)
                        Button {
                            date = day
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: entry.mood.map { Mood.symbol($0) } ?? "circle.dotted")
                                    .foregroundStyle(entry.mood.map { Mood.color($0) } ?? Color.secondary)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Day.relativeLabel(day))
                                        .font(.callout.weight(.medium))
                                    if !entry.note.isEmpty {
                                        Text(entry.note)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    } else if !entry.gratitude.isEmpty {
                                        Text(entry.gratitude)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? Theme.accent.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, -8)
            }
        }
    }
}
