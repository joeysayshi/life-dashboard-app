import SwiftUI
import CryptoKit

/// What the iPhone can ask this Mac to do. Each case reads or changes the same shared objects
/// the Mac's own screens use, so the two always agree.
@MainActor
enum PhoneRPC {
    private static var statsAttached = false
    private static var lastMailCheck = Date.distantPast

    /// All a paired web browser may ask for: the screen, and nothing else in the dashboard.
    static let browserMethods: Set<String> = ["ping", "pair.confirm", "pair.forget", "screen.view", "screen.do",
                                               // "Due today" on the page, only while its switch is on (RemoteDue.swift).
                                               "due.get", "due.tick", "due.untick", "due.later", "due.unlater", "due.add",
                                               // "Goodnight" on the page, only while its switch is on (RemoteGoodnight.swift).
                                               "goodnight.get", "goodnight.do"]

    static func handle(_ method: String, _ params: JSONValue, device: String) async throws -> JSONValue {
        switch method {
        case "ping":
            return try JSONValue.from(NoteDTO(message: "pong"))

        case "pair.confirm":
            PhoneLink.shared.rename(device, to: params["name"]?.string ?? "iPhone")
            return try JSONValue.from(HelloDTO(app: LinkSpec.appName, version: LinkSpec.version, name: PhoneLink.shared.macName))

        case "pair.forget":
            // The phone is unpairing itself. The reply is still sealed with the key it held.
            PhoneLink.shared.remove(device)
            return try JSONValue.from(NoteDTO(message: "Unpaired."))

        // Today
        case "today.get":
            return try JSONValue.from(today())
        case "task.add":
            let title = params["title"]?.string ?? ""
            guard AppStore.shared.addTask(title, due: Date()) != nil else { throw LinkError("A task needs a title.") }
            return try JSONValue.from(today())
        case "task.toggle":
            AppStore.shared.toggleTask(try uuid(params, "id"))
            return try JSONValue.from(today())
        case "task.delete":
            AppStore.shared.deleteTask(try uuid(params, "id"))
            return try JSONValue.from(today())
        case "habit.toggle":
            AppStore.shared.toggleHabit(try uuid(params, "id"))
            return try JSONValue.from(today())
        case "checkin.set":
            setCheckIn(params)
            return try JSONValue.from(today())
        case "focus.do":
            try focus(params["action"]?.string ?? "")
            return try JSONValue.from(today())
        case "reminder.complete":
            let id = params["id"]?.string ?? ""
            guard let reminder = CalendarService.shared.reminders.first(where: { $0.id == id }) else {
                throw LinkError("That reminder isn't on today's list any more.")
            }
            CalendarService.shared.complete(reminder)
            return try JSONValue.from(today())

        // Assistant
        case "assistant.get":
            return try JSONValue.from(assistant())
        case "assistant.send":
            let text = (params["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw LinkError("There was nothing to send.") }
            guard !Assistant.shared.isBusy else { throw LinkError("Joey is still working on the last thing.") }
            Assistant.shared.send(text, speak: params["speakOnMac"]?.bool ?? false)
            return try JSONValue.from(assistant())
        case "assistant.toMac":
            // "Show on Mac" on the phone's Joey screen: full-screen Joey opens on the Conversation
            // panel with the same chat. Open only: never unlocks, and refused while Tap In is Away.
            guard TapIn.shared.state != .away else { throw LinkError("Tap In is Away, so Joey stays closed on the Mac.") }
            Jarvis.shared.open(section: .conversation)
            return try JSONValue.from(assistant())
        case "assistant.stop":
            Assistant.shared.stop()
            return try JSONValue.from(assistant())
        case "assistant.approve":
            // Only the question that was actually on the phone's screen can be answered.
            guard let pending = Assistant.shared.approval, pending.id.uuidString == params["id"]?.string else {
                throw LinkError("That question has already been answered.")
            }
            Assistant.shared.resolveApproval(params["allow"]?.bool ?? false)
            return try JSONValue.from(assistant())
        case "assistant.clear":
            Assistant.shared.clearConversation()
            return try JSONValue.from(assistant())
        case "assistant.computerUse":
            AppStore.shared.data.settings.computerUse = params["on"]?.bool ?? false
            return try JSONValue.from(assistant())
        case "voice.speak":
            let audio = try await FishAudio.speech(for: params["text"]?.string ?? "")
            return try JSONValue.from(SpeechDTO(audio: audio.base64EncodedString(), format: "mp3"))

        // This Mac
        case "mac.get":
            return try JSONValue.from(await mac())
        case "mac.do":
            return try JSONValue.from(NoteDTO(message: try await macAction(params)))

        // Music
        case "music.get":
            return try JSONValue.from(await music(refresh: true))
        case "music.do":
            try await musicAction(params)
            return try JSONValue.from(await music(refresh: false))

        // Mail
        case "mail.get":
            return try JSONValue.from(await mailbox())
        case "mail.body":
            let text = try await GmailService.shared.body(of: params["id"]?.string ?? "")
            return try JSONValue.from(MailBodyDTO(text: String(text.prefix(40_000))))

        // Screen
        case "screen.get":
            try requireScreen()
            let jpeg = try await MacControl.shared.snapshotForRemote()
            return try JSONValue.from(ScreenDTO(jpeg: jpeg.base64EncodedString()))
        case "screen.do":
            try requireScreen()
            try await screenAction(params)
            return try JSONValue.from(NoteDTO(message: "OK"))
        case "screen.view":
            try requireScreen()
            let edge = min(2560, max(640, params["edge"]?.int ?? 1440))
            let quality = min(0.85, max(0.35, params["quality"]?.double ?? 0.62))
            let shot = try await MacControl.shared.snapshotForBrowser(longEdge: edge, quality: quality)
            let tag = SHA256.hash(data: shot.jpeg).prefix(12).map { String(format: "%02x", $0) }.joined()
            let same = tag == params["tag"]?.string
            return try JSONValue.from(ScreenViewDTO(jpeg: same ? nil : shot.jpeg.base64EncodedString(), tag: tag,
                                                    width: shot.width, height: shot.height, same: same,
                                                    canControl: MacControl.canControl))

        // Security camera
        case "camera.get":
            try requireCamera()
            // With "after" (the last frame number it got), waits briefly for a newer picture.
            let shot = try await SecurityCam.shared.look(after: params["after"]?.int)
            return try JSONValue.from(CameraDTO(jpeg: shot.jpeg.base64EncodedString(), armed: SecurityCam.shared.armed,
                                                frame: shot.frame, alarm: SecurityCamAudio.shared.alarmOn,
                                                recording: SecurityCam.shared.recordingID != nil))
        case "camera.do":
            try requireCamera()
            switch params["action"]?.string ?? "" {
            case "arm": SecurityCam.shared.armed = true
            case "disarm": SecurityCam.shared.armed = false
            case "snapshot": _ = try await SecurityCam.shared.look()
            case "record": try await SecurityCam.shared.recordNow()
            case "alarm.on": try SecurityCamAudio.shared.setAlarm(true)
            case "alarm.off": try SecurityCamAudio.shared.setAlarm(false)
            default: throw LinkError("Unknown camera action.")
            }
            return try JSONValue.from(NoteDTO(message: "OK"))
        case "camera.events":
            try requireCamera()
            // With "since" (seconds since 1970): only newer events, for the phone's notifications.
            return try JSONValue.from(CameraEventsDTO(armed: SecurityCam.shared.armed,
                                                      events: SecurityCam.shared.recentEvents(
                                                        limit: params["since"] == nil ? 24 : 6,
                                                        since: params["since"]?.double)))
        case "camera.clip":
            try requireCamera()
            guard let id = params["id"]?.string else { throw LinkError("Which clip?") }
            return try JSONValue.from(SecurityCam.shared.clipPart(id: id, offset: params["offset"]?.int ?? 0))
        case "camera.listen":
            try requireCamera()
            return try JSONValue.from(try await SecurityCamAudio.shared.listen(after: params["after"]?.int ?? 0))
        case "camera.talk":
            try requireCamera()
            guard let text = params["pcm"]?.string, let pcm = Data(base64Encoded: text) else {
                throw LinkError("No sound came with that.")
            }
            try SecurityCamAudio.shared.play(pcm: pcm)
            return try JSONValue.from(NoteDTO(message: "OK"))

        // Health
        case "health.push":
            let counts = HealthBridge.shared.applyFromPhone(steps: numbers(params["steps"]), sleep: numbers(params["sleep"]))
            return try JSONValue.from(HealthAckDTO(steps: counts.steps, sleep: counts.sleep))

        // Find My: where the iPhone is and its battery, when sharing is on there.
        case "findmy.report":
            try FindMyStore.shared.report(params)
            return try JSONValue.from(NoteDTO(message: "ok"))

        // Tap In, "My room": how strong this Mac's Bluetooth beacon is where the phone is.
        case "room.signal":
            guard let level = params["level"]?.int else { throw LinkError("No signal level.") }
            RoomBeacon.shared.report(level: level, device: device)
            return try JSONValue.from(NoteDTO(message: "ok"))

        // Find My, Indoors: the floor plan, which room the phone seems to be in, and teaching a room.
        case "home.plan":
            return try JSONValue.from(HomeLocator.shared.dto())
        case "home.learn":
            guard let text = params["room"]?.string, let id = UUID(uuidString: text) else { throw LinkError("Which room?") }
            var levels: [Int] = []
            if case .array(let values)? = params["samples"] {
                levels = values.compactMap { $0.int }
            }
            try HomeLocator.shared.learn(id, levels: levels)
            return try JSONValue.from(HomeLocator.shared.dto())

        // Away from home: how to reach this Mac through the relay, if that's switched on.
        case "relay.info":
            let relay = RemoteRelay.shared
            guard relay.isOn else { throw LinkError("Reaching the Mac from anywhere is switched off on the Mac.") }
            return try JSONValue.from(RelayInfoDTO(url: RemoteRelay.endpoint.absoluteString, mailbox: relay.mailbox))

        // The iPhone as a trackpad: same switch as controlling the screen, never while Away.
        case "pad.move":
            try requireScreen()
            try RemotePad.move(dx: params["dx"]?.double ?? 0, dy: params["dy"]?.double ?? 0)
            return try JSONValue.from(NoteDTO(message: "ok"))
        case "pad.scroll":
            try requireScreen()
            try RemotePad.scroll(dx: params["dx"]?.double ?? 0, dy: params["dy"]?.double ?? 0)
            return try JSONValue.from(NoteDTO(message: "ok"))
        case "pad.click":
            try requireScreen()
            try RemotePad.click(params["button"]?.string ?? "left", count: params["count"]?.int ?? 1)
            return try JSONValue.from(NoteDTO(message: "ok"))
        case "pad.button":
            try requireScreen()
            try RemotePad.press(params["down"]?.bool ?? false)
            return try JSONValue.from(NoteDTO(message: "ok"))
        case "pad.key":
            // Held keys for Motion mode (games): let go always works, even with the switch off.
            let down = params["down"]?.bool ?? false
            if down { try requireScreen() }
            try RemotePad.key(params["key"]?.string ?? "", down: down)
            return try JSONValue.from(NoteDTO(message: "ok"))

        default:
            // Deck, Printer, Shortcuts, Sound and Tap In live in PhoneRPCExtras.swift.
            if let answer = try await PhoneExtras.handle(method, params) { return answer }
            // "Due today" for the Mac screen web page (RemoteDue.swift).
            if let answer = try await RemoteDue.handle(method, params) { return answer }
            // "Goodnight" for the Mac screen web page (RemoteGoodnight.swift).
            if let answer = try await RemoteGoodnight.handle(method, params) { return answer }
            throw LinkError("This Mac doesn't know how to do \u{201C}\(method)\u{201D}. Update Life Dashboard on the Mac.")
        }
    }

    // MARK: Helpers

    private static func uuid(_ params: JSONValue, _ key: String) throws -> UUID {
        guard let text = params[key]?.string, let id = UUID(uuidString: text) else {
            throw LinkError("That item couldn't be found.")
        }
        return id
    }

    private static func numbers(_ value: JSONValue?) -> [String: Double] {
        var out: [String: Double] = [:]
        for (key, entry) in value?.fields ?? [:] {
            if let number = entry.double { out[key] = number }
        }
        return out
    }

    private static func finite(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }

    // MARK: Today

    static func today() -> TodayDTO {
        let store = AppStore.shared
        let settings = store.data.settings
        let now = Date()

        let tasks = store.todayTasks.map { task in
            TaskDTO(id: task.id.uuidString, title: task.title, done: task.isDone, priority: task.isPriority,
                    overdue: task.isOverdue, due: task.due.map { Day.relativeLabel($0) } ?? "")
        }
        let habits = store.habits(scheduledOn: now).map { habit in
            HabitDTO(id: habit.id.uuidString, name: habit.name, symbol: habit.symbol, done: habit.isDone(on: now),
                     streak: habit.streak())
        }
        let log = store.log(now)
        let checkIn = CheckInDTO(mood: log.mood, energy: log.energy, sleep: log.sleepHours.map(finite), water: log.water,
                                 coffee: log.coffee, waterTarget: settings.waterTarget, sleepTarget: finite(settings.sleepTarget),
                                 steps: HealthBridge.shared.stepsToday)

        let timer = FocusTimer.shared
        let status: String
        switch timer.status {
        case .idle: status = "idle"
        case .running: status = "running"
        case .paused: status = "paused"
        }
        let focus = FocusDTO(status: status, phase: timer.phase == .focus ? "focus" : "break",
                             remaining: finite(timer.displayRemaining), total: finite(timer.total),
                             minutesToday: store.focusMinutes(on: now), focusMinutes: settings.focusMinutes)

        let agenda = CalendarService.shared
        let events = agenda.events.map { event in
            EventDTO(id: event.id, title: event.title, start: event.start.timeIntervalSince1970,
                     end: event.end.timeIntervalSince1970, allDay: event.isAllDay, calendar: event.calendarName,
                     location: event.location)
        }
        let reminders = agenda.reminders.map { ReminderDTO(id: $0.id, title: $0.title, list: $0.listName) }

        var weather: WeatherDTO? = nil
        if let snapshot = WeatherService.shared.snapshot, snapshot.temperature.isFinite {
            weather = WeatherDTO(temperature: snapshot.temperature, summary: WeatherCode.text(snapshot.code),
                                 symbol: WeatherCode.symbol(snapshot.code, isDay: snapshot.isDay),
                                 high: snapshot.today.map { finite($0.high) }, low: snapshot.today.map { finite($0.low) },
                                 city: settings.city, fahrenheit: settings.useFahrenheit)
        }
        Task { await WeatherService.shared.refreshIfNeeded() }

        let gmail = GmailService.shared
        if gmail.isConnected, now.timeIntervalSince(lastMailCheck) > 120 {
            lastMailCheck = now
            Task { await gmail.checkConnection() }
        }

        var playing: String? = nil
        if let track = SpotifyService.shared.now, track.isPlaying {
            playing = "\(track.name), \(track.artist)"
        }

        return TodayDTO(name: settings.name, tasks: tasks, habits: habits, checkIn: checkIn, focus: focus,
                        events: events, reminders: reminders, calendarConnected: agenda.eventAccess == .granted,
                        weather: weather, unread: gmail.isConnected ? gmail.unreadCount : nil, nowPlaying: playing)
    }

    private static func setCheckIn(_ params: JSONValue) {
        let fields = params.fields ?? [:]
        AppStore.shared.updateLog(Date()) { log in
            if let value = fields["mood"] {
                log.mood = value.int.map { min(5, max(1, $0)) }
            }
            if let value = fields["energy"] {
                log.energy = value.int.map { min(5, max(1, $0)) }
            }
            if let value = fields["water"]?.int {
                log.water = min(30, max(0, value))
            }
            if let value = fields["coffee"]?.int {
                log.coffee = min(30, max(0, value))
            }
            if let value = fields["sleep"] {
                log.sleepHours = value.double.map { min(16, max(0, ($0 * 2).rounded() / 2)) }
            }
        }
    }

    private static func focus(_ action: String) throws {
        let timer = FocusTimer.shared
        switch action {
        case "start": timer.start()
        case "pause": timer.pause()
        case "toggle": timer.toggle()
        case "finish": timer.finishEarly()
        case "discard": timer.discard()
        case "skipBreak": timer.skipBreak()
        default: throw LinkError("Unknown timer action.")
        }
    }

    // MARK: Assistant

    static func assistant() -> AssistantDTO {
        let joey = Assistant.shared
        let lines = AppStore.shared.data.chat.suffix(80).map { line in
            ChatLineDTO(id: line.id.uuidString, role: line.role.rawValue, text: line.text,
                        date: line.date.timeIntervalSince1970, tools: line.tools)
        }
        let phase: String
        switch joey.phase {
        case .idle: phase = "idle"
        case .thinking: phase = "thinking"
        case .acting: phase = "acting"
        case .failed: phase = "failed"
        }
        return AssistantDTO(hasKey: ClaudeAPI.hasKey, phase: phase, activity: joey.activity, busy: joey.isBusy,
                            approvalID: joey.approval?.id.uuidString, approvalMessage: joey.approval?.message,
                            controlling: joey.isControllingMac, computerUse: AppStore.shared.data.settings.computerUse,
                            voiceReady: FishAudio.hasKey, lines: Array(lines))
    }

    // MARK: This Mac

    private static func summary(of mode: WorkMode) -> String {
        var parts: [String] = []
        if !mode.launch.isEmpty { parts.append("Opens \(mode.launch.joined(separator: ", "))") }
        if !mode.close.isEmpty { parts.append("closes \(mode.close.joined(separator: ", "))") }
        if let volume = mode.volume { parts.append("volume \(volume)") }
        if mode.music == "play" { parts.append("plays Spotify") }
        if mode.music == "pause" { parts.append("pauses Spotify") }
        if mode.startFocus { parts.append("starts a focus block") }
        guard let first = parts.first else { return "Does nothing yet." }
        let lead = first.prefix(1).uppercased() + first.dropFirst()
        return ([lead] + parts.dropFirst()).joined(separator: ", ") + "."
    }

    static func mac() async -> MacDTO {
        let stats = SystemStats.shared
        if !statsAttached {
            statsAttached = true
            stats.attach()
        }
        let volume = await MacActions.volume()
        let ip = await MacActions.ipAddress()
        let store = AppStore.shared
        let modes = store.data.modes.map {
            ModeDTO(id: $0.id.uuidString, name: $0.name, symbol: $0.symbol, summary: summary(of: $0))
        }
        let apps = store.data.settings.quickApps.map { AppDTO(name: $0, running: MacActions.isRunning($0)) }
        return MacDTO(name: PhoneLink.shared.macName, cpu: finite(stats.cpu), memory: finite(stats.memory),
                      memoryUsedGB: finite(stats.memoryUsedGB), memoryTotalGB: finite(stats.memoryTotalGB),
                      disk: finite(stats.disk), diskFreeGB: finite(stats.diskFreeGB), uptime: finite(stats.uptime),
                      volume: volume, ip: ip, modes: modes, apps: apps,
                      canControl: MacControl.canControl, canSeeScreen: MacControl.canSeeScreen)
    }

    private static func macAction(_ params: JSONValue) async throws -> String {
        let name = (params["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch params["action"]?.string ?? "" {
        case "lock": return await MacActions.lockScreen()
        case "sleepDisplay": return await MacActions.sleepDisplay()
        case "darkMode": return await MacActions.toggleDarkMode()
        case "screenshot": return await MacActions.saveScreenshot()
        case "mute": return await MacActions.setMuted(true)
        case "unmute": return await MacActions.setMuted(false)
        case "volume":
            guard let level = params["value"]?.int else { throw LinkError("A volume needs a number.") }
            return await MacActions.setVolume(level)
        case "openApp":
            guard !name.isEmpty else { throw LinkError("Which app?") }
            return await MacActions.openApp(name)
        case "quitApp":
            guard !name.isEmpty else { throw LinkError("Which app?") }
            return await MacActions.quitApp(name)
        case "runMode":
            let id = try uuid(params, "id")
            guard let mode = AppStore.shared.data.modes.first(where: { $0.id == id }) else {
                throw LinkError("That mode no longer exists.")
            }
            return await MacActions.run(mode)
        case "sleep": return await MacActions.power("sleep")
        case "restart": return await MacActions.power("restart")
        case "shutDown": return await MacActions.power("shut down")
        case "emptyTrash": return await MacActions.emptyTrash()
        default: throw LinkError("Unknown Mac action.")
        }
    }

    // MARK: Music

    static func music(refresh: Bool) async -> MusicDTO {
        let spotify = SpotifyService.shared
        if refresh, spotify.isConnected {
            await spotify.refresh()
        }
        let status: String
        switch spotify.status {
        case .notConnected: status = "notConnected"
        case .notRunning: status = "notRunning"
        case .stopped: status = "stopped"
        case .active: status = "active"
        case .denied: status = "denied"
        }
        var track: TrackDTO? = nil
        if let now = spotify.now {
            track = TrackDTO(id: now.trackID, name: now.name, artist: now.artist, album: now.album,
                             artworkURL: now.artworkURL, duration: finite(now.duration), position: finite(now.position),
                             playing: now.isPlaying, volume: now.volume, shuffling: now.shuffling, repeating: now.repeating)
        }
        let recent = AppStore.shared.data.plays.suffix(25).reversed().map { play in
            PlayDTO(id: play.id.uuidString, name: play.name, artist: play.artist, artworkURL: play.artworkURL,
                    date: play.date.timeIntervalSince1970)
        }
        return MusicDTO(status: status, track: track, recent: Array(recent))
    }

    private static func musicAction(_ params: JSONValue) async throws {
        let spotify = SpotifyService.shared
        let value = params["value"]
        // A control that didn't take effect is reported, never passed off as done.
        func done(_ worked: Bool) throws {
            if !worked { throw LinkError(spotify.problem ?? "Spotify didn't respond to that.") }
        }
        switch params["action"]?.string ?? "" {
        case "connect":
            spotify.connect()
            await spotify.refresh()
        case "open":
            await MacActions.openApp("Spotify")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            spotify.connect()
            await spotify.refresh()
        case "toggle": try done(await spotify.toggle())
        case "play": try done(await spotify.play())
        case "pause": try done(await spotify.pause())
        case "next": try done(await spotify.next())
        case "previous": try done(await spotify.previous())
        case "seek":
            guard let seconds = value?.double else { throw LinkError("Seek needs a position.") }
            try done(await spotify.seek(to: seconds))
        case "volume":
            guard let level = value?.int else { throw LinkError("A volume needs a number.") }
            try done(await spotify.setVolume(level))
        case "shuffle":
            guard let on = value?.bool else { throw LinkError("Shuffle needs on or off.") }
            try done(await spotify.setShuffling(on))
        case "repeat":
            guard let on = value?.bool else { throw LinkError("Repeat needs on or off.") }
            try done(await spotify.setRepeating(on))
        default: throw LinkError("Unknown music action.")
        }
    }

    // MARK: Mail

    static func mailbox() async -> MailboxDTO {
        let gmail = GmailService.shared
        guard gmail.isConnected else {
            return MailboxDTO(connected: false, needsSignIn: false, unread: nil, messages: [], problem: nil)
        }
        do {
            let found = try await gmail.fetch(query: AppStore.shared.data.settings.mailQuery, limit: 25)
            await gmail.checkConnection()
            let messages = found.map { message in
                MailDTO(id: message.id, from: message.from, subject: message.subject, snippet: message.snippet,
                        date: message.date?.timeIntervalSince1970, unread: message.isUnread)
            }
            return MailboxDTO(connected: true, needsSignIn: false, unread: gmail.unreadCount, messages: messages, problem: nil)
        } catch {
            return MailboxDTO(connected: true, needsSignIn: gmail.needsSignIn, unread: nil, messages: [],
                              problem: error.localizedDescription)
        }
    }

    // MARK: Screen

    private static func requireScreen() throws {
        guard PhoneLink.shared.allowsScreen else {
            throw LinkError("Seeing and controlling the screen from another device is switched off on this Mac, in Life Dashboard's Settings, under iPhone.")
        }
        try PhoneAnywhere.allowRemote()
    }

    // MARK: Security camera

    private static func requireCamera() throws {
        guard PhoneLink.shared.allowsCamera else {
            throw LinkError("Seeing the security camera from another device is switched off on this Mac, in Life Dashboard's Settings, under iPhone.")
        }
        // Only needs the switch, not the screen: the camera doesn't care whether the
        // screen is locked, so this doesn't wake the display or start a remote session.
        try PhoneAnywhere.allowAway()
    }

    private static func screenAction(_ params: JSONValue) async throws {
        let command = try ScreenCommand.parse(params)
        func coordinate(_ place: ScreenCommand.Place) -> [Double] {
            switch place {
            case .fraction(let fx, let fy): return MacControl.shared.coordinate(fractionX: fx, fractionY: fy)
            case .pixel(let x, let y): return [x, y]
            }
        }
        var input: [String: Any] = [:]
        if let at = command.at {
            input["coordinate"] = coordinate(at)
        }
        let member: String
        switch command.kind {
        case .click: member = "left_click"
        case .doubleClick: member = "double_click"
        case .rightClick: member = "right_click"
        case .move: member = "mouse_move"
        case .drag:
            member = "left_click_drag"
            guard let from = command.at, let to = command.to else { throw LinkError("A drag needs a start and an end.") }
            input["start_coordinate"] = coordinate(from)
            input["coordinate"] = coordinate(to)
        case .type:
            member = "type"
            input["text"] = command.text
        case .key:
            member = "key"
            input["text"] = command.text
        case .scroll:
            member = "scroll"
            input["scroll_direction"] = command.direction
            input["scroll_amount"] = command.amount
        }
        _ = try await MacControl.shared.perform(member, input)
    }
}
