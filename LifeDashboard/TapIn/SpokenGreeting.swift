import SwiftUI
import Combine

/// Joey greets you out loud when you tap in: the welcome screen's greeting, then (each one can be
/// switched off) how long you were out, what happened while you were away, what's next on the
/// calendar, what's due and the weather. Spoken in Joey's voice as chosen in Settings, Joey, Voice,
/// so it goes exactly where his replies already go (Kokoro and the Mac's voice stay on this Mac).
/// Mac-only settings in UserDefaults (greet.*). It never touches the lock or any of Tap In's
/// checks: it only listens for "home" and "away" and reacts after the fact.
@MainActor
final class SpokenGreeting: ObservableObject {
    static let shared = SpokenGreeting()

    private enum K {
        static let on = "greet.on"
        static let awayTime = "greet.awayTime"
        static let awaySummary = "greet.awaySummary"
        static let nextEvent = "greet.nextEvent"
        static let tasks = "greet.tasks"
        static let habits = "greet.habits"
        static let weather = "greet.weather"
        static let minAway = "greet.minAway"
        static let quiet = "greet.quiet"
        static let quietFrom = "greet.quietFrom"
        static let quietUntil = "greet.quietUntil"
    }

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    @Published var awayTime: Bool { didSet { defaults.set(awayTime, forKey: K.awayTime) } }
    /// People the camera saw and events you missed.
    @Published var awaySummary: Bool { didSet { defaults.set(awaySummary, forKey: K.awaySummary) } }
    @Published var nextEvent: Bool { didSet { defaults.set(nextEvent, forKey: K.nextEvent) } }
    @Published var tasks: Bool { didSet { defaults.set(tasks, forKey: K.tasks) } }
    @Published var habits: Bool { didSet { defaults.set(habits, forKey: K.habits) } }
    @Published var weather: Bool { didSet { defaults.set(weather, forKey: K.weather) } }
    /// Only speak when you've been out at least this many minutes (0 = every time).
    @Published var minAway: Int { didSet { defaults.set(minAway, forKey: K.minAway) } }
    /// Stay quiet between these minutes of the day (late at night, say).
    @Published var quiet: Bool { didSet { defaults.set(quiet, forKey: K.quiet) } }
    @Published var quietFrom: Int { didSet { defaults.set(quietFrom, forKey: K.quietFrom) } }
    @Published var quietUntil: Int { didSet { defaults.set(quietUntil, forKey: K.quietUntil) } }

    /// What happened last time, in a few words.
    @Published private(set) var lastResult: String? = nil
    /// True from the moment you tap in until Joey has finished speaking (Arrival music waits for it).
    @Published private(set) var isGreeting = false

    /// The greeting the welcome screen picked, so Joey says the same words you see.
    private var shownGreeting: (text: String, at: Date)? = nil
    private let defaults = UserDefaults.standard
    private var watching: AnyCancellable?
    private var pending: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: true, K.awayTime: true, K.awaySummary: true, K.nextEvent: true,
            K.tasks: true, K.habits: false, K.weather: false, K.minAway: 5,
            K.quiet: true, K.quietFrom: 22 * 60, K.quietUntil: 7 * 60,
        ])
        isOn = d.bool(forKey: K.on)
        awayTime = d.bool(forKey: K.awayTime)
        awaySummary = d.bool(forKey: K.awaySummary)
        nextEvent = d.bool(forKey: K.nextEvent)
        tasks = d.bool(forKey: K.tasks)
        habits = d.bool(forKey: K.habits)
        weather = d.bool(forKey: K.weather)
        minAway = d.integer(forKey: K.minAway)
        quiet = d.bool(forKey: K.quiet)
        quietFrom = d.integer(forKey: K.quietFrom)
        quietUntil = d.integer(forKey: K.quietUntil)
        // Read-only: reacts to Tap In's state, never changes it.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in self?.stateChanged(state) }
            }
    }

    /// Called by the welcome screen with the greeting it chose.
    func noteShown(_ greeting: String) {
        shownGreeting = (greeting, Date())
    }

    // MARK: Coming and going

    private func stateChanged(_ state: TapIn.State) {
        pending?.cancel()
        pending = nil
        guard state == .home else {
            // Leaving mid-sentence: stop talking.
            if isGreeting {
                VoiceOutput.shared.stop()
                isGreeting = false
            }
            return
        }
        guard isOn, TapIn.shared.isOn else { return }
        let awayFor = TapIn.shared.leftAt.map { Date().timeIntervalSince($0) }
        if let reason = skipReason(awayFor: awayFor) {
            lastResult = reason
            return
        }
        isGreeting = true
        pending = Task { @MainActor in
            // A moment for the chime to finish and the welcome screen to pick its greeting.
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, TapIn.shared.state == .home else {
                self.isGreeting = false
                return
            }
            // Never talk over Joey answering or over Hey Joey listening.
            if VoiceOutput.shared.isSpeaking || VoiceInput.shared.isListening {
                self.lastResult = "Didn't speak: Joey was already talking or listening."
                self.isGreeting = false
                return
            }
            // Before noon (or the time picked), the morning "Due today" list (TapIn/SpokenDue.swift).
            let due = await SpokenDue.line()
            // After 6 pm (or the time picked), what's on tomorrow (TapIn/SpokenTomorrow.swift).
            let tomorrow = await SpokenTomorrow.line()
            guard !Task.isCancelled, TapIn.shared.state == .home else {
                self.isGreeting = false
                return
            }
            // Photos still to check, "2 photos to check from last night" (TapIn/SpokenPhotosToCheck.swift).
            let photos = SpokenPhotosToCheck.line(awayFor: awayFor)
            let words = self.words(awayFor: awayFor, dueLine: due, tomorrowLine: tomorrow, photosLine: photos)
            // The welcome screen keeps the number on screen after he stops (TapIn/WelcomeSpokenPhotos.swift).
            if photos != nil { WelcomeSpokenPhotos.shared.noteSaid(awayFor: awayFor) }
            // The welcome screen can say it all again (TapIn/WelcomeGreetingReplay.swift).
            WelcomeGreetingReplay.shared.noteSaid(words)
            await self.say(words)
            if !Task.isCancelled {
                if due != nil {
                    SpokenDue.markSpoken()
                    SpokenDueFollowUp.handOver()
                }
                if tomorrow != nil {
                    SpokenTomorrow.markSpoken()
                    SpokenTomorrow.handOver()
                }
                self.lastResult = "Said hello at \(Date().formatted(date: .omitted, time: .shortened)): \u{201C}\(words)\u{201D}"
            }
            self.isGreeting = false
        }
    }

    /// Why this arrival shouldn't be spoken, or nil to go ahead.
    private func skipReason(awayFor: TimeInterval?) -> String? {
        if minAway > 0, let awayFor {
            let minutes = Int(awayFor / 60)
            if minutes < minAway {
                return "Stayed quiet: you were only out for \(minutes) min (it waits for \(minAway))."
            }
        }
        if quiet {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
            let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            // "From" later than "until" means the quiet hours run past midnight.
            let inside = quietFrom <= quietUntil ? (now >= quietFrom && now < quietUntil)
                : (now >= quietFrom || now < quietUntil)
            if inside { return "Stayed quiet: it's within your quiet hours." }
        }
        return nil
    }

    /// Speaks, and returns once Joey has finished (or after a minute at most).
    private func say(_ words: String) async {
        await VoiceOutput.shared.speak(words)
        for _ in 0..<240 {
            guard VoiceOutput.shared.isSpeaking, !Task.isCancelled else { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Arrival music calls this so the music starts after Joey has said hello. Waits 40 s at most.
    func waitUntilDone() async {
        for _ in 0..<160 {
            guard isGreeting else { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// "Hear it": says what Joey would say now, as if you'd been out for the time since you last left.
    func preview() {
        guard !isGreeting else { return }
        pending?.cancel()
        isGreeting = true
        let awayFor = TapIn.shared.leftAt.map { Date().timeIntervalSince($0) } ?? 2 * 3600
        pending = Task { @MainActor in
            let due = await SpokenDue.line(preview: true)
            let tomorrow = await SpokenTomorrow.line(preview: true)
            let photos = SpokenPhotosToCheck.line(awayFor: awayFor, preview: true)
            let words = self.words(awayFor: awayFor, preview: true, dueLine: due, tomorrowLine: tomorrow,
                                   photosLine: photos)
            await self.say(words)
            self.lastResult = "Preview: \u{201C}\(words)\u{201D}"
            self.isGreeting = false
        }
    }

    /// "Hear the list": Joey reads just the morning "Due today" part now, whatever the time.
    func previewMorningDue() {
        guard !isGreeting else { return }
        pending?.cancel()
        isGreeting = true
        pending = Task { @MainActor in
            let words = await SpokenDue.line(preview: true, ignoreTime: true) ?? "Nothing due today."
            await self.say(words)
            if !Task.isCancelled { SpokenDueFollowUp.handOver() }
            self.lastResult = "Preview: \u{201C}\(words)\u{201D}"
            self.isGreeting = false
        }
    }

    /// "Hear tomorrow": Joey says just the evening "what's on tomorrow" line now, whatever the time.
    func previewTomorrow() {
        guard !isGreeting else { return }
        pending?.cancel()
        isGreeting = true
        pending = Task { @MainActor in
            let words = await SpokenTomorrow.line(preview: true, ignoreTime: true) ?? "Nothing on for tomorrow yet."
            await self.say(words)
            if !Task.isCancelled { SpokenTomorrow.handOver() }
            self.lastResult = "Preview: \u{201C}\(words)\u{201D}"
            self.isGreeting = false
        }
    }

    /// "Hear it" for the photos line: Joey says just how many photos are left to check, whatever the time.
    func previewPhotosToCheck() {
        guard !isGreeting else { return }
        pending?.cancel()
        isGreeting = true
        let awayFor = TapIn.shared.leftAt.map { Date().timeIntervalSince($0) }
        pending = Task { @MainActor in
            let words = SpokenPhotosToCheck.line(awayFor: awayFor, preview: true, ignoreTime: true)
                ?? "No photos to check."
            await self.say(words)
            self.lastResult = "Preview: \u{201C}\(words)\u{201D}"
            self.isGreeting = false
        }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        VoiceOutput.shared.stop()
        isGreeting = false
    }

    // MARK: What Joey says

    /// `dueLine` is the morning "Due today" list (TapIn/SpokenDue.swift); when there is one it takes
    /// the place of the shorter tasks line. `tomorrowLine` is the evening "what's on tomorrow" line
    /// (TapIn/SpokenTomorrow.swift), said last. `photosLine` is how many of the camera's photos are
    /// still to check (TapIn/SpokenPhotosToCheck.swift), said straight after who was seen.
    func words(awayFor: TimeInterval?, preview: Bool = false, now: Date = Date(), dueLine: String? = nil,
               tomorrowLine: String? = nil, photosLine: String? = nil) -> String {
        var lines: [String] = []

        // The same greeting as the welcome screen, when it has just picked one.
        var greeting = TapIn.shared.greeting
        if !preview, let shown = shownGreeting, now.timeIntervalSince(shown.at) < 15, !shown.text.isEmpty {
            greeting = shown.text
        }
        lines.append(Self.sentence(greeting))

        if awayTime, let awayFor, awayFor >= 60 {
            lines.append("You were out for \(Self.duration(awayFor)).")
        }

        if awaySummary, let awayFor, awayFor >= 60 {
            let summary = AwaySummary.since(now.addingTimeInterval(-awayFor))
            switch summary.sightings.count {
            case 0: break
            case 1: lines.append("Someone was seen once while you were out.")
            case 2: lines.append("Someone was seen twice while you were out.")
            default: lines.append("Someone was seen \(summary.sightings.count) times while you were out.")
            }
            switch summary.missedEvents.count {
            case 0: break
            case 1: lines.append("You missed \(summary.missedEvents[0].title).")
            default: lines.append("You missed \(summary.missedEvents.count) events.")
            }
        }

        if let photosLine { lines.append(photosLine) }

        if nextEvent, CalendarService.shared.eventAccess == .granted {
            let upcoming = CalendarService.shared.events
                .filter { !$0.isAllDay && Day.isSameDay($0.start, now) && $0.end > now }
                .sorted { $0.start < $1.start }
            if let first = upcoming.first {
                if first.start <= now {
                    lines.append("\(first.title) is on now, until \(first.end.formatted(date: .omitted, time: .shortened)).")
                } else {
                    lines.append("Next up, \(first.title) at \(first.start.formatted(date: .omitted, time: .shortened)), \(Self.inWords(first.start.timeIntervalSince(now))).")
                }
            } else {
                lines.append("Nothing else on the calendar today.")
            }
        }

        if let dueLine {
            lines.append(dueLine)
        } else if tasks {
            let due = AppStore.shared.data.tasks.filter { !$0.isDone && ($0.isOverdue || $0.isDueToday) }
            let overdue = due.filter(\.isOverdue).count
            if due.count == 1 {
                lines.append(overdue == 1 ? "One task is overdue: \(due[0].title)." : "One task due today: \(due[0].title).")
            } else if due.count > 1 {
                lines.append(overdue > 0 ? "\(due.count) tasks due, \(overdue) of them overdue." : "\(due.count) tasks due today.")
            }
        }

        if habits {
            let today = AppStore.shared.habits(scheduledOn: now)
            let left = today.filter { !$0.isDone(on: now) }.count
            if !today.isEmpty {
                lines.append(left == 0 ? "All your habits are done today."
                             : (left == 1 ? "One habit left today." : "\(left) habits left today."))
            }
        }

        if weather, let snapshot = WeatherService.shared.snapshot {
            var line = "It's \(Int(snapshot.temperature.rounded())) degrees and \(WeatherCode.text(snapshot.code).lowercased())"
            if let rain = snapshot.today?.rainChance, rain >= 50 {
                line += ", with a \(rain) percent chance of rain"
            }
            lines.append(line + ".")
        }

        if let tomorrowLine { lines.append(tomorrowLine) }

        return lines.joined(separator: " ")
    }

    /// Adds a full stop unless it already ends like a sentence.
    private static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return "" }
        return ".!?".contains(last) ? trimmed : trimmed + "."
    }

    /// "2 hours and 5 minutes", "45 minutes", "3 days".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int(seconds / 60))
        if minutes >= 48 * 60 {
            return "\(minutes / (24 * 60)) days"
        }
        let hours = minutes / 60, rest = minutes % 60
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if hours == 0 { return unit(rest, "minute") }
        if rest == 0 || hours >= 5 { return unit(hours, "hour") }
        return "\(unit(hours, "hour")) and \(unit(rest, "minute"))"
    }

    /// "in 25 minutes", "in 2 hours".
    static func inWords(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "in \(minutes) minute\(minutes == 1 ? "" : "s")" }
        return "in " + duration(seconds)
    }

    /// A few words for the panel.
    var status: String {
        if let lastResult { return lastResult }
        return "Joey speaks a moment after the chime, in the voice chosen in Settings, Joey, Voice, and stops if you leave. If Joey is already talking or Hey Joey is listening, he stays quiet. With Arrival music on, the music starts once he's finished."
    }
}

/// The Spoken greeting panel on the Tap In screen.
struct SpokenGreetingPanel: View {
    @ObservedObject private var greet = SpokenGreeting.shared

    var body: some View {
        Panel("Spoken greeting") {
            Toggle("Joey greets me out loud when I tap in", isOn: $greet.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Joey says hello out loud when you tap in")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "person.wave.2.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Joey says hello out loud")
                            .font(.body.weight(.semibold))
                        Text("The welcome screen's greeting, then what you pick below")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if greet.isGreeting { greet.stop() } else { greet.preview() }
                    } label: {
                        if greet.isGreeting {
                            Label("Stop", systemImage: "stop.fill")
                        } else {
                            Label("Hear it", systemImage: "play.fill")
                        }
                    }
                    .help("Hear what Joey would say if you tapped in now")
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("After the greeting, Joey mentions")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: 28) {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("How long I was out", isOn: $greet.awayTime)
                            Toggle("People seen and events missed", isOn: $greet.awaySummary)
                            Toggle("What's next on the calendar", isOn: $greet.nextEvent)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Tasks due today", isOn: $greet.tasks)
                            Toggle("Habits left today", isOn: $greet.habits)
                            Toggle("The weather", isOn: $greet.weather)
                        }
                    }
                    SpokenDueSettings()
                    SpokenTomorrowSettings()
                    SpokenPhotosToCheckSettings()
                    Divider()
                    Stepper(value: $greet.minAway, in: 0...240, step: 5) {
                        Text(greet.minAway == 0 ? "Every time I tap in"
                             : "Only when I've been out at least \(greet.minAway) min")
                    }
                    HStack(spacing: 10) {
                        Toggle("Stay quiet between", isOn: $greet.quiet)
                        DatePicker("From", selection: timeBinding($greet.quietFrom), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .disabled(!greet.quiet)
                        Text("and")
                        DatePicker("Until", selection: timeBinding($greet.quietUntil), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .disabled(!greet.quiet)
                    }
                }
                .disabled(!greet.isOn)
                .opacity(greet.isOn ? 1 : 0.55)
                Text(greet.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
            }
        }
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minutes.wrappedValue * 60)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
