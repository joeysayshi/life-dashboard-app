import Foundation
import AppKit

/// The iPhone's newer screens: Deck, Printer, Shortcuts, Sound and Tap In.
/// PhoneRPC.handle asks here before giving up on a method it doesn't know.
/// Anything that types or presses keys on the Mac needs "see and control the screen" to be on,
/// and nothing here works while Tap In is in Away mode except reading Tap In's own state.
@MainActor
enum PhoneExtras {
    /// The conversation going now (if any) first, then the saved ones, newest first.
    private static func chats() -> ChatsDTO {
        func summary(_ id: String, _ date: Date, _ title: String, _ lines: [ChatLine]) -> ChatSummaryDTO {
            let answer = lines.first { $0.role == .joey }?.text ?? ""
            return ChatSummaryDTO(id: id, date: date.timeIntervalSince1970, title: title, preview: String(answer.prefix(200)))
        }
        var out: [ChatSummaryDTO] = []
        let current = AppStore.shared.data.chat
        if let first = current.first(where: { $0.role == .user }) {
            out.append(summary("current", current.last?.date ?? Date(), String(first.text.prefix(60)), current))
        }
        out += ChatArchive.shared.chats.prefix(100).map { summary($0.id.uuidString, $0.date, $0.title, $0.lines) }
        return ChatsDTO(chats: out)
    }

    static func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        // Deck: the phone as a button deck for the Mac.
        case "deck.get":
            return try JSONValue.from(deck())
        case "deck.press":
            try notAway()
            let store = DeckStore.shared
            guard let page = params["page"]?.int, store.pages.indices.contains(page),
                  let slot = params["slot"]?.int, store.pages[page].buttons.indices.contains(slot),
                  let button = store.pages[page].buttons[slot] else {
                throw LinkError("That button isn't on the deck any more.")
            }
            if (button.action.kind == .keys || button.action.kind == .type) && !PhoneLink.shared.allowsScreen {
                throw LinkError("Pressing keys from the iPhone is switched off on the Mac, in Settings, iPhone.")
            }
            await store.run(button.action, title: button.title)
            return try JSONValue.from(deck())

        // Printer
        case "printer.get":
            return try JSONValue.from(printer())
        case "printer.do":
            try notAway()
            let p = BambuPrinter.shared
            switch params["action"]?.string ?? "" {
            case "pause": p.pause()
            case "resume": p.resume()
            case "lightOn": p.setLight(true)
            case "lightOff": p.setLight(false)
            case "plateClear": p.confirmPlateClear()
            case "next": p.startNext()
            // Stopping a print is only done at the Mac, on purpose.
            default: throw LinkError("The printer can't do that from the iPhone.")
            }
            try? await Task.sleep(for: .milliseconds(600))
            return try JSONValue.from(printer())

        // Shortcuts
        case "shortcuts.get":
            ShortcutsService.shared.refreshIfNeeded()
            return try JSONValue.from(shortcuts())
        case "shortcuts.run":
            try notAway()
            let service = ShortcutsService.shared
            guard let name = params["name"]?.string, service.names.contains(name) else {
                throw LinkError("That shortcut isn't on the Mac.")
            }
            service.run(name)
            return try JSONValue.from(shortcuts())

        // Sound
        case "sound.get":
            SoundStore.shared.refresh()
            return try JSONValue.from(sound())
        case "sound.do":
            try notAway()
            let store = SoundStore.shared
            store.refresh()
            switch params["action"]?.string ?? "" {
            case "volume":
                store.setOutputVolume(min(1, max(0, params["value"]?.double ?? store.outputVolume)), editing: false)
            case "mute":
                store.toggleOutputMute()
            case "output":
                guard let id = params["id"]?.int,
                      let device = store.outputs.first(where: { Int($0.id) == id }) else {
                    throw LinkError("That speaker isn't connected to the Mac any more.")
                }
                store.choose(device, input: false)
            default:
                throw LinkError("Unknown sound change.")
            }
            store.refresh()
            return try JSONValue.from(sound())

        // Tap In: see whether you're home or away, and lock the Mac from the phone.
        // There is deliberately no way to unlock from here.
        case "tapin.get":
            return try JSONValue.from(tapIn())
        // Past chats for the iPhone's Joey tab (ChatArchive in Views/Joey/JoeyScreens.swift).
        case "chats.list":
            try notAway()
            return try JSONValue.from(chats())
        case "chats.new":
            try notAway()
            guard !Assistant.shared.isBusy else { throw LinkError("Joey is still working on the last thing.") }
            ChatArchive.shared.newChat()
            return try JSONValue.from(chats())
        case "chats.open":
            try notAway()
            guard !Assistant.shared.isBusy else { throw LinkError("Joey is still working on the last thing.") }
            let id = params["id"]?.string ?? ""
            if id != "current" {
                guard let chat = ChatArchive.shared.chats.first(where: { $0.id.uuidString == id }) else {
                    throw LinkError("That conversation isn't there any more.")
                }
                ChatArchive.shared.resume(chat)
            }
            return try JSONValue.from(chats())
        case "chats.delete":
            try notAway()
            let id = params["id"]?.string ?? ""
            if id == "current" {
                Assistant.shared.clearConversation()
            } else if let chat = ChatArchive.shared.chats.first(where: { $0.id.uuidString == id }) {
                ChatArchive.shared.delete(chat)
            }
            return try JSONValue.from(chats())
        case "joey.state":
            return try JSONValue.from(JoeyStateDTO(state: HeyJoeyStatus.shared.state))

        // Joey's timers: the iPhone's Timers card and its Usual timer widget (18 Dec).
        case "timers.get":
            try notAway()
            return try JSONValue.from(timers())
        case "timers.do":
            try notAway()
            guard JoeyTimers.isOn else { throw LinkError("Timers are off on the Mac (Settings, Joey, \u{201C}Joey can set timers\u{201D}).") }
            let store = JoeyTimers.shared
            let running = store.items.first { $0.id.uuidString == params["id"]?.string }
            switch params["action"]?.string ?? "" {
            case "start":
                // A saved timer by name ("usual" = the one usually started around now), or a plain length.
                let name = params["name"]?.string ?? ""
                if name == "usual" {
                    guard let starter = WelcomeAskTimer.usual() else { throw LinkError("No timer is usual around now.") }
                    JoeyTimerChips.start(starter.preset)
                } else if let preset = JoeyTimerPresets.shared.presets.first(where: { $0.id == name }) {
                    JoeyTimerChips.start(preset)
                } else if let seconds = params["seconds"]?.double, seconds >= 1, seconds <= 24 * 3600 {
                    guard store.add(label: name, seconds: seconds) != nil else { throw LinkError("\(JoeyTimers.most) timers are already running.") }
                    LauncherHUD.show("\(name.isEmpty ? "Timer" : name) \u{00B7} \(JoeyTimers.lengthText(seconds))", symbol: "timer")
                } else {
                    throw LinkError("That saved timer isn't on the Mac any more.")
                }
            case "cancel":
                if let running { store.cancel(running) }
            case "add":
                if let running { store.addTime(running, seconds: min(3600, max(1, params["seconds"]?.double ?? 60))) }
            case "pause":
                if let running { store.pause(running) }
            case "resume":
                if let running { store.resume(running) }
            default:
                throw LinkError("Unknown timer change.")
            }
            return try JSONValue.from(timers())
        case "tapin.leave":
            if TapIn.shared.state != .away { TapIn.shared.leave() }
            return try JSONValue.from(tapIn())

        // Flick: photos, videos, links and files between the iPhone and the Mac (Services/Flick.swift).
        case let method where method.hasPrefix("flick."):
            return try await FlickStation.shared.handle(method, params)

        // Power: what the iPhone needs to wake this Mac from sleep later (Services/PowerRemote.swift).
        case let method where method.hasPrefix("power."):
            return try await PowerRemote.handle(method, params)

        // Translate: Hebrew for the iPhone while it has no offline Hebrew (Services/Translator.swift).
        case "translate.online":
            guard #available(macOS 15, *) else { throw LinkError("Translate needs macOS 15 or later on the Mac.") }
            var texts: [String] = []
            if case .array(let items)? = params["texts"] { texts = items.compactMap(\.string) }
            let done = try await Translator.shared.online(texts, from: params["from"]?.string, to: params["to"]?.string ?? "en")
            return .array(done.map { .string($0) })

        // Use the Mac from a work computer's browser: one-time codes and the log (Services/ScreenShare.swift).
        case let method where method.hasPrefix("screenshare."):
            return try await ScreenShare.handle(method, params)

        // From anywhere: addresses, and the Google Home board (Services/PhoneAnywhere.swift).
        case let method where method.hasPrefix("anywhere.") || method.hasPrefix("ghome."):
            return try await PhoneAnywhere.handle(method, params)

        // Wingman: texting help from the iPhone, worked out on the Mac (Services/Wingman.swift).
        case let method where method.hasPrefix("wingman."):
            return try await Wingman.shared.handle(method, params)

        // Parcels: deliveries the Mac tracks (Services/Parcels.swift).
        case let method where method.hasPrefix("parcels."):
            return try await Parcels.shared.handle(method, params)

        // Weather: the full forecast (Services/WeatherDetail.swift).
        case let method where method.hasPrefix("weather."):
            return try await WeatherDetail.shared.handle(method, params)

        default:
            return nil
        }
    }

    private static func notAway() throws {
        try PhoneAnywhere.allowAway()
    }

    // MARK: Building the replies

    private static func deck() -> DeckDTO {
        let store = DeckStore.shared
        let pages = store.pages.map { page in
            DeckPageDTO(id: page.id.uuidString, name: page.name, keys: page.buttons.enumerated().compactMap { slot, button in
                guard let button else { return nil }
                return DeckKeyDTO(id: button.id.uuidString, slot: slot, title: button.title,
                                  symbol: button.symbol, color: button.color)
            })
        }
        return DeckDTO(pages: pages, message: store.message)
    }

    private static func printer() -> PrinterDTO {
        let p = BambuPrinter.shared
        let s = p.status
        let spools: [SpoolDTO] = s.amsUnits.flatMap(\.trays).filter { !$0.isEmpty }.map {
            SpoolDTO(id: $0.id, label: $0.label, material: $0.material, color: $0.colorHex, remain: $0.remain)
        }
        return PrinterDTO(setUp: p.isSetUp, online: p.link == .online, name: p.name,
                          state: s.state.label, busy: s.state.isBusy, paused: s.state == .paused,
                          job: s.jobName, stage: s.stageText, percent: s.percent,
                          remainingMinutes: s.remainingMinutes, layer: s.layer, totalLayers: s.totalLayers,
                          nozzle: s.nozzle, nozzleTarget: s.nozzleTarget, bed: s.bed, bedTarget: s.bedTarget,
                          chamber: s.chamber, light: s.chamberLightOn,
                          waiting: p.queue.filter { $0.status == .waiting }.count,
                          plateNeedsClearing: p.plateNeedsClearing, spools: spools)
    }

    private static func shortcuts() -> ShortcutsDTO {
        let s = ShortcutsService.shared
        return ShortcutsDTO(names: s.names, pinned: s.pinned.filter { s.names.contains($0) },
                            running: s.running, lastResult: s.lastResult)
    }

    private static func sound() -> SoundDTO {
        let store = SoundStore.shared
        return SoundDTO(outputs: store.outputs.map {
                            SoundDeviceDTO(id: Int($0.id), name: $0.name, kind: $0.kindText, symbol: $0.symbol,
                                           current: $0.id == store.output)
                        },
                        volume: store.outputVolume, muted: store.outputMuted,
                        hasVolume: store.hasOutputVolume, playing: store.playing.map(\.name))
    }

    private static func timers() -> TimersDTO {
        let now = Date()
        let running = JoeyTimers.shared.items.map {
            TimerDTO(id: $0.id.uuidString, title: JoeyTimers.title($0), ends: $0.ends.timeIntervalSince1970,
                     left: max(0, JoeyTimers.left($0, now: now)), length: $0.length, paused: $0.paused != nil)
        }
        let saved = JoeyTimerPresets.isOn
            ? JoeyTimerPresets.shared.presets.prefix(12).map { SavedTimerDTO(id: $0.id, name: JoeyTimerChips.shortName($0), seconds: $0.seconds) }
            : []
        return TimersDTO(on: JoeyTimers.isOn, running: running, saved: Array(saved),
                         usual: WelcomeAskTimer.usual(now: now)?.preset.id)
    }

    private static func tapIn() -> TapInDTO {
        let t = TapIn.shared
        return TapInDTO(state: t.state.rawValue, detail: t.homeDetail, away: t.state == .away)
    }
}
