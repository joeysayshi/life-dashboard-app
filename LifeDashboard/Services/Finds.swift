import AppKit
import CryptoKit
import Foundation
import MapKit
import Security

/// The extra detail a find can carry: a recipe's ingredients and method, a place's address
/// and hours, and short tips from the video. Kept as JSON in Supabase (tiktok_finds.details).
struct FindDetails: Codable, Equatable {
    var ingredients: [String]?
    var method: [String]?
    var servings: String?
    var time: String?
    /// True when the caption or transcript gave the recipe; false when Joey completed it.
    var fromVideo: Bool?
    var address: String?
    var suburb: String?
    var hours: String?
    var kind: String?
    var tips: [String]?

    enum CodingKeys: String, CodingKey {
        case ingredients, method, servings, time, address, suburb, hours, kind, tips
        case fromVideo = "from_video"
    }

    var isEmpty: Bool {
        (ingredients ?? []).isEmpty && (method ?? []).isEmpty && address == nil && suburb == nil
            && hours == nil && kind == nil && (tips ?? []).isEmpty
    }

    /// As a plain JSON object, for Supabase.
    var jsonObject: Any {
        guard let raw = try? JSONEncoder().encode(self),
              let object = try? JSONSerialization.jsonObject(with: raw) else { return NSNull() }
        return object
    }

    static func from(_ object: Any?) -> FindDetails? {
        guard let object, !(object is NSNull), JSONSerialization.isValidJSONObject(object),
              let raw = try? JSONSerialization.data(withJSONObject: object),
              let details = try? JSONDecoder().decode(FindDetails.self, from: raw), !details.isEmpty else { return nil }
        return details
    }
}

/// One thing found in a TikTok: an app, a product, a place or a recipe, with a link to the
/// real thing. Saved by the Claude "save TikTok" skill from any chat, or by this Mac when a
/// TikTok link is shared from the iPhone through Flick.
struct TikTokFind: Identifiable, Codable, Equatable {
    enum Category: String, Codable, CaseIterable, Identifiable {
        case app, product, place, recipe, other
        var id: String { rawValue }

        var title: String {
            switch self {
            case .app: return "Apps"
            case .product: return "Products"
            case .place: return "Places"
            case .recipe: return "Recipes"
            case .other: return "Other"
            }
        }

        /// One of them, for a card's label.
        var single: String {
            switch self {
            case .app: return "App"
            case .product: return "Product"
            case .place: return "Place"
            case .recipe: return "Recipe"
            case .other: return "Find"
            }
        }

        var symbol: String {
            switch self {
            case .app: return "app.badge.fill"
            case .product: return "bag.fill"
            case .place: return "mappin.and.ellipse"
            case .recipe: return "fork.knife"
            case .other: return "sparkles"
            }
        }
    }

    var id: String
    var createdAt: Date
    var tiktokURL: String
    var name: String
    var category: Category
    var link: String?
    var summary: String?
    var creator: String?
    var note: String?
    var price: String?
    var source: String
    var done: Bool
    var details: FindDetails?

    enum CodingKeys: String, CodingKey {
        case id, name, category, link, summary, creator, note, price, source, done, details
        case createdAt = "created_at"
        case tiktokURL = "tiktok_url"
    }

    init(id: String = UUID().uuidString, createdAt: Date = Date(), tiktokURL: String, name: String,
         category: Category, link: String?, summary: String?, creator: String?, note: String?,
         price: String?, source: String, done: Bool = false, details: FindDetails? = nil) {
        self.id = id; self.createdAt = createdAt; self.tiktokURL = tiktokURL; self.name = name
        self.category = category; self.link = link; self.summary = summary; self.creator = creator
        self.note = note; self.price = price; self.source = source; self.done = done
        self.details = details
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        tiktokURL = try c.decode(String.self, forKey: .tiktokURL)
        name = try c.decode(String.self, forKey: .name)
        category = Category(rawValue: (try? c.decode(String.self, forKey: .category)) ?? "") ?? .other
        link = try c.decodeIfPresent(String.self, forKey: .link)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        creator = try c.decodeIfPresent(String.self, forKey: .creator)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        price = try c.decodeIfPresent(String.self, forKey: .price)
        source = (try? c.decode(String.self, forKey: .source)) ?? "claude"
        done = (try? c.decode(Bool.self, forKey: .done)) ?? false
        details = (try? c.decodeIfPresent(FindDetails.self, forKey: .details)) ?? nil
        // Supabase sends timestamps like 2026-11-16T05:43:57.024+00:00; the local cache uses seconds.
        if let text = try? c.decode(String.self, forKey: .createdAt) {
            createdAt = TikTokFind.parseDate(text) ?? Date()
        } else {
            createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(ISO8601DateFormatter().string(from: createdAt), forKey: .createdAt)
        try c.encode(tiktokURL, forKey: .tiktokURL)
        try c.encode(name, forKey: .name)
        try c.encode(category.rawValue, forKey: .category)
        try c.encodeIfPresent(link, forKey: .link)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(creator, forKey: .creator)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(price, forKey: .price)
        try c.encode(source, forKey: .source)
        try c.encode(done, forKey: .done)
        try c.encodeIfPresent(details, forKey: .details)
    }

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    var linkURL: URL? { link.flatMap(URL.init(string:)) }
    /// Stays the same when a find made on this Mac gets its Supabase id.
    var key: String { tiktokURL + "|" + name }
    var tiktokLink: URL? { URL(string: tiktokURL) }
}

/// TikTok finds, kept in a Supabase table that the Claude skill also writes to. Nothing goes
/// online until Joey turns it on (UserDefaults finds.on). This Mac proves who it is with its
/// own random key (Secrets.findsKey, never shown or sent anywhere); Supabase only stores a
/// fingerprint of it, which Joey links once by pasting it into Claude.
@MainActor
final class Finds: ObservableObject {
    static let shared = Finds()

    static let onKey = "finds.on"
    static let fromFlickKey = "finds.fromFlick"
    static let urlKey = "finds.supabaseURL"
    static let publishableKeyKey = "finds.publishableKey"
    /// Joey's life-dashboard Supabase project. The publishable key is meant to be public: on its
    /// own it can't read or change anything, because the finds_* functions also need this Mac's key.
    static let defaultURL = "https://lncakveiajvhtvgweiaq.supabase.co"
    static let defaultPublishableKey = "sb_publishable_Li8lRPzxqrAE4gWgIcWZ8w_mwhdK0lo"

    @Published private(set) var items: [TikTokFind] = []
    /// Finds looked up on this Mac that haven't reached Supabase yet.
    @Published private(set) var pending: [TikTokFind] = []
    /// TikTok links being looked up right now.
    @Published private(set) var lookingUp: [String] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var problem: String?
    @Published private(set) var lastRefresh: Date?

    private let cacheURL: URL
    private let pendingURL: URL

    private init() {
        cacheURL = AppStore.shared.folderURL.appendingPathComponent("finds-cache.json")
        pendingURL = AppStore.shared.folderURL.appendingPathComponent("finds-pending.json")
        items = Self.load(cacheURL)
        pending = Self.load(pendingURL)
    }

    // MARK: Settings

    var isOn: Bool { UserDefaults.standard.bool(forKey: Self.onKey) }
    var catchesFlick: Bool { UserDefaults.standard.object(forKey: Self.fromFlickKey) as? Bool ?? true }

    var supabaseURL: URL? {
        var text = (UserDefaults.standard.string(forKey: Self.urlKey) ?? "").trimmingCharacters(in: .whitespaces)
        if text.isEmpty { text = Self.defaultURL }
        guard let url = URL(string: text), url.scheme == "https" else { return nil }
        return url
    }

    var publishableKey: String? {
        let text = (UserDefaults.standard.string(forKey: Self.publishableKeyKey) ?? "").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? Self.defaultPublishableKey : text
    }

    var isConfigured: Bool { supabaseURL != nil && publishableKey != nil }

    /// This Mac's own key, made the first time it's needed.
    private var macKey: String {
        if let key = Secrets.shared.get(.findsKey) { return key }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let key = Data(bytes).base64EncodedString()
        Secrets.shared.set(.findsKey, key)
        return key
    }

    /// What Joey pastes into Claude to link this Mac: a fingerprint of the key, not the key.
    var connectionCode: String {
        SHA256.hash(data: Data(macKey.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var all: [TikTokFind] {
        (pending + items).sorted { $0.createdAt > $1.createdAt }
    }

    var homeDetail: String {
        let open = all.filter { !$0.done }.count
        return open == 0 ? "Saved from TikTok" : "\(open) to try"
    }

    // MARK: Supabase

    func refresh() async {
        guard isOn, isConfigured, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            await uploadPending()
            let raw = try await call("finds_list", [:])
            let decoded = try JSONDecoder().decode([TikTokFind].self, from: raw)
            items = decoded
            Self.save(items, to: cacheURL)
            lastRefresh = Date()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    func setDone(_ find: TikTokFind, _ done: Bool) {
        if let index = pending.firstIndex(where: { $0.id == find.id }) {
            pending[index].done = done
            Self.save(pending, to: pendingURL)
            return
        }
        guard let index = items.firstIndex(where: { $0.id == find.id }) else { return }
        items[index].done = done
        Self.save(items, to: cacheURL)
        Task {
            do { _ = try await call("finds_set_done", ["p_id": find.id, "p_done": done]) } catch { problem = error.localizedDescription }
        }
    }

    func remove(_ find: TikTokFind) {
        if pending.contains(where: { $0.id == find.id }) {
            pending.removeAll { $0.id == find.id }
            Self.save(pending, to: pendingURL)
            return
        }
        items.removeAll { $0.id == find.id }
        Self.save(items, to: cacheURL)
        Task {
            do { _ = try await call("finds_delete", ["p_id": find.id]) } catch { problem = error.localizedDescription }
        }
    }

    private func uploadPending() async {
        for find in pending {
            do {
                _ = try await call("finds_add", [
                    "p_tiktok_url": find.tiktokURL, "p_name": find.name, "p_category": find.category.rawValue,
                    "p_link": find.link ?? NSNull(), "p_summary": find.summary ?? NSNull(),
                    "p_creator": find.creator ?? NSNull(), "p_note": find.note ?? NSNull(),
                    "p_price": find.price ?? NSNull(), "p_source": find.source,
                    "p_details": find.details?.jsonObject ?? NSNull()
                ])
                pending.removeAll { $0.id == find.id }
                Self.save(pending, to: pendingURL)
            } catch {
                problem = error.localizedDescription
                return
            }
        }
    }

    /// Calls one of the finds_* functions in Supabase with this Mac's key.
    private func call(_ function: String, _ params: [String: Any]) async throws -> Data {
        guard let base = supabaseURL, let apiKey = publishableKey else {
            throw ClaudeAPI.APIError(message: "Finds isn't connected to Supabase yet.")
        }
        var body = params
        body["p_key"] = macKey
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/\(function)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "apikey")
        // Older anon keys are JWTs and also go in Authorization; new publishable keys don't.
        if apiKey.hasPrefix("eyJ") { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (raw, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
            let message = json?["message"] as? String ?? "status \(status)"
            if message.contains("not linked") {
                throw ClaudeAPI.APIError(message: "This Mac isn't linked yet. Paste its connection code into Claude (see Connect below).")
            }
            throw ClaudeAPI.APIError(message: "Supabase said: \(message)")
        }
        return raw
    }

    // MARK: Links shared from the iPhone

    static func isTikTok(_ text: String) -> Bool {
        guard let host = URL(string: text)?.host?.lowercased() else { return false }
        return host == "tiktok.com" || host.hasSuffix(".tiktok.com")
    }

    /// The first TikTok link in a message, if there is one.
    static func firstTikTokLink(in text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap { $0.url?.absoluteString }.first { isTikTok($0) }
    }

    /// Called by TextLink when a text from Joey's phone has a TikTok link in it.
    func catchFromText(_ link: String, note: String?) -> Bool {
        guard isOn, Self.isTikTok(link) else { return false }
        Task { await lookUp(link, note: note, source: "text") }
        return true
    }

    /// Called by Flick when a TikTok link arrives. Returns false when Finds isn't taking links.
    func catchFromFlick(_ link: String, note: String?) -> Bool {
        guard isOn, catchesFlick, Self.isTikTok(link) else { return false }
        Task { await lookUp(link, note: note, source: "iphone") }
        return true
    }

    /// Reads the TikTok's caption, asks Joey's AI (with web search) what it shows and where to
    /// find it, then saves it.
    func lookUp(_ link: String, note: String?, source: String) async {
        guard !lookingUp.contains(link) else { return }
        lookingUp.append(link)
        defer { lookingUp.removeAll { $0 == link } }
        do {
            let info = await Self.tiktokInfo(link)
            let found = try await Self.identify(link: link, info: info, note: note)
            for thing in found {
                let find = TikTokFind(tiktokURL: link, name: thing.name, category: thing.category, link: thing.link,
                                      summary: thing.summary, creator: info.author, note: note, price: thing.price,
                                      source: source, details: thing.details)
                pending.insert(find, at: 0)
            }
            Self.save(pending, to: pendingURL)
            Haptic.done()
            await refresh()
        } catch {
            problem = "Couldn't look up that TikTok: \(error.localizedDescription)"
        }
    }

    private struct TikTokInfo {
        var caption: String?
        var author: String?
        var transcript: String?
    }

    private static let browserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// Opens the TikTok's page (short vt. and vm. links redirect to it) and reads the caption, the
    /// creator and TikTok's own auto transcript of what's said, since things are often only named
    /// out loud. No sign-in; it's what any browser sees.
    private static func tiktokInfo(_ link: String) async -> TikTokInfo {
        guard let url = URL(string: link) else { return TikTokInfo() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(browserAgent, forHTTPHeaderField: "user-agent")
        request.setValue("en-AU,en;q=0.9", forHTTPHeaderField: "accept-language")
        guard let page = try? await URLSession.shared.data(for: request) else { return TikTokInfo() }
        let html = String(decoding: page.0, as: UTF8.self)
        let marker = "id=\"__UNIVERSAL_DATA_FOR_REHYDRATION__\""
        guard let tag = html.range(of: marker),
              let open = html.range(of: ">", range: tag.upperBound..<html.endIndex),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let json = (try? JSONSerialization.jsonObject(with: Data(html[open.upperBound..<close.lowerBound].utf8))) as? [String: Any],
              let scope = json["__DEFAULT_SCOPE__"] as? [String: Any],
              let detail = scope["webapp.video-detail"] as? [String: Any],
              let itemInfo = detail["itemInfo"] as? [String: Any],
              let item = itemInfo["itemStruct"] as? [String: Any] else { return TikTokInfo() }

        var info = TikTokInfo()
        info.caption = item["desc"] as? String
        info.author = (item["author"] as? [String: Any])?["uniqueId"] as? String

        // The auto transcript: prefer English, else the first one.
        let subtitles = ((item["video"] as? [String: Any])?["subtitleInfos"] as? [[String: Any]]) ?? []
        let pick = subtitles.first { ($0["LanguageCodeName"] as? String ?? "").hasPrefix("eng") } ?? subtitles.first
        if let address = pick?["Url"] as? String, let subtitleURL = URL(string: address) {
            var vtt = URLRequest(url: subtitleURL)
            vtt.timeoutInterval = 20
            vtt.setValue(browserAgent, forHTTPHeaderField: "user-agent")
            vtt.setValue("https://www.tiktok.com/", forHTTPHeaderField: "referer")
            if let result = try? await URLSession.shared.data(for: vtt) {
                let words = String(decoding: result.0, as: UTF8.self)
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0 != "WEBVTT" && !$0.contains("-->") && Int($0) == nil }
                    .joined(separator: " ")
                if !words.isEmpty { info.transcript = String(words.prefix(5000)) }
            }
        }
        return info
    }

    private struct Identified {
        var name: String
        var category: TikTokFind.Category
        var link: String?
        var summary: String?
        var price: String?
        var details: FindDetails? = nil
    }

    /// Asks Joey (with web search) what the video shows, one find per thing, up to five.
    private static func identify(link: String, info: TikTokInfo, note: String?) async throws -> [Identified] {
        let system = """
        You work out what a TikTok video shows and find each real thing online. Things are usually \
        apps or AI tools, products to buy, places or food spots, or recipes and how-tos. A video can \
        show several (a "3 apps you need" video is three finds); list each one, up to five, and only \
        things the video actually recommends. The transcript is automatic speech recognition, so names \
        may be misheard ("a cubby pad" might be an app called Cubby Pad); use web search to get the \
        real name. Find the best link for each: the official site or App Store page for an app, the \
        product page (and an Australian price if one is easy to find) for a product, the venue's site \
        or a Google Maps search link for a place, the recipe page for a recipe. Joey is in Sydney, \
        Australia. Also give "details" for each find. For a recipe: "ingredients" (every one, with \
        amounts, like "200 g spaghetti"), "method" (the steps in order, one short instruction each), \
        "servings", "time" (total, like "25 min") and "from_video" (true when the caption or transcript \
        gave the recipe; false when you completed it from the creator's own recipe page or a close \
        standard recipe). Always give a complete, cookable recipe. For a place: "address" (full street \
        address), "suburb", "hours" (short, if you find them), "kind" (like "Ramen restaurant") and \
        "tips" (what to order or know, from the video). For an app or product: "tips" (up to 3 short \
        points from the video). Use null for anything unknown. Answer with only a JSON object: \
        {"finds": [{"name": short name, "category": "app"|"product"|"place"|"recipe"|"other", \
        "link": url or null, "summary": one plain sentence, "price": text or null, "details": {...}}]}. \
        If you can't tell what it is, give one find named after the caption with category "other".
        """
        var prompt = "TikTok: \(link)\nCaption: \(info.caption ?? "(couldn't read it)")\nCreator: \(info.author ?? "unknown")"
        prompt += "\nTranscript: \(info.transcript ?? "(none)")"
        if let note, !note.isEmpty { prompt += "\nJoey's hint: \(note)" }
        let response = try await ClaudeAPI.send(
            model: "claude-sonnet-5-5", system: system,
            messages: [["role": "user", "content": prompt]],
            tools: [["type": "web_search_20250305", "name": "web_search", "max_uses": 6]],
            maxTokens: 6000)
        let content = response["content"] as? [[String: Any]] ?? []
        let text = ClaudeAPI.text(in: content)
        let fallback = [Identified(name: info.caption.map { String($0.prefix(80)) } ?? "TikTok find", category: .other,
                                   link: nil, summary: nil, price: nil)]
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              let json = (try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8))) as? [String: Any],
              let list = json["finds"] as? [[String: Any]] else { return fallback }
        let found = list.prefix(5).compactMap { entry -> Identified? in
            guard let name = entry["name"] as? String, !name.isEmpty else { return nil }
            return Identified(name: name,
                              category: TikTokFind.Category(rawValue: entry["category"] as? String ?? "") ?? .other,
                              link: entry["link"] as? String, summary: entry["summary"] as? String,
                              price: entry["price"] as? String, details: FindDetails.from(entry["details"]))
        }
        return found.isEmpty ? fallback : found
    }

    // MARK: Files

    private static func load(_ url: URL) -> [TikTokFind] {
        guard let raw = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TikTokFind].self, from: raw)) ?? []
    }

    private static func save(_ finds: [TikTokFind], to url: URL) {
        guard let raw = try? JSONEncoder().encode(finds) else { return }
        try? raw.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}


/// Puts places on the map: finds the venue with Apple Maps search (only the place's name and
/// address are sent, never where Joey is) and remembers it while the app runs.
@MainActor
final class PlaceLocator: ObservableObject {
    static let shared = PlaceLocator()

    @Published private(set) var items: [String: MKMapItem] = [:]
    @Published private(set) var missing: Set<String> = []
    private var busy: Set<String> = []

    private init() {}

    func locate(_ find: TikTokFind) async {
        let key = find.key
        guard find.category == .place, items[key] == nil, !missing.contains(key), !busy.contains(key) else { return }
        busy.insert(key)
        defer { busy.remove(key) }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = [find.name, find.details?.address ?? find.details?.suburb]
            .compactMap { $0 }.joined(separator: ", ")
        // Lean towards Sydney without saying where Joey is.
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: -33.8688, longitude: 151.2093),
                                            latitudinalMeters: 120_000, longitudinalMeters: 120_000)
        if let item = try? await MKLocalSearch(request: request).start().mapItems.first {
            items[key] = item
        } else {
            missing.insert(key)
        }
    }

    func coordinate(for find: TikTokFind) -> CLLocationCoordinate2D? {
        items[find.key]?.placemark.coordinate
    }

    /// Straight-line distance from home (worked out on this Mac), like "12.4 km from home".
    func distanceFromHome(_ find: TikTokFind) -> String? {
        guard let place = coordinate(for: find), let home = FindMyStore.shared.home else { return nil }
        let metres = CLLocation(latitude: home.latitude, longitude: home.longitude)
            .distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude))
        if metres < 1000 { return "\(Int(metres.rounded())) m from home" }
        return String(format: "%.1f km from home", metres / 1000)
    }

    func directions(to find: TikTokFind) {
        if let item = items[find.key] {
            item.name = find.name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
        } else {
            var parts = URLComponents(string: "https://maps.apple.com/")!
            parts.queryItems = [URLQueryItem(name: "daddr", value: Self.query(for: find))]
            if let url = parts.url { NSWorkspace.shared.open(url) }
        }
    }

    func openInGoogleMaps(_ find: TikTokFind) {
        var parts = URLComponents(string: "https://www.google.com/maps/search/")!
        parts.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: Self.query(for: find))]
        if let url = parts.url { NSWorkspace.shared.open(url) }
    }

    static func query(for find: TikTokFind) -> String {
        [find.name, find.details?.address ?? find.details?.suburb].compactMap { $0 }.joined(separator: ", ")
    }
}
