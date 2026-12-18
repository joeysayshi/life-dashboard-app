import Foundation

// What the iPhone and the Mac send each other for the newer screens (Deck, Printer,
// Shortcuts, Sound, Tap In). This file is the same in both apps: change both together.

struct DeckKeyDTO: Codable, Equatable, Identifiable {
    var id: String
    var slot: Int
    var title: String
    var symbol: String
    var color: Int
}

struct DeckPageDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var keys: [DeckKeyDTO]
}

struct DeckDTO: Codable, Equatable {
    var pages: [DeckPageDTO]
    var message: String
}

struct SpoolDTO: Codable, Equatable, Identifiable {
    var id: Int
    var label: String
    var material: String
    /// RRGGBB or RRGGBBAA, as the printer reports it.
    var color: String
    var remain: Int?
}

struct PrinterDTO: Codable, Equatable {
    var setUp: Bool
    var online: Bool
    var name: String
    var state: String
    var busy: Bool
    var paused: Bool
    var job: String?
    var stage: String?
    var percent: Int
    var remainingMinutes: Int?
    var layer: Int
    var totalLayers: Int
    var nozzle: Double?
    var nozzleTarget: Double?
    var bed: Double?
    var bedTarget: Double?
    var chamber: Double?
    var light: Bool?
    var waiting: Int
    var plateNeedsClearing: Bool
    var spools: [SpoolDTO]
}

struct ShortcutsDTO: Codable, Equatable {
    var names: [String]
    var pinned: [String]
    var running: String?
    var lastResult: String?
}

struct SoundDeviceDTO: Codable, Equatable, Identifiable {
    var id: Int
    var name: String
    var kind: String
    var symbol: String
    var current: Bool
}

struct SoundDTO: Codable, Equatable {
    var outputs: [SoundDeviceDTO]
    var volume: Double
    var muted: Bool
    var hasVolume: Bool
    var playing: [String]
}

struct TapInDTO: Codable, Equatable {
    var state: String
    var detail: String
    var away: Bool
}

/// How the iPhone reaches the Mac when it's away from home (the relay). Sent only over the sealed link.
struct RelayInfoDTO: Codable, Equatable {
    var url: String
    var mailbox: String
}

/// Find My, Indoors: the rooms drawn on the Mac, and which one the phone seems to be in.
struct HomeRoomDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var color: Int
    /// How many signal readings it has learned for this room.
    var samples: Int
}

struct HomeFloorDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var rooms: [HomeRoomDTO]
}

struct HomePlanDTO: Codable, Equatable {
    var floors: [HomeFloorDTO]
    var roomID: String?
    var confidence: Double?
    /// "Kitchen, downstairs"
    var line: String?
}

/// Flick: originals between the iPhone and the Mac over the sealed link (never the relay).
struct FlickStartDTO: Codable, Equatable {
    var id: String
    /// Bytes per piece the sender should send.
    var chunk: Int
}

struct FlickOfferDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// "photo", "video", "link" or "file"
    var kind: String
    var size: Int
    var link: String?
    var sha256: String?
}

struct FlickInboxDTO: Codable, Equatable {
    var offers: [FlickOfferDTO]
    var macName: String
    /// Where arrivals go on the Mac: "Downloads", "Clipboard"...
    var receiving: String
}

struct FlickChunkDTO: Codable, Equatable {
    var data: String
    var last: Bool
}

/// What the iPhone keeps so it can wake the Mac from sleep later (Wake-on-LAN).
struct PowerInfoDTO: Codable, Equatable {
    /// Hardware addresses of the Mac's network connections in use, "aa:bb:cc:dd:ee:ff".
    var macs: [String]
    /// macOS "Wake for network access" (nil if it couldn't be read).
    var wakeOnNetwork: Bool?
}

/// Wingman: reply ideas and how a chat's going, made on the Mac with Joey's AI.
struct WingmanLineDTO: Codable, Equatable {
    var tone: String
    var text: String
    var why: String?
}

struct WingmanReadDTO: Codable, Equatable {
    /// Where the chat is at (empty for openers and bios).
    var read: String
    /// How interested the other person seems, 1 to 10.
    var interest: Int?
    var tip: String?
    var lines: [WingmanLineDTO]
}

/// Parcels: deliveries the Mac keeps track of (Services/Parcels.swift on the Mac).
struct ParcelEventDTO: Codable, Equatable, Hashable {
    var when: String
    var text: String
    var place: String?
}

struct ParcelDTO: Codable, Equatable, Identifiable {
    var id: String
    var number: String
    var carrier: String
    var title: String
    /// unknown, ordered, transit, out, ready, delivered or problem.
    var status: String
    var statusTitle: String
    var statusText: String?
    var expected: String?
    var events: [ParcelEventDTO]
    /// When the Mac last looked, seconds since 1970.
    var checked: Double?
    var problem: String?
    var archived: Bool
    /// The carrier's own tracking page.
    var link: String?
}

struct ParcelsDTO: Codable, Equatable {
    /// Whether the Mac is allowed to check the carriers' sites.
    var online: Bool
    var parcels: [ParcelDTO]
}

/// Weather: the full forecast, worked out on the Mac (Services/WeatherDetail.swift on the Mac).
struct ForecastHourDTO: Codable, Equatable, Hashable {
    /// Seconds since 1970.
    var time: Double
    var temp: Double
    var code: Int
    var isDay: Bool
    var rainChance: Int?
}

struct ForecastDayDTO: Codable, Equatable, Hashable {
    var time: Double
    var code: Int
    var high: Double
    var low: Double
    var rainChance: Int?
    var rain: Double?
    var uv: Double?
    var wind: Double?
    var sunrise: Double?
    var sunset: Double?
    var feelsHigh: Double?
}

struct ForecastDTO: Codable, Equatable {
    var place: String
    var places: [String]
    var fahrenheit: Bool
    var temp: Double
    var feelsLike: Double
    var code: Int
    var isDay: Bool
    var summary: String
    var humidity: Int?
    var wind: Double?
    var windDirection: Double?
    var gusts: Double?
    var pressure: Double?
    var uv: Double?
    var visibility: Double?
    var dewPoint: Double?
    var cloud: Int?
    var rainSoon: String?
    var airQuality: Int?
    var airText: String?
    var hours: [ForecastHourDTO]
    var days: [ForecastDayDTO]
    var yesterdayHigh: Double?
    var yesterdayFeelsHigh: Double?
    var fetched: Double
}


/// Works out which delivery service a tracking number belongs to, best guess first.
/// Shared by the Mac (Parcels) and the iPhone (Parcels screen) so both show the same answer while you type.
enum CarrierGuess {
    struct Carrier: Hashable, Identifiable {
        var id: String
        var name: String
        /// Two letters for the badge.
        var mark: String
        /// 0xRRGGBB brand-ish colour for the badge.
        var color: UInt32
    }

    static let all: [Carrier] = [
        Carrier(id: "auspost", name: "Australia Post", mark: "AP", color: 0xDC1928),
        Carrier(id: "startrack", name: "StarTrack", mark: "ST", color: 0x1E1E1E),
        Carrier(id: "aramex", name: "Aramex", mark: "AX", color: 0xE31E24),
        Carrier(id: "couriersplease", name: "CouriersPlease", mark: "CP", color: 0xE4007C),
        Carrier(id: "tge", name: "Team Global Express", mark: "TG", color: 0x00A3E0),
        Carrier(id: "hunter", name: "Hunter Express", mark: "HE", color: 0x00843D),
        Carrier(id: "borderexpress", name: "Border Express", mark: "BE", color: 0x003C71),
        Carrier(id: "allied", name: "Allied Express", mark: "AE", color: 0x0057B8),
        Carrier(id: "sendle", name: "Sendle", mark: "SE", color: 0x2BB673),
        Carrier(id: "amazon", name: "Amazon", mark: "AM", color: 0xFF9900),
        Carrier(id: "dhl", name: "DHL Express", mark: "DH", color: 0xD40511),
        Carrier(id: "dhlecommerce", name: "DHL eCommerce", mark: "DE", color: 0xD40511),
        Carrier(id: "fedex", name: "FedEx", mark: "FX", color: 0x4D148C),
        Carrier(id: "ups", name: "UPS", mark: "UP", color: 0x351C15),
        Carrier(id: "tnt", name: "TNT", mark: "TN", color: 0xFF6600),
        Carrier(id: "cainiao", name: "Cainiao (AliExpress)", mark: "CN", color: 0xFF6A00),
        Carrier(id: "yunexpress", name: "YunExpress", mark: "YE", color: 0x0B5FA5),
        Carrier(id: "fourpx", name: "4PX", mark: "4P", color: 0x00468C),
        Carrier(id: "jtexpress", name: "J&T Express", mark: "JT", color: 0xE60012),
        Carrier(id: "chinapost", name: "China Post", mark: "CP", color: 0x007A3D),
        Carrier(id: "japanpost", name: "Japan Post", mark: "JP", color: 0xCC0000),
        Carrier(id: "nzpost", name: "NZ Post", mark: "NZ", color: 0xE4002B),
        Carrier(id: "usps", name: "USPS", mark: "US", color: 0x333366),
        Carrier(id: "royalmail", name: "Royal Mail", mark: "RM", color: 0xDA202A),
        Carrier(id: "evri", name: "Evri", mark: "EV", color: 0x007BC4),
        Carrier(id: "dpd", name: "DPD", mark: "DP", color: 0xDC0032),
        Carrier(id: "canadapost", name: "Canada Post", mark: "CA", color: 0xEE1C25),
        Carrier(id: "intlpost", name: "International post", mark: "IP", color: 0x5B6677),
        Carrier(id: "other", name: "Any carrier (17TRACK)", mark: "17", color: 0x2A78D6),
    ]

    static func carrier(_ id: String) -> Carrier { all.first { $0.id == id } ?? all.last! }

    /// Patterns, strongest first. Each number can match several; the list comes back best first.
    private static let rules: [(String, String)] = [
        ("1Z[0-9A-Z]{16}", "ups"),
        ("TBA[0-9]{12}", "amazon"),
        ("[A-Z]{2}[0-9]{9}AU", "auspost"),
        ("[0-9]{2}[A-Z0-9]{3}[0-9]{7,8}", "auspost"),
        ("[0-9]{2}[A-Z0-9]{3}[0-9]{18,20}", "auspost"),
        ("[0-9]{22,23}", "auspost"),
        ("[A-Z]{2}[0-9]{9}CN", "chinapost"),
        ("LP[0-9]{14,16}", "cainiao"),
        ("(CNAU|CNUS|CNGB|AE)[0-9]{9,16}", "cainiao"),
        ("YT[0-9]{16}", "yunexpress"),
        ("4PX[0-9A-Z]{10,}", "fourpx"),
        ("JT[0-9]{13}", "jtexpress"),
        ("GM[0-9]{16,18}", "dhlecommerce"),
        ("JD[0-9]{16,18}", "dhl"),
        ("[A-Z]{2}[0-9]{9}JP", "japanpost"),
        ("[A-Z]{2}[0-9]{9}NZ", "nzpost"),
        ("[A-Z]{2}[0-9]{9}GB", "royalmail"),
        ("[A-Z]{2}[0-9]{9}CA", "canadapost"),
        ("[A-Z]{2}[0-9]{9}US", "usps"),
        ("(94|93|92|95)[0-9]{20}", "usps"),
        ("H[0-9A-Z]{15}", "evri"),
        ("CP[A-Z0-9]{8,}", "couriersplease"),
        ("[A-Z]{3}[0-9]{8}", "startrack"),
        ("[A-Z]{3}[0-9]{11}", "startrack"),
        ("[A-Z]{2}[0-9]{10}", "aramex"),
        ("[A-Z]{3}[0-9]{9}", "aramex"),
        ("[0-9]{12}", "aramex"),
        ("[A-Z]{2}[0-9]{9}[A-Z]{2}", "intlpost"),
        ("S[A-Z0-9]{5,8}", "sendle"),
        ("[0-9]{10}", "dhl"),
        ("[0-9]{12}", "fedex"),
        ("[0-9]{15}", "fedex"),
        ("[0-9]{20}", "fedex"),
        ("[0-9]{14}", "dpd"),
        ("[0-9]{9}", "tnt"),
        ("[0-9]{16}", "canadapost"),
        ("[0-9]{8,11}", "hunter"),
        ("[A-Z0-9]{8,12}", "tge"),
    ]

    static func clean(_ raw: String) -> String {
        raw.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Carriers this number could belong to, most likely first (empty while it's too short).
    static func candidates(_ raw: String) -> [Carrier] {
        let n = clean(raw)
        guard n.count >= 6 else { return [] }
        var ids: [String] = []
        for (pattern, id) in rules where !ids.contains(id) {
            if n.range(of: "^" + pattern + "$", options: .regularExpression) != nil { ids.append(id) }
        }
        // 12 digits is FedEx more often than Aramex outside Australia, but here Aramex (Fastway) labels are common: keep both.
        return ids.map(carrier)
    }

    /// The single best guess ("other" when nothing fits).
    static func best(_ raw: String) -> Carrier { candidates(raw).first ?? carrier("other") }

    /// Where the international post number came from, e.g. "from Germany" for ...DE.
    static func origin(_ raw: String) -> String? {
        let n = clean(raw)
        guard n.range(of: "^[A-Z]{2}[0-9]{9}[A-Z]{2}$", options: .regularExpression) != nil else { return nil }
        let code = String(n.suffix(2))
        return Locale.current.localizedString(forRegionCode: code).map { "Sent from \($0)" }
    }
}

/// Lazy Weather style: is a day colder, warmer or about the same as the day before?
enum TempCompare {
    enum Way { case warmer, colder, same }

    static func way(_ day: Double, than before: Double, threshold: Double) -> Way {
        let change = day - before
        if change >= threshold { return .warmer }
        if change <= -threshold { return .colder }
        return .same
    }

    /// "Warmer than yesterday", "Colder than today"…
    static func headline(_ way: Way, than: String) -> String {
        switch way {
        case .warmer: return "Warmer than \(than)"
        case .colder: return "Colder than \(than)"
        case .same: return "About the same as \(than)"
        }
    }

    /// The little nudge underneath.
    static func nudge(_ way: Way, high: Double, rain: Int?, uv: Double?, fahrenheit: Bool) -> String {
        let c = fahrenheit ? (high - 32) * 5 / 9 : high
        var bits: [String] = []
        if let rain, rain >= 50 { bits.append("take an umbrella") }
        if c < 14 { bits.append("wear a warm jacket") } else if c < 19 { bits.append("bring a jumper") } else if c >= 30 { bits.append("stay cool") }
        if let uv, uv >= 6 { bits.append("sunscreen") }
        switch way {
        case .warmer where bits.isEmpty: return "Dress a bit lighter."
        case .colder where bits.isEmpty: return "Add a layer."
        case .same where bits.isEmpty: return "Dress like yesterday."
        default:
            let text = bits.joined(separator: ", ")
            return text.prefix(1).uppercased() + text.dropFirst() + "."
        }
    }
}

// MARK: - From anywhere (PhoneAnywhere.swift on the Mac)

struct AnywhereDTO: Codable, Equatable {
    var hosts: [String]
    var tailscale: String?
    var relay: Bool
    var awayScreen: Bool
}

struct HomeBoardDTO: Codable, Equatable {
    var connected: Bool
    var devices: [HomeDeviceDTO]
}

struct HomeDeviceDTO: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var room: String
    var kind: String
    var reply: String?
    var level: Double?
    var busy: Bool
}

// MARK: - Joey's state (for the iPhone's Mac status widget)

struct JoeyStateDTO: Codable, Equatable {
    /// HeyJoeyStatus.state: "ready", "listening", "thinking", "speaking", "off" or "away".
    var state: String
}

// MARK: - Past chats with Joey (the iPhone's Joey tab, as a grid of conversations)

struct ChatSummaryDTO: Codable, Equatable, Identifiable {
    /// "current" for the conversation going now, otherwise the saved chat's id.
    var id: String
    var date: Double
    var title: String
    /// The start of Joey's first answer.
    var preview: String
}

struct ChatsDTO: Codable, Equatable {
    var chats: [ChatSummaryDTO]
}

// MARK: - Joey's timers (the iPhone's Timers card and Usual timer widget)

struct TimerDTO: Codable, Equatable, Identifiable {
    var id: String
    /// "Pasta timer", or "Timer" for a plain one.
    var title: String
    /// When it rings (seconds since 1970), moving along while paused.
    var ends: Double
    var left: Double
    var length: Double
    var paused: Bool
}

struct SavedTimerDTO: Codable, Equatable, Identifiable {
    /// The saved timer's plain name ("pasta").
    var id: String
    var name: String
    var seconds: Double
}

struct TimersDTO: Codable, Equatable {
    /// False when "Joey can set timers" is off on the Mac.
    var on: Bool
    var running: [TimerDTO]
    /// Saved timers (empty unless "Remember named timers" is on), most used first.
    var saved: [SavedTimerDTO]
    /// The saved timer usually started around now, if any.
    var usual: String?
}

// MARK: - Goodnight (the moon on the iPhone's Mac screen, same answer as the web page)

struct GoodnightDTO: Codable, Equatable {
    var on: Bool
    var show: Bool = false
    var hint: String = ""
    var note: String? = nil
}
