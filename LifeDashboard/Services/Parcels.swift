import SwiftUI
import WebKit
import UserNotifications

// Parcels (like the Parcel app): every delivery in one list with where it's up to. Add a
// tracking number (or pick one Life Dashboard found in your shipping emails), it works out the
// carrier, opens the carrier's own tracking page in the background like a browser would, and Joey's
// AI reads the status, the expected day and every step from it. Checks every two hours while the
// Mac is on, and tells you when something moves. Off until you say yes on the Parcels screen.

enum ParcelCarrier: String, Codable, CaseIterable, Identifiable {
    case auspost, startrack, aramex, couriersplease, tge, hunter, borderexpress, allied, sendle, amazon, dhl, dhlecommerce, fedex, ups, tnt
    case cainiao, yunexpress, fourpx, jtexpress, chinapost, japanpost, nzpost, usps, royalmail, evri, dpd, canadapost, intlpost, other
    var id: String { rawValue }

    var name: String { CarrierGuess.carrier(rawValue).name }

    func url(_ number: String) -> URL? {
        let n = number.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? number
        let text: String
        switch self {
        case .auspost: text = "https://auspost.com.au/mypost/track/details/\(n)"
        case .startrack: text = "https://startrack.com.au/track/details/\(n)"
        case .aramex: text = "https://www.aramex.com.au/tools/track?l=\(n)"
        case .couriersplease: text = "https://www.couriersplease.com.au/tools-track/no/\(n)"
        case .tge: text = "https://www.mytoll.com/?externalSearchQuery=\(n)"
        case .dhl: text = "https://www.dhl.com/au-en/home/tracking/tracking-express.html?submit=1&tracking-id=\(n)"
        case .fedex: text = "https://www.fedex.com/fedextrack/?trknbr=\(n)"
        case .ups: text = "https://www.ups.com/track?loc=en_AU&tracknum=\(n)"
        case .tnt: text = "https://www.tnt.com/express/en_au/site/shipping-tools/tracking.html?searchType=con&cons=\(n)"
        case .sendle: text = "https://track.sendle.com/tracking?ref=\(n)"
        case .usps: text = "https://tools.usps.com/go/TrackConfirmAction?tLabels=\(n)"
        case .royalmail: text = "https://www.royalmail.com/track-your-item#/tracking-results/\(n)"
        case .canadapost: text = "https://www.canadapost-postescanada.ca/track-reperage/en#/search?searchFor=\(n)"
        case .amazon: text = "https://track.amazon.com/tracking/\(n)"
        case .cainiao: text = "https://global.cainiao.com/newDetail.htm?mailNoList=\(n)"
        case .nzpost: text = "https://www.nzpost.co.nz/tools/tracking/item/\(n)"
        case .evri: text = "https://www.evri.com/track/parcel/\(n)"
        case .dpd: text = "https://track.dpd.co.uk/parcels/\(n)"
        case .hunter, .borderexpress, .allied, .dhlecommerce, .yunexpress, .fourpx, .jtexpress, .chinapost, .japanpost, .intlpost, .other:
            text = "https://t.17track.net/en#nums=\(n)"
        }
        return URL(string: text)
    }

    /// The carrier a tracking number most likely belongs to.
    static func guess(_ raw: String) -> ParcelCarrier {
        ParcelCarrier(rawValue: CarrierGuess.best(raw).id) ?? .other
    }

    /// Every carrier the number could belong to, most likely first.
    static func candidates(_ raw: String) -> [ParcelCarrier] {
        CarrierGuess.candidates(raw).compactMap { ParcelCarrier(rawValue: $0.id) }
    }
}

enum ParcelStatus: String, Codable, CaseIterable {
    case unknown, ordered, transit, out, ready, delivered, problem

    var title: String {
        switch self {
        case .unknown: return "Waiting for news"
        case .ordered: return "Label made"
        case .transit: return "On its way"
        case .out: return "Out for delivery"
        case .ready: return "Ready to collect"
        case .delivered: return "Delivered"
        case .problem: return "Needs attention"
        }
    }

    var symbol: String {
        switch self {
        case .unknown: return "questionmark.circle"
        case .ordered: return "tag"
        case .transit: return "shippingbox"
        case .out: return "box.truck"
        case .ready: return "building.2"
        case .delivered: return "checkmark.seal.fill"
        case .problem: return "exclamationmark.triangle.fill"
        }
    }

    /// How far along, 0 to 1, for the progress bar.
    var progress: Double {
        switch self {
        case .unknown: return 0.05
        case .ordered: return 0.2
        case .transit: return 0.5
        case .out, .ready: return 0.85
        case .delivered: return 1
        case .problem: return 0.5
        }
    }
}

struct ParcelEvent: Codable, Hashable, Identifiable {
    var when: String
    var text: String
    var place: String?
    var id: String { when + text }
}

struct Parcel: Codable, Identifiable, Equatable {
    var id = UUID()
    var number: String
    var carrier: ParcelCarrier
    var title: String
    var added = Date()
    var status: ParcelStatus = .unknown
    var statusText: String?
    var expected: String?
    var events: [ParcelEvent] = []
    var checked: Date?
    var problem: String?
    var archived = false
    var deliveredAt: Date?
}

/// A tracking number found in a shipping email.
struct ParcelSuggestion: Identifiable, Hashable {
    var number: String
    var carrier: ParcelCarrier
    var title: String
    var id: String { number }
}

@MainActor
final class Parcels: ObservableObject {
    static let shared = Parcels()

    @Published private(set) var parcels: [Parcel] = []
    @Published private(set) var checking = Set<UUID>()
    @Published private(set) var suggestions: [ParcelSuggestion] = []
    @Published private(set) var scanningMail = false

    /// Checking online (the carriers' sites and Joey's AI) only after you say yes.
    @Published var online = UserDefaults.standard.bool(forKey: "parcels.online") {
        didSet {
            UserDefaults.standard.set(online, forKey: "parcels.online")
            if online && !oldValue { Task { await refreshAll() } }
        }
    }
    @Published var notify = UserDefaults.standard.object(forKey: "parcels.notify") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notify, forKey: "parcels.notify") }
    }
    private var dismissedRaw: String {
        get { UserDefaults.standard.string(forKey: "parcels.dismissed") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "parcels.dismissed") }
    }

    private var timer: Timer?
    private var url: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("parcels.json")
    }

    var active: [Parcel] { parcels.filter { !$0.archived } }
    var archived: [Parcel] { parcels.filter(\.archived) }
    var arrivingToday: Int { active.filter { $0.status == .out }.count }

    private init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([Parcel].self, from: data) {
            parcels = saved
        }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { Task { await Parcels.shared.refreshAll() } }
        }
        archiveOld()
        // Catch up after the Mac was off or asleep.
        if online, active.contains(where: { $0.status != .delivered && Date().timeIntervalSince($0.checked ?? .distantPast) > 2 * 3600 }) {
            Task { try? await Task.sleep(nanoseconds: 20_000_000_000); await refreshAll() }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(parcels) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: Adding and tidying

    @discardableResult
    func add(_ number: String, title: String, carrier: ParcelCarrier? = nil) -> Parcel? {
        let clean = CarrierGuess.clean(number)
        guard clean.count >= 6 else { return nil }
        if let existing = parcels.first(where: { $0.number.caseInsensitiveCompare(clean) == .orderedSame }) { return existing }
        let parcel = Parcel(number: clean, carrier: carrier ?? ParcelCarrier.guess(clean),
                            title: title.trimmingCharacters(in: .whitespaces).isEmpty ? Parcels.defaultTitle(carrier ?? ParcelCarrier.guess(clean)) : title)
        parcels.insert(parcel, at: 0)
        suggestions.removeAll { $0.number == clean }
        save()
        if online { Task { await refresh(parcel.id) } }
        return parcel
    }

    /// Like the Parcel app: the day it was added and the carrier.
    static func defaultTitle(_ carrier: ParcelCarrier) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU")
        formatter.dateFormat = "d MMM"
        return "\(formatter.string(from: Date())), \(carrier.name)"
    }

    func update(_ id: UUID, _ change: (inout Parcel) -> Void) {
        guard let index = parcels.firstIndex(where: { $0.id == id }) else { return }
        change(&parcels[index])
        save()
    }

    func remove(_ id: UUID) {
        parcels.removeAll { $0.id == id }
        save()
    }

    /// Delivered more than three days ago: moved to Delivered.
    private func archiveOld() {
        var changed = false
        for index in parcels.indices where !parcels[index].archived && parcels[index].status == .delivered {
            if let when = parcels[index].deliveredAt, Date().timeIntervalSince(when) > 3 * 86_400 {
                parcels[index].archived = true
                changed = true
            }
        }
        if changed { save() }
    }

    // MARK: Checking

    func refreshAll() async {
        guard online else { return }
        archiveOld()
        for parcel in active where parcel.status != .delivered {
            await refresh(parcel.id)
        }
    }

    struct Reading: Decodable {
        var status: String?
        var statusText: String?
        var expected: String?
        var events: [ParcelEvent]?
        var found: Bool?
    }

    func refresh(_ id: UUID) async {
        guard online, let parcel = parcels.first(where: { $0.id == id }), !checking.contains(id),
              let page = parcel.carrier.url(parcel.number) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        do {
            let text = try await PageReader.text(of: page, waitingFor: parcel.number)
            var reading: Reading? = nil
            if ClaudeAPI.hasKey {
                reading = try? await readWithAI(text, parcel: parcel)
            }
            if reading == nil { reading = Parcels.readPlain(text, number: parcel.number) }
            guard let reading else {
                throw ClaudeAPI.APIError(message: "Couldn't read \(parcel.carrier.name)'s page. Use Open on \(parcel.carrier.name) to see it.")
            }
            let old = parcel.status
            update(id) { p in
                p.checked = Date()
                if reading.found == false {
                    p.problem = "\(parcel.carrier.name) doesn't show this number yet. It can take a day after the label's made."
                    return
                }
                p.problem = nil
                p.status = ParcelStatus(rawValue: reading.status ?? "") ?? p.status
                p.statusText = reading.statusText
                p.expected = reading.expected
                if let events = reading.events, !events.isEmpty { p.events = events }
                if p.status == .delivered && p.deliveredAt == nil { p.deliveredAt = Date() }
            }
            if let fresh = parcels.first(where: { $0.id == id }), fresh.status != old, old != .unknown || fresh.status == .out || fresh.status == .delivered {
                announce(fresh)
            }
        } catch {
            update(id) { p in
                p.checked = Date()
                p.problem = error.localizedDescription
            }
        }
    }

    private func readWithAI(_ text: String, parcel: Parcel) async throws -> Reading {
        let instruction = """
        This is the text of \(parcel.carrier.name)'s tracking page for \(parcel.number). Read where the parcel is up to.
        JSON only: {"found": true, "status": "ordered|transit|out|ready|delivered|problem|unknown", "statusText": "one short line", \
        "expected": "expected delivery, short, or null", "events": [{"when": "as written", "text": "what happened", "place": "where or null"}]}
        Newest event first, at most 15. If the page says it can't find the number or shows no tracking, set found false.

        Page:
        \(text.prefix(14000))
        """
        let response = try await ClaudeAPI.send(model: "claude-haiku-5-5", system: "You read parcel tracking pages and answer in JSON only.",
                                                 messages: [["role": "user", "content": instruction]], tools: [], maxTokens: 1200)
        let answer = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
              let data = String(answer[start...end]).data(using: .utf8) else {
            throw ClaudeAPI.APIError(message: "Couldn't read the tracking page.")
        }
        return try JSONDecoder().decode(Reading.self, from: data)
    }

    /// Reads the status straight from the page's words, for when Joey's AI isn't set up or doesn't answer.
    nonisolated static func readPlain(_ text: String, number: String) -> Reading? {
        let lower = text.lowercased()
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lower.contains("couldn't find") || lower.contains("could not find") || lower.contains("not found") || lower.contains("no results") {
            return Reading(status: nil, statusText: nil, expected: nil, events: nil, found: false)
        }
        guard lower.contains(number.lowercased()) else { return nil }
        let status: ParcelStatus
        if lower.contains("has been delivered") || lower.contains("delivered to") || lower.range(of: #"\bdelivered\b"#, options: .regularExpression) != nil
            && !lower.contains("not delivered") && !lower.contains("delivered by") && !lower.contains("will be delivered") && !lower.contains("expected") {
            status = .delivered
        } else if lower.contains("awaiting collection") || lower.contains("ready for collection") || lower.contains("ready to collect") {
            status = .ready
        } else if lower.contains("onboard for delivery") || lower.contains("out for delivery") || lower.contains("with driver") {
            status = .out
        } else if lower.contains("on its way") || lower.contains("in transit") || lower.contains("processed") || lower.contains("received by") || lower.contains("in transit") {
            status = .transit
        } else if lower.contains("shipping information") || lower.contains("label") {
            status = .ordered
        } else if lower.contains("delayed") || lower.contains("unable to deliver") || lower.contains("attempted delivery") {
            status = .problem
        } else {
            status = .unknown
        }
        var expected: String?
        if let line = lines.first(where: { $0.lowercased().hasPrefix("expected ") || $0.lowercased().contains("expected to arrive") }) {
            expected = line.replacingOccurrences(of: "This parcel is on time. ", with: "")
                .replacingOccurrences(of: "Expected to arrive ", with: "")
                .replacingOccurrences(of: "Expected ", with: "")
        }
        // Steps: a line that names a scan, followed by a "PLACE • time" line.
        var events: [ParcelEvent] = []
        for (index, line) in lines.enumerated() where index + 1 < lines.count && lines[index + 1].contains("•") {
            let parts = lines[index + 1].components(separatedBy: "•").map { $0.trimmingCharacters(in: .whitespaces) }
            let when = parts.last?.trimmingCharacters(in: CharacterSet.decimalDigits.union(.whitespaces)) ?? ""
            events.append(ParcelEvent(when: when, text: line, place: parts.count > 1 ? parts.first : nil))
            if events.count == 15 { break }
        }
        return Reading(status: status.rawValue, statusText: events.first?.text ?? status.title, expected: expected, events: events, found: true)
    }

    private func announce(_ parcel: Parcel) {
        guard notify else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(parcel.title): \(parcel.status.title)"
            content.body = parcel.statusText ?? parcel.carrier.name
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "parcel-\(parcel.id)-\(parcel.status.rawValue)", content: content, trigger: nil))
        }
    }

    // MARK: Shipping emails

    /// Looks through the last three weeks of Gmail for tracking numbers (read on this Mac, nothing sent anywhere).
    func scanMail() async {
        guard GmailService.shared.status != .notConnected else { return }
        scanningMail = true
        defer { scanningMail = false }
        let query = "newer_than:21d (tracking OR shipped OR dispatched OR \"on its way\" OR \"out for delivery\" OR consignment OR parcel)"
        guard let messages = try? await GmailService.shared.fetch(query: query, limit: 20) else { return }
        let dismissed = Set(dismissedRaw.split(separator: ",").map(String.init))
        let known = Set(parcels.map { $0.number.uppercased() })
        var found: [ParcelSuggestion] = []
        for message in messages.prefix(15) {
            let body = (try? await GmailService.shared.body(of: message.id)) ?? message.snippet
            for number in Parcels.numbers(in: message.subject + "\n" + body)
            where !known.contains(number) && !dismissed.contains(number) && !found.contains(where: { $0.number == number }) {
                let shop = message.from.components(separatedBy: "<").first?.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"")))
                found.append(ParcelSuggestion(number: number, carrier: ParcelCarrier.guess(number),
                                              title: (shop?.isEmpty == false ? shop! : message.subject)))
            }
        }
        suggestions = Array(found.prefix(8))
    }

    func dismiss(_ suggestion: ParcelSuggestion) {
        suggestions.removeAll { $0.number == suggestion.number }
        dismissedRaw = (dismissedRaw.split(separator: ",").map(String.init) + [suggestion.number]).suffix(200).joined(separator: ",")
    }

    /// Tracking-number-looking strings near words like "tracking".
    nonisolated static func numbers(in text: String) -> [String] {
        var out: [String] = []
        let pattern = #"(?i)(?:tracking|consignment|article|parcel|shipment|track)[^A-Z0-9]{0,40}?(?:number|no\.?|id|#|:)?[^A-Z0-9]{0,12}([A-Z0-9]{8,30})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let candidate = text[range].uppercased()
            // Real tracking numbers mix digits in; plain words don't count.
            guard candidate.rangeOfCharacter(from: .decimalDigits) != nil,
                  candidate.filter(\.isNumber).count >= 5 else { continue }
            if !out.contains(candidate) { out.append(candidate) }
        }
        return out
    }

    // MARK: The iPhone

    func dto() -> ParcelsDTO {
        ParcelsDTO(online: online, parcels: parcels.map { p in
            ParcelDTO(id: p.id.uuidString, number: p.number, carrier: p.carrier.name, title: p.title, status: p.status.rawValue,
                      statusTitle: p.status.title, statusText: p.statusText, expected: p.expected,
                      events: p.events.map { ParcelEventDTO(when: $0.when, text: $0.text, place: $0.place) },
                      checked: p.checked?.timeIntervalSince1970, problem: p.problem, archived: p.archived,
                      link: p.carrier.url(p.number)?.absoluteString)
        })
    }

    func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "parcels.get":
            break
        case "parcels.add":
            let picked = params["carrier"]?.string.flatMap(ParcelCarrier.init(rawValue:))
            guard add(params["number"]?.string ?? "", title: params["title"]?.string ?? "", carrier: picked) != nil else {
                throw LinkError("That doesn't look like a tracking number.")
            }
        case "parcels.remove":
            if let id = params["id"]?.string.flatMap(UUID.init(uuidString:)) { remove(id) }
        case "parcels.rename":
            if let id = params["id"]?.string.flatMap(UUID.init(uuidString:)), let title = params["title"]?.string,
               !title.trimmingCharacters(in: .whitespaces).isEmpty {
                update(id) { $0.title = title.trimmingCharacters(in: .whitespaces) }
            }
        case "parcels.archive":
            if let id = params["id"]?.string.flatMap(UUID.init(uuidString:)) { update(id) { $0.archived.toggle() } }
        case "parcels.online":
            online = params["on"]?.bool ?? online
        case "parcels.refresh":
            if let id = params["id"]?.string.flatMap(UUID.init(uuidString:)) { await refresh(id) } else { await refreshAll() }
        default:
            throw LinkError("The Mac doesn't know that Parcels step. Update Life Dashboard on the Mac.")
        }
        return try JSONValue.from(dto())
    }
}

/// Opens a page in an invisible browser, lets its scripts run, and hands back the text a person would see.
@MainActor
final class PageReader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var window: NSWindow?
    private var continuation: CheckedContinuation<String, Error>?
    private var waitingFor = ""
    private var polling = false
    private static var current: [PageReader] = []

    static func text(of url: URL, waitingFor: String) async throws -> String {
        let reader = PageReader()
        reader.waitingFor = waitingFor.lowercased()
        current.append(reader)
        defer { current.removeAll { $0 === reader } }
        return try await reader.load(url)
    }

    private func load(_ url: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .default()
            let frame = CGRect(x: 0, y: 0, width: 1280, height: 1600)
            let view = WKWebView(frame: frame, configuration: configuration)
            view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
            view.navigationDelegate = self
            // Pages in a window that's never shown get paused by WebKit, so give it a real one far off screen.
            let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 1280, height: 1600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.contentView = view
            window.orderBack(nil)
            self.window = window
            webView = view
            view.load(URLRequest(url: url, timeoutInterval: 40))
            Task { @MainActor in await self.poll() }
        }
    }

    /// Looks at the page every second for up to 50 seconds: done once the tracking number shows and the text stops changing.
    private func poll() async {
        guard !polling else { return }
        polling = true
        var last = ""
        var steady = 0
        for _ in 0..<50 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard continuation != nil, let view = webView else { return }
            let text = (try? await view.evaluateJavaScript("document.body ? document.body.innerText : ''")) as? String ?? ""
            let lower = text.lowercased()
            let ready = lower.contains(waitingFor) || lower.contains("couldn't find") || lower.contains("not found")
            steady = (text == last && !text.isEmpty) ? steady + 1 : 0
            last = text
            if ready && steady >= 2 { break }
        }
        if last.isEmpty {
            finish(.failure(NSError(domain: "Parcels", code: 2, userInfo: [NSLocalizedDescriptionKey: "The carrier's page didn't load. Check the internet, or open it on the carrier's site."])))
        } else {
            finish(.success(last))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.failSoon(message) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.failSoon(message) }
    }

    /// Redirects and cancelled sub-loads report failures too; only give up if nothing ever showed.
    private func failSoon(_ message: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard continuation != nil, let view = webView else { return }
            let text = (try? await view.evaluateJavaScript("document.body ? document.body.innerText : ''")) as? String ?? ""
            if text.isEmpty {
                finish(.failure(NSError(domain: "Parcels", code: 3, userInfo: [NSLocalizedDescriptionKey: message])))
            }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        window?.contentView = nil
        window?.close()
        window = nil
        webView = nil
        continuation.resume(with: result)
    }
}
