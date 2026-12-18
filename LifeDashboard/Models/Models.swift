import SwiftUI

// MARK: - Life areas

/// The six parts of life everything else hangs off. Habits, goals, tasks,
/// metrics and focus sessions can each belong to one.
enum LifeArea: String, Codable, CaseIterable, Identifiable, Hashable {
    // Order matters: neighbours on the life wheel and in charts are chosen so their
    // colours stay distinct for colour-blind readers.
    case health, work, money, people, play, mind

    var id: String { rawValue }

    var title: String {
        switch self {
        case .health: return "Health"
        case .mind: return "Mind"
        case .work: return "Work"
        case .money: return "Money"
        case .people: return "People"
        case .play: return "Play"
        }
    }

    var symbol: String {
        switch self {
        case .health: return "heart.fill"
        case .mind: return "brain.head.profile"
        case .work: return "hammer.fill"
        case .money: return "banknote.fill"
        case .people: return "person.2.fill"
        case .play: return "sparkles"
        }
    }

    /// Six hues from a colour-blind-checked categorical palette, each with a light
    /// and a dark step.
    var color: Color {
        switch self {
        case .health: return Color(light: 0xE34948, dark: 0xE66767)
        case .work: return Color(light: 0x2A78D6, dark: 0x3987E5)
        case .money: return Color(light: 0x1BAF7A, dark: 0x199E70)
        case .people: return Color(light: 0xEDA100, dark: 0xC98500)
        case .play: return Color(light: 0xE87BA4, dark: 0xD55181)
        case .mind: return Color(light: 0x4A3AA7, dark: 0x9085E9)
        }
    }

    var prompt: String {
        switch self {
        case .health: return "Body, sleep, food, movement"
        case .mind: return "Learning, calm, headspace"
        case .work: return "Career and the things you build"
        case .money: return "Earning, saving, spending"
        case .people: return "Family, friends, partner"
        case .play: return "Fun, travel, hobbies"
        }
    }
}

// MARK: - Habits

struct Habit: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var symbol: String
    var area: LifeArea
    /// Calendar weekdays the habit is scheduled on (1 = Sunday ... 7 = Saturday).
    var weekdays: Set<Int>
    var createdAt: Date
    var archived: Bool
    /// Day keys ("yyyy-MM-dd") the habit was completed on.
    var completions: Set<String>

    static let everyDay: Set<Int> = [1, 2, 3, 4, 5, 6, 7]

    func isScheduled(on date: Date) -> Bool {
        weekdays.contains(Day.weekday(date))
    }

    func isDone(on date: Date) -> Bool {
        completions.contains(Day.key(date))
    }

    /// Consecutive scheduled days completed, counting back from today.
    /// An unfinished today doesn't break the streak until the day is over.
    func streak(asOf today: Date = Date()) -> Int {
        guard !weekdays.isEmpty else { return 0 }
        var count = 0
        let start = Day.start(today)
        for offset in 0..<3650 {
            let date = Day.adding(-offset, to: start)
            guard isScheduled(on: date) else { continue }
            if isDone(on: date) {
                count += 1
            } else if offset > 0 {
                break
            }
        }
        return count
    }

    /// Share of scheduled days completed over the last `days` days (0...1).
    func rate(days: Int, asOf today: Date = Date()) -> Double {
        var scheduled = 0
        var done = 0
        let firstDay = Day.start(createdAt)
        for date in Day.last(days, ending: today) {
            if date < firstDay && !isDone(on: date) { continue }
            if isScheduled(on: date) || isDone(on: date) {
                scheduled += 1
                if isDone(on: date) { done += 1 }
            }
        }
        return scheduled == 0 ? 0 : Double(done) / Double(scheduled)
    }

    var scheduleText: String {
        if weekdays.count == 7 { return "Every day" }
        if weekdays == [2, 3, 4, 5, 6] { return "Weekdays" }
        if weekdays == [1, 7] { return "Weekends" }
        let names = Calendar.current.shortWeekdaySymbols
        let order = [2, 3, 4, 5, 6, 7, 1]
        return order.filter { weekdays.contains($0) }.map { names[$0 - 1] }.joined(separator: ", ")
    }
}

// MARK: - Goals

struct Milestone: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var done: Bool
}

struct Goal: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var area: LifeArea
    var why: String
    var targetDate: Date?
    var milestones: [Milestone]
    var createdAt: Date
    var completedAt: Date?

    var isComplete: Bool { completedAt != nil }

    var progress: Double {
        if isComplete { return 1 }
        guard !milestones.isEmpty else { return 0 }
        let done = milestones.filter { $0.done }.count
        return Double(done) / Double(milestones.count)
    }

    var daysLeft: Int? {
        guard let targetDate else { return nil }
        return Day.daysBetween(Date(), targetDate)
    }

    var nextMilestone: Milestone? {
        milestones.first { !$0.done }
    }
}

// MARK: - Tasks

struct TaskItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var notes: String
    var area: LifeArea?
    var due: Date?
    var isPriority: Bool
    var createdAt: Date
    var completedAt: Date?

    var isDone: Bool { completedAt != nil }

    var isOverdue: Bool {
        guard let due, !isDone else { return false }
        return Day.start(due) < Day.start(Date())
    }

    var isDueToday: Bool {
        guard let due else { return false }
        return Day.isSameDay(due, Date())
    }
}

// MARK: - Daily log

struct DayLog: Codable, Hashable {
    /// 1 (rough) ... 5 (great)
    var mood: Int?
    /// 1 (flat) ... 5 (charged)
    var energy: Int?
    var sleepHours: Double?
    var water: Int = 0
    var coffee: Int = 0
    var note: String = ""
    var gratitude: String = ""

    var isEmpty: Bool {
        mood == nil && energy == nil && sleepHours == nil && water == 0 && coffee == 0
            && note.isEmpty && gratitude.isEmpty
    }

    var hasJournal: Bool {
        !note.isEmpty || !gratitude.isEmpty || mood != nil
    }
}

enum Mood {
    static let symbols = ["cloud.heavyrain.fill", "cloud.drizzle.fill", "cloud.fill", "cloud.sun.fill", "sun.max.fill"]
    static let names = ["Rough", "Low", "Okay", "Good", "Great"]

    static func symbol(_ value: Int) -> String { symbols[min(max(value, 1), 5) - 1] }
    static func name(_ value: Int) -> String { names[min(max(value, 1), 5) - 1] }

    static func color(_ value: Int) -> Color {
        switch value {
        case 1: return Color(red: 0.40, green: 0.45, blue: 0.62)
        case 2: return Color(red: 0.45, green: 0.58, blue: 0.74)
        case 3: return Color(red: 0.55, green: 0.66, blue: 0.70)
        case 4: return Color(red: 0.93, green: 0.68, blue: 0.28)
        default: return Color(red: 0.96, green: 0.56, blue: 0.16)
        }
    }
}

// MARK: - Metrics

struct MetricEntry: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var date: Date
    var value: Double
}

struct Metric: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var unit: String
    var symbol: String
    var area: LifeArea
    var higherIsBetter: Bool
    var entries: [MetricEntry]

    var sorted: [MetricEntry] { entries.sorted { $0.date < $1.date } }
    var latest: MetricEntry? { sorted.last }

    var previous: MetricEntry? {
        let all = sorted
        return all.count >= 2 ? all[all.count - 2] : nil
    }

    /// Change between the two most recent entries.
    var delta: Double? {
        guard let latest, let previous else { return nil }
        return latest.value - previous.value
    }
}

// MARK: - Focus

struct FocusSession: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var start: Date
    var minutes: Int
    var label: String
    var area: LifeArea?
}

// MARK: - Settings

struct AppSettings: Codable, Hashable {
    var name: String = ""
    var city: String = ""
    var latitude: Double?
    var longitude: Double?
    var useFahrenheit: Bool = false
    var focusMinutes: Int = 25
    var breakMinutes: Int = 5
    var waterTarget: Int = 8
    var sleepTarget: Double = 8

    // Joey (the assistant)
    var assistantModel: String = "claude-sonnet-5-5"
    /// Custom personality; empty means the built-in one.
    var persona: String = ""
    var speakReplies: Bool = true
    /// "mac" for the built-in voice, "fish" for a Fish Audio voice, "joey" for joey-server's
    /// voice when it's running.
    var voiceEngine: String = "mac"
    /// Which Fish Audio voice to speak in.
    var fishVoiceID: String = FishVoice.defaultID
    /// "" lets Fish Audio pick its standard model; "s2.1-pro-free" keeps to the free tier.
    var fishModel: String = ""
    var computerUse: Bool = false
    var approveEveryAction: Bool = false

    // Where the older projects live
    var joeyFolder: String = ""
    var joeyServerURL: String = "http://127.0.0.1:8420"
    var projectsFolder: String = ""

    var mailQuery: String = "in:inbox"
    var quickApps: [String] = AppSettings.defaultApps

    /// Texting: updates sent to the user's phone, and their texts taken as requests.
    var texts: TextSettings = TextSettings()

    static let defaultApps = [
        "Safari", "Google Chrome", "Spotify", "Xcode", "Visual Studio Code", "Finder",
        "Mail", "Calendar", "Notes", "Reminders", "Messages", "Telegram",
        "WhatsApp", "Figma", "Music", "System Settings", "Activity Monitor", "Terminal"
    ]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.value(.name, default: "")
        city = c.value(.city, default: "")
        latitude = try? c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try? c.decodeIfPresent(Double.self, forKey: .longitude)
        useFahrenheit = c.value(.useFahrenheit, default: false)
        focusMinutes = c.value(.focusMinutes, default: 25)
        breakMinutes = c.value(.breakMinutes, default: 5)
        waterTarget = c.value(.waterTarget, default: 8)
        sleepTarget = c.value(.sleepTarget, default: 8)
        assistantModel = c.value(.assistantModel, default: "claude-sonnet-5-5")
        persona = c.value(.persona, default: "")
        speakReplies = c.value(.speakReplies, default: true)
        voiceEngine = c.value(.voiceEngine, default: "mac")
        fishVoiceID = c.value(.fishVoiceID, default: FishVoice.defaultID)
        fishModel = c.value(.fishModel, default: "")
        computerUse = c.value(.computerUse, default: false)
        approveEveryAction = c.value(.approveEveryAction, default: false)
        joeyFolder = c.value(.joeyFolder, default: "")
        joeyServerURL = c.value(.joeyServerURL, default: "http://127.0.0.1:8420")
        projectsFolder = c.value(.projectsFolder, default: "")
        mailQuery = c.value(.mailQuery, default: "in:inbox")
        quickApps = c.value(.quickApps, default: AppSettings.defaultApps)
        texts = c.value(.texts, default: TextSettings())
    }
}

/// How the app texts the user through their Twilio number. The Twilio account's ID and token
/// are kept with the other secrets, not here.
struct TextSettings: Codable, Hashable {
    var isOn: Bool = false
    /// The user's own mobile, which is the only number whose texts are read.
    var myNumber: String = ""
    /// The Twilio number the app texts from and the user texts to.
    var twilioNumber: String = ""
    /// If set, a text must start with this word to be acted on.
    var codeWord: String = ""

    var morning: Bool = true
    /// Minutes after midnight.
    var morningAt: Int = 7 * 60 + 30
    var reminders: Bool = true
    var remindersAt: Int = 20 * 60
    var mail: Bool = true
    var alerts: Bool = true
    var updatesPaused: Bool = false
    var quietFrom: Int = 22 * 60
    var quietUntil: Int = 7 * 60
    /// The most texts sent unprompted in a day; replies to the user's own texts don't count.
    var dailyLimit: Int = 20

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isOn = c.value(.isOn, default: false)
        myNumber = c.value(.myNumber, default: "")
        twilioNumber = c.value(.twilioNumber, default: "")
        codeWord = c.value(.codeWord, default: "")
        morning = c.value(.morning, default: true)
        morningAt = c.value(.morningAt, default: 7 * 60 + 30)
        reminders = c.value(.reminders, default: true)
        remindersAt = c.value(.remindersAt, default: 20 * 60)
        mail = c.value(.mail, default: true)
        alerts = c.value(.alerts, default: true)
        updatesPaused = c.value(.updatesPaused, default: false)
        quietFrom = c.value(.quietFrom, default: 22 * 60)
        quietUntil = c.value(.quietUntil, default: 7 * 60)
        dailyLimit = c.value(.dailyLimit, default: 20)
    }
}

extension KeyedDecodingContainer {
    /// Decodes a value, falling back to a default when the key is missing or unreadable,
    /// so data written by an older version of the app still loads.
    func value<T: Decodable>(_ key: Key, default fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

// MARK: - Everything

struct AppData: Codable {
    var version: Int = 2
    var settings: AppSettings = AppSettings()
    var habits: [Habit] = []
    var goals: [Goal] = []
    var tasks: [TaskItem] = []
    var days: [String: DayLog] = [:]
    var metrics: [Metric] = []
    var focus: [FocusSession] = []
    /// Life-balance scores, keyed by LifeArea raw value, 1...10.
    var wheel: [String: Int] = [:]
    var wheelUpdatedAt: Date?

    /// Things Joey has been told to remember.
    var memory: [MemoryFact] = []
    /// Conversation with Joey, as shown on screen.
    var chat: [ChatLine] = []
    /// Tracks heard on Spotify while the app was open.
    var plays: [TrackPlay] = []
    var modes: [WorkMode] = WorkMode.builtIn
    var projects: [ProjectLink] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.value(.version, default: 1)
        settings = c.value(.settings, default: AppSettings())
        habits = c.value(.habits, default: [])
        goals = c.value(.goals, default: [])
        tasks = c.value(.tasks, default: [])
        days = c.value(.days, default: [:])
        metrics = c.value(.metrics, default: [])
        focus = c.value(.focus, default: [])
        wheel = c.value(.wheel, default: [:])
        wheelUpdatedAt = try? c.decodeIfPresent(Date.self, forKey: .wheelUpdatedAt)
        memory = c.value(.memory, default: [])
        chat = c.value(.chat, default: [])
        plays = c.value(.plays, default: [])
        modes = c.value(.modes, default: WorkMode.builtIn)
        projects = c.value(.projects, default: [])
    }
}
