import SwiftUI
@preconcurrency import UserNotifications

// MARK: - The routine

struct MorningStep: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        /// Tick it off.
        case check
        /// A countdown, e.g. 10 minutes of stretching.
        case timer
        /// Joey's morning brief, read out if you like.
        case brief

        var id: String { rawValue }
        var title: String {
            switch self {
            case .check: return "Tick off"
            case .timer: return "Timer"
            case .brief: return "Joey's brief"
            }
        }
    }

    var id = UUID()
    var title: String
    var symbol: String
    var kind: Kind = .check
    var minutes = 0
    /// Why Joey suggested it, for steps that came from a suggestion.
    var why = ""
    /// Counts as a workout in Gym Quest when done.
    var isWorkout = false
}

/// A step Joey thinks would suit you, waiting for Add or No thanks.
struct MorningSuggestion: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var symbol: String
    var kind: MorningStep.Kind
    var minutes: Int
    var why: String
}

/// One morning: what was ticked off or skipped, and when it started and finished.
struct MorningDay: Codable, Hashable {
    var done: [UUID] = []
    var skipped: [UUID] = []
    var startedAt: Date?
    var finishedAt: Date?
}

/// Morning: a routine you tick through each morning, one step at a time if you like, with Joey's
/// brief, a streak, and steps Joey suggests from what About You has learned. Settings and history
/// are in UserDefaults (morning.*), on this Mac.
@MainActor
final class MorningRoutine: ObservableObject {
    static let shared = MorningRoutine()

    @Published var steps: [MorningStep] { didSet { put(steps, "morning.steps") } }
    @Published private(set) var days: [String: MorningDay] { didSet { put(days, "morning.days") } }
    /// Minutes after midnight the morning starts and ends.
    @Published var startsAt: Int { didSet { defaults.set(startsAt, forKey: "morning.start") } }
    @Published var endsAt: Int { didSet { defaults.set(endsAt, forKey: "morning.end") } }
    /// A Mac notification when the morning starts, if the routine hasn't been started.
    @Published var remind: Bool { didSet { defaults.set(remind, forKey: "morning.remind") } }

    @Published private(set) var brief: String?
    @Published private(set) var briefLoading = false
    @Published private(set) var briefProblem: String?
    @Published private(set) var suggestions: [MorningSuggestion] { didSet { put(suggestions, "morning.suggestions") } }
    @Published private(set) var suggesting = false
    @Published private(set) var suggestProblem: String?

    // Guided mode: one step at a time, big.
    @Published var guiding = false
    @Published private(set) var guideStepID: UUID?
    @Published private(set) var justFinished = false

    // The countdown for timer steps.
    @Published private(set) var timerStepID: UUID?
    @Published private(set) var secondsLeft = 0
    @Published private(set) var timerRunning = false

    private let defaults = UserDefaults.standard
    private var declined: [String] { didSet { put(declined, "morning.declined") } }
    private var ticker: Timer?
    private var reminderTimer: Timer?

    private init() {
        let d = UserDefaults.standard
        steps = MorningRoutine.get([MorningStep].self, "morning.steps") ?? MorningRoutine.starterSteps
        days = MorningRoutine.get([String: MorningDay].self, "morning.days") ?? [:]
        suggestions = MorningRoutine.get([MorningSuggestion].self, "morning.suggestions") ?? []
        declined = MorningRoutine.get([String].self, "morning.declined") ?? []
        startsAt = d.object(forKey: "morning.start") as? Int ?? 6 * 60
        endsAt = d.object(forKey: "morning.end") as? Int ?? 11 * 60
        remind = d.object(forKey: "morning.remind") as? Bool ?? true
        if d.string(forKey: "morning.briefDay") == Day.key() {
            brief = d.string(forKey: "morning.brief")
        }
    }

    static let starterSteps: [MorningStep] = [
        MorningStep(title: "Drink a glass of water", symbol: "drop.fill"),
        MorningStep(title: "Make the bed", symbol: "bed.double.fill"),
        MorningStep(title: "Move for 10 minutes", symbol: "figure.walk", kind: .timer, minutes: 10, isWorkout: true),
        MorningStep(title: "Joey's morning brief", symbol: "sun.max.fill", kind: .brief),
        MorningStep(title: "Pick today's one big thing", symbol: "flag.fill"),
        MorningStep(title: "Two minutes of quiet", symbol: "leaf.fill", kind: .timer, minutes: 2)
    ]

    // MARK: Starting

    func start() {
        guard reminderTimer == nil else { return }
        reminderTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkReminder() }
        }
    }

    private func checkReminder() {
        guard remind, isMorningNow, today.startedAt == nil, !isFinishedToday else { return }
        guard defaults.string(forKey: "morning.reminded") != Day.key() else { return }
        guard TapIn.shared.state != .away else { return }
        defaults.set(Day.key(), forKey: "morning.reminded")
        let steps = self.steps.count
        let streak = self.streak
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "Good morning"
            content.body = "Your morning routine is ready: \(steps) steps" + (streak > 0 ? ", and a \(streak)-day streak to keep." : ".")
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "morning.\(Day.key())", content: content, trigger: nil))
        }
        // Have the brief ready by the time it's opened.
        if brief == nil { Task { await self.makeBrief() } }
    }

    // MARK: Today

    var today: MorningDay { days[Day.key()] ?? MorningDay() }

    var isMorningNow: Bool {
        let minutes = Calendar.current.component(.hour, from: Date()) * 60 + Calendar.current.component(.minute, from: Date())
        return minutes >= startsAt && minutes < endsAt
    }

    func isDone(_ step: MorningStep) -> Bool { today.done.contains(step.id) }
    func isSkipped(_ step: MorningStep) -> Bool { today.skipped.contains(step.id) }

    var doneCount: Int { steps.filter { isDone($0) }.count }
    var isFinishedToday: Bool { today.finishedAt != nil }

    /// Steps left, shown on the sidebar during the morning.
    var badgeCount: Int {
        guard isMorningNow, !isFinishedToday else { return 0 }
        return steps.filter { !isDone($0) && !isSkipped($0) }.count
    }

    private func update(_ change: (inout MorningDay) -> Void) {
        var day = today
        change(&day)
        days[Day.key()] = day
        // Keep about four months.
        if days.count > 130 {
            for key in days.keys.sorted().prefix(days.count - 130) { days[key] = nil }
        }
    }

    func toggle(_ step: MorningStep) {
        if isDone(step) {
            update { day in
                day.done.removeAll { $0 == step.id }
                day.finishedAt = nil
            }
        } else {
            complete(step)
        }
    }

    func complete(_ step: MorningStep) {
        guard !isDone(step) else { return }
        update { day in
            day.done.append(step.id)
            day.skipped.removeAll { $0 == step.id }
            if day.startedAt == nil { day.startedAt = Date() }
        }
        if timerStepID == step.id { stopTimer() }
        if step.isWorkout { MorningRoutine.onWorkoutStep?(step) }
        checkFinished()
    }

    func skip(_ step: MorningStep) {
        update { day in
            day.done.removeAll { $0 == step.id }
            if !day.skipped.contains(step.id) { day.skipped.append(step.id) }
            if day.startedAt == nil { day.startedAt = Date() }
        }
        if timerStepID == step.id { stopTimer() }
        checkFinished()
    }

    private func checkFinished() {
        let allDealtWith = steps.allSatisfy { isDone($0) || isSkipped($0) }
        guard allDealtWith, !steps.isEmpty, today.finishedAt == nil else { return }
        update { $0.finishedAt = Date() }
        justFinished = true
        NSSound(named: NSSound.Name("Glass"))?.play()
        MorningRoutine.onFinished?(doneCount, steps.count)
    }

    func dismissCelebration() { justFinished = false }

    /// Other features (Gym Quest) hook in here.
    static var onWorkoutStep: (@MainActor (MorningStep) -> Void)?
    static var onFinished: (@MainActor (Int, Int) -> Void)?

    /// Mornings in a row with the routine finished. An unfinished today doesn't break it until tomorrow.
    var streak: Int {
        var count = 0
        var date = Date()
        if days[Day.key(date)]?.finishedAt == nil { date = Day.adding(-1, to: date) }
        while days[Day.key(date)]?.finishedAt != nil {
            count += 1
            date = Day.adding(-1, to: date)
        }
        return count
    }

    var bestStreak: Int {
        let keys = days.filter { $0.value.finishedAt != nil }.keys.sorted()
        var best = 0
        var run = 0
        var previous: Date?
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        for key in keys {
            guard let date = parser.date(from: key) else { continue }
            if let previous, Calendar.current.isDate(Day.adding(1, to: previous), inSameDayAs: date) {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = date
        }
        return best
    }

    func finished(on date: Date) -> Bool { days[Day.key(date)]?.finishedAt != nil }

    // MARK: Guided

    func startGuide() {
        justFinished = false
        update { day in if day.startedAt == nil { day.startedAt = Date() } }
        guideStepID = steps.first { !isDone($0) && !isSkipped($0) }?.id
        guiding = guideStepID != nil
        if brief == nil { Task { await self.makeBrief() } }
    }

    var guideStep: MorningStep? { steps.first { $0.id == guideStepID } }

    var guidePosition: Int { (steps.firstIndex { $0.id == guideStepID } ?? 0) + 1 }

    func guideDone() {
        guard let step = guideStep else { return }
        complete(step)
        advance()
    }

    func guideSkip() {
        guard let step = guideStep else { return }
        skip(step)
        advance()
    }

    private func advance() {
        stopTimer()
        if let next = steps.first(where: { !isDone($0) && !isSkipped($0) }) {
            guideStepID = next.id
        } else {
            guiding = false
            guideStepID = nil
        }
    }

    func stopGuide() {
        stopTimer()
        guiding = false
    }

    // MARK: Timer

    func startTimer(for step: MorningStep) {
        if timerStepID != step.id {
            timerStepID = step.id
            secondsLeft = max(1, step.minutes) * 60
        }
        timerRunning = true
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickTimer() }
        }
    }

    func pauseTimer() {
        timerRunning = false
        ticker?.invalidate()
        ticker = nil
    }

    func stopTimer() {
        pauseTimer()
        timerStepID = nil
        secondsLeft = 0
    }

    private func tickTimer() {
        guard timerRunning else { return }
        secondsLeft -= 1
        if secondsLeft <= 0, let id = timerStepID, let step = steps.first(where: { $0.id == id }) {
            NSSound(named: NSSound.Name("Hero"))?.play()
            if guiding && guideStepID == id {
                guideDone()
            } else {
                complete(step)
            }
        }
    }

    // MARK: Editing

    func save(_ step: MorningStep) {
        if let index = steps.firstIndex(where: { $0.id == step.id }) {
            steps[index] = step
        } else {
            steps.append(step)
        }
    }

    func remove(_ step: MorningStep) {
        steps.removeAll { $0.id == step.id }
    }

    func move(_ step: MorningStep, by offset: Int) {
        guard let index = steps.firstIndex(where: { $0.id == step.id }) else { return }
        let target = index + offset
        guard steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }

    // MARK: Joey's brief

    func makeBrief(force: Bool = false) async {
        guard !briefLoading, force || brief == nil else { return }
        guard ClaudeAPI.hasKey else {
            briefProblem = "Joey isn't set up yet (Settings, under Joey)."
            return
        }
        briefLoading = true
        briefProblem = nil
        defer { briefLoading = false }
        let name = AppStore.shared.data.settings.name
        let system = """
        You are Joey, the assistant in Life Dashboard on \(name.isEmpty ? "the user" : name)'s Mac: a capable, \
        unflappable butler with dry wit. Write his morning brief, to be read on screen and maybe aloud. \
        Four to six short, natural sentences. No markdown, lists or headings. Cover the weather if known, \
        what's on today (events, anything due), one thing worth focusing on, and end with a light, warm line. \
        Use what you know about him to make it personal, but don't recite facts back. Never invent events.
        """
        let user = "Here's how today stands:\n" + DashboardContext.snapshot() + AboutMe.shared.promptSection()
        do {
            let response = try await ClaudeAPI.send(
                model: AppStore.shared.data.settings.assistantModel, system: system,
                messages: [["role": "user", "content": user]], tools: [], maxTokens: 500
            )
            let text = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
            guard !text.isEmpty else { throw ClaudeAPI.APIError(message: "Joey didn't say anything.") }
            brief = text
            defaults.set(text, forKey: "morning.brief")
            defaults.set(Day.key(), forKey: "morning.briefDay")
        } catch {
            briefProblem = error.localizedDescription
        }
    }

    func readBrief() {
        guard let brief else { return }
        Task { await VoiceOutput.shared.speak(brief) }
    }

    // MARK: Joey's suggestions

    /// Asks Claude for up to three steps that would suit you, from what About You has learned.
    func suggest() async {
        guard !suggesting else { return }
        guard ClaudeAPI.hasKey else {
            suggestProblem = "Joey isn't set up yet (Settings, under Joey)."
            return
        }
        suggesting = true
        suggestProblem = nil
        defer { suggesting = false }

        let known = AboutMe.shared.state.facts
            .filter { $0.confirmed || $0.confidence >= 0.55 }
            .prefix(60)
            .map { "- \($0.text)" }
            .joined(separator: "\n")
        let current = steps.map { "- \($0.title)" + ($0.kind == .timer ? " (\($0.minutes) min)" : "") }.joined(separator: "\n")
        let no = declined.suffix(40).map { "- \($0)" }.joined(separator: "\n")
        let history = (0..<14).map { finished(on: Day.adding(-$0, to: Date())) ? "✓" : "·" }.reversed().joined()

        let system = """
        You help design a person's morning routine in Life Dashboard. Suggest up to three new steps that would \
        genuinely suit him, based on what's known about him (work, goals, routines, interests). Keep each step \
        small and doable at home in the morning. Nothing already in the routine, nothing he turned down, nothing \
        medical. If he's been finishing rarely, prefer fewer, shorter steps. For each: a short title, an SF Symbols \
        name, kind "check" or "timer", minutes (0 for check), and one short sentence on why it suits him, \
        addressed to him ("You...").
        Reply with only this JSON: {"steps":[{"title":"","symbol":"","kind":"check","minutes":0,"why":""}]}
        """
        let user = """
        WHAT'S KNOWN ABOUT HIM:
        \(known.isEmpty ? "(not much yet)" : known)

        HIS ROUTINE NOW:
        \(current.isEmpty ? "(empty)" : current)

        HE TURNED DOWN:
        \(no.isEmpty ? "(nothing)" : no)

        LAST 14 MORNINGS (✓ finished, · not): \(history)
        """
        do {
            let response = try await ClaudeAPI.send(
                model: AppStore.shared.data.settings.assistantModel, system: system,
                messages: [["role": "user", "content": user]], tools: [], maxTokens: 800
            )
            let text = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
            guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
                  let json = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
                  let list = json["steps"] as? [[String: Any]] else {
                throw ClaudeAPI.APIError(message: "Joey's suggestions couldn't be read. Try again.")
            }
            let fresh: [MorningSuggestion] = list.prefix(3).compactMap { item in
                guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty else { return nil }
                let wanted = item["symbol"] as? String ?? ""
                let symbol = NSImage(systemSymbolName: wanted, accessibilityDescription: nil) != nil ? wanted : "sparkles"
                let kind = MorningStep.Kind(rawValue: item["kind"] as? String ?? "") == .timer ? MorningStep.Kind.timer : .check
                let minutes = (item["minutes"] as? Int) ?? Int((item["minutes"] as? Double) ?? 0)
                return MorningSuggestion(title: title, symbol: symbol, kind: kind,
                                         minutes: kind == .timer ? max(1, min(60, minutes)) : 0,
                                         why: item["why"] as? String ?? "")
            }
            suggestions = fresh
            if fresh.isEmpty { suggestProblem = "Joey has nothing to add right now." }
        } catch {
            suggestProblem = error.localizedDescription
        }
    }

    func accept(_ suggestion: MorningSuggestion) {
        let lower = suggestion.title.lowercased()
        let workoutWords = ["walk", "run", "stretch", "push", "squat", "yoga", "workout", "exercise", "plank", "jog", "move", "gym", "lift"]
        steps.append(MorningStep(title: suggestion.title, symbol: suggestion.symbol, kind: suggestion.kind,
                                 minutes: suggestion.minutes, why: suggestion.why,
                                 isWorkout: workoutWords.contains { lower.contains($0) }))
        suggestions.removeAll { $0.id == suggestion.id }
    }

    func decline(_ suggestion: MorningSuggestion) {
        declined.append(suggestion.title)
        suggestions.removeAll { $0.id == suggestion.id }
    }

    var homeDetail: String {
        if isFinishedToday { return streak > 1 ? "Done · \(streak)-day streak" : "Done for today" }
        if doneCount > 0 { return "\(doneCount) of \(steps.count) done" }
        return streak > 0 ? "\(streak)-day streak" : "\(steps.count) steps"
    }

    // MARK: Storage

    private func put<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func get<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - The screen

struct MorningView: View {
    @ObservedObject private var routine = MorningRoutine.shared
    @State private var editing: MorningStep? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Morning", subtitle: subtitle) {
                    if routine.guiding {
                        Button("Leave guided mode") { routine.stopGuide() }
                    } else if !routine.isFinishedToday {
                        Button {
                            routine.startGuide()
                        } label: {
                            Label(routine.doneCount == 0 ? "Start my morning" : "Carry on", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(routine.steps.isEmpty)
                    }
                }

                if routine.justFinished {
                    finishedCard
                }

                if routine.guiding, let step = routine.guideStep {
                    guideCard(step)
                } else {
                    HStack(alignment: .top, spacing: Theme.gap) {
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            stepsPanel
                        }
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            streakPanel
                            briefPanel
                            suggestPanel
                            settingsPanel
                        }
                        .frame(width: 340)
                    }
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $editing) { step in
            MorningStepForm(step: step, isNew: !routine.steps.contains { $0.id == step.id }) { saved in
                routine.save(saved)
                editing = nil
            } cancel: {
                editing = nil
            } remove: {
                routine.remove(step)
                editing = nil
            }
        }
    }

    private var subtitle: String {
        let streak = routine.streak
        let streakText = streak > 0 ? " · \(streak)-day streak" : ""
        if routine.isFinishedToday { return "Done for today" + streakText + ". Nicely done." }
        return "\(routine.doneCount) of \(routine.steps.count) done" + streakText
    }

    // MARK: Finished

    private var finishedCard: some View {
        Surface(padding: 20) {
            HStack(spacing: 16) {
                SymbolBadge(symbol: "sunrise.fill", color: Theme.ember, size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(routine.streak > 1 ? "Morning done. That's \(routine.streak) in a row." : "Morning done.")
                        .font(.title3.weight(.semibold))
                    Text("\(routine.doneCount) of \(routine.steps.count) steps. Have a good day.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { routine.dismissCelebration() }
            }
        }
    }

    // MARK: Guided

    private func guideCard(_ step: MorningStep) -> some View {
        Surface(padding: 36) {
            VStack(spacing: 22) {
                HStack {
                    Text("Step \(routine.guidePosition) of \(routine.steps.count)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ProgressBar(progress: Double(routine.doneCount) / Double(max(1, routine.steps.count)), color: Theme.ember)
                        .frame(width: 200)
                }
                SymbolBadge(symbol: step.symbol, color: Theme.ember, size: 84)
                Text(step.title)
                    .font(.display(34))
                    .multilineTextAlignment(.center)
                if !step.why.isEmpty {
                    Text(step.why)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                switch step.kind {
                case .timer:
                    timerBlock(step, big: true)
                case .brief:
                    briefBlock
                        .frame(maxWidth: 640)
                case .check:
                    EmptyView()
                }

                HStack(spacing: 12) {
                    Button("Skip") { routine.guideSkip() }
                        .controlSize(.large)
                    Button {
                        routine.guideDone()
                    } label: {
                        Label("Done", systemImage: "checkmark")
                            .frame(minWidth: 120)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func timerBlock(_ step: MorningStep, big: Bool) -> some View {
        let active = routine.timerStepID == step.id
        let total = Double(max(1, step.minutes) * 60)
        let left = active ? routine.secondsLeft : Int(total)
        VStack(spacing: 12) {
            ZStack {
                ProgressRing(progress: active ? 1 - Double(left) / total : 0, color: Theme.ember, lineWidth: big ? 10 : 4)
                Text(String(format: "%d:%02d", left / 60, left % 60))
                    .font(.stat(big ? 34 : 13))
            }
            .frame(width: big ? 160 : 44, height: big ? 160 : 44)
            if big {
                if active && routine.timerRunning {
                    Button("Pause") { routine.pauseTimer() }
                } else {
                    Button(active ? "Resume" : "Start the timer") { routine.startTimer(for: step) }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private var briefBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let brief = routine.brief {
                Text(brief)
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if routine.briefLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Joey is putting your brief together").foregroundStyle(.secondary)
                }
            } else if let problem = routine.briefProblem {
                Text(problem).foregroundStyle(Theme.warn)
            }
            HStack {
                if routine.brief != nil {
                    Button {
                        routine.readBrief()
                    } label: {
                        Label("Read it to me", systemImage: "speaker.wave.2.fill")
                    }
                }
                Button {
                    Task { await routine.makeBrief(force: true) }
                } label: {
                    Label(routine.brief == nil ? "Get my brief" : "Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(routine.briefLoading)
            }
        }
        .task { if routine.brief == nil { await routine.makeBrief() } }
    }

    // MARK: Steps

    private var stepsPanel: some View {
        Panel("Your routine", trailing: {
            Button {
                editing = MorningStep(title: "", symbol: "sparkles")
            } label: {
                Label("Add a step", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        }) {
            if routine.steps.isEmpty {
                EmptyHint(symbol: "sunrise", title: "No steps yet", message: "Add a step, or ask Joey for suggestions.")
            } else {
                VStack(spacing: 0) {
                    ForEach(routine.steps) { step in
                        stepRow(step)
                        if step.id != routine.steps.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func stepRow(_ step: MorningStep) -> some View {
        let done = routine.isDone(step)
        let skipped = routine.isSkipped(step)
        return HStack(spacing: 12) {
            CheckCircle(isOn: done, color: Theme.good, size: 22) { routine.toggle(step) }
            SymbolBadge(symbol: step.symbol, color: done ? Theme.good : Theme.ember, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .strikethrough(done || skipped)
                    .foregroundStyle(done || skipped ? .secondary : .primary)
                HStack(spacing: 6) {
                    if step.kind == .timer { Text("\(step.minutes) min") }
                    if step.kind == .brief { Text("Joey's brief") }
                    if step.isWorkout { Label("Gym Quest", systemImage: "figure.strengthtraining.traditional") }
                    if skipped { Text("Skipped today") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if step.kind == .timer && !done {
                timerBlock(step, big: false)
                Button {
                    if routine.timerStepID == step.id && routine.timerRunning {
                        routine.pauseTimer()
                    } else {
                        routine.startTimer(for: step)
                    }
                } label: {
                    Image(systemName: routine.timerStepID == step.id && routine.timerRunning ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderless)
            }
            Menu {
                Button("Edit…") { editing = step }
                Button("Move up") { routine.move(step, by: -1) }
                Button("Move down") { routine.move(step, by: 1) }
                if !done && !skipped { Button("Skip today") { routine.skip(step) } }
                Divider()
                Button("Remove", role: .destructive) { routine.remove(step) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { editing = step }
    }

    // MARK: Side panels

    private var streakPanel: some View {
        Panel("Streak", trailing: {
            Text("Best \(routine.bestStreak)").font(.callout).foregroundStyle(.secondary)
        }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(routine.streak)")
                        .font(.stat(34))
                        .foregroundStyle(Theme.ember)
                    Text(routine.streak == 1 ? "morning in a row" : "mornings in a row")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    ForEach((0..<21).reversed(), id: \.self) { back in
                        let date = Day.adding(-back, to: Date())
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(routine.finished(on: date) ? Theme.ember : Theme.track)
                            .frame(width: 11, height: 11)
                            .help(date.formatted(date: .abbreviated, time: .omitted))
                    }
                }
            }
        }
    }

    private var briefPanel: some View {
        Panel("Joey's brief") {
            briefBlock
        }
    }

    private var suggestPanel: some View {
        Panel("Joey suggests", trailing: {
            Button {
                Task { await routine.suggest() }
            } label: {
                if routine.suggesting {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Suggest", systemImage: "sparkles")
                }
            }
            .buttonStyle(.borderless)
            .disabled(routine.suggesting)
        }) {
            VStack(alignment: .leading, spacing: 10) {
                if routine.suggestions.isEmpty {
                    Text(routine.suggestProblem ?? "Steps picked for you from what Joey has learned about you on the About You screen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(routine.suggestions) { suggestion in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: suggestion.symbol).foregroundStyle(Theme.ember)
                            Text(suggestion.title).font(.callout.weight(.semibold))
                            if suggestion.kind == .timer {
                                Text("\(suggestion.minutes) min").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if !suggestion.why.isEmpty {
                            Text(suggestion.why)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Button("Add") { routine.accept(suggestion) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            Button("No thanks") { routine.decline(suggestion) }
                                .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Theme.track.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private var settingsPanel: some View {
        Panel("Mornings") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("From")
                    DatePicker("", selection: minutesBinding(\.startsAt), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text("to")
                    DatePicker("", selection: minutesBinding(\.endsAt), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                Toggle("Remind me when my morning starts", isOn: $routine.remind)
                    .toggleStyle(.switch)
                Text("A Mac notification at the start time, only if you haven't started and you're home.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func minutesBinding(_ key: ReferenceWritableKeyPath<MorningRoutine, Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(byAdding: .minute, value: routine[keyPath: key], to: Day.start(Date())) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            routine[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

/// Add or change a step.
private struct MorningStepForm: View {
    @State var step: MorningStep
    let isNew: Bool
    let save: (MorningStep) -> Void
    let cancel: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New step" : "Edit step")
                .font(.title2.weight(.semibold))
            TextField("What to do, e.g. \"Stretch\"", text: $step.title)
                .textFieldStyle(.roundedBorder)
            Picker("Kind", selection: $step.kind) {
                ForEach(MorningStep.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            if step.kind == .timer {
                Stepper("\(step.minutes) minute\(step.minutes == 1 ? "" : "s")", value: $step.minutes, in: 1...90)
            }
            Toggle("Counts as a workout in Gym Quest", isOn: $step.isWorkout)
            SymbolPicker(selection: $step.symbol, color: Theme.ember)
            HStack {
                if !isNew {
                    Button("Remove", role: .destructive, action: remove)
                }
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    var saved = step
                    saved.title = saved.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if saved.kind == .timer && saved.minutes < 1 { saved.minutes = 5 }
                    save(saved)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(step.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}
