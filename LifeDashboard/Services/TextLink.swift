import SwiftUI
import Combine

/// Twilio's messaging API: send a text, and read the texts that have come in. Only plain
/// Foundation, so it can be tried on its own.
struct Twilio {
    var accountSID: String
    var authToken: String
    var session: URLSession = .shared
    var base = URL(string: "https://api.twilio.com/2010-04-01")!

    struct Message: Equatable {
        var sid: String
        var body: String
        var from: String
        var to: String
        var direction: String
        var sent: Date?
    }

    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    private var authorization: String {
        "Basic " + Data("\(accountSID):\(authToken)".utf8).base64EncodedString()
    }

    private var messagesURL: URL {
        base.appendingPathComponent("Accounts").appendingPathComponent(accountSID).appendingPathComponent("Messages.json")
    }

    static func formEncode(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = fields.map { name, value in
            (name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name) + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    /// Twilio's dates look like "Tue, 13 Oct 2026 07:56:10 +0000".
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.date(from: text)
    }

    /// Turns what a person types into a full international number. Numbers starting with
    /// a single 0 are taken as Australian.
    static func normalise(_ number: String) -> String {
        var digits = number.filter { $0.isNumber || $0 == "+" }
        if digits.hasPrefix("00") { digits = "+" + digits.dropFirst(2) }
        if digits.hasPrefix("0") && digits.count == 10 { digits = "+61" + digits.dropFirst() }
        if !digits.hasPrefix("+") && digits.count >= 10 { digits = "+" + digits }
        return digits
    }

    private func perform(_ request: URLRequest) async throws -> [String: Any] {
        var request = request
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            if status == 401 { throw Failure(message: "Twilio didn't accept the account ID and token.") }
            let said = json["message"] as? String ?? "error \(status)"
            throw Failure(message: "Twilio said: \(said)")
        }
        return json
    }

    /// Sends a text and returns its ID.
    @discardableResult
    func send(to: String, from: String, body: String) async throws -> String {
        var request = URLRequest(url: messagesURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Twilio.formEncode([("To", to), ("From", from), ("Body", body)])
        let json = try await perform(request)
        return json["sid"] as? String ?? ""
    }

    /// The newest texts sent from one number to another, newest first.
    func received(from: String, to: String, limit: Int = 20) async throws -> [Message] {
        var parts = URLComponents(url: messagesURL, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "From", value: from), URLQueryItem(name: "To", value: to),
                            URLQueryItem(name: "PageSize", value: String(limit))]
        // URLComponents leaves "+" alone, which a server reads as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let json = try await perform(URLRequest(url: parts.url!))
        let list = json["messages"] as? [[String: Any]] ?? []
        return list.map { item in
            Message(sid: item["sid"] as? String ?? "", body: item["body"] as? String ?? "", from: item["from"] as? String ?? "",
                    to: item["to"] as? String ?? "", direction: item["direction"] as? String ?? "",
                    sent: Twilio.date(item["date_sent"] as? String) ?? Twilio.date(item["date_created"] as? String))
        }
    }
}

/// Texting the user: updates sent to their phone through their Twilio number, and their texts
/// back taken as requests for Joey. There is no server; the Mac asks Twilio every few seconds
/// for new texts, so this works whenever the Mac is awake and online.
@MainActor
final class TextLink: ObservableObject {
    static let shared = TextLink()

    struct Entry: Identifiable {
        let id = UUID()
        var date: Date
        var outgoing: Bool
        var text: String
    }

    @Published private(set) var status = "Off"
    @Published private(set) var problem: String? = nil
    @Published private(set) var recent: [Entry] = []

    private var listener: Task<Void, Never>?
    private var scheduler: Task<Void, Never>?
    private var watchers = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    /// Requests that arrived while Joey was busy.
    private var waiting: [String] = []
    /// Whether the request Joey is working on came by text, so his reply goes back the same way.
    private var answeringText = false
    private var approvalByText = false
    private var lastMailCheck = Date.distantPast
    private var lastProblemSent = Date.distantPast

    private let defaults = UserDefaults.standard
    private var settings: TextSettings { AppStore.shared.data.settings.texts }

    private init() {
        AppStore.shared.$data
            .map { $0.settings.texts }
            .removeDuplicates()
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.restart() }
            }
            .store(in: &watchers)
        Secrets.shared.$stored
            .map { [$0[Secrets.Key.twilioSID.rawValue] ?? "", $0[Secrets.Key.twilioToken.rawValue] ?? ""] }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.restart() }
            }
            .store(in: &watchers)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in TextLink.shared.macGoingToSleep() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .focusBlockFinished, object: nil, queue: .main) { note in
            let minutes = note.userInfo?["minutes"] as? Int ?? 0
            let label = note.userInfo?["label"] as? String ?? ""
            Task { @MainActor in TextLink.shared.focusFinished(minutes: minutes, label: label) }
        })
    }

    // MARK: Setting up

    var account: Twilio? {
        guard let sid = Secrets.shared.get(.twilioSID), let token = Secrets.shared.get(.twilioToken) else { return nil }
        return Twilio(accountSID: sid, authToken: token)
    }

    var myNumber: String { Twilio.normalise(settings.myNumber) }
    var twilioNumber: String { Twilio.normalise(settings.twilioNumber) }

    /// Everything needed to text is in place.
    var isReady: Bool {
        account != nil && myNumber.count >= 9 && twilioNumber.count >= 9 && myNumber != twilioNumber
    }

    var whatIsMissing: String? {
        if account == nil { return "Paste the Twilio account SID and auth token." }
        if myNumber.count < 9 { return "Enter your mobile number." }
        if twilioNumber.count < 9 { return "Enter the Twilio number." }
        if myNumber == twilioNumber { return "Your mobile and the Twilio number must be different." }
        return nil
    }

    func start() {
        restart()
    }

    func restart() {
        listener?.cancel()
        scheduler?.cancel()
        listener = nil
        scheduler = nil
        guard settings.isOn else {
            status = "Off"
            return
        }
        if let missing = whatIsMissing {
            status = missing
            return
        }
        status = "Listening for your texts"
        problem = nil
        listener = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.checkForTexts()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        scheduler = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.sendDueUpdates()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    // MARK: Sending

    enum Kind {
        /// An answer to something the user texted. Always sent.
        case reply
        /// Joey asking for a yes or no. Always sent.
        case question
        /// Something the user didn't ask for just now: kept to the daily limit, and held back
        /// in quiet hours and while updates are paused.
        case update
    }

    private func today() -> String { Day.key(Date()) }

    private var unpromptedToday: Int {
        get { defaults.string(forKey: "texts.countDay") == today() ? defaults.integer(forKey: "texts.count") : 0 }
        set {
            defaults.set(today(), forKey: "texts.countDay")
            defaults.set(newValue, forKey: "texts.count")
        }
    }

    var isQuietNow: Bool {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let from = settings.quietFrom, until = settings.quietUntil
        if from == until { return false }
        return from < until ? (now >= from && now < until) : (now >= from || now < until)
    }

    /// Sends a text to the user. Returns whether it went.
    @discardableResult
    func send(_ text: String, kind: Kind) async -> Bool {
        guard settings.isOn, isReady, let account else { return false }
        if kind == .update {
            if settings.updatesPaused || isQuietNow { return false }
            if unpromptedToday >= max(1, settings.dailyLimit) { return false }
        }
        let body = TextLink.plain(text)
        guard !body.isEmpty else { return false }
        do {
            try await account.send(to: myNumber, from: twilioNumber, body: body)
            if kind == .update { unpromptedToday += 1 }
            note(outgoing: true, body)
            problem = nil
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    /// A test from Settings: sends straight away and says how it went.
    func sendTest() async -> String {
        guard isReady else { return whatIsMissing ?? "Texts aren't set up yet." }
        guard settings.isOn else { return "Switch texting on first." }
        let name = AppStore.shared.data.settings.name.trimmingCharacters(in: .whitespaces)
        let sent = await send("Hello\(name.isEmpty ? "" : " \(name)") from Life Dashboard. Text this number to talk to Joey; text HELP for what else you can say.", kind: .reply)
        return sent ? "Sent. It should arrive in a few seconds." : (problem ?? "It didn't send.")
    }

    /// Texts are plain: no markdown, a sensible length.
    static func plain(_ text: String) -> String {
        var out = text
        for mark in ["**", "__", "`", "### ", "## ", "# "] {
            out = out.replacingOccurrences(of: mark, with: "")
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.count > 1200 {
            out = String(out.prefix(1190)) + "… (more in the app)"
        }
        return out
    }

    private func note(outgoing: Bool, _ text: String) {
        recent.insert(Entry(date: Date(), outgoing: outgoing, text: text), at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
    }

    // MARK: Texts from the user

    private var seen: Set<String> {
        get { Set(defaults.stringArray(forKey: "texts.seen") ?? []) }
        set { defaults.set(Array(newValue.suffix(400)), forKey: "texts.seen") }
    }

    private func checkForTexts() async {
        guard let account else { return }
        let messages: [Twilio.Message]
        do {
            messages = try await account.received(from: myNumber, to: twilioNumber)
        } catch {
            if !Task.isCancelled {
                problem = error.localizedDescription
                status = "Can't reach Twilio"
            }
            return
        }
        status = "Listening for your texts"
        problem = nil
        var known = seen
        // The first time, everything already there is old news.
        if defaults.object(forKey: "texts.seen") == nil {
            seen = Set(messages.map(\.sid))
            return
        }
        let fresh = messages
            .filter { $0.direction == "inbound" && !known.contains($0.sid) }
            .sorted { ($0.sent ?? .distantPast) < ($1.sent ?? .distantPast) }
        for message in fresh {
            known.insert(message.sid)
            seen = known
            // A Mac that was asleep doesn't act on old instructions.
            if let sent = message.sent, Date().timeIntervalSince(sent) > 15 * 60 { continue }
            // Twilio's answer is only ever from the user's own number, as asked; check anyway.
            guard Twilio.normalise(message.from) == myNumber else { continue }
            await heard(message.body)
        }
    }

    private func heard(_ raw: String) async {
        // A TikTok shared to Joey's number (TikTok, Share, Messages) goes straight to Finds. It
        // only ever saves a find, so it doesn't need the code word; it's still only from your number.
        if let link = Finds.firstTikTokLink(in: raw) {
            let rest = raw.replacingOccurrences(of: link, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hint = rest.isEmpty || rest.lowercased().contains("tiktok") ? nil : rest
            if Finds.shared.catchFromText(link, note: hint) {
                note(outgoing: false, raw)
                await send("Saving that TikTok to Finds.", kind: .reply)
                return
            }
        }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = settings.codeWord.trimmingCharacters(in: .whitespacesAndNewlines)
        if !code.isEmpty {
            guard text.lowercased().hasPrefix(code.lowercased()) else {
                note(outgoing: false, "(ignored, no code word) " + text)
                return
            }
            text = String(text.dropFirst(code.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,:-").union(.whitespacesAndNewlines))
        }
        note(outgoing: false, text)
        let word = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        let joey = Assistant.shared

        if joey.approval != nil {
            if ["yes", "y", "ok", "okay", "allow", "go", "go ahead", "do it", "yep", "yeah"].contains(word) {
                joey.resolveApproval(true)
                return
            }
            if ["no", "n", "don't", "dont", "decline", "nope", "cancel"].contains(word) {
                joey.resolveApproval(false)
                return
            }
            await send("Joey is waiting for a yes or no first: \(joey.approval?.message ?? ""). Reply YES or NO.", kind: .reply)
            return
        }
        switch word {
        case "help", "?":
            await send("Text anything and Joey handles it, like typing in the app. Also: CANCEL stops Joey (not STOP, which tells Twilio to block this number). SUMMARY sends today's summary. UPDATES OFF or UPDATES ON pauses the updates. When Joey asks, reply YES or NO.", kind: .reply)
            return
        case "cancel", "halt", "stop joey":
            waiting.removeAll()
            if joey.isBusy {
                // A request that came by text answers "Stopped." by itself.
                let answersItself = answeringText
                joey.stop()
                if !answersItself { await send("Stopped.", kind: .reply) }
            } else {
                await send("Joey isn't doing anything just now.", kind: .reply)
            }
            return
        case "summary", "today":
            await send(TextLink.morningSummary(), kind: .reply)
            return
        case "updates off", "pause updates", "quiet":
            AppStore.shared.data.settings.texts.updatesPaused = true
            await send("Updates paused. Text UPDATES ON to have them back. You can still text Joey.", kind: .reply)
            return
        case "updates on", "resume updates":
            AppStore.shared.data.settings.texts.updatesPaused = false
            await send("Updates are back on.", kind: .reply)
            return
        default:
            break
        }
        if joey.isBusy || answeringText {
            if waiting.count < 5 { waiting.append(text) }
            await send("Got it. Joey is finishing something first.", kind: .reply)
            return
        }
        ask(text)
    }

    private func ask(_ text: String) {
        answeringText = true
        Assistant.shared.send(text, speak: false, byText: true)
    }

    // MARK: What Joey tells it

    /// Joey finished a request that came by text: his answer goes back.
    func joeyAnswered(_ reply: String) {
        answeringText = false
        approvalByText = false
        Task { @MainActor in
            await send(reply, kind: .reply)
            if !waiting.isEmpty, !Assistant.shared.isBusy {
                ask(waiting.removeFirst())
            }
        }
    }

    /// Joey wants a yes or no. By text when the request came that way, or when the user is
    /// away from the Mac and alerts are on.
    func joeyAsks(_ question: String, requestCameByText: Bool) {
        if requestCameByText {
            approvalByText = true
            Task { await send("Joey asks: \(question)\nReply YES to allow or NO to decline.", kind: .question) }
        } else if settings.alerts && TextLink.userIsAway {
            approvalByText = true
            Task { await send("Joey is waiting for your OK on the Mac: \(question)\nReply YES or NO here.", kind: .update) }
        }
    }

    // MARK: Updates

    /// Whether nobody has touched the keyboard, mouse or trackpad for a couple of minutes.
    static var userIsAway: Bool {
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) > 120
    }

    private func once(_ name: String, _ send: () async -> Bool) async {
        let key = "texts.done." + name
        guard defaults.string(forKey: key) != today() else { return }
        if await send() { defaults.set(today(), forKey: key) }
    }

    private func minutesNow() -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private func sendDueUpdates() async {
        let s = settings
        guard !s.updatesPaused else { return }
        let now = minutesNow()
        // Within three hours of the time set; a Mac that was off all morning doesn't send a
        // morning summary in the afternoon.
        if s.morning, now >= s.morningAt, now < s.morningAt + 180 {
            await once("morning") { await send(TextLink.morningSummary(), kind: .update) }
        }
        if s.reminders, now >= s.remindersAt, now < s.remindersAt + 180 {
            await once("evening") {
                guard let text = TextLink.eveningReminder() else { return true }
                return await send(text, kind: .update)
            }
        }
        if s.mail, Date().timeIntervalSince(lastMailCheck) > 10 * 60 {
            lastMailCheck = Date()
            await checkMail()
        }
    }

    private var mailSeen: Set<String> {
        get { Set(defaults.stringArray(forKey: "texts.mailSeen") ?? []) }
        set { defaults.set(Array(newValue.suffix(400)), forKey: "texts.mailSeen") }
    }

    private func checkMail() async {
        let gmail = GmailService.shared
        guard gmail.isConnected, !gmail.needsSignIn else { return }
        guard let found = try? await gmail.fetch(query: "is:unread is:important in:inbox newer_than:1d", limit: 10) else { return }
        var known = mailSeen
        if defaults.object(forKey: "texts.mailSeen") == nil {
            mailSeen = Set(found.map(\.id))
            return
        }
        let fresh = found.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return }
        let lines = fresh.prefix(3).map { message in
            let who = message.from.isEmpty ? message.fromAddress : message.from
            return "\(who): \(message.subject.isEmpty ? "(no subject)" : message.subject)"
        }
        var text = (fresh.count == 1 ? "New important email. " : "\(fresh.count) new important emails. ") + lines.joined(separator: "; ")
        if fresh.count > 3 { text += "; and \(fresh.count - 3) more" }
        text += ". Text back to have Joey read or summarise one."
        if await send(text, kind: .update) {
            for message in fresh { known.insert(message.id) }
            mailSeen = known
        }
    }

    func focusFinished(minutes: Int, label: String) {
        guard settings.alerts, TextLink.userIsAway else { return }
        let what = label.trimmingCharacters(in: .whitespaces)
        Task { await send("Focus block done: \(minutes) min\(what.isEmpty ? "" : " on \(what)"). Time for a break.", kind: .update) }
    }

    /// A print finishing or failing. Sent when "Mac alerts" is on and nobody is at the Mac.
    func printerNews(_ text: String) {
        guard settings.alerts, settings.isOn, isReady, TextLink.userIsAway else { return }
        Task { await send(text, kind: .update) }
    }

    func macGoingToSleep() {
        guard settings.alerts, settings.isOn, isReady, TextLink.userIsAway else { return }
        // The Mac gives a few seconds before it sleeps, enough for one text.
        Task { await send("Your Mac is going to sleep, so texts to Joey will wait until it wakes.", kind: .update) }
    }

    // MARK: What the texts say

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func morningSummary() -> String {
        let store = AppStore.shared
        let now = Date()
        var parts: [String] = []
        let name = store.data.settings.name.trimmingCharacters(in: .whitespaces)
        parts.append("Good morning\(name.isEmpty ? "" : ", \(name)").")
        if let weather = WeatherService.shared.snapshot {
            var line = "\(Int(weather.temperature.rounded()))° and \(WeatherCode.text(weather.code).lowercased())"
            if let day = weather.today {
                line += ", high \(Int(day.high.rounded()))°"
            }
            parts.append(line + ".")
        }
        let events = CalendarService.shared.upcoming(days: 1).filter { Day.isSameDay($0.start, now) || $0.isAllDay }
        if !events.isEmpty {
            let shown = events.prefix(4).map { $0.isAllDay ? $0.title : "\(clock($0.start)) \($0.title)" }
            parts.append("Calendar: " + shown.joined(separator: "; ") + (events.count > 4 ? "; +\(events.count - 4) more" : "") + ".")
        }
        let tasks = store.todayTasks.filter { !$0.isDone }
        if tasks.isEmpty {
            parts.append("Nothing on today's list.")
        } else {
            let shown = tasks.prefix(5).map { $0.isOverdue ? "\($0.title) (overdue)" : $0.title }
            parts.append("Today's list: " + shown.joined(separator: "; ") + (tasks.count > 5 ? "; +\(tasks.count - 5) more" : "") + ".")
        }
        let habits = store.habits(scheduledOn: now)
        if !habits.isEmpty {
            parts.append("\(habits.count) habit\(habits.count == 1 ? "" : "s") today: " + habits.map(\.name).joined(separator: ", ") + ".")
        }
        if GmailService.shared.isConnected, let unread = GmailService.shared.unreadCount, unread > 0 {
            parts.append("\(unread) unread email\(unread == 1 ? "" : "s").")
        }
        return parts.joined(separator: " ")
    }

    /// What's left of the day, or nothing if it's all done.
    static func eveningReminder() -> String? {
        let store = AppStore.shared
        let now = Date()
        var parts: [String] = []
        let habits = store.habits(scheduledOn: now).filter { !$0.isDone(on: now) }
        if !habits.isEmpty {
            parts.append("Habits still to do: " + habits.map(\.name).joined(separator: ", ") + ".")
        }
        let tasks = store.todayTasks.filter { !$0.isDone }
        if !tasks.isEmpty {
            let shown = tasks.prefix(5).map { $0.isOverdue ? "\($0.title) (overdue)" : $0.title }
            parts.append("Still on today's list: " + shown.joined(separator: "; ") + (tasks.count > 5 ? "; +\(tasks.count - 5) more" : "") + ".")
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ") + " Text DONE and what you finished to tick it off."
    }
}

extension Notification.Name {
    /// Posted by the focus timer when a focus block (not a break) runs to its end.
    static let focusBlockFinished = Notification.Name("LifeDashboard.focusBlockFinished")
}
