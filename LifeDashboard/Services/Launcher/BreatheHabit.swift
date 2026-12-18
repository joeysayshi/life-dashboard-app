import SwiftUI

// MARK: - A breathing break ticks a habit (12 Dec)

/// Pick one of your habits (say "Meditate" or "Breathe") and finishing a guided breathing break
/// ticks it off for today, so the habit and the breaks stay in step without a second click.
/// - It only ever ticks, never unticks, and does nothing if the habit is already done today.
/// - "Breaks needed" (1 to 5) waits for that many finished breaks today before ticking.
/// - The breathing window says so under "Nicely done" ("Meditate ticked off for today").
/// It works for every guided break: the ⌘K box, the menu bar panel, Today's Breathe panel,
/// Joey and Breathe after focus all open the same window (Services/Launcher/BreatheMore.swift).
/// The tick is the same store.toggleHabit as the Habits screen, so it syncs like any tick;
/// nothing new is sent anywhere. Tap In untouched.
/// Switch: Settings, General, "Habits", "A finished breathing break ticks a habit"
/// (UserDefaults breathe.habit.on, off at first; breathe.habit.id, breathe.habit.needed).
@MainActor
enum BreatheHabit {
    static let onKey = "breathe.habit.on"
    static let habitKey = "breathe.habit.id"
    static let neededKey = "breathe.habit.needed"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: onKey) }

    static var needed: Int {
        let n = UserDefaults.standard.integer(forKey: neededKey)
        return n == 0 ? 1 : min(5, max(1, n))
    }

    /// The chosen habit, if it still exists and isn't archived.
    static var habit: Habit? {
        guard let raw = UserDefaults.standard.string(forKey: habitKey), let id = UUID(uuidString: raw) else { return nil }
        return AppStore.shared.activeHabits.first { $0.id == id }
    }

    /// A habit whose name sounds like breathing, offered first when the switch is turned on.
    static var likelyHabit: Habit? {
        let words = ["breath", "meditat", "mindful", "calm", "relax"]
        return AppStore.shared.activeHabits.first { habit in
            let name = habit.name.lowercased()
            return words.contains { name.contains($0) }
        }
    }

    /// Called once when a guided break finishes (after it's been counted in today's history).
    /// Returns the habit's name when it was ticked just now, for the "Nicely done" line.
    @discardableResult
    static func afterBreak(now: Date = Date()) -> String? {
        guard isOn, let habit = habit, !habit.isDone(on: now) else { return nil }
        guard BreatheHistory.shared.count(on: now) >= needed else { return nil }
        AppStore.shared.toggleHabit(habit.id, on: now)
        return habit.name
    }
}

/// Settings, General, "Habits".
struct BreatheHabitSettings: View {
    @AppStorage(BreatheHabit.onKey) private var isOn = false
    @AppStorage(BreatheHabit.habitKey) private var habitID = ""
    @AppStorage(BreatheHabit.neededKey) private var needed = 1
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        Toggle("A finished breathing break ticks a habit", isOn: $isOn)
            .help("Finishing a guided breathing break (from the search box, the menu bar, Today, Joey or after a focus block) ticks the habit you pick here for today. It never unticks anything. Kept with your habits as usual; nothing else is sent anywhere.")
            .onChange(of: isOn) { _, on in
                // Start with a habit that sounds like breathing, if there is one and none is picked yet.
                if on, BreatheHabit.habit == nil, let likely = BreatheHabit.likelyHabit {
                    habitID = likely.id.uuidString
                }
            }
        if isOn {
            if store.activeHabits.isEmpty {
                Text("Add a habit on the Habits screen first, like \u{201C}Meditate\u{201D} or \u{201C}Breathe\u{201D}.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Habit to tick", selection: $habitID) {
                    Text("Choose a habit").tag("")
                    ForEach(store.activeHabits) { habit in
                        Label(habit.name, systemImage: habit.symbol).tag(habit.id.uuidString)
                    }
                }
                Stepper("Breaks needed: \(max(1, min(5, needed))) a day", value: $needed, in: 1...5)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var status: String {
        guard let habit = store.activeHabits.first(where: { $0.id.uuidString == habitID }) else {
            return "Pick the habit a breathing break should tick off."
        }
        if habit.isDone(on: Date()) { return "\(habit.name) is already ticked for today." }
        let left = max(1, max(1, min(5, needed)) - BreatheHistory.shared.count(on: Date()))
        return "\(left) more \(left == 1 ? "break" : "breaks") today and \(habit.name) ticks itself. Only guided breaks count; it never unticks."
    }
}
