import Foundation

/// A byte pipe to the printer's MQTT port. On the Mac it's a TLS 1.2 connection
/// (`NetworkPrinterTransport`); tests use a plain socket.
@MainActor
protocol PrinterTransport: AnyObject {
    var onReceive: ((Data) -> Void)? { get set }
    var onReady: (() -> Void)? { get set }
    var onClose: ((String?) -> Void)? { get set }
    func open()
    func send(_ data: Data)
    func close()
}

/// Everything about one Bambu Lab printer except how it's drawn: the connection, the live
/// status, commands, and the print queue. Foundation only, so it can be tested anywhere.
@MainActor
final class PrinterEngine {
    struct Config: Equatable, Codable {
        var host: String
        var serial: String
        var accessCode: String
        var name: String = "P2S"

        var isComplete: Bool {
            !host.trimmingCharacters(in: .whitespaces).isEmpty
                && !serial.trimmingCharacters(in: .whitespaces).isEmpty
                && !accessCode.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    enum Link: Equatable {
        case off
        case connecting
        case online
        case problem(String)
    }

    enum Event: Equatable {
        case printFinished(name: String)
        case printFailed(name: String, reason: String)
        case printStarted(name: String)
        case sendFailed(name: String, reason: String)
        case nextWaiting(name: String)
    }

    typealias Uploader = (_ file: URL, _ config: Config, _ remoteName: String, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void

    // MARK: State

    private(set) var config: Config?
    private(set) var link: Link = .off
    private(set) var status = PrinterStatus()
    private(set) var queue: [PrintJob] = []
    /// The job being sent and how far along, 0 to 1.
    private(set) var sending: (id: UUID, progress: Double)? = nil
    /// After a print ends, the plate has a part on it until someone says otherwise.
    private(set) var plateNeedsClearing = false
    /// Start the next job by itself once the plate is clear and the printer is free.
    var autoStart = false { didSet { save() } }
    private(set) var lastMessageAt: Date? = nil

    var onChange: (() -> Void)?
    var onEvent: ((Event) -> Void)?

    // MARK: Plumbing

    private let folder: URL
    private let makeTransport: (Config) -> PrinterTransport
    private let upload: Uploader
    private var transport: PrinterTransport?
    private var session = MQTTSession()
    private var sequence = 1
    private var heartbeat: Task<Void, Never>?
    private var reconnect: Task<Void, Never>?
    private var retryDelay: UInt64 = 3
    private var pendingStart: (id: UUID, deadline: Date)? = nil
    private var stopRequested = false
    private var lastState: PrinterStatus.State = .offline

    /// How long to wait for the printer to show it has started after the start command.
    var startTimeout: TimeInterval = 120
    /// The heartbeat's tick; shorter in tests.
    var tick: UInt64 = 10_000_000_000

    init(folder: URL, makeTransport: @escaping (Config) -> PrinterTransport, upload: @escaping Uploader) {
        self.folder = folder
        self.makeTransport = makeTransport
        self.upload = upload
        load()
    }

    // MARK: Connecting

    func configure(_ new: Config?) {
        config = new
        disconnect()
        guard let new, new.isComplete else {
            link = .off
            changed()
            return
        }
        connect(new)
    }

    func reconnectNow() {
        guard let config, config.isComplete else { return }
        retryDelay = 3
        disconnect()
        connect(config)
    }

    private func connect(_ config: Config) {
        link = .connecting
        changed()
        let transport = makeTransport(config)
        self.transport = transport
        transport.onReady = { [weak self, weak transport] in
            guard let self, let transport, transport === self.transport else { return }
            let hello = self.session.open(clientID: "lifedashboard-\(UUID().uuidString.prefix(8))",
                                          username: "bblp", password: config.accessCode, keepAlive: 60)
            transport.send(hello)
        }
        transport.onReceive = { [weak self, weak transport] data in
            guard let self, let transport, transport === self.transport else { return }
            self.received(data)
        }
        transport.onClose = { [weak self, weak transport] reason in
            guard let self, let transport, transport === self.transport else { return }
            self.lost(reason ?? "The printer closed the connection.")
        }
        transport.open()
    }

    private func disconnect() {
        heartbeat?.cancel()
        heartbeat = nil
        reconnect?.cancel()
        reconnect = nil
        if let transport {
            transport.onReceive = nil
            transport.onClose = nil
            transport.onReady = nil
            if session.isConnected { transport.send(MQTTPacket.disconnectPacket) }
            transport.close()
        }
        transport = nil
        session = MQTTSession()
    }

    private func lost(_ reason: String) {
        disconnect()
        link = .problem(reason)
        status = PrinterStatus()
        changed()
        guard let config else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 60)
        reconnect = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled, let self, self.config == config else { return }
            self.connect(config)
        }
    }

    private func received(_ data: Data) {
        let events: [MQTTSession.Event]
        do {
            events = try session.receive(data)
        } catch {
            lost("The printer sent something unreadable.")
            return
        }
        for event in events {
            switch event {
            case .connected:
                guard let config else { return }
                retryDelay = 3
                transport?.send(session.subscribe("device/\(config.serial)/report"))
                publish(["pushing": ["sequence_id": nextSequence(), "command": "pushall"]])
                publish(["info": ["sequence_id": nextSequence(), "command": "get_version"]])
                link = .online
                startHeartbeat()
                changed()
            case .refused(let code):
                let reason = code == 4 || code == 5
                    ? "The printer didn't accept the access code. Check it on the printer's screen."
                    : "The printer refused the connection (code \(code)). Is Developer Mode on?"
                // Wrong details won't fix themselves: don't retry.
                disconnect()
                link = .problem(reason)
                changed()
            case .message(_, let payload):
                lastMessageAt = Date()
                if status.merge(json: payload) {
                    statusChanged()
                    changed()
                }
            case .subscribed, .pong:
                break
            }
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: self?.tick ?? 10_000_000_000)
                guard !Task.isCancelled, let self else { return }
                ticks += 1
                // Keep-alive is 60 s; ping every third tick.
                if ticks % 3 == 0 { self.transport?.send(MQTTPacket.pingPacket) }
                self.checkPendingStart()
                if let last = self.lastMessageAt {
                    let quiet = Date().timeIntervalSince(last)
                    if quiet > Double(self.tick) / 1e9 * 18 {
                        self.lost("The printer stopped sending updates.")
                        return
                    } else if quiet > Double(self.tick) / 1e9 * 9 {
                        self.refresh()
                    }
                }
            }
        }
    }

    private func nextSequence() -> String {
        sequence += 1
        return String(sequence)
    }

    @discardableResult
    private func publish(_ message: [String: Any]) -> Bool {
        guard let config, let transport, session.isConnected,
              let packet = session.publish("device/\(config.serial)/request", json: message) else { return false }
        transport.send(packet)
        return true
    }

    // MARK: Commands

    /// Asks for the full status again.
    func refresh() {
        publish(["pushing": ["sequence_id": nextSequence(), "command": "pushall"]])
    }

    func pause() { publish(["print": ["sequence_id": nextSequence(), "command": "pause"]]) }
    func resume() { publish(["print": ["sequence_id": nextSequence(), "command": "resume"]]) }

    func stop() {
        stopRequested = true
        publish(["print": ["sequence_id": nextSequence(), "command": "stop"]])
    }

    func setLight(_ on: Bool) {
        publish(["system": [
            "sequence_id": nextSequence(), "command": "ledctrl", "led_node": "chamber_light",
            "led_mode": on ? "on" : "off", "led_on_time": 500, "led_off_time": 500,
            "loop_times": 0, "interval_time": 0,
        ] as [String: Any]])
    }

    func setSpeed(_ speed: PrinterStatus.Speed) {
        publish(["print": ["sequence_id": nextSequence(), "command": "print_speed", "param": String(speed.rawValue)]])
    }

    // MARK: Reacting to the printer

    private func statusChanged() {
        let state = status.state
        defer { lastState = state }

        if let pending = pendingStart, state == .preparing || state == .printing {
            pendingStart = nil
            update(pending.id) { job in
                job.status = .printing
                job.startedAt = Date()
                job.message = nil
            }
            if let job = queue.first(where: { $0.id == pending.id }) { onEvent?(.printStarted(name: job.name)) }
            plateNeedsClearing = false
            stopRequested = false
            save()
        }

        let wasBusy = lastState.isBusy
        guard wasBusy, !state.isBusy, state != .offline else {
            if !wasBusy, state == .finished || state == .failed, lastState == .offline, !hasPrintingJob {
                // First word since connecting: a finished print may still be on the plate.
                if !plateNeedsClearing { plateNeedsClearing = true; save() }
            }
            return
        }

        // A print just ended, finished or not: something is probably on the plate.
        plateNeedsClearing = true
        let printing = queue.firstIndex { $0.status == .printing }
        if state == .finished {
            if let i = printing {
                queue[i].copiesDone += 1
                queue[i].finishedAt = Date()
                if queue[i].copiesDone < queue[i].copies {
                    queue[i].status = .waiting
                    queue[i].message = "\(queue[i].copiesDone) of \(queue[i].copies) printed"
                } else {
                    queue[i].status = .done
                    queue[i].message = nil
                }
                onEvent?(.printFinished(name: queue[i].name))
            } else {
                onEvent?(.printFinished(name: status.jobName ?? "Your print"))
            }
        } else if state == .failed || state == .idle {
            let reason = stopRequested ? "Stopped" : (status.problems.first?.text ?? "The printer reported a failure.")
            if let i = printing {
                queue[i].status = stopRequested ? .cancelled : .failed
                queue[i].finishedAt = Date()
                queue[i].message = reason
            }
            if !stopRequested {
                onEvent?(.printFailed(name: printing.map { queue[$0].name } ?? status.jobName ?? "Your print", reason: reason))
            }
            stopRequested = false
        }
        save()
        if let next = nextJob {
            onEvent?(.nextWaiting(name: next.name))
        }
    }

    private var hasPrintingJob: Bool { queue.contains { $0.status == .printing || $0.status == .starting } }

    private func checkPendingStart() {
        guard let pending = pendingStart, Date() > pending.deadline else { return }
        pendingStart = nil
        update(pending.id) { job in
            job.status = .failed
            job.message = "The printer didn't start it. Check the printer's screen for a message."
        }
        if let job = queue.first(where: { $0.id == pending.id }) {
            onEvent?(.sendFailed(name: job.name, reason: "the printer didn't start it"))
        }
        save()
        changed()
    }

    // MARK: Queue

    var nextJob: PrintJob? { queue.first { $0.status == .waiting } }

    /// Whether a job can be started right now, and if not, why.
    var whyNotReady: String? {
        if link != .online { return "The printer isn't connected." }
        if sending != nil || pendingStart != nil { return "A file is on its way to the printer." }
        if status.state.isBusy { return "The printer is busy." }
        if plateNeedsClearing { return "Clear the plate first." }
        return nil
    }

    private var filesFolder: URL { folder.appendingPathComponent("Files", isDirectory: true) }
    private var queueFile: URL { folder.appendingPathComponent("queue.json") }

    /// Adds a sliced .3mf to the end of the queue, keeping a copy of it.
    @discardableResult
    func add(file: URL, readEntry: (URL, String) -> Data?) throws -> PrintJob {
        let data = try Data(contentsOf: file)
        let entries = ThreeMF.entries(of: data)
        guard !entries.isEmpty else { throw ThreeMF.Problem(message: "That doesn't look like a .3mf file.") }
        let plates = try ThreeMF.plates(entries: entries, sliceInfo: readEntry(file, "Metadata/slice_info.config"))
        try FileManager.default.createDirectory(at: filesFolder, withIntermediateDirectories: true)
        var job = PrintJob(name: Self.displayName(file.lastPathComponent), storedFile: "")
        let stored = filesFolder.appendingPathComponent("\(job.id.uuidString).3mf")
        try data.write(to: stored)
        job.storedFile = stored.lastPathComponent
        job.plates = plates
        job.plate = plates.first?.index ?? 1
        job.trayMapping = mapping(for: job)
        queue.append(job)
        save()
        changed()
        if autoStart && whyNotReady == nil && nextJob?.id == job.id { startNext() }
        return job
    }

    func storedURL(for job: PrintJob) -> URL { filesFolder.appendingPathComponent(job.storedFile) }

    static func displayName(_ fileName: String) -> String {
        var name = fileName
        for suffix in [".gcode.3mf", ".3mf"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            break
        }
        return name.replacingOccurrences(of: "_", with: " ")
    }

    /// The tray choice for a job's filaments, from what's loaded now.
    func mapping(for job: PrintJob) -> [Int] {
        let trays = status.amsUnits.flatMap(\.trays) + (status.externalSpool.map { [$0] } ?? [])
        return ThreeMF.autoMapping(for: job.currentPlate?.filaments ?? [], trays: trays, active: status.activeTrayID)
    }

    func update(_ id: UUID, _ change: (inout PrintJob) -> Void) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        change(&queue[i])
        save()
        changed()
    }

    func remove(_ id: UUID) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        guard queue[i].status != .sending, queue[i].status != .starting, queue[i].status != .printing else { return }
        let job = queue.remove(at: i)
        try? FileManager.default.removeItem(at: storedURL(for: job))
        save()
        changed()
    }

    func move(_ id: UUID, by offset: Int) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(i + offset, 0), queue.count - 1)
        guard target != i else { return }
        let job = queue.remove(at: i)
        queue.insert(job, at: target)
        save()
        changed()
    }

    func moveToTop(_ id: UUID) {
        guard let i = queue.firstIndex(where: { $0.id == id }), i > 0 else { return }
        move(id, by: -i)
    }

    func clearFinished() {
        for job in queue where job.status.isFinished {
            try? FileManager.default.removeItem(at: storedURL(for: job))
        }
        queue.removeAll { $0.status.isFinished }
        save()
        changed()
    }

    func requeue(_ id: UUID) {
        update(id) { job in
            job.status = .waiting
            job.message = nil
            job.copiesDone = 0
        }
    }

    func confirmPlateClear() {
        plateNeedsClearing = false
        save()
        changed()
        if autoStart { startNext() }
    }

    func startNext() {
        guard let next = nextJob else { return }
        Task { await start(next.id) }
    }

    /// Sends a job to the printer and starts it.
    func start(_ id: UUID) async {
        guard let config, let job = queue.first(where: { $0.id == id }) else { return }
        if let reason = whyNotReady {
            update(id) { $0.message = reason }
            return
        }
        let remoteName = ThreeMF.printerFileName(for: job.name)
        sending = (id, 0)
        update(id) { $0.status = .sending; $0.message = nil }
        do {
            try await upload(storedURL(for: job), config, remoteName) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, self.sending?.id == id else { return }
                    self.sending = (id, fraction)
                    self.changed()
                }
            }
        } catch {
            sending = nil
            let reason = error.localizedDescription
            update(id) { $0.status = .failed; $0.message = reason }
            onEvent?(.sendFailed(name: job.name, reason: reason))
            return
        }
        sending = nil
        var current = queue.first(where: { $0.id == id }) ?? job
        if current.trayMapping.isEmpty { current.trayMapping = mapping(for: current) }
        let hasAMS = !status.amsUnits.isEmpty
        let command = PrinterTransfer.startCommand(job: current, remoteName: remoteName, sequence: sequence + 1, hasAMS: hasAMS)
        sequence += 1
        guard publish(command) else {
            update(id) { $0.status = .failed; $0.message = "Lost the printer just before starting. The file is on it; try again." }
            return
        }
        pendingStart = (id, Date().addingTimeInterval(startTimeout))
        update(id) { $0.status = .starting; $0.trayMapping = current.trayMapping }
    }

    // MARK: Saving

    private struct Saved: Codable {
        var jobs: [PrintJob]
        var plateNeedsClearing: Bool
        var autoStart: Bool
    }

    private func load() {
        guard let data = try? Data(contentsOf: queueFile),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        queue = saved.jobs.map { job in
            var job = job
            // Anything mid-way when the app quit is unknown now.
            if job.status == .sending || job.status == .starting {
                job.status = .waiting
                job.message = "Interrupted. Start it again when ready."
            }
            return job
        }
        plateNeedsClearing = saved.plateNeedsClearing
        autoStart = saved.autoStart
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = Saved(jobs: queue, plateNeedsClearing: plateNeedsClearing, autoStart: autoStart)
        if let data = try? JSONEncoder().encode(saved) {
            try? data.write(to: queueFile, options: .atomic)
        }
    }

    private func changed() {
        onChange?()
    }
}
