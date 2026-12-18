import Foundation

/// A repeatable pseudo-random source so demo data looks the same every time.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

/// Four months of made-up history, for seeing what a lived-in dashboard looks like.
/// Loaded from Settings → Data; never mixed into real data without asking.
enum DemoData {
    static func make(settings: AppSettings) -> AppData {
        var rng = SeededGenerator(seed: 20_261_009)
        var data = AppData()
        data.settings = settings

        let today = Day.start(Date())
        let span = 120
        let days = Day.last(span, ending: today)
        let created = Day.adding(-span, to: today)

        func chance(_ probability: Double) -> Bool {
            Double.random(in: 0..<1, using: &rng) < probability
        }

        // Habits
        let habitSpecs: [(String, String, LifeArea, Set<Int>, Double)] = [
            ("Move for 30 minutes", "figure.walk", .health, Habit.everyDay, 0.78),
            ("Read 20 pages", "book.fill", .mind, Habit.everyDay, 0.64),
            ("Lights out by 11", "moon.fill", .health, Habit.everyDay, 0.55),
            ("Ship one small thing", "shippingbox.fill", .work, [2, 3, 4, 5, 6], 0.72),
            ("No spend day", "creditcard.fill", .money, [2, 3, 4, 5], 0.6),
            ("Call or message a friend", "bubble.left.and.bubble.right.fill", .people, [1, 4, 7], 0.7)
        ]
        for spec in habitSpecs {
            var habit = Habit(name: spec.0, symbol: spec.1, area: spec.2, weekdays: spec.3,
                              createdAt: created, archived: false, completions: [])
            for (index, date) in days.enumerated() where habit.isScheduled(on: date) {
                // Consistency improves over time, and today is left mostly open.
                let progress = Double(index) / Double(span)
                let probability = min(0.97, spec.4 + progress * 0.2)
                if index == span - 1 {
                    if chance(0.35) { habit.completions.insert(Day.key(date)) }
                } else if chance(probability) {
                    habit.completions.insert(Day.key(date))
                }
            }
            data.habits.append(habit)
        }

        // Day logs
        let notes = [
            "Slow start, but the afternoon came together once I closed everything else.",
            "Long walk before work. Head felt clear all day.",
            "Too many meetings. Protect tomorrow morning.",
            "Finished the thing I had been avoiding. Took forty minutes.",
            "Dinner with friends ran late and it was worth it.",
            "Flat day. Early night.",
            "Good session on the side project, finally got the tricky part working.",
            "Rain all day. Read on the couch, no guilt."
        ]
        let thanks = [
            "A quiet morning coffee", "Sun on the balcony", "A message from an old friend",
            "Finishing early", "Good sleep", "A long lunch outside"
        ]
        for (index, date) in days.enumerated() {
            var log = DayLog()
            let wave = sin(Double(index) / 6.0)
            let mood = Int((3.4 + wave * 0.9 + Double.random(in: -0.9...0.9, using: &rng)).rounded())
            let energy = Int((3.2 + wave * 0.7 + Double.random(in: -1.0...1.0, using: &rng)).rounded())
            let sleep = (7.1 + wave * 0.5 + Double.random(in: -1.2...1.0, using: &rng))
            if chance(0.9) || index == span - 1 {
                log.mood = min(5, max(1, mood))
                log.energy = min(5, max(1, energy))
            }
            if chance(0.92) {
                log.sleepHours = (min(9.5, max(4.5, sleep)) * 2).rounded() / 2
            }
            log.water = Int.random(in: 3...9, using: &rng)
            log.coffee = Int.random(in: 1...3, using: &rng)
            if index == span - 1 {
                log.water = 4
                log.coffee = 2
            }
            if chance(0.45) {
                log.note = notes[Int.random(in: 0..<notes.count, using: &rng)]
            }
            if chance(0.4) {
                log.gratitude = thanks[Int.random(in: 0..<thanks.count, using: &rng)]
            }
            data.days[Day.key(date)] = log
        }

        // Goals
        func milestones(_ titles: [String], done: Int) -> [Milestone] {
            titles.enumerated().map { Milestone(title: $0.element, done: $0.offset < done) }
        }
        data.goals = [
            Goal(title: "Run 10 km without stopping", area: .health,
                 why: "Feel strong and have energy left at the end of the day.",
                 targetDate: Day.adding(52, to: today),
                 milestones: milestones(["Run 3 km", "Run 5 km", "Run 7 km", "Run 10 km"], done: 2),
                 createdAt: Day.adding(-80, to: today), completedAt: nil),
            Goal(title: "Launch the side project", area: .work,
                 why: "Finish something end to end and put it in front of people.",
                 targetDate: Day.adding(24, to: today),
                 milestones: milestones(["Working prototype", "Five people try it", "Fix what they hit", "Landing page", "Launch"], done: 3),
                 createdAt: Day.adding(-65, to: today), completedAt: nil),
            Goal(title: "Three months of expenses saved", area: .money,
                 why: "Sleep better and be able to say no.",
                 targetDate: Day.adding(140, to: today),
                 milestones: milestones(["One month", "Two months", "Three months"], done: 1),
                 createdAt: Day.adding(-110, to: today), completedAt: nil),
            Goal(title: "Read 12 books this year", area: .mind,
                 why: "Trade some scrolling for something that sticks.",
                 targetDate: Day.adding(83, to: today),
                 milestones: milestones((1...12).map { "Book \($0)" }, done: 8),
                 createdAt: Day.adding(-118, to: today), completedAt: nil),
            Goal(title: "Plan the Japan trip", area: .play,
                 why: "Two weeks properly switched off.",
                 targetDate: nil,
                 milestones: milestones(["Pick dates", "Book flights", "Book stays", "Rough itinerary"], done: 4),
                 createdAt: Day.adding(-90, to: today), completedAt: Day.adding(-12, to: today))
        ]

        // Tasks
        func task(_ title: String, _ area: LifeArea?, due: Int?, star: Bool = false, doneDaysAgo: Int? = nil) -> TaskItem {
            TaskItem(title: title, notes: "", area: area,
                     due: due.map { Day.adding($0, to: today) },
                     isPriority: star,
                     createdAt: Day.adding(-10, to: today),
                     completedAt: doneDaysAgo.map { Day.adding(-$0, to: today).addingTimeInterval(11 * 3600) })
        }
        data.tasks = [
            task("Send the invoice", .money, due: 0, star: true),
            task("Book the dentist", .health, due: 0),
            task("Reply to Sam about Saturday", .people, due: 0, doneDaysAgo: 0),
            task("Renew car registration", .money, due: -2),
            task("Draft launch post", .work, due: 2, star: true),
            task("Buy a birthday present for Mum", .people, due: 5),
            task("Back up photos", nil, due: 9),
            task("Clear out the garage", nil, due: nil),
            task("Look into a standing desk", .health, due: nil),
            task("Fix the login bug", .work, due: nil, doneDaysAgo: 1),
            task("Cancel unused subscription", .money, due: nil, doneDaysAgo: 2),
            task("Order new running shoes", .health, due: nil, doneDaysAgo: 4)
        ]
        // A trickle of older completed tasks so the review charts have something to show.
        let chores = [
            "Pay the power bill", "Tidy the desk", "Water the plants", "Reply to emails", "Groceries",
            "Update the budget", "Stretch session", "Review pull request", "Plan the weekend", "Wash the car",
            "Book flights", "Call the bank", "Write up notes", "Clean the kitchen", "Return the parcel"
        ]
        for back in 1..<45 {
            let count = Int.random(in: 0...4, using: &rng)
            for _ in 0..<count {
                data.tasks.append(
                    TaskItem(title: chores[Int.random(in: 0..<chores.count, using: &rng)], notes: "", area: LifeArea.allCases.randomElement(using: &rng),
                             due: nil, isPriority: false,
                             createdAt: Day.adding(-back - 2, to: today),
                             completedAt: Day.adding(-back, to: today).addingTimeInterval(15 * 3600))
                )
            }
        }

        // Metrics
        var weight = Metric(name: "Weight", unit: "kg", symbol: "scalemass.fill", area: .health, higherIsBetter: false, entries: [])
        var savings = Metric(name: "Savings", unit: "$", symbol: "banknote.fill", area: .money, higherIsBetter: true, entries: [])
        var steps = Metric(name: "Steps", unit: "steps", symbol: "figure.walk", area: .health, higherIsBetter: true, entries: [])
        var screen = Metric(name: "Screen time", unit: "h", symbol: "iphone", area: .mind, higherIsBetter: false, entries: [])
        var kilos = 82.4
        var saved = 6200.0
        for (index, date) in days.enumerated() {
            let stamp = date.addingTimeInterval(8 * 3600)
            if index % 3 == 0 {
                kilos += Double.random(in: -0.45...0.3, using: &rng)
                weight.entries.append(MetricEntry(date: stamp, value: (kilos * 10).rounded() / 10))
            }
            if index % 7 == 0 {
                saved += Double.random(in: 120...420, using: &rng)
                savings.entries.append(MetricEntry(date: stamp, value: saved.rounded()))
            }
            if index >= span - 45 {
                let walked = 6500 + Double(index - (span - 45)) * 55 + Double.random(in: -2600...3200, using: &rng)
                steps.entries.append(MetricEntry(date: stamp, value: max(1200, walked.rounded())))
                let hours = 4.2 - Double(index - (span - 45)) * 0.02 + Double.random(in: -1.1...1.3, using: &rng)
                screen.entries.append(MetricEntry(date: stamp, value: (max(0.8, hours) * 10).rounded() / 10))
            }
        }
        data.metrics = [weight, savings, steps, screen]

        // Focus sessions
        let labels: [(String, LifeArea)] = [
            ("Side project", .work), ("Deep work", .work), ("Reading", .mind),
            ("Admin and bills", .money), ("Writing", .mind), ("Planning the week", .work)
        ]
        for (index, date) in days.enumerated() where index >= span - 60 {
            let isWeekend = [1, 7].contains(Day.weekday(date))
            let sessions = index == span - 1 ? 2 : Int.random(in: 0...(isWeekend ? 2 : 5), using: &rng)
            var hour = 9.0
            for _ in 0..<sessions {
                let pick = labels[Int.random(in: 0..<labels.count, using: &rng)]
                let minutes = [25, 25, 25, 45, 50][Int.random(in: 0..<5, using: &rng)]
                let start = date.addingTimeInterval(hour * 3600)
                if start < Date() {
                    data.focus.append(FocusSession(start: start, minutes: minutes, label: pick.0, area: pick.1))
                }
                hour += Double(minutes) / 60 + Double.random(in: 0.3...1.6, using: &rng)
            }
        }

        // Life wheel
        data.wheel = [
            LifeArea.health.rawValue: 7,
            LifeArea.mind.rawValue: 6,
            LifeArea.work.rawValue: 8,
            LifeArea.money.rawValue: 5,
            LifeArea.people.rawValue: 6,
            LifeArea.play.rawValue: 4
        ]
        data.wheelUpdatedAt = Day.adding(-3, to: today)

        return data
    }
}
