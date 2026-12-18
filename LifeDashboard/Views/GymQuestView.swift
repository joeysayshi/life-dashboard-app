import SwiftUI

// MARK: - Workouts

enum WorkoutKind: String, Codable, CaseIterable, Identifiable {
    case strength, run, walk, cycle, swim, hiit, yoga, sport, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strength: return "Strength"
        case .run: return "Run"
        case .walk: return "Walk"
        case .cycle: return "Ride"
        case .swim: return "Swim"
        case .hiit: return "HIIT"
        case .yoga: return "Yoga & mobility"
        case .sport: return "Sport"
        case .other: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .strength: return "dumbbell.fill"
        case .run: return "figure.run"
        case .walk: return "figure.walk"
        case .cycle: return "figure.outdoor.cycle"
        case .swim: return "figure.pool.swim"
        case .hiit: return "bolt.heart.fill"
        case .yoga: return "figure.yoga"
        case .sport: return "sportscourt.fill"
        case .other: return "figure.mixed.cardio"
        }
    }

    /// Which character stat this kind of training builds.
    var stat: HeroStat {
        switch self {
        case .strength: return .strength
        case .run, .walk, .cycle, .swim: return .endurance
        case .hiit, .sport, .other: return .agility
        case .yoga: return .focus
        }
    }

    var usesDistance: Bool { [.run, .walk, .cycle, .swim].contains(self) }

    /// XP per minute at normal effort.
    var rate: Double {
        switch self {
        case .walk, .yoga: return 1.5
        case .strength, .cycle, .swim, .sport, .other: return 2.5
        case .run, .hiit: return 3
        }
    }
}

enum HeroStat: String, CaseIterable, Identifiable {
    case strength, endurance, agility, focus
    var id: String { rawValue }
    var short: String {
        switch self {
        case .strength: return "STR"
        case .endurance: return "END"
        case .agility: return "AGI"
        case .focus: return "ZEN"
        }
    }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .strength: return Theme.warn
        case .endurance: return Theme.seriesA
        case .agility: return Theme.ember
        case .focus: return Theme.good
        }
    }
}

struct LiftSet: Codable, Identifiable, Hashable {
    var id = UUID()
    var exercise: String
    var sets = 3
    var reps = 10
    var kilos: Double = 0
}

struct Workout: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var kind: WorkoutKind
    var minutes: Int
    /// 1 easy, 2 steady, 3 hard, 4 very hard, 5 all out.
    var effort = 2
    var kilometres: Double = 0
    var lifts: [LiftSet] = []
    var note = ""
    /// Where it was logged from ("Morning", "Joey"), if not by hand.
    var source = ""
    var xp = 0
    var personalBests: [String] = []
}

struct QuestReward: Codable, Hashable {
    var key: String
    var xp: Int
    var date = Date()
}

/// Everything kept on disk, in ~/Library/Application Support/LifeDashboard/gym-quest.json (0600), on this Mac.
struct GymQuestData: Codable {
    var heroName = ""
    var workouts: [Workout] = []
    var claimed: [QuestReward] = []
    /// XP from other things: finished mornings, quest rewards are in claimed.
    var bonusXP = 0
    var unlocked: [String: Date] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        heroName = try c.decodeIfPresent(String.self, forKey: .heroName) ?? ""
        workouts = try c.decodeIfPresent([Workout].self, forKey: .workouts) ?? []
        claimed = try c.decodeIfPresent([QuestReward].self, forKey: .claimed) ?? []
        bonusXP = try c.decodeIfPresent(Int.self, forKey: .bonusXP) ?? 0
        unlocked = try c.decodeIfPresent([String: Date].self, forKey: .unlocked) ?? [:]
    }
}

// MARK: - Quests and achievements

struct Quest: Identifiable, Hashable {
    enum Span { case day, week }
    var key: String
    var title: String
    var symbol: String
    var span: Span
    var goal: Double
    var progress: Double
    var reward: Int
    var unit: String
    var id: String { key }
    var isComplete: Bool { progress >= goal }
}

struct Achievement: Identifiable, Hashable {
    var key: String
    var title: String
    var detail: String
    var symbol: String
    var id: String { key }
}

// MARK: - The game

/// Gym Quest: log workouts, earn XP, level up your character, and finish daily and weekly quests.
/// Workout steps in Morning are logged here by themselves, and a finished morning gives a bonus.
@MainActor
final class GymQuest: ObservableObject {
    static let shared = GymQuest()

    @Published private(set) var data: GymQuestData
    /// Shown as a big card after a workout takes you up a level.
    @Published var levelUp: Int? = nil
    /// The last thing that earned XP, for a small note.
    @Published var lastGain: String? = nil

    private let fileURL: URL
    private var started = false

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("gym-quest.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let raw = try? Data(contentsOf: fileURL), let loaded = try? decoder.decode(GymQuestData.self, from: raw) {
            data = loaded
        } else {
            data = GymQuestData()
        }
    }

    func start() {
        guard !started else { return }
        started = true
        // Morning's workout steps count here, and a finished morning earns a bonus.
        MorningRoutine.onWorkoutStep = { step in
            let lower = step.title.lowercased()
            let kind: WorkoutKind
            if lower.contains("run") || lower.contains("jog") { kind = .run }
            else if lower.contains("yoga") || lower.contains("stretch") || lower.contains("mobility") { kind = .yoga }
            else if lower.contains("push") || lower.contains("squat") || lower.contains("lift") || lower.contains("weights") || lower.contains("plank") { kind = .strength }
            else if lower.contains("ride") || lower.contains("bike") || lower.contains("cycl") { kind = .cycle }
            else if lower.contains("walk") { kind = .walk }
            else { kind = .other }
            GymQuest.shared.log(Workout(kind: kind, minutes: max(step.minutes, 5), effort: 2, note: step.title, source: "Morning"))
        }
        MorningRoutine.onFinished = { done, total in
            let bonus = 10 + done * 5
            GymQuest.shared.addBonus(bonus, reason: "Morning routine done (\(done) of \(total))")
        }
    }

    // MARK: XP and levels

    var totalXP: Int {
        data.workouts.reduce(0) { $0 + $1.xp } + data.claimed.reduce(0) { $0 + $1.xp } + data.bonusXP
    }

    /// XP needed to go from this level to the next: 100, 150, 200...
    static func cost(of level: Int) -> Int { 100 + 50 * (level - 1) }

    static func level(for xp: Int) -> (level: Int, into: Int, needed: Int) {
        var level = 1
        var left = xp
        while left >= cost(of: level) {
            left -= cost(of: level)
            level += 1
        }
        return (level, left, cost(of: level))
    }

    var level: Int { GymQuest.level(for: totalXP).level }

    static func title(for level: Int) -> String {
        switch level {
        case ..<3: return "Novice"
        case 3..<5: return "Apprentice"
        case 5..<8: return "Adventurer"
        case 8..<12: return "Veteran"
        case 12..<17: return "Champion"
        case 17..<23: return "Hero"
        case 23..<30: return "Legend"
        default: return "Mythic"
        }
    }

    /// Your class follows the training you do most.
    var heroClass: (name: String, symbol: String) {
        switch topStat {
        case .strength: return ("Warrior", "figure.strengthtraining.traditional")
        case .endurance: return ("Ranger", "figure.run")
        case .agility: return ("Rogue", "figure.highintensity.intervaltraining")
        case .focus: return ("Monk", "figure.mind.and.body")
        }
    }

    var heroName: String {
        let name = data.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let owner = AppStore.shared.data.settings.name
        return owner.isEmpty ? "Adventurer" : owner
    }

    func rename(_ name: String) {
        data.heroName = name
        save()
    }

    /// 1 point per 150 XP earned in that kind of training, starting at 1.
    func stat(_ stat: HeroStat) -> Int {
        1 + data.workouts.filter { $0.kind.stat == stat }.reduce(0) { $0 + $1.xp } / 150
    }

    private var topStat: HeroStat {
        HeroStat.allCases.max { stat($0) < stat($1) } ?? .strength
    }

    /// XP for a workout, before it's logged.
    func xp(for workout: Workout) -> Int {
        let effortBoost = [0.8, 1.0, 1.25, 1.5, 1.75][max(0, min(4, workout.effort - 1))]
        var xp = Double(workout.minutes) * workout.kind.rate * effortBoost
        xp += workout.kilometres * 5
        let reps = workout.lifts.reduce(0) { $0 + $1.sets * $1.reps }
        xp += Double(reps) / 5
        // The first workout of the day on a streak earns a little extra, up to +50%.
        let alreadyToday = data.workouts.contains { Calendar.current.isDate($0.date, inSameDayAs: workout.date) }
        if !alreadyToday { xp *= 1 + min(0.5, Double(streak) * 0.05) }
        return max(5, Int(xp.rounded()))
    }

    // MARK: Logging

    func log(_ new: Workout) {
        var workout = new
        let before = level
        workout.personalBests = personalBests(in: workout)
        workout.xp = xp(for: workout) + workout.personalBests.count * 25
        data.workouts.append(workout)
        data.workouts.sort { $0.date > $1.date }
        lastGain = "+\(workout.xp) XP for \(workout.kind.title.lowercased()), \(workout.minutes) min"
            + (workout.personalBests.isEmpty ? "" : ", new best: " + workout.personalBests.joined(separator: ", "))
        afterGain(levelBefore: before)
    }

    func delete(_ workout: Workout) {
        data.workouts.removeAll { $0.id == workout.id }
        save()
    }

    func addBonus(_ xp: Int, reason: String) {
        let before = level
        data.bonusXP += xp
        lastGain = "+\(xp) XP: \(reason)"
        afterGain(levelBefore: before)
    }

    private func afterGain(levelBefore: Int) {
        unlockAchievements()
        if level > levelBefore {
            levelUp = level
            NSSound(named: NSSound.Name("Hero"))?.play()
        } else {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }
        save()
    }

    /// Heavier lifts, longer runs or longer sessions than ever before.
    private func personalBests(in workout: Workout) -> [String] {
        var bests: [String] = []
        let previous = data.workouts
        for lift in workout.lifts where lift.kilos > 0 {
            let name = lift.exercise.trimmingCharacters(in: .whitespaces).lowercased()
            let best = previous.flatMap(\.lifts)
                .filter { $0.exercise.trimmingCharacters(in: .whitespaces).lowercased() == name }
                .map(\.kilos).max()
            if let best, lift.kilos > best { bests.append("\(lift.exercise) \(Self.kilos(lift.kilos))") }
        }
        if workout.kind.usesDistance && workout.kilometres > 0 {
            let best = previous.filter { $0.kind == workout.kind }.map(\.kilometres).max() ?? 0
            if best > 0 && workout.kilometres > best {
                bests.append("longest \(workout.kind.title.lowercased()) \(String(format: "%.1f", workout.kilometres)) km")
            }
        }
        return bests
    }

    static func kilos(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value)) kg" : String(format: "%.1f kg", value)
    }

    // MARK: Streaks and numbers

    /// Days in a row with a workout. A missed today doesn't break it until tomorrow.
    var streak: Int {
        var count = 0
        var date = Date()
        if !trained(on: date) { date = Day.adding(-1, to: date) }
        while trained(on: date) {
            count += 1
            date = Day.adding(-1, to: date)
        }
        return count
    }

    func trained(on date: Date) -> Bool {
        data.workouts.contains { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }

    var thisWeek: [Workout] {
        let start = Day.startOfWeek()
        return data.workouts.filter { $0.date >= start }
    }

    private var today: [Workout] {
        data.workouts.filter { Calendar.current.isDateInToday($0.date) }
    }

    // MARK: Quests

    /// Three daily and three weekly quests, picked by the date so they change every day and week.
    var quests: [Quest] {
        let dayNumber = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        let weekNumber = Calendar.current.component(.weekOfYear, from: Date()) + Calendar.current.component(.yearForWeekOfYear, from: Date()) * 53
        let dayKey = Day.key()
        let weekKey = "w" + Day.key(Day.startOfWeek())

        let t = today
        let w = thisWeek
        let daily: [Quest] = [
            Quest(key: "d.any.\(dayKey)", title: "Train today", symbol: "figure.mixed.cardio", span: .day,
                  goal: 1, progress: Double(t.count), reward: 20, unit: "workout"),
            Quest(key: "d.30.\(dayKey)", title: "Move for 30 minutes", symbol: "timer", span: .day,
                  goal: 30, progress: Double(t.reduce(0) { $0 + $1.minutes }), reward: 30, unit: "min"),
            Quest(key: "d.hard.\(dayKey)", title: "One hard session (effort 3+)", symbol: "flame.fill", span: .day,
                  goal: 1, progress: Double(t.filter { $0.effort >= 3 }.count), reward: 35, unit: "session"),
            Quest(key: "d.cardio.\(dayKey)", title: "Get some cardio in", symbol: "heart.fill", span: .day,
                  goal: 1, progress: Double(t.filter { $0.kind.stat == .endurance || $0.kind == .hiit }.count), reward: 25, unit: "session"),
            Quest(key: "d.lift.\(dayKey)", title: "Lift something heavy", symbol: "dumbbell.fill", span: .day,
                  goal: 1, progress: Double(t.filter { $0.kind == .strength }.count), reward: 25, unit: "session"),
            Quest(key: "d.zen.\(dayKey)", title: "Stretch or do yoga", symbol: "figure.yoga", span: .day,
                  goal: 1, progress: Double(t.filter { $0.kind == .yoga }.count), reward: 20, unit: "session")
        ]
        let weekly: [Quest] = [
            Quest(key: "w.3.\(weekKey)", title: "Three workouts this week", symbol: "calendar", span: .week,
                  goal: 3, progress: Double(w.count), reward: 80, unit: "workouts"),
            Quest(key: "w.150.\(weekKey)", title: "150 active minutes", symbol: "timer", span: .week,
                  goal: 150, progress: Double(w.reduce(0) { $0 + $1.minutes }), reward: 100, unit: "min"),
            Quest(key: "w.mix.\(weekKey)", title: "Three different kinds of training", symbol: "square.grid.2x2.fill", span: .week,
                  goal: 3, progress: Double(Set(w.map(\.kind)).count), reward: 90, unit: "kinds"),
            Quest(key: "w.10k.\(weekKey)", title: "Cover 10 km", symbol: "map.fill", span: .week,
                  goal: 10, progress: w.reduce(0) { $0 + $1.kilometres }, reward: 90, unit: "km"),
            Quest(key: "w.days.\(weekKey)", title: "Train on four different days", symbol: "flame.fill", span: .week,
                  goal: 4, progress: Double(Set(w.map { Day.key($0.date) }).count), reward: 110, unit: "days")
        ]
        return pick(daily, count: 3, seed: dayNumber) + pick(weekly, count: 3, seed: weekNumber)
    }

    private func pick(_ list: [Quest], count: Int, seed: Int) -> [Quest] {
        guard list.count > count else { return list }
        let start = abs(seed) % list.count
        return (0..<count).map { list[(start + $0 * 2) % list.count] }
    }

    func isClaimed(_ quest: Quest) -> Bool { data.claimed.contains { $0.key == quest.key } }

    func claim(_ quest: Quest) {
        guard quest.isComplete, !isClaimed(quest) else { return }
        let before = level
        data.claimed.append(QuestReward(key: quest.key, xp: quest.reward))
        lastGain = "+\(quest.reward) XP: quest \u{201C}\(quest.title)\u{201D} complete"
        afterGain(levelBefore: before)
    }

    var questsReady: Int { quests.filter { $0.isComplete && !isClaimed($0) }.count }

    // MARK: Achievements

    static let achievements: [Achievement] = [
        Achievement(key: "first", title: "First Step", detail: "Log your first workout", symbol: "shoe.fill"),
        Achievement(key: "ten", title: "Regular", detail: "Log 10 workouts", symbol: "10.circle.fill"),
        Achievement(key: "fifty", title: "Devoted", detail: "Log 50 workouts", symbol: "50.circle.fill"),
        Achievement(key: "streak3", title: "On a Roll", detail: "Train 3 days in a row", symbol: "flame"),
        Achievement(key: "streak7", title: "Unstoppable", detail: "Train 7 days in a row", symbol: "flame.fill"),
        Achievement(key: "hours10", title: "Ten Hours", detail: "600 minutes in total", symbol: "hourglass"),
        Achievement(key: "pb", title: "Personal Best", detail: "Beat a best lift or distance", symbol: "trophy.fill"),
        Achievement(key: "allrounder", title: "All-Rounder", detail: "Train every stat", symbol: "star.circle.fill"),
        Achievement(key: "level5", title: "Adventurer", detail: "Reach level 5", symbol: "shield.fill"),
        Achievement(key: "level10", title: "Veteran", detail: "Reach level 10", symbol: "shield.lefthalf.filled"),
        Achievement(key: "early", title: "Early Bird", detail: "Train before 7am", symbol: "sunrise.fill"),
        Achievement(key: "quests10", title: "Quest Hunter", detail: "Complete 10 quests", symbol: "scroll.fill")
    ]

    private func unlockAchievements() {
        let w = data.workouts
        var earned: [String] = []
        if !w.isEmpty { earned.append("first") }
        if w.count >= 10 { earned.append("ten") }
        if w.count >= 50 { earned.append("fifty") }
        if streak >= 3 { earned.append("streak3") }
        if streak >= 7 { earned.append("streak7") }
        if w.reduce(0, { $0 + $1.minutes }) >= 600 { earned.append("hours10") }
        if w.contains(where: { !$0.personalBests.isEmpty }) { earned.append("pb") }
        if Set(w.map(\.kind.stat)).count == HeroStat.allCases.count { earned.append("allrounder") }
        if level >= 5 { earned.append("level5") }
        if level >= 10 { earned.append("level10") }
        if w.contains(where: { Calendar.current.component(.hour, from: $0.date) < 7 }) { earned.append("early") }
        if data.claimed.count >= 10 { earned.append("quests10") }
        for key in earned where data.unlocked[key] == nil {
            data.unlocked[key] = Date()
        }
    }

    // MARK: Joey

    /// Joey's gym_quest tool: log a workout or say how things stand.
    func runForJoey(action: String, kind: String, minutes: Int?, effort: Int?, kilometres: Double?, note: String) -> String {
        if action == "log" {
            guard let minutes, minutes > 0 else { return "Need how many minutes the workout took." }
            let workoutKind = WorkoutKind(rawValue: kind.lowercased()) ?? .other
            log(Workout(kind: workoutKind, minutes: minutes, effort: max(1, min(5, effort ?? 2)),
                        kilometres: max(0, kilometres ?? 0), note: note, source: "Joey"))
            return (lastGain ?? "Logged.") + " Now level \(level) (\(GymQuest.title(for: level))), streak \(streak) day\(streak == 1 ? "" : "s")."
        }
        let progress = GymQuest.level(for: totalXP)
        var out = "\(heroName) the \(heroClass.name): level \(progress.level) \(GymQuest.title(for: progress.level)), "
        out += "\(progress.into)/\(progress.needed) XP to the next level, streak \(streak) days, "
        out += "\(thisWeek.count) workouts and \(thisWeek.reduce(0) { $0 + $1.minutes }) minutes this week.\n"
        out += "Quests: " + quests.map { q in
            "\(q.title) (\(Int(q.progress))/\(Int(q.goal)) \(q.unit)\(isClaimed(q) ? ", claimed" : q.isComplete ? ", ready to claim" : ""))"
        }.joined(separator: "; ")
        if let last = data.workouts.first {
            out += "\nLast workout: \(last.kind.title), \(last.minutes) min, \(last.date.formatted(.relative(presentation: .named)))."
        }
        return out
    }

    var homeDetail: String {
        let ready = questsReady
        if ready > 0 { return "\(ready) quest\(ready == 1 ? "" : "s") to claim" }
        return "Level \(level) \(GymQuest.title(for: level))"
    }

    // MARK: Saving

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(data) else { return }
        try? raw.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

// MARK: - The screen

struct GymQuestView: View {
    @ObservedObject private var game = GymQuest.shared
    @State private var logging: Workout? = nil
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Gym Quest", subtitle: subtitle) {
                    Menu {
                        Button("30 min strength") { logging = Workout(kind: .strength, minutes: 30, effort: 3) }
                        Button("20 min run") { logging = Workout(kind: .run, minutes: 20, effort: 3) }
                        Button("30 min walk") { logging = Workout(kind: .walk, minutes: 30, effort: 1) }
                        Button("20 min yoga") { logging = Workout(kind: .yoga, minutes: 20, effort: 2) }
                    } label: {
                        Label("Quick log", systemImage: "bolt.fill")
                    }
                    .fixedSize()
                    Button {
                        logging = Workout(kind: .strength, minutes: 45, effort: 3)
                    } label: {
                        Label("Log a workout", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                if let up = game.levelUp {
                    levelUpCard(up)
                } else if let gain = game.lastGain {
                    HStack {
                        Label(gain, systemImage: "sparkles")
                            .foregroundStyle(Theme.ember)
                        Spacer()
                        Button {
                            game.lastGain = nil
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                    }
                    .font(.callout.weight(.medium))
                }

                heroCard

                HStack(spacing: Theme.gap) {
                    StatTile(value: "\(game.thisWeek.count)", label: "This week", detail: "workouts")
                    StatTile(value: "\(game.thisWeek.reduce(0) { $0 + $1.minutes })", label: "Active minutes", detail: "this week")
                    StatTile(value: "\(game.streak)", label: "Day streak", detail: game.streak > 0 ? "keep it going" : "train today to start", color: Theme.ember)
                    StatTile(value: "\(game.totalXP)", label: "Total XP", detail: "\(game.data.workouts.count) workouts logged")
                }

                HStack(alignment: .top, spacing: Theme.gap) {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        questsPanel
                        historyPanel
                    }
                    achievementsPanel
                        .frame(width: 340)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $logging) { workout in
            WorkoutForm(workout: workout) { saved in
                game.log(saved)
                logging = nil
            } cancel: {
                logging = nil
            }
        }
        .alert("Name your character", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { game.rename(newName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var subtitle: String {
        let progress = GymQuest.level(for: game.totalXP)
        return "Level \(progress.level) \(GymQuest.title(for: progress.level)) · \(progress.needed - progress.into) XP to level \(progress.level + 1)"
    }

    // MARK: Hero

    private var heroCard: some View {
        let progress = GymQuest.level(for: game.totalXP)
        let cls = game.heroClass
        return Surface(padding: 22) {
            HStack(alignment: .center, spacing: 26) {
                ZStack {
                    ProgressRing(progress: Double(progress.into) / Double(progress.needed), color: Theme.ember, lineWidth: 8)
                    Circle()
                        .fill(LinearGradient(colors: [Theme.ember.opacity(0.35), Theme.seriesA.opacity(0.25)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .padding(14)
                    Image(systemName: cls.symbol)
                        .font(.system(size: 50, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .frame(width: 140, height: 140)
                .overlay(alignment: .bottom) {
                    Text("LV \(progress.level)")
                        .font(.stat(13, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Theme.ember, in: Capsule())
                        .foregroundStyle(.white)
                        .offset(y: 8)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(game.heroName)
                            .font(.display(28))
                        Button {
                            newName = game.data.heroName
                            renaming = true
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .help("Rename")
                    }
                    Text("\(GymQuest.title(for: progress.level)) \(cls.name)")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressBar(progress: Double(progress.into) / Double(progress.needed), color: Theme.ember, height: 10)
                        Text("\(progress.into) / \(progress.needed) XP")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 360)
                }

                Spacer(minLength: 10)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(HeroStat.allCases) { stat in
                        let value = game.stat(stat)
                        HStack(spacing: 10) {
                            Text(stat.short)
                                .font(.stat(13, weight: .bold))
                                .foregroundStyle(stat.color)
                                .frame(width: 36, alignment: .leading)
                            ProgressBar(progress: min(1, Double(value) / 20), color: stat.color, height: 8)
                                .frame(width: 160)
                            Text("\(value)")
                                .font(.stat(14))
                                .frame(width: 30, alignment: .trailing)
                        }
                        .help("\(stat.title): grows with \(WorkoutKind.allCases.filter { $0.stat == stat }.map { $0.title.lowercased() }.joined(separator: ", "))")
                    }
                }
            }
        }
    }

    private func levelUpCard(_ level: Int) -> some View {
        Surface(padding: 22) {
            HStack(spacing: 18) {
                SymbolBadge(symbol: "star.fill", color: Theme.ember, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Level up! You're level \(level).")
                        .font(.display(24))
                    Text("\(game.heroName) is now a\(["A", "E", "I", "O", "U"].contains(String(GymQuest.title(for: level).prefix(1))) ? "n" : "") \(GymQuest.title(for: level)) \(game.heroClass.name).")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Nice") {
                    game.levelUp = nil
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: Quests

    private var questsPanel: some View {
        Panel("Quests", trailing: {
            Text("New daily quests every morning, weekly ones on Monday")
                .font(.caption)
                .foregroundStyle(.secondary)
        }) {
            VStack(alignment: .leading, spacing: 14) {
                questGroup("Today", game.quests.filter { $0.span == .day })
                questGroup("This week", game.quests.filter { $0.span == .week })
            }
        }
    }

    private func questGroup(_ title: String, _ quests: [Quest]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(quests) { quest in
                HStack(spacing: 12) {
                    SymbolBadge(symbol: quest.symbol, color: quest.isComplete ? Theme.good : Theme.seriesA, size: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(quest.title).font(.callout.weight(.medium))
                            Spacer()
                            Text("\(number(min(quest.progress, quest.goal))) / \(number(quest.goal)) \(quest.unit)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ProgressBar(progress: quest.progress / quest.goal, color: quest.isComplete ? Theme.good : Theme.seriesA)
                    }
                    if game.isClaimed(quest) {
                        Label("+\(quest.reward)", systemImage: "checkmark.seal.fill")
                            .font(.callout)
                            .foregroundStyle(Theme.good)
                            .frame(width: 84)
                    } else if quest.isComplete {
                        Button("Claim \(quest.reward) XP") { game.claim(quest) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .frame(width: 84)
                    } else {
                        Text("\(quest.reward) XP")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 84)
                    }
                }
            }
        }
    }

    private func number(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value)
    }

    // MARK: History

    private var historyPanel: some View {
        Panel("Workout log") {
            if game.data.workouts.isEmpty {
                EmptyHint(symbol: "figure.strengthtraining.traditional", title: "No workouts yet",
                          message: "Log one above, finish a workout step in Morning, or tell Joey \u{201C}I just did a 5k run\u{201D}.")
            } else {
                VStack(spacing: 0) {
                    ForEach(game.data.workouts.prefix(25)) { workout in
                        workoutRow(workout)
                        if workout.id != game.data.workouts.prefix(25).last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func workoutRow(_ workout: Workout) -> some View {
        HStack(spacing: 12) {
            SymbolBadge(symbol: workout.kind.symbol, color: workout.kind.stat.color, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(workout.kind.title).font(.callout.weight(.medium))
                    Text("\(workout.minutes) min").foregroundStyle(.secondary)
                    if workout.kilometres > 0 { Text(String(format: "%.1f km", workout.kilometres)).foregroundStyle(.secondary) }
                    Text(String(repeating: "●", count: workout.effort) + String(repeating: "○", count: 5 - workout.effort))
                        .font(.caption2)
                        .foregroundStyle(Theme.ember)
                }
                .font(.callout)
                let details = [workout.lifts.map { "\($0.exercise) \($0.sets)×\($0.reps)" + ($0.kilos > 0 ? " @ \(GymQuest.kilos($0.kilos))" : "") }.joined(separator: ", "),
                               workout.note,
                               workout.source.isEmpty ? "" : "from \(workout.source)"]
                    .filter { !$0.isEmpty }
                Text(([workout.date.formatted(.relative(presentation: .named))] + details).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if !workout.personalBests.isEmpty {
                    Label("New best: " + workout.personalBests.joined(separator: ", "), systemImage: "trophy.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.ember)
                }
            }
            Spacer()
            Text("+\(workout.xp) XP")
                .font(.stat(14))
                .foregroundStyle(Theme.ember)
        }
        .padding(.vertical, 8)
        .contextMenu {
            Button("Delete", role: .destructive) { game.delete(workout) }
        }
    }

    // MARK: Achievements

    private var achievementsPanel: some View {
        Panel("Achievements", trailing: {
            Text("\(game.data.unlocked.count) of \(GymQuest.achievements.count)")
                .font(.callout)
                .foregroundStyle(.secondary)
        }) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(GymQuest.achievements) { achievement in
                    let got = game.data.unlocked[achievement.key] != nil
                    VStack(spacing: 6) {
                        Image(systemName: achievement.symbol)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(got ? Theme.ember : Color.secondary.opacity(0.4))
                        Text(achievement.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(got ? .primary : .secondary)
                        Text(achievement.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(10)
                    .background((got ? Theme.ember.opacity(0.1) : Theme.track.opacity(0.4)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .help(got ? "Unlocked \(game.data.unlocked[achievement.key]!.formatted(date: .abbreviated, time: .omitted))" : "Locked")
                }
            }
        }
    }
}

// MARK: - Logging a workout

private struct WorkoutForm: View {
    @State var workout: Workout
    let save: (Workout) -> Void
    let cancel: () -> Void
    @ObservedObject private var game = GymQuest.shared

    private let efforts = ["Easy", "Steady", "Hard", "Very hard", "All out"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Log a workout")
                .font(.title2.weight(.semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(WorkoutKind.allCases) { kind in
                    Button {
                        workout.kind = kind
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: kind.symbol).font(.system(size: 18))
                            Text(kind.title).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(workout.kind == kind ? Color.white : Color.primary)
                        .background(workout.kind == kind ? Theme.ember : Theme.track,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 20) {
                Stepper("\(workout.minutes) minutes", value: $workout.minutes, in: 1...300, step: 5)
                DatePicker("When", selection: $workout.date, in: ...Date())
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Effort: \(efforts[workout.effort - 1])").font(.callout)
                Picker("", selection: $workout.effort) {
                    ForEach(1...5, id: \.self) { level in Text("\(level)").tag(level) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if workout.kind.usesDistance {
                HStack {
                    Text("Distance")
                    TextField("km", value: $workout.kilometres, format: .number.precision(.fractionLength(0...2)))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                    Text("km")
                }
            }
            if workout.kind == .strength {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lifts (optional)").font(.callout)
                    ForEach($workout.lifts) { $lift in
                        HStack(spacing: 6) {
                            TextField("Exercise", text: $lift.exercise)
                                .textFieldStyle(.roundedBorder)
                            Stepper("\(lift.sets)×", value: $lift.sets, in: 1...20).fixedSize()
                            Stepper("\(lift.reps)", value: $lift.reps, in: 1...100).fixedSize()
                            TextField("kg", value: $lift.kilos, format: .number.precision(.fractionLength(0...1)))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 56)
                            Button {
                                workout.lifts.removeAll { $0.id == lift.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button {
                        workout.lifts.append(LiftSet(exercise: ""))
                    } label: {
                        Label("Add a lift", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                }
            }
            TextField("Note (optional)", text: $workout.note)
                .textFieldStyle(.roundedBorder)
            HStack {
                Label("About \(game.xp(for: cleaned)) XP", systemImage: "sparkles")
                    .foregroundStyle(Theme.ember)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Log it") { save(cleaned) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    private var cleaned: Workout {
        var copy = workout
        copy.lifts = copy.lifts.filter { !$0.exercise.trimmingCharacters(in: .whitespaces).isEmpty }
        if !copy.kind.usesDistance { copy.kilometres = 0 }
        if copy.kind != .strength { copy.lifts = [] }
        copy.note = copy.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }
}
