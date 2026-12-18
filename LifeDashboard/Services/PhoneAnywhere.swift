import SwiftUI
import IOKit.pwr_mgt

/// Using the Mac from the iPhone from anywhere (Joey, 21 Nov 2026).
///
/// Reaching it: the phone tries every address at once (LinkSession.findHost), so the home network
/// wins at home, this Mac's Tailscale address or name wins anywhere the phone has Tailscale on, and
/// the away relay (RemoteRelay) is the backup. "anywhere.hosts" tells the phone every address,
/// including the Tailscale name, so it learns new ones without pairing again.
///
/// While away: Tap In's lock stays on this Mac's screen and Tap In stays Away (the phone still can
/// never tap in or unlock). With "Use the Mac from my iPhone while I'm away" on (Settings, iPhone),
/// a screen or trackpad request from the paired phone starts a remote session: the lock lets clicks
/// through and is left out of what the phone sees, so the phone works with the desktop underneath.
/// The session ends 2 minutes after the phone's last request, and the lock goes back to normal.
///
/// Google Home: "ghome.get" and "ghome.do" give the phone the same board as full-screen Joey.
@MainActor
enum PhoneAnywhere {
    /// This Mac's Tailscale name (e.g. my-mac.tail1234.ts.net). Looked for at launch and
    /// again (at most once a minute) whenever the phone asks, and remembered, so Tailscale being
    /// off when Life Dashboard started doesn't leave it "not set up" until the next restart.
    private(set) static var tailscaleName: String? = UserDefaults.standard.string(forKey: "phone.tailscaleName")
    private static var lastTailscaleLook = Date.distantPast

    static var awayScreen: Bool {
        get { UserDefaults.standard.object(forKey: "phone.awayScreen") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "phone.awayScreen") }
    }

    static func start() {
        // Joey's choice on 21 Nov 2026: the relay on as a backup to Tailscale, and using the
        // screen from the phone while away. Applied once; both can be switched off in Settings, iPhone.
        if !UserDefaults.standard.bool(forKey: "phone.anywhere.chosen") {
            UserDefaults.standard.set(true, forKey: "phone.anywhere.chosen")
            if !RemoteRelay.shared.isOn { RemoteRelay.shared.isOn = true }
            awayScreen = true
        }
        Task { await findTailscale() }
    }

    static func findTailscale() async {
        lastTailscaleLook = Date()
        // The app first, then a Homebrew or other command-line install.
        let candidates = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale",
                          "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        for cli in candidates where FileManager.default.isExecutableFile(atPath: cli) {
            let out = await Shell.run(cli, ["status", "--json"], timeout: 8)
            guard out.ok, let data = out.text.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let me = json["Self"] as? [String: Any], let dns = me["DNSName"] as? String else { continue }
            let name = dns.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            guard !name.isEmpty else { continue }
            tailscaleName = name
            UserDefaults.standard.set(name, forKey: "phone.tailscaleName")
            return
        }
    }

    /// Looks again if it's been a minute (Tailscale may have been switched on since).
    static func refreshTailscaleIfStale() async {
        guard Date().timeIntervalSince(lastTailscaleLook) > 60 else { return }
        await findTailscale()
    }

    /// Every address the phone could reach this Mac at.
    static func hosts() -> [String] {
        var all = PhoneLink.hosts()
        if let tailscaleName, !all.contains(tailscaleName) { all.append(tailscaleName) }
        return all
    }

    // MARK: Remote session while away

    private static var relock: Task<Void, Never>?

    /// Before anything that sees or drives the screen. Nothing changes while home.
    static func allowRemote() throws {
        guard TapIn.shared.state == .away else { return }
        guard awayScreen else {
            throw LinkError("The Mac is locked in Away mode. To use it from your iPhone while you're away, switch on \u{201C}Use the Mac from my iPhone while I'm away\u{201D} in Life Dashboard's Settings, iPhone.")
        }
        if !AwayLock.shared.remoteSession {
            AwayLock.shared.beginRemote()
            // Wake the display so there's a picture to send (the lock still covers it here).
            var assertion: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Life Dashboard remote session" as CFString, kIOPMUserActiveLocal, &assertion)
        }
        relock?.cancel()
        relock = Task { @MainActor in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            AwayLock.shared.endRemote()
        }
    }

    /// Phone requests that only need the switch, not the screen (Deck, Shortcuts, Sound, Printer).
    static func allowAway() throws {
        guard TapIn.shared.state == .away, !awayScreen else { return }
        throw LinkError("The Mac is locked in Away mode. That works again once you're back, or switch on \u{201C}Use the Mac from my iPhone while I'm away\u{201D} in Settings, iPhone.")
    }

    // MARK: Phone requests

    static func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "anywhere.hosts":
            await refreshTailscaleIfStale()
            return try JSONValue.from(AnywhereDTO(hosts: hosts(), tailscale: tailscaleName,
                                                  relay: RemoteRelay.shared.isOn, awayScreen: awayScreen))
        case "ghome.get":
            return try JSONValue.from(board())
        case "ghome.do":
            try await act(params)
            return try JSONValue.from(board())
        default:
            return nil
        }
    }

    private static func board() -> HomeBoardDTO {
        let home = HomeBoard.shared
        return HomeBoardDTO(connected: GoogleHome.shared.isReady,
                            devices: home.devices.map { d in
                                HomeDeviceDTO(id: d.id.uuidString, name: d.name, room: d.room, kind: d.kind.rawValue,
                                              reply: home.replies[d.id], level: home.levels[d.id], busy: home.busy.contains(d.id))
                            })
    }

    private static func act(_ params: JSONValue) async throws {
        let home = HomeBoard.shared
        let action = params["action"]?.string ?? ""
        if action == "allOn" || action == "allOff" {
            _ = await GoogleHome.shared.ask(action == "allOn" ? "turn on all the lights" : "turn off all the lights")
            return
        }
        guard let text = params["id"]?.string, let id = UUID(uuidString: text),
              let d = home.devices.first(where: { $0.id == id }) else { throw LinkError("That device isn't on the board any more.") }
        guard GoogleHome.shared.isReady else { throw LinkError("Google Home isn't connected on the Mac yet (full-screen Joey, Home).") }
        let value = params["value"]
        switch action {
        case "on": home.on(d)
        case "off": home.off(d)
        case "check": home.check(d)
        case "level": home.level(d, value?.double ?? 50)
        case "colour": home.colour(d, value?.string ?? "warm white")
        case "mode": home.mode(d, value?.string ?? "heat")
        case "pause": home.media(d, "pause")
        case "resume": home.media(d, "resume")
        case "open": home.blinds(d, open: true)
        case "close": home.blinds(d, open: false)
        case "start": home.send("start the \(d.name)", for: d)
        case "stop": home.send("stop the \(d.name)", for: d)
        case "dock": home.send("send the \(d.name) back to its dock", for: d)
        case "run": home.run(d)
        default: throw LinkError("Unknown Google Home action.")
        }
        // Wait for Google's reply so the phone shows it straight away.
        for _ in 0..<50 where home.busy.contains(d.id) {
            try? await Task.sleep(for: .milliseconds(400))
        }
    }
}
