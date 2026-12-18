import SwiftUI
import AppKit

// MARK: - "Turn It On" in ⌘K's What's New

/// "Turn It On" in the ⌘K box's "What's New" list (daily feature, 12 Dec; builds on
/// Services/Launcher/WhatsNewPalette.swift). Most new features start switched off. When a feature's
/// entry in FEATURES-LOG.md names its checkbox ("UserDefaults palette.buildNow, off at first") and that
/// name really is in the app's code, its row in "What's New" gets "Turn It On" on ⌘↩, so a new feature
/// can be tried straight from the list instead of hunting for its checkbox. Turning one on also takes
/// you to the screen it lives on, when the row knows it. The row shows "On" or "Off" beside where it
/// lives; once it's on, ⌘↩ goes back to opening the full log and ⌘K on the row offers "Turn It Off".
///
/// Careful on purpose: it only offers plain on/off switches that the log says start off, and never
/// anything to do with Tap In's lock and checks, the phone, the cameras, alerts, or anything that goes
/// online or sends something (those switches and entries are skipped by name), so nothing here can
/// loosen security or start sending data. Features that keep their switch in memory while running are
/// told directly (the known ones are listed in `apply`); the rest read it as they go, or pick it up the
/// next time Life Dashboard restarts, which the message says.
///
/// Reads FEATURES-LOG.md and the app's .swift files off the main thread, only when the log has changed.
/// Sends nothing anywhere. Off at first: UserDefaults palette.whatsNew.turnOn (Settings, Search,
/// "Updates from the search box", under the What's New checkbox).
@MainActor
final class WhatsNewTurnOn: ObservableObject {
    static let shared = WhatsNewTurnOn()
    nonisolated static let key = "palette.whatsNew.turnOn"

    /// One log entry's switch, with the entry's headline so a row is only matched to its own entry.
    struct Switch: Equatable, Sendable {
        let headline: String
        let key: String
    }

    /// The action (off at first).
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.key)
            if isOn { refresh(force: true) }
        }
    }

    /// Entry number (the same numbering as WelcomeNewFeatures.entries) → the switch it names.
    @Published private(set) var switches: [Int: Switch] = [:]
    /// The log has been read at least once since switching on.
    @Published private(set) var hasLooked = false

    private var readStamp: Date?
    private var lastCheck = Date.distantPast
    private var looking = false

    private init() {
        UserDefaults.standard.register(defaults: [Self.key: false])
        isOn = UserDefaults.standard.bool(forKey: Self.key)
    }

    /// Reads the log again (off the main thread) when it has changed. Without `force` it checks the
    /// log's date at most every 10 seconds, since the box asks on every key press.
    func refresh(force: Bool = false) {
        guard isWanted, !looking, force || Date().timeIntervalSince(lastCheck) > 10,
              let log = WelcomeNewFeatures.logURL, let folder = SelfUpdate.shared.folder else { return }
        lastCheck = Date()
        let stamp = (try? log.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard force || stamp == nil || stamp != readStamp else { return }
        looking = true
        let sources = folder.appendingPathComponent("LifeDashboard", isDirectory: true)
        Task {
            let found = await Task.detached(priority: .utility) {
                WhatsNewTurnOn.scan(log: log, sources: sources)
            }.value
            looking = false
            readStamp = stamp
            hasLooked = true
            if found != switches { switches = found }
        }
    }

    // MARK: For the rows

    /// Whether anything uses the switches: this ⌘K action, or the "Turn It On" buttons in the
    /// welcome's and menu bar's "What's new" lists (Services/Launcher/WhatsNewListTurnOn.swift).
    var isWanted: Bool {
        isOn || UserDefaults.standard.bool(forKey: WhatsNewListTurnOn.key)
    }

    /// The switch for an entry in the welcome's or menu bar's "What's new" list, while their
    /// "Turn It On" buttons are switched on (the same careful list as the ⌘K rows).
    func listSwitchKey(for entry: WelcomeNewFeatures.Entry) -> String? {
        guard UserDefaults.standard.bool(forKey: WhatsNewListTurnOn.key) else { return nil }
        refresh()
        guard let found = switches[entry.id], found.headline == entry.headline else { return nil }
        return found.key
    }

    /// Whether a switch is on right now (its owner's registered default counts).
    static func isSwitchedOn(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? false
    }

    /// The switch for a row's entry, while this is on and its entry names a safe one.
    func switchKey(for entry: WelcomeNewFeatures.Entry) -> String? {
        guard isOn else { return nil }
        refresh()
        guard let found = switches[entry.id], found.headline == entry.headline else { return nil }
        return found.key
    }

    /// "Tap In" becomes "Tap In · Off" when the entry's switch is known.
    func accessory(_ place: String, for entry: WelcomeNewFeatures.Entry) -> String {
        guard let key = switchKey(for: entry) else { return place }
        return place + (Self.isSwitchedOn(key) ? " \u{00B7} On" : " \u{00B7} Off")
    }

    /// "Turn It On" to go first (⌘↩) while the switch is off, or "Turn It Off" to go after the log
    /// while it's on. Both empty when there's no switch to offer.
    func actions(for entry: WelcomeNewFeatures.Entry,
                 going place: WhatsNewPalette.Destination?) -> (first: [PaletteAction], last: [PaletteAction]) {
        guard let key = switchKey(for: entry) else { return ([], []) }
        let name = WelcomeNewFeatures.clip(entry.headline, to: 60)
        if Self.isSwitchedOn(key) {
            let off = PaletteAction(title: "Turn It Off", symbol: "power") {
                let live = Self.apply(key, on: false)
                LauncherHUD.show(live ? "Turned off: \(name)"
                                      : "Turned off: \(name). If it's still showing, it'll go after Life Dashboard next restarts",
                                 symbol: "power.circle")
            }
            return ([], [off])
        }
        let on = PaletteAction(title: "Turn It On", symbol: "power") {
            let live = Self.apply(key, on: true)
            LauncherHUD.show(live ? "Turned on: \(name)"
                                  : "Turned on: \(name). If it isn't showing yet, it will after Life Dashboard next restarts",
                             symbol: "power.circle.fill")
            if let place { WhatsNewPalette.go(to: place) }
        }
        return ([on], [])
    }

    /// Sets the switch. Features that keep their switch in memory are told directly, so they change
    /// at once (true); for the rest the setting is written and they read it themselves (false).
    @discardableResult
    static func apply(_ key: String, on: Bool) -> Bool {
        switch key {
        case WhatsNewPalette.key: WhatsNewPalette.shared.isOn = on
        case BuildNowPalette.key: BuildNowPalette.shared.isOn = on
        case MenuBarNewFeatures.key: MenuBarNewFeatures.shared.isOn = on
        case MenuBarWaitingToBuild.key: MenuBarWaitingToBuild.shared.isOn = on
        case Self.key: shared.isOn = on
        case WhatsNewListTurnOn.key:
            // Read with @AppStorage, so the lists change at once.
            UserDefaults.standard.set(on, forKey: key)
            if on { shared.refresh(force: true) }
        default:
            UserDefaults.standard.set(on, forKey: key)
            return false
        }
        return true
    }

    // MARK: Reading the log

    /// Words in an entry that mean it goes online or sends something: never offered.
    nonisolated private static let riskyEntryWords = [
        "ntfy", "twilio", "opt-in", "online", "upload", "webhook", "email", "text message", "sms"
    ]

    /// Parts of a switch's name that touch security, Tap In's state, the phone, cameras, alerts or the network.
    nonisolated private static let riskyKeyWords = [
        "phone", "remote", "away", "ntfy", "online", "computeruse", "password", "passcode", "token",
        "camera", "securitycam", "alert", "recap", "push", "sms", "textlink", "mail", "share", "publish",
        "upload", "location", "lock", "siren", "alarm", "heyjoey", "listen", "mic", "room", "beacon",
        "bluetooth", "face", "presence", "visitor", "network", "web", "sync", "selfupdate", "handmouse",
        "gesture", "desk.", "jarvis", "google", "parcels", "spotify",
        // Anything that sends the Mac to Away, or shows who the camera saw.
        "bedtime", "goodnight", "leave", "photo", "unchecked"
    ]

    /// Whether a switch is one this may turn on: nothing in Tap In except the welcome screen's look,
    /// and nothing with a risky word in its name.
    nonisolated static func isSafe(_ key: String) -> Bool {
        let lower = key.lowercased()
        if lower.hasPrefix("tapin.") && !lower.hasPrefix("tapin.welcome.") { return false }
        return !riskyKeyWords.contains { lower.contains($0) }
    }

    /// The first "UserDefaults some.key, off…" in an entry, when it's safe to offer.
    nonisolated static func offSwitch(in body: String) -> String? {
        let lower = body.lowercased()
        if riskyEntryWords.contains(where: { lower.contains($0) }) { return nil }
        guard let regex = try? NSRegularExpression(
            pattern: #"UserDefaults ([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)*), off\b"#) else { return nil }
        let range = NSRange(body.startIndex..., in: body)
        guard let match = regex.firstMatch(in: body, range: range),
              let keyRange = Range(match.range(at: 1), in: body) else { return nil }
        let key = String(body[keyRange])
        return isSafe(key) ? key : nil
    }

    /// Every entry's switch, numbered the same way as WelcomeNewFeatures.entries (each top-level
    /// "- " line is one entry), keeping only switches whose name appears in the app's code.
    nonisolated static func scan(log: URL, sources: URL) -> [Int: Switch] {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return [:] }
        var found: [Int: Switch] = [:]
        var index = -1
        var body: String?

        func finish() {
            if let entryText = body, let key = offSwitch(in: entryText) {
                let first = entryText.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? entryText
                let headline = WelcomeNewFeatures.headline(of: String(first.dropFirst(2)))
                found[index] = Switch(headline: headline, key: key)
            }
            body = nil
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("- ") {
                finish()
                index += 1
                body = line
            } else if line.hasPrefix("#") {
                finish()
            } else if let so = body {
                body = so + "\n" + line
            }
        }
        finish()

        // Only switches the app really has: their name in quotes somewhere in a .swift file.
        var unchecked = Set(found.values.map(\.key))
        guard !unchecked.isEmpty else { return [:] }
        var real: Set<String> = []
        if let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles]) {
            while let file = walker.nextObject() as? URL {
                guard file.pathExtension == "swift",
                      let code = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for key in unchecked where code.contains("\"\(key)\"") { real.insert(key) }
                unchecked.subtract(real)
                if unchecked.isEmpty { break }
            }
        }
        return found.filter { real.contains($0.value.key) }
    }
}

// MARK: - Settings

/// The checkbox, under "What's New" in Settings, Search, "Updates from the search box".
struct WhatsNewTurnOnSettings: View {
    @ObservedObject private var model = WhatsNewTurnOn.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\u{2318}\u{21A9} \u{201C}Turn It On\u{201D} on rows whose feature starts switched off", isOn: $model.isOn)
                .help("When a feature's entry in FEATURES-LOG.md names its own on/off switch, its row in \u{201C}What's New\u{201D} shows On or Off, and \u{2318}\u{21A9} turns it on and takes you to it. \u{2318}K on the row turns it off again. Never offered for Tap In's lock and checks, the phone, cameras, alerts, or anything that goes online.")
            if model.isOn {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
                // A "Turn On All" row at the top of the list (WhatsNewTurnOnAll.swift).
                WhatsNewTurnOnAllSettings()
            }
        }
        .padding(.leading, 20)
        .onAppear { model.refresh(force: true) }
    }

    private var note: String {
        guard model.hasLooked else { return "Looking through FEATURES-LOG.md\u{2026}" }
        let count = model.switches.count
        let found = count == 1 ? "1 feature" : "\(count) features"
        return "Found \(found) in the log with a switch this can turn on. Never offered for Tap In's lock and checks, the phone, cameras, alerts, or anything that goes online."
    }
}
