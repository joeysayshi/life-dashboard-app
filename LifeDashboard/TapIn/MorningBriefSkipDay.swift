import SwiftUI

// Usual skip day in the morning brief (11 Dec 2026).
// On the first tap of the day, when the brief shows, a soft amber strip under its three cards
// says "Friday: your usual skip day for Gym  4 of 12 missed" for any habit still to do today
// when today is the weekday you skip most for it. It's the same check as the hint under the
// welcome's habit chips (TapIn/WelcomeUsualSkipDay.swift) and on the Today screen
// (Views/Today/TodayUsualSkipDay.swift), and it shares their "hide until tomorrow" list.
// While the brief shows the nudge, the line under the habit chips steps back, so you never
// see the same nudge twice on one welcome.
// Switch: Tap In screen, "Customise the welcome screen", "First tap of the day"
// (UserDefaults welcome.brief.usualSkipDay, off at first).
// "Tick it" is the same store.toggleHabit as the chips, so it syncs like any tick; nothing new
// is stored or sent anywhere. The lock, password and other Tap In checks are untouched.

@MainActor
final class MorningBriefSkipDay: ObservableObject {
    static let shared = MorningBriefSkipDay()
    static let key = "welcome.brief.usualSkipDay"

    /// True while the brief's strip is on screen, so the habit chips' own hint can step back.
    @Published private(set) var inBrief = false

    private init() {}

    func noteShown(_ shown: Bool) {
        if inBrief != shown { inBrief = shown }
    }
}

/// The amber strip under the brief's cards. Shows nothing when switched off or when today
/// isn't anyone's usual skip day.
struct MorningBriefSkipDayLine: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(MorningBriefSkipDay.key) private var isOn = false
    @AppStorage(TodayUsualSkipDay.hiddenKey) private var hidden = ""
    /// The brief's "today", fixed when the welcome opened.
    let today: Date

    var body: some View {
        let items = isOn ? TodayUsualSkipDay.items(store, hidden: hidden, today: today) : []
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        // The top row gets the "⇧T" cap when that key is on (TapIn/MorningBriefSkipDayKey.swift).
                        row(item, first: item.id == items.first?.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Theme.ember.opacity(0.08))
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: items.count)
        .onAppear {
            MorningBriefSkipDay.shared.noteShown(!items.isEmpty)
            // Shift-T ticks the top habit for this same day (TapIn/MorningBriefSkipDayKey.swift).
            MorningBriefSkipDayKey.shared.offer(today: today)
        }
        .onChange(of: items.isEmpty) { _, empty in MorningBriefSkipDay.shared.noteShown(!empty) }
        .onDisappear {
            MorningBriefSkipDay.shared.noteShown(false)
            MorningBriefSkipDayKey.shared.offer(today: nil)
        }
    }

    private func row(_ item: TodayUsualSkipDay.Item, first: Bool = false) -> some View {
        let habit = item.habit
        let dayName = today.formatted(.dateTime.weekday(.wide))
        let days = HabitMostMissed.plural(Day.weekday(today))
        return HStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark")
                .foregroundStyle(Theme.ember)
                .frame(width: 20)
            Text("\(dayName): your usual skip day for \(habit.name)")
                .font(.body.weight(.medium))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(item.missed) of \(item.scheduled) missed")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 6)
            if first {
                MorningBriefSkipDayKeyCap(habitName: habit.name)
            }
            Button {
                withAnimation(.spring(duration: 0.3)) {
                    store.toggleHabit(habit.id, on: today)
                }
            } label: {
                Label("Tick it", systemImage: "checkmark")
            }
            .buttonStyle(.bordered)
            .tint(Theme.ember)
            .controlSize(.small)
            .help("Tick \(habit.name) for today")
            if first {
                // Shift-X hides it like the × below (TapIn/MorningBriefSkipDayHideKey.swift).
                MorningBriefSkipDayHideKeyCap(habitName: habit.name)
            }
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    hidden = TodayUsualSkipDay.hiding(habit.id, today: today, in: hidden)
                }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Hide this nudge for \(habit.name) until tomorrow, here, under the habits and on Today")
            .accessibilityLabel("Hide the skip day nudge for \(habit.name)")
        }
        .help("Over the last \(HabitMostMissed.weeks) weeks you missed \(habit.name) on \(item.missed) of \(item.scheduled) \(days), more than any other day. Tick it to make this one count.")
        .accessibilityElement(children: .contain)
    }
}

/// The checkbox under "First tap of the day" in "Customise the welcome screen".
struct MorningBriefSkipDaySettings: View {
    @AppStorage(MorningBriefSkipDay.key) private var isOn = false
    @ObservedObject private var brief = MorningBrief.shared

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Nudge me on a habit's usual skip day", systemImage: "calendar.badge.exclamationmark")
        }
        .disabled(!brief.isOn)
        .help("On the weekday you skip most for a habit, the brief says so, like \u{201C}Friday: your usual skip day for Gym\u{201D}, with \u{201C}Tick it\u{201D} and \u{00D7} to hide it until tomorrow. Worked out on this Mac from the last 12 weeks; nothing is sent anywhere.")
    }
}
