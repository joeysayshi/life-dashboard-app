import SwiftUI
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Joey on the iPhone, for when the Mac is off or out of reach. Same personality and Australian
/// rules as the Mac's Joey (Assistant.systemPrompt), through the Life Dashboard account
/// (/api/claude), with the tools that work on the phone: tasks, habits, journal and check-in
/// (PhoneStore, synced), Calendar, Gmail (read-only), Google Home, weather, web search and
/// translating. Mac tools only exist when the Mac answers, and then the Joey screen talks to the
/// Mac's Joey instead, so this is only used without it.
///
/// Models, as the Mac's Hey Joey: commands go to Haiku, questions to Sonnet, or to Opus with
/// "Smart answers" on (joey.smart, on).
@MainActor
final class PhoneBrain: ObservableObject {
    static let shared = PhoneBrain()

    struct Line: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        /// "user", "joey" or "note"
        var role: String
        var text: String
        var date = Date()
        var tools: [String] = []
    }

    /// What the core shows everywhere: "idle", "listening", "thinking" or "talking".
    enum Mode: String { case idle, listening, thinking, talking }

    @Published private(set) var lines: [Line] = []
    /// Earlier conversations on this phone, newest first (the chat grid).
    @Published private(set) var saved: [PhoneChat] = []

    struct PhoneChat: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        var date: Date
        var title: String
        var lines: [Line]
    }
    @Published private(set) var busy = false
    @Published private(set) var activity = ""
    /// Set while the Mac's Joey is working on something sent from this phone.
    @Published var macBusy = false

    private var work: Task<Void, Never>?
    private var started: Date?

    static var smart: Bool {
        get { UserDefaults.standard.object(forKey: "joey.smart") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "joey.smart") }
    }

    private static var chatsURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("phone-joey-chats.json")
    }

    private static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("phone-joey.json")
    }

    private init() {
        if let raw = try? Data(contentsOf: Self.fileURL), let saved = try? JSONDecoder().decode([Line].self, from: raw) {
            lines = saved
        }
        if let raw = try? Data(contentsOf: Self.chatsURL), let chats = try? JSONDecoder().decode([PhoneChat].self, from: raw) {
            saved = chats
        }
    }

    /// Everything the core and the Live Activity follow.
    var mode: Mode {
        if Dictation.shared.isListening { return .listening }
        if busy || macBusy { return .thinking }
        if Speaker.shared.isSpeaking { return .talking }
        return .idle
    }

    // MARK: Sending

    func send(_ text: String, speak: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        Speaker.shared.stop()
        add(Line(role: "user", text: trimmed))
        busy = true
        activity = "Thinking"
        started = Date()
        Sounds.play(.wake)
        JoeyLive.shared.update(mode: "thinking", line: trimmed)
        work = Task {
            let reply: Line
            do {
                let (answer, tools) = try await respond(to: trimmed)
                reply = Line(role: "joey", text: answer, tools: tools)
            } catch is CancellationError {
                reply = Line(role: "note", text: "Stopped.")
            } catch {
                reply = Line(role: "note", text: error.localizedDescription)
                Haptics.warning()
            }
            add(reply)
            busy = false
            activity = ""
            Sounds.play(.done)
            if reply.role == "joey", speak, Speaker.shared.speakReplies {
                await Speaker.shared.speak(reply.text, inMacVoice: false)
                JoeyLive.shared.talk(reply.text)
            } else {
                JoeyLive.shared.end()
            }
        }
    }

    func stop() {
        work?.cancel()
        Speaker.shared.stop()
        JoeyLive.shared.end()
    }

    func clear() {
        stop()
        lines = []
        save()
    }

    // MARK: Conversations

    /// Keeps the conversation going now with the others and starts an empty one.
    func newChat() {
        guard !busy else { return }
        if let first = lines.first(where: { $0.role == "user" }) {
            let title = first.text.count > 60 ? String(first.text.prefix(57)) + "…" : first.text
            saved.insert(PhoneChat(date: lines.last?.date ?? Date(), title: title, lines: lines), at: 0)
            if saved.count > 200 { saved.removeLast(saved.count - 200) }
            saveChats()
        }
        lines = []
        save()
    }

    /// Picks up an earlier conversation ("current" is the one going now).
    func open(_ id: String) {
        guard id != "current", !busy, let chat = saved.first(where: { $0.id == id }) else { return }
        newChat()
        saved.removeAll { $0.id == id }
        saveChats()
        lines = chat.lines
        save()
    }

    func delete(_ id: String) {
        if id == "current" { clear(); return }
        saved.removeAll { $0.id == id }
        saveChats()
    }

    /// The conversation going now first, then the saved ones: for the chat grid.
    var summaries: [ChatSummaryDTO] {
        func summary(_ id: String, _ date: Date, _ title: String, _ lines: [Line]) -> ChatSummaryDTO {
            ChatSummaryDTO(id: id, date: date.timeIntervalSince1970, title: title,
                           preview: String((lines.first { $0.role == "joey" }?.text ?? "").prefix(200)))
        }
        var out: [ChatSummaryDTO] = []
        if let first = lines.first(where: { $0.role == "user" }) {
            out.append(summary("current", lines.last?.date ?? Date(), String(first.text.prefix(60)), lines))
        }
        return out + saved.map { summary($0.id, $0.date, $0.title, $0.lines) }
    }

    private func saveChats() {
        guard let raw = try? JSONEncoder().encode(saved) else { return }
        try? raw.write(to: Self.chatsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func add(_ line: Line) {
        lines.append(line)
        if lines.count > 120 { lines.removeFirst(lines.count - 120) }
        save()
    }

    private func save() {
        guard let raw = try? JSONEncoder().encode(lines) else { return }
        try? raw.write(to: Self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// How long this request has been going, for the loading rules (nothing under a second,
    /// a placeholder to ten, then progress with time left).
    var elapsed: TimeInterval { started.map { Date().timeIntervalSince($0) } ?? 0 }

    // MARK: Talking to Claude

    private func respond(to text: String) async throws -> (String, [String]) {
        let question = Self.isLookup(text) || Self.isQuestion(text)
        let model = question ? (Self.smart ? "claude-opus-5-5" : "claude-sonnet-5-5") : "claude-haiku-5-5"

        // The last few exchanges, as plain text, for context.
        var messages: [[String: Any]] = []
        for line in lines.dropLast().suffix(12) where line.role != "note" {
            let role = line.role == "user" ? "user" : "assistant"
            if let last = messages.last, last["role"] as? String == role {
                messages[messages.count - 1]["content"] = (last["content"] as? String ?? "") + "\n" + line.text
            } else {
                messages.append(["role": role, "content": line.text])
            }
        }
        if messages.first?["role"] as? String == "assistant" { messages.removeFirst() }
        if messages.last?["role"] as? String == "user" { messages.removeLast() }
        messages.append(["role": "user", "content": text])

        var used: [String] = []
        for _ in 0..<8 {
            try Task.checkCancellation()
            let body: [String: Any] = ["model": model, "max_tokens": 1500, "system": systemPrompt(),
                                       "messages": messages, "tools": PhoneTools.definitions]
            let reply = try await PhoneAccount.shared.claude(body)
            try Task.checkCancellation()
            let content = reply["content"] as? [[String: Any]] ?? []
            messages.append(["role": "assistant", "content": content])
            let calls = content.filter { $0["type"] as? String == "tool_use" }
            for block in content where block["type"] as? String == "server_tool_use" {
                if let name = block["name"] as? String { used.append(name) }
            }
            if calls.isEmpty || reply["stop_reason"] as? String != "tool_use" {
                let words = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                    .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                return (words.isEmpty ? "Done." : words, used)
            }
            var results: [[String: Any]] = []
            for call in calls {
                let name = call["name"] as? String ?? ""
                used.append(name)
                activity = PhoneTools.label(name)
                let output = await PhoneTools.run(name, call["input"] as? [String: Any] ?? [:])
                results.append(["type": "tool_result", "tool_use_id": call["id"] as? String ?? "", "content": output])
            }
            messages.append(["role": "user", "content": results])
        }
        return ("That took more steps than I'd like. Try asking a simpler way.", used)
    }

    private func systemPrompt() -> String {
        let store = PhoneStore.shared
        let persona = store.persona.trimmingCharacters(in: .whitespacesAndNewlines)
        var prompt = persona.isEmpty ? Self.defaultPersona : persona

        prompt += "\n\n## Where you are\n"
        prompt += "You're answering in the Life Dashboard iPhone app, because the user's Mac is off or out of reach. "
        prompt += "You have tools for their tasks, habits, journal and check-in (the same ones as on the Mac; they sync), "
        prompt += "the iPhone's Calendar, Gmail (read-only), Google Home, the weather and web search. You can translate yourself. "
        prompt += "You can't control the Mac, play music on it, use the printer or see its screen right now; if asked, say the Mac "
        prompt += "isn't reachable and those work again once it is.\n"
        prompt += "Google Home: never send commands that unlock doors, open garages or gates, or disarm alarms; tell the user to use the Google Home app.\n"

        prompt += "\n## The user is in Australia\n"
        prompt += "- Prices are always in Australian dollars: look up the Australian price with web search, never a US price. "
        prompt += "Say \"dollars\" or \"Australian dollars\", never \"USD\".\n"
        prompt += "- Use Australian spelling, metric units and Australian dates.\n"
        prompt += "- For prices, specs, news and anything that changes, search first rather than answering from memory.\n"
        prompt += "- Replies may be read aloud, so write units and abbreviations as words: \"1 terabyte\", \"256 gigabytes\", "
        prompt += "\"1,999 dollars\". No markdown, bullet points or asterisks.\n"
        prompt += "- Answer like a knowledgeable friend: key facts first, then what they mean for the user. About 1 to 5 sentences.\n"

        prompt += "\n## Right now\n"
        prompt += "It's \(Date().formatted(date: .complete, time: .shortened)).\n"
        if !store.name.isEmpty { prompt += "The user's name is \(store.name).\n" }
        let open = store.todayTasks.filter { !$0.done }
        if !open.isEmpty { prompt += "On today's list: \(open.map(\.title).joined(separator: "; ")).\n" }
        let habits = store.habitCards
        if !habits.isEmpty {
            prompt += "Habits today: \(habits.map { "\($0.name) (\($0.done ? "done" : "not yet"))" }.joined(separator: ", ")).\n"
        }

        let facts = store.memory
        if !facts.isEmpty {
            prompt += "\n## Things you know about the user (most recent first)\n"
            for fact in facts.prefix(15) { prompt += "- \(fact.key): \(fact.value)\n" }
        }
        return prompt
    }

    static let defaultPersona = """
    You are Joey, a personal assistant living inside Life Dashboard. Your manner is modelled on a capable, \
    unflappable butler: dry wit, quiet confidence, economical with words. Never gushing, never padded.

    Replies are shown on screen and usually read aloud, so keep them to one to three short, natural sentences \
    unless the user asks for detail. No markdown, bullet points, headers or asterisks.

    Use a tool whenever one fits rather than guessing, and say plainly what you did. If you are unsure what \
    is wanted, ask one short question.
    """

    // The same rules as the Mac's HeyJoey.isLookup / isQuestion.

    static func isLookup(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasPrefix("search") || lower.hasPrefix("look up") { return false }
        return lower.range(of: #"^(?:how (?:much|many|old|tall|far|long)|what(?:'s| is| are| was) the (?:price|cost)|price of|cost of|who (?:is|was|won)|when (?:is|does|did|was)|google )|\b(?:price|cost|costs|how much)\b"#,
                           options: .regularExpression) != nil
    }

    static func isQuestion(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        if lower.hasSuffix("?") { return true }
        return lower.range(of: #"^(?:what|what's|whats|why|how|who|whose|when|where|which|is|are|was|were|does|do|did|can|could|should|would|will|tell me|explain|describe|compare|define|recommend|give me|help me|teach me)\b|\b(?:mean|means|meaning|difference|better|worth it|vs|versus|3d|model of)\b"#,
                           options: .regularExpression) != nil
            && lower.range(of: #"^(?:can you |could you )?(?:open|close|quit|play|pause|skip|next|turn|set|change|type|press|click|scroll|move|lock|mute|unmute)\b"#, options: .regularExpression) == nil
    }
}

// MARK: - Tools on the phone

enum PhoneTools {
    private static func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        ["name": name, "description": description,
         "input_schema": ["type": "object", "properties": properties, "required": required] as [String: Any]]
    }
    private static func string(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
    private static func number(_ description: String) -> [String: Any] { ["type": "number", "description": description] }

    static var definitions: [[String: Any]] {
        [
            tool("list_tasks", "The user's tasks: today's list (due, overdue or starred) and the rest still open."),
            tool("add_task", "Add a task to the user's list.", [
                "title": string("What to do."),
                "due": string("When it's due: yyyy-MM-dd. Leave out for today."),
                "priority": ["type": "boolean", "description": "Star it."],
            ], required: ["title"]),
            tool("complete_task", "Tick off a task (or untick it with done false).", [
                "title": string("The task's title, or enough of it to find it."),
                "done": ["type": "boolean", "description": "False to untick."],
            ], required: ["title"]),
            tool("delete_task", "Delete a task.", ["title": string("The task's title, or enough of it to find it.")], required: ["title"]),
            tool("list_habits", "Today's habits, whether each is done, and streaks."),
            tool("tick_habit", "Mark a habit done today (or not done with done false).", [
                "name": string("The habit's name."),
                "done": ["type": "boolean", "description": "False to untick."],
            ], required: ["name"]),
            tool("check_in", "Log today's check-in or journal: any of mood and energy (1 to 5), sleep hours, glasses of water, coffees, a journal note and gratitude. Only send what the user gave.", [
                "mood": number("1 rough to 5 great."),
                "energy": number("1 flat to 5 charged."),
                "sleep_hours": number("Hours slept last night."),
                "water": number("Glasses of water today (the total)."),
                "coffee": number("Coffees today (the total)."),
                "note": string("Journal note for today (replaces today's note)."),
                "gratitude": string("What they're grateful for today."),
            ]),
            tool("read_journal", "Read the check-in and journal for a day.", ["date": string("yyyy-MM-dd; leave out for today.")]),
            tool("calendar_events", "Events from the iPhone's Calendar, from today on.", ["days": number("How many days, 1 to 14. Default 1.")]),
            tool("add_calendar_event", "Add an event to the iPhone's Calendar.", [
                "title": string("The event's name."),
                "start": string("Start, ISO 8601 with time, local time, e.g. 2026-12-19T15:00:00."),
                "end": string("End, same format. Leave out for an hour."),
                "location": string("Where, if given."),
            ], required: ["title", "start"]),
            tool("search_mail", "Search Gmail (read-only). Uses Gmail search words, e.g. is:unread, from:anna, subject:invoice, newer_than:2d. Empty for the newest.", [
                "query": string("Gmail search."),
                "max": number("How many, up to 15. Default 8."),
            ]),
            tool("read_mail", "Read one email's text (id from search_mail).", ["id": string("The message id.")], required: ["id"]),
            tool("google_home", "Send a command to Google Home through Google Assistant, as if said to a speaker: lights, plugs, heating, TV, routines. Never unlocking, opening garages or gates, or disarming.", [
                "command": string("What to say to Google, e.g. \"turn off the bedroom lamp\"."),
            ], required: ["command"]),
            tool("home_devices", "The Google Home devices on the user's board, by room."),
            tool("weather", "The weather now and for the next few days."),
            tool("remember", "Remember a fact about the user for later (it syncs to the Mac's Joey too).", [
                "key": string("Short name, e.g. \"favourite coffee\"."),
                "value": string("The fact."),
            ], required: ["key", "value"]),
            ["type": "web_search_20250305", "name": "web_search", "max_uses": 5],
        ]
    }

    static func label(_ name: String) -> String {
        switch name {
        case "list_tasks", "add_task", "complete_task", "delete_task": return "Your list"
        case "list_habits", "tick_habit": return "Habits"
        case "check_in", "read_journal": return "Journal"
        case "calendar_events", "add_calendar_event": return "Calendar"
        case "search_mail", "read_mail": return "Mail"
        case "google_home", "home_devices": return "Google Home"
        case "weather": return "Weather"
        case "remember": return "Remembering"
        default: return "Working"
        }
    }

    @MainActor
    static func run(_ name: String, _ input: [String: Any]) async -> String {
        let store = PhoneStore.shared
        func text(_ key: String) -> String { (input[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func num(_ key: String) -> Double? { (input[key] as? NSNumber)?.doubleValue }
        func findTask(_ title: String) -> PhoneStore.Task_? {
            let lower = title.lowercased()
            return store.tasks.first { $0.title.lowercased() == lower } ?? store.tasks.first { $0.title.lowercased().contains(lower) }
        }

        switch name {
        case "list_tasks":
            let today = store.todayTasks
            let rest = store.tasks.filter { task in !task.done && !today.contains { $0.id == task.id } }
            var out = today.isEmpty ? "Nothing on today's list." : "Today: " + today.map { "\($0.title)\($0.done ? " (done)" : "")\($0.overdue ? " (overdue)" : "")" }.joined(separator: "; ")
            if !rest.isEmpty { out += "\nLater: " + rest.prefix(20).map { "\($0.title)\($0.due.map { " (due \(Stamp.relative($0)))" } ?? "")" }.joined(separator: "; ") }
            return out
        case "add_task":
            let title = text("title")
            guard !title.isEmpty else { return "A task needs a title." }
            let due = Stamp.dayDate(text("due"))
            store.addTask(title, due: due, priority: input["priority"] as? Bool ?? false)
            return "Added \u{201C}\(title)\u{201D}\(due.map { " for \(Stamp.relative($0))" } ?? " for today")."
        case "complete_task":
            guard let task = findTask(text("title")) else { return "No task matches \u{201C}\(text("title"))\u{201D}." }
            let done = input["done"] as? Bool ?? true
            store.setTask(task.id, done: done)
            return done ? "Ticked off \u{201C}\(task.title)\u{201D}." : "Unticked \u{201C}\(task.title)\u{201D}."
        case "delete_task":
            guard let task = findTask(text("title")) else { return "No task matches \u{201C}\(text("title"))\u{201D}." }
            store.deleteTask(task.id)
            return "Deleted \u{201C}\(task.title)\u{201D}."
        case "list_habits":
            let habits = store.habitCards
            return habits.isEmpty ? "No habits are scheduled today." : habits.map { "\($0.name): \($0.done ? "done" : "not yet"), streak \($0.streak)" }.joined(separator: "; ")
        case "tick_habit":
            let lower = text("name").lowercased()
            guard let habit = store.habits.first(where: { $0.name.lowercased() == lower }) ?? store.habits.first(where: { $0.name.lowercased().contains(lower) }) else {
                return "No habit called \u{201C}\(text("name"))\u{201D}."
            }
            let done = input["done"] as? Bool ?? true
            store.setHabit(habit.id, done: done)
            return done ? "Ticked \(habit.name) for today." : "Unticked \(habit.name) for today."
        case "check_in":
            var fields: [String: Any?] = [:]
            if let mood = num("mood") { fields["mood"] = Int(min(5, max(1, mood.rounded()))) }
            if let energy = num("energy") { fields["energy"] = Int(min(5, max(1, energy.rounded()))) }
            if let sleep = num("sleep_hours") { fields["sleepHours"] = min(16, max(0, sleep)) }
            if let water = num("water") { fields["water"] = Int(max(0, water.rounded())) }
            if let coffee = num("coffee") { fields["coffee"] = Int(max(0, coffee.rounded())) }
            if !text("note").isEmpty { fields["note"] = text("note") }
            if !text("gratitude").isEmpty { fields["gratitude"] = text("gratitude") }
            guard !fields.isEmpty else { return "Nothing to log." }
            store.setDay(fields)
            return "Logged: " + fields.keys.sorted().joined(separator: ", ") + "."
        case "read_journal":
            let date = Stamp.dayDate(text("date")) ?? Date()
            let log = store.day(date)
            guard !log.isEmpty else { return "Nothing logged for \(Stamp.relative(date))." }
            return log.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "; ")
        case "calendar_events":
            await PhoneCalendar.shared.refresh()
            guard PhoneCalendar.shared.allowed else { return "Calendar access is off for Life Dashboard on this iPhone." }
            let days = Int(min(14, max(1, num("days") ?? 1)))
            let events = PhoneCalendar.shared.upcoming(days: days)
            guard !events.isEmpty else { return "Nothing on the calendar." }
            return events.map { event in
                let start = Date(timeIntervalSince1970: event.start)
                return "\(event.title): \(event.allDay ? start.formatted(.dateTime.weekday().day().month()) + " all day" : start.formatted(date: .abbreviated, time: .shortened))\(event.location.isEmpty ? "" : " at \(event.location)")"
            }.joined(separator: "\n")
        case "add_calendar_event":
            await PhoneCalendar.shared.refresh()
            guard let start = Stamp.localDate(text("start")) else { return "I need a start date and time." }
            do {
                return try PhoneCalendar.shared.add(title: text("title"), start: start, end: Stamp.localDate(text("end")), location: text("location"))
            } catch {
                return error.localizedDescription
            }
        case "search_mail":
            do {
                let mail = try await GoogleCore.searchMail(text("query"), max: Int(min(15, max(1, num("max") ?? 8))))
                guard !mail.isEmpty else { return "No emails match." }
                return mail.map { "[\($0.id)] \($0.unread ? "(unread) " : "")\($0.from): \($0.subject) — \($0.snippet)" }.joined(separator: "\n")
            } catch {
                return error.localizedDescription
            }
        case "read_mail":
            do { return try await GoogleCore.readMail(text("id")) } catch { return error.localizedDescription }
        case "google_home":
            return await GoogleCore.home(text("command"))
        case "home_devices":
            let devices = store.homeDevices
            guard !devices.isEmpty else { return "The board is empty. Devices are added on the Mac, in full-screen Joey, Home." }
            return devices.map { "\($0.name) (\($0.room), \($0.kind))" }.joined(separator: "; ")
        case "weather":
            await PhoneWeather.shared.refresh()
            return PhoneWeather.shared.spoken
        case "remember":
            guard !text("key").isEmpty, !text("value").isEmpty else { return "Nothing to remember." }
            store.remember(text("key"), text("value"))
            return "Remembered."
        default:
            return "That tool isn't on the iPhone."
        }
    }
}

extension Stamp {
    /// "2026-12-19" as a local date.
    static func dayDate(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: String(text.prefix(10)))
    }

    /// "2026-12-19T15:00:00" (local time, or with a zone).
    static func localDate(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        if let zoned = date(text) { return zoned }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let found = formatter.date(from: text) { return found }
        }
        return nil
    }
}

// MARK: - The Live Activity (Lock Screen and Dynamic Island)

/// Shows Joey thinking and talking on the Lock Screen and in the Dynamic Island, while it's going.
/// Used for both Joeys: the one on this phone (PhoneBrain) and the Mac's (AssistantScreen).
@MainActor
final class JoeyLive: ObservableObject {
    static let shared = JoeyLive()

    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "joey.liveActivity") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "joey.liveActivity") }
    }

    /// Why the last one couldn't start, for Settings.
    @Published private(set) var problem: String?

    #if canImport(ActivityKit)
    private var activity: Activity<JoeyActivityAttributes>?
    #endif
    /// Bumped on every change, so a pending "end" from an earlier answer doesn't cut a newer one short.
    private var generation = 0

    func update(mode: String, line: String) {
        generation += 1
        WidgetSnapshot.update { $0.joey = mode }
        #if canImport(ActivityKit)
        guard Self.isOn else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            problem = "Live Activities are off for Life Dashboard. Turn them on in the iPhone's Settings, Life Dashboard, Live Activities."
            return
        }
        let state = JoeyActivityAttributes.ContentState(mode: mode, line: String(line.prefix(120)))
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
        if let activity, activity.activityState == .active {
            Task { await activity.update(content) }
        } else {
            do {
                activity = try Activity.request(attributes: JoeyActivityAttributes(started: Date()), content: content)
                problem = nil
            } catch {
                activity = nil
                problem = "The Live Activity couldn't start: \(error.localizedDescription)"
            }
        }
        #endif
    }

    /// Talking: stays up until the voice stops (or two minutes), then goes.
    func talk(_ line: String) {
        update(mode: "talking", line: line)
        let mine = generation
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            var waited = 0
            while Speaker.shared.isSpeaking && waited < 240 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                waited += 1
            }
            if mine == generation { end() }
        }
    }

    /// Ends shortly unless something new starts (for answers that aren't read aloud).
    func settle() {
        let mine = generation
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if mine == generation, !Speaker.shared.isSpeaking { end() }
        }
    }

    func end() {
        generation += 1
        WidgetSnapshot.update { $0.joey = "idle" }
        #if canImport(ActivityKit)
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
        #endif
    }

    /// At launch: ends any left over from before the app was closed.
    func cleanUp() {
        #if canImport(ActivityKit)
        for old in Activity<JoeyActivityAttributes>.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }

    /// Settings, Joey, "Try it": thinking for three seconds, talking for three, then gone.
    func tryIt() {
        update(mode: "thinking", line: "Trying the Live Activity")
        let mine = generation
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard mine == generation else { return }
            update(mode: "talking", line: "This is how Joey looks on the Lock Screen and in the Dynamic Island.")
            let next = generation
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if next == generation { end() }
        }
    }
}
