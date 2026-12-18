import Foundation
import Network
import IOKit.pwr_mgt

/// Hey Joey's state for the Stream Deck key, and keeping the Mac awake so he can always hear you.
///
/// Status: a tiny read-only HTTP answer on 127.0.0.1:47831 (this Mac only, nothing from the network)
/// at GET /heyjoey, e.g. {"state":"listening"}; POST /heyjoey/press is the key's press (Stream Deck's page only). States: off, away, ready, listening, thinking, speaking.
/// The Goodnight key (30 Nov) uses GET /goodnight and POST /goodnight/press the same way
/// ({"state":"ready","did":false}; TapIn/StreamDeckGoodnight.swift), which can only start the lock.
/// The Leave key (30 Nov) uses GET /leave, POST /leave/press (lock now) and POST /leave/hold ("Leave in…")
/// the same way ({"state":"waiting","left":299,"did":false}; TapIn/StreamDeckLeave.swift), which can only lock.
/// The Away light (30 Nov) is GET /away only ({"state":"away","for":754,"seen":0}; TapIn/StreamDeckAway.swift):
/// read-only, no press route, and a web page gets {"state":"off"} so it can't tell whether you're home.
/// The greeting key (5 Dec) uses GET /greeting and POST /greeting/press ({"state":"ready","left":1500,"did":false};
/// TapIn/StreamDeckGreeting.swift): it only replays or stops Joey's spoken greeting, and a web page gets "off".
/// Since 5 Dec (sixth) it also answers "seen" (how many photos from while you were out the greeting
/// mentioned, still to check) and POST /greeting/hold opens Visitor history on "Not checked".
/// Since 5 Dec (seventh) GET /heyjoey also answers "check" for the Hey Joey key's orange dot: how many
/// camera photos still have no "Me" or "Not me" after you tap in (TapIn/StreamDeckHeyJoeyDot.swift).
/// A number only, and a web page gets 0.
/// The Usual timer key (13 Dec) uses GET /timer, POST /timer/press and POST /timer/hold
/// ({"state":"ready","title":"Pasta\n12m","did":false}; Services/JoeyTimerStreamDeck.swift): it only starts
/// or hides a saved timer, and a web page gets "off" with no name.
/// It carries no words, no data and accepts no commands; the key's press still goes through
/// lifedashboard://heyjoey.
///
/// Awake: while Hey Joey is on (and the switch "Keep the Mac awake for Hey Joey" is on, the default),
/// a "prevent idle system sleep" assertion stops the Mac itself sleeping. The display still turns
/// off as usual, and "Hey Joey" lights it again. A Mac that's shut down, or asleep because you chose
/// Sleep, can't hear anything until it's woken.
@MainActor
final class HeyJoeyStatus {
    static let shared = HeyJoeyStatus()
    static let port: UInt16 = 47831

    private var listener: NWListener?
    private var awake: IOPMAssertionID = 0
    private var timer: Timer?

    static var keepAwake: Bool {
        get { UserDefaults.standard.object(forKey: "heyjoey.keepAwake") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "heyjoey.keepAwake"); shared.refreshAwake() }
    }

    func start() {
        startListener()
        refreshAwake()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated { HeyJoeyStatus.shared.refreshAwake() }
        }
    }

    var state: String {
        let hey = HeyJoey.shared
        if TapIn.shared.state == .away { return "away" }
        if VoiceOutput.shared.isSpeaking { return "speaking" }
        if Assistant.shared.isBusy { return "thinking" }
        if hey.listeningNow || hey.waitingForWords { return "listening" }
        return hey.isOn ? "ready" : "off"
    }

    // MARK: Awake

    func refreshAwake() {
        let want = HeyJoey.shared.isOn && HeyJoeyStatus.keepAwake
        if want, awake == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Hey Joey is listening" as CFString, &id) == kIOReturnSuccess {
                awake = id
            }
        } else if !want, awake != 0 {
            IOPMAssertionRelease(awake)
            awake = 0
        }
    }

    // MARK: Status for the key

    private func startListener() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: HeyJoeyStatus.port) else { return }
        // 28 Nov: a fixed port given as requiredLocalEndpoint never listened; bind the port, loopback only.
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port) else { return }
        self.listener = listener
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated { HeyJoeyStatus.shared.answer(connection) }
        }
        listener.stateUpdateHandler = { state in
            if case .failed = state {
                MainActor.assumeIsolated {
                    HeyJoeyStatus.shared.listener = nil
                    // Try again shortly (the port may still be held by the last copy of the app).
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MainActor.assumeIsolated { HeyJoeyStatus.shared.startListener() } }
                }
            }
        }
        listener.start(queue: .main)
    }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 2048) { data, _, _, _ in
            MainActor.assumeIsolated {
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                // Only from this Mac.
                if case .hostPort(let host, _) = connection.endpoint, "\(host)" != "127.0.0.1", "\(host)" != "::1" {
                    connection.cancel(); return
                }
                // The key's press (Stream Deck ignores lifedashboard:// links). A web page can't send it:
                // browsers add their site as Origin, and only Stream Deck's own page (no origin, null or file) is accepted.
                let origin = request.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("origin:") }?
                    .dropFirst(7).trimmingCharacters(in: .whitespaces).lowercased()
                let fromStreamDeck = origin == nil || origin == "null" || origin!.hasPrefix("file://")
                if request.hasPrefix("POST /heyjoey/press"), fromStreamDeck {
                    HeyJoey.shared.button()
                }
                // The Goodnight key (TapIn/StreamDeckGoodnight.swift): same guard, and it can only start the lock.
                if request.hasPrefix("GET /goodnight") || request.hasPrefix("POST /goodnight/press") {
                    var did = false
                    if request.hasPrefix("POST /goodnight/press"), fromStreamDeck {
                        did = StreamDeckGoodnight.press()
                    }
                    HeyJoeyStatus.send(connection, ok: true, body: "{\"state\":\"\(StreamDeckGoodnight.state)\",\"did\":\(did)}")
                    return
                }
                // The Leave key (TapIn/StreamDeckLeave.swift): same guard; a press locks now, a hold starts or
                // stops "Leave in…". It can only lock, never unlock, and does nothing while Away.
                if request.hasPrefix("GET /leave") || request.hasPrefix("POST /leave/press") || request.hasPrefix("POST /leave/hold") {
                    var did = false
                    if request.hasPrefix("POST /leave/press"), fromStreamDeck {
                        did = StreamDeckLeave.press()
                    } else if request.hasPrefix("POST /leave/hold"), fromStreamDeck {
                        did = StreamDeckLeave.hold()
                    }
                    HeyJoeyStatus.send(connection, ok: true, body: "{\"state\":\"\(StreamDeckLeave.state)\",\"left\":\(StreamDeckLeave.secondsLeft),\"did\":\(did)}")
                    return
                }
                // The greeting key (TapIn/StreamDeckGreeting.swift): same guard; a press says Joey's greeting
                // once more (or stops it). Never the words, and a web page just sees "off".
                if request.hasPrefix("GET /greeting") || request.hasPrefix("POST /greeting/press") || request.hasPrefix("POST /greeting/hold") {
                    guard fromStreamDeck else {
                        HeyJoeyStatus.send(connection, ok: true, body: "{\"state\":\"off\",\"left\":0,\"did\":false}")
                        return
                    }
                    var did = false
                    if request.hasPrefix("POST /greeting/press") {
                        did = StreamDeckGreeting.press()
                    } else if request.hasPrefix("POST /greeting/hold") {
                        // A long press: Visitor history on "Not checked" (only at home, never over the lock).
                        did = StreamDeckGreeting.hold()
                    }
                    HeyJoeyStatus.send(connection, ok: true, body: StreamDeckGreeting.answer(did: did))
                    return
                }
                // The Usual timer key (Services/JoeyTimerStreamDeck.swift): same guard; a press starts the saved
                // timer usually started around now, a hold is "Not today". A web page just sees "off", never a name.
                if request.hasPrefix("GET /timer") || request.hasPrefix("POST /timer/press") || request.hasPrefix("POST /timer/hold") {
                    guard fromStreamDeck else {
                        HeyJoeyStatus.send(connection, ok: true, body: "{\"state\":\"off\",\"title\":\"\",\"did\":false}")
                        return
                    }
                    var did = false
                    if request.hasPrefix("POST /timer/press") {
                        did = JoeyTimerStreamDeck.press()
                    } else if request.hasPrefix("POST /timer/hold") {
                        did = JoeyTimerStreamDeck.hold()
                    }
                    HeyJoeyStatus.send(connection, ok: true, body: JoeyTimerStreamDeck.answer(did: did))
                    return
                }
                // The Away light (TapIn/StreamDeckAway.swift): read-only, nothing to press. Only Stream Deck's
                // own page (no origin, null or file) gets the real answer; a web page just sees "off".
                if request.hasPrefix("GET /away") {
                    HeyJoeyStatus.send(connection, ok: true, body: fromStreamDeck ? StreamDeckAway.answer : "{\"state\":\"off\",\"for\":0,\"seen\":0}")
                    return
                }
                let ok = request.hasPrefix("GET /heyjoey") || request.hasPrefix("POST /heyjoey/press")
                // "check": the orange dot's number (TapIn/StreamDeckHeyJoeyDot.swift). Only Stream Deck's own page
                // gets the real number; a web page always sees 0, so it can't tell if anything was seen.
                let check = fromStreamDeck ? StreamDeckHeyJoeyDot.count : 0
                let body = ok ? "{\"state\":\"\(HeyJoeyStatus.shared.state)\",\"check\":\(check)}" : "{}"
                HeyJoeyStatus.send(connection, ok: ok, body: body)
            }
        }
    }

    /// Sends a small JSON answer and closes the connection.
    private static func send(_ connection: NWConnection, ok: Bool, body: String) {
        let head = "HTTP/1.1 \(ok ? "200 OK" : "404 Not Found")\r\nContent-Type: application/json\r\n"
            + "Access-Control-Allow-Origin: *\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
