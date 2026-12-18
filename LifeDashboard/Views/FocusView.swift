import SwiftUI
import Charts

struct FocusView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader("Focus", subtitle: "One thing at a time. Finished blocks are logged on their own.")
                    if geo.size.width >= 940 {
                        HStack(alignment: .top, spacing: Theme.gap) {
                            VStack(spacing: Theme.gap) {
                                TimerPanel()
                                FocusQuietPanel()
                                FocusMusicPanel()
                                FocusMusicSavedPanel()
                            }
                            .frame(width: 400)
                            VStack(spacing: Theme.gap) {
                                FocusStats()
                                FocusGoalPanel()
                                FocusHistoryChart()
                                FocusByAreaPanel()
                                FocusAreaGoalsPanel()
                                TodaySessions()
                            }
                        }
                    } else {
                        VStack(spacing: Theme.gap) {
                            TimerPanel()
                            FocusQuietPanel()
                            FocusMusicPanel()
                            FocusMusicSavedPanel()
                            FocusStats()
                            FocusGoalPanel()
                            FocusHistoryChart()
                            FocusByAreaPanel()
                            FocusAreaGoalsPanel()
                            TodaySessions()
                        }
                    }
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1300, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .pageBackground()
    }
}

// MARK: - Timer

private struct TimerPanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var timer: FocusTimer

    private let lengths = [15, 25, 45, 60]

    private var primaryTitle: String {
        switch timer.status {
        case .running: return "Pause"
        case .paused: return "Resume"
        case .idle: return timer.phase == .focus ? "Start focus" : "Start break"
        }
    }

    var body: some View {
        let ringColor = timer.phase == .focus ? Theme.accent : Theme.good
        Surface(padding: 24) {
            VStack(spacing: 20) {
                ZStack {
                    ProgressRing(progress: timer.progress, color: ringColor, lineWidth: 12)
                    VStack(spacing: 2) {
                        Text(timer.timeText)
                            .font(.stat(56, weight: .medium))
                        Text(timer.phaseTitle)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 250, height: 250)

                // What's playing for the running block, with pause and skip (Views/Today/FocusTimerMusic.swift).
                FocusTimerMusicRow()

                // "Use your saved Mind songs?" when the block's area has saved songs but no music (Views/Today/FocusTimerAreaMusicHint.swift).
                FocusTimerAreaMusicHintRow()

                TextField("What are you working on?", text: $timer.label)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)

                // Recent block names as chips, one click to start again (Views/Today/FocusRecentNames.swift).
                FocusRecentNamesRow()

                HStack(spacing: 10) {
                    OptionalAreaPicker(selection: $timer.area)
                        .labelsHidden()
                        .frame(width: 130)
                    Picker("Length", selection: $store.data.settings.focusMinutes) {
                        ForEach(lengthChoices, id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    .disabled(timer.isActive)
                    .help("Length of a focus block")
                }

                // What the area was guessed from, or that it's the same as last time (Views/Today/FocusAreaGuess.swift).
                FocusAreaHint()

                HStack(spacing: 10) {
                    Button(primaryTitle) {
                        timer.toggle()
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)

                    if timer.isActive && timer.phase == .focus {
                        Button(timer.elapsedMinutes >= 1 ? "Stop and keep \(timer.elapsedMinutes) min" : "Stop") {
                            timer.finishEarly()
                        }
                        .controlSize(.large)
                    }
                    if timer.phase == .rest {
                        Button("Skip break") {
                            timer.skipBreak()
                        }
                        .controlSize(.large)
                    }
                }

                if timer.isActive && timer.phase == .focus {
                    Button("Discard this block") {
                        timer.discard()
                    }
                    .buttonStyle(.link)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var lengthChoices: [Int] {
        let current = store.data.settings.focusMinutes
        return lengths.contains(current) ? lengths : (lengths + [current]).sorted()
    }
}

// MARK: - Stats

private struct FocusStats: View {
    @EnvironmentObject var store: AppStore

    private func text(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = Double(minutes) / 60
        return "\(hours.trimmed) h"
    }

    var body: some View {
        let today = store.focusMinutes(on: Date())
        let week = Day.last(7).reduce(0) { $0 + store.focusMinutes(on: $1) }
        let month = Day.last(30).reduce(0) { $0 + store.focusMinutes(on: $1) }
        HStack(spacing: Theme.gap) {
            StatTile(value: text(today), label: "Today")
            StatTile(value: text(week), label: "Last 7 days")
            StatTile(value: text(month / 30), label: "Daily average", detail: "Over 30 days")
        }
    }
}

// MARK: - History

private struct DayTotal: Identifiable {
    var date: Date
    var minutes: Int
    var id: Date { date }
}

private struct FocusHistoryChart: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var goal = FocusGoal.shared
    @State private var hovered: Date? = nil

    var body: some View {
        let totals = Day.last(21).map { DayTotal(date: $0, minutes: store.focusMinutes(on: $0)) }
        let picked = hovered.flatMap { date in totals.first { Day.isSameDay($0.date, date) } }
        Panel("Last 3 weeks") {
            if let picked {
                Text("\(picked.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))): \(picked.minutes) min")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                Text("Minutes per day")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } content: {
            if totals.allSatisfy({ $0.minutes == 0 }) {
                Text("No focus blocks in the last three weeks. Start one and it shows up here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
            } else {
            Chart(totals) { total in
                BarMark(
                    x: .value("Day", total.date, unit: .day),
                    y: .value("Minutes", total.minutes),
                    width: .ratio(0.62)
                )
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(Theme.accent.opacity(picked == nil || picked?.id == total.id ? 1 : 0.45))
                // The daily focus goal as a dashed line (when it's on).
                if goal.isOn {
                    RuleMark(y: .value("Goal", goal.minutes))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Theme.good)
                }
            }
            .chartXSelection(value: $hovered)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisTick()
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
            }
            .frame(height: 170)
            .accessibilityLabel("Focus minutes per day over the last three weeks")
            }
        }
    }
}

// MARK: - Today's blocks

private struct TodaySessions: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let sessions = store.focusSessions(on: Date())
        Panel("Today's blocks") {
            if sessions.isEmpty {
                Text("Nothing logged yet today.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(sessions) { session in
                        HStack(spacing: 10) {
                            Text(session.start.formatted(date: .omitted, time: .shortened))
                                .font(.callout)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 70, alignment: .leading)
                            Text(session.label.isEmpty ? "Focus" : session.label)
                                .lineLimit(1)
                            if let area = session.area {
                                AreaTag(area: area)
                            }
                            Spacer(minLength: 6)
                            Text("\(session.minutes) min")
                                .font(.stat(13))
                        }
                        .contextMenu {
                            Button("Delete block", role: .destructive) {
                                store.data.focus.removeAll { $0.id == session.id }
                            }
                        }
                    }
                }
            }
        }
    }
}
