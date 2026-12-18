import AppKit
import Network
import UserNotifications

/// The printer's MQTT port over TLS 1.2. The printer presents its own Bambu certificate, so it
/// isn't checked against public ones; the connection only ever goes to the address the user
/// typed, on their own network. TLS 1.3 is avoided because P2S firmware never answers it.
@MainActor
final class NetworkPrinterTransport: PrinterTransport {
    var onReceive: ((Data) -> Void)?
    var onReady: (() -> Void)?
    var onClose: ((String?) -> Void)?

    private let host: String
    private let port: UInt16
    private var connection: NWConnection?
    private var giveUp: DispatchWorkItem?

    init(host: String, port: UInt16 = 8883) {
        self.host = host
        self.port = port
    }

    func open() {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_verify_block(security, { _, _, complete in complete(true) }, .main)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let parameters = NWParameters(tls: tls, tcp: tcp)
        guard let port = NWEndpoint.Port(rawValue: port) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.connection === connection else { return }
                switch state {
                case .ready:
                    self.giveUp?.cancel()
                    self.onReady?()
                    self.receive()
                case .waiting(let error):
                    // Network.framework keeps waiting for a route; give it a few seconds.
                    if self.giveUp == nil {
                        let item = DispatchWorkItem { [weak self] in
                            MainActor.assumeIsolated { self?.fail(Self.describe(error, host: self?.host ?? "")) }
                        }
                        self.giveUp = item
                        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: item)
                    }
                case .failed(let error):
                    self.fail(Self.describe(error, host: self.host))
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data, !data.isEmpty { self.onReceive?(data) }
                if let error {
                    self.fail(Self.describe(error, host: self.host))
                } else if isComplete {
                    self.fail("The printer closed the connection.")
                } else {
                    self.receive()
                }
            }
        }
    }

    private func fail(_ reason: String) {
        giveUp?.cancel()
        giveUp = nil
        guard connection != nil else { return }
        connection?.cancel()
        connection = nil
        onClose?(reason)
    }

    func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    func close() {
        giveUp?.cancel()
        giveUp = nil
        connection?.cancel()
        connection = nil
    }

    static func describe(_ error: NWError, host: String) -> String {
        switch error {
        case .tls:
            return "The secure connection failed. On the printer, turn on LAN Only mode and Developer Mode."
        case .posix(let code) where code == .ECONNREFUSED:
            return "The printer at \(host) refused the connection. Is Developer Mode on?"
        case .posix(let code) where code == .ETIMEDOUT || code == .EHOSTUNREACH || code == .ENETUNREACH || code == .EHOSTDOWN:
            return "Can't reach a printer at \(host). Check it's on and on the same Wi-Fi."
        default:
            return "Can't connect to the printer: \(error.localizedDescription)"
        }
    }
}

/// The printer as the app sees it: setup, the live engine, the camera, and telling the user
/// when a print ends.
@MainActor
final class BambuPrinter: ObservableObject {
    static let shared = BambuPrinter()

    enum Camera: Equatable {
        case off
        case needsFFmpeg
        case needsLiveview
        case starting
        case live
        case failed(String)
    }

    @Published private(set) var link: PrinterEngine.Link = .off
    @Published private(set) var status = PrinterStatus()
    @Published private(set) var queue: [PrintJob] = []
    @Published private(set) var sending: (id: UUID, progress: Double)? = nil
    @Published private(set) var plateNeedsClearing = false
    @Published private(set) var camera: Camera = .off
    @Published private(set) var frame: NSImage? = nil
    @Published var notice: String? = nil

    let engine: PrinterEngine
    private var ffmpeg: Process?
    private var relay: CameraRelay?
    private var frameBuffer = Data()
    private var thumbnails: [String: NSImage] = [:]
    private let defaults = UserDefaults.standard

    private init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard/Printer", isDirectory: true)
        engine = PrinterEngine(folder: folder, makeTransport: { config in
            NetworkPrinterTransport(host: config.host.trimmingCharacters(in: .whitespaces))
        }, upload: { file, config, remoteName, progress in
            try await PrinterTransfer.upload(file: file, host: config.host.trimmingCharacters(in: .whitespaces),
                                             accessCode: config.accessCode, remoteName: remoteName, progress: progress)
        })
        engine.onChange = { [weak self] in self?.mirror() }
        engine.onEvent = { [weak self] event in self?.tell(event) }
        mirror()
    }

    // MARK: Setup

    var name: String { defaults.string(forKey: "printer.name").flatMap { $0.isEmpty ? nil : $0 } ?? "P2S" }
    var host: String { defaults.string(forKey: "printer.host") ?? "" }
    var serial: String { defaults.string(forKey: "printer.serial") ?? "" }
    var isSetUp: Bool { !host.isEmpty && !serial.isEmpty && Secrets.shared.has(.printerAccessCode) }

    var autoStart: Bool {
        get { engine.autoStart }
        set { engine.autoStart = newValue; objectWillChange.send() }
    }

    func start() {
        guard isSetUp, let code = Secrets.shared.get(.printerAccessCode) else { return }
        engine.configure(.init(host: host, serial: serial, accessCode: code, name: name))
    }

    func save(name: String, host: String, serial: String, accessCode: String?) {
        defaults.set(name.trimmingCharacters(in: .whitespaces), forKey: "printer.name")
        defaults.set(host.trimmingCharacters(in: .whitespaces), forKey: "printer.host")
        defaults.set(serial.trimmingCharacters(in: .whitespaces).uppercased(), forKey: "printer.serial")
        if let accessCode, !accessCode.trimmingCharacters(in: .whitespaces).isEmpty {
            Secrets.shared.set(.printerAccessCode, accessCode.trimmingCharacters(in: .whitespaces))
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        stopCamera()
        start()
        objectWillChange.send()
    }

    func forget() {
        stopCamera()
        engine.configure(nil)
        defaults.removeObject(forKey: "printer.host")
        defaults.removeObject(forKey: "printer.serial")
        Secrets.shared.set(.printerAccessCode, nil)
        objectWillChange.send()
    }

    func reconnect() { engine.reconnectNow() }

    // MARK: Commands

    func refresh() { engine.refresh() }
    func pause() { engine.pause() }
    func resume() { engine.resume() }
    func stop() { engine.stop() }
    func setLight(_ on: Bool) { engine.setLight(on) }
    func setSpeed(_ speed: PrinterStatus.Speed) { engine.setSpeed(speed) }

    // MARK: Queue

    var whyNotReady: String? { engine.whyNotReady }
    var nextJob: PrintJob? { engine.nextJob }

    func add(_ urls: [URL]) {
        var problems: [String] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                try engine.add(file: url, readEntry: ThreeMF.readEntry)
            } catch {
                problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        notice = problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    func update(_ id: UUID, _ change: (inout PrintJob) -> Void) { engine.update(id, change) }
    func remove(_ id: UUID) { engine.remove(id) }
    func move(_ id: UUID, by offset: Int) { engine.move(id, by: offset) }
    func moveToTop(_ id: UUID) { engine.moveToTop(id) }
    func requeue(_ id: UUID) { engine.requeue(id) }
    func clearFinished() { engine.clearFinished() }
    func confirmPlateClear() { engine.confirmPlateClear() }
    func startNext() { engine.startNext() }
    func printNow(_ id: UUID) { Task { await engine.start(id) } }

    func setPlate(_ plate: Int, for id: UUID) {
        engine.update(id) { job in
            job.plate = plate
            job.trayMapping = []
        }
        if let job = queue.first(where: { $0.id == id }) {
            let mapping = engine.mapping(for: job)
            engine.update(id) { $0.trayMapping = mapping }
        }
    }

    var allTrays: [PrinterStatus.Tray] {
        status.amsUnits.flatMap(\.trays).filter { !$0.isEmpty } + (status.externalSpool.map { [$0] } ?? [])
    }

    /// The plate picture Bambu Studio saved in the file.
    func thumbnail(for job: PrintJob) -> NSImage? {
        let key = "\(job.id)-\(job.plate)"
        if let cached = thumbnails[key] { return cached }
        let url = engine.storedURL(for: job)
        guard let data = ThreeMF.readEntry(url, "Metadata/plate_\(job.plate).png"), let image = NSImage(data: data) else { return nil }
        thumbnails[key] = image
        return image
    }

    // MARK: Camera

    /// Starts the picture when the Printer screen is showing; it stops when the screen goes.
    /// The secure part of the camera link is done here (TLS 1.2, like the status link), and
    /// ffmpeg is handed a plain stream on this Mac only, so it works with any ffmpeg build.
    func startCamera() {
        guard ffmpeg == nil, relay == nil, link == .online, let code = Secrets.shared.get(.printerAccessCode) else { return }
        guard let path = CameraStream.ffmpegPath else { camera = .needsFFmpeg; return }
        guard status.cameraURL != nil else { camera = .needsLiveview; return }
        camera = .starting
        let relay = CameraRelay(host: host.trimmingCharacters(in: .whitespaces))
        self.relay = relay
        relay.start { [weak self] port in
            guard let self, self.relay === relay else { return }
            guard let port else {
                self.relay = nil
                self.camera = .failed("Couldn't open a local port for the camera.")
                return
            }
            self.runFFmpeg(path: path, url: CameraStream.localURL(port: port, accessCode: code), accessCode: code)
        }
    }

    private func runFFmpeg(path: String, url: String, accessCode: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = CameraStream.arguments(url: url)
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        frameBuffer = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in self?.cameraBytes(data) }
        }
        process.terminationHandler = { [weak self] finished in
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Task { @MainActor in
                guard let self, self.ffmpeg === finished else { return }
                output.fileHandleForReading.readabilityHandler = nil
                self.ffmpeg = nil
                let relayProblem = self.relay?.problem
                self.relay?.stop()
                self.relay = nil
                self.camera = .failed(CameraStream.explain(message, accessCode: accessCode, relayProblem: relayProblem))
            }
        }
        do {
            try process.run()
            ffmpeg = process
        } catch {
            relay?.stop()
            relay = nil
            camera = .failed("Couldn't start ffmpeg: \(error.localizedDescription)")
        }
    }

    func stopCamera() {
        if let ffmpeg {
            self.ffmpeg = nil
            ffmpeg.terminate()
        }
        relay?.stop()
        relay = nil
        if camera != .needsFFmpeg { camera = .off }
        frame = nil
    }

    private func cameraBytes(_ data: Data) {
        frameBuffer += data
        if let last = CameraStream.takeFrames(from: &frameBuffer).last, let image = NSImage(data: last) {
            frame = image
            if camera != .live { camera = .live }
        }
    }

    // MARK: Keeping the screen up to date

    private func mirror() {
        link = engine.link
        if engine.status.updatedAt != status.updatedAt || engine.status.hasReport != status.hasReport {
            status = engine.status
        }
        if engine.queue != queue { queue = engine.queue }
        let newSending = engine.sending
        if newSending?.id != sending?.id || newSending?.progress != sending?.progress { sending = newSending }
        if engine.plateNeedsClearing != plateNeedsClearing { plateNeedsClearing = engine.plateNeedsClearing }
        if link != .online, ffmpeg != nil { stopCamera() }
    }

    private func tell(_ event: PrinterEngine.Event) {
        let title: String, body: String
        switch event {
        case .printStarted:
            return
        case .printFinished(let job):
            title = "\(name): print done"
            body = nextJob.map { "\(job) is finished. Next up: \($0.name). Clear the plate to start it." } ?? "\(job) is finished."
        case .printFailed(let job, let reason):
            title = "\(name): print failed"
            body = "\(job): \(reason)"
        case .sendFailed(let job, let reason):
            title = "\(name): couldn't start"
            body = "\(job): \(reason)"
        case .nextWaiting:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        TextLink.shared.printerNews("\(title). \(body)")
    }

    // MARK: For Joey, Home and the menu bar

    /// The short line on the Printer tile on Home.
    var homeDetail: String {
        guard isSetUp else { return "Add your Bambu Lab printer" }
        guard link == .online else { return link == .connecting || link == .off ? "Connecting" : "Not connected" }
        let s = status
        if s.state.isBusy { return "\(s.state.label), \(s.percent)%" }
        if plateNeedsClearing { return "Clear the plate" }
        let waiting = queue.filter { $0.status == .waiting }.count
        return waiting > 0 ? "\(waiting) in the queue" : s.state.label
    }

    var summary: String {
        guard isSetUp else { return "No printer is set up. It can be added on the Printer screen." }
        switch link {
        case .off, .connecting: return "\(name) is connecting."
        case .problem(let reason): return "\(name) isn't connected: \(reason)"
        case .online: break
        }
        var parts: [String] = []
        let s = status
        switch s.state {
        case .printing, .paused, .preparing:
            parts.append("\(name) is \(s.state.label.lowercased()) \(s.jobName ?? "a job"), \(s.percent)% done")
            if let minutes = s.remainingMinutes { parts.append("about \(Self.duration(minutes)) left") }
            if s.totalLayers > 0 { parts.append("layer \(s.layer) of \(s.totalLayers)") }
        default:
            parts.append("\(name) is \(s.state.label.lowercased())")
        }
        if let nozzle = s.nozzle, let bed = s.bed { parts.append("nozzle \(Int(nozzle))°C, bed \(Int(bed))°C") }
        let waiting = queue.filter { $0.status == .waiting }
        parts.append(waiting.isEmpty ? "the queue is empty" : "\(waiting.count) in the queue, next: \(waiting[0].name)")
        if plateNeedsClearing { parts.append("the plate needs clearing before the next print") }
        for problem in s.problems { parts.append(problem.text) }
        return parts.joined(separator: "; ") + "."
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

/// Listens on this Mac only (127.0.0.1) and passes each connection on to the printer's camera
/// port over TLS 1.2. ffmpeg talks plain RTSP to it; everything leaving the Mac is encrypted.
@MainActor
final class CameraRelay {
    private let host: String
    private var listener: NWListener?
    private var pairs: [(NWConnection, NWConnection)] = []
    private(set) var problem: String?

    init(host: String) { self.host = host }

    /// Calls back with the local port, or nil if it couldn't listen.
    func start(_ ready: @escaping (UInt16?) -> Void) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let listener = try? NWListener(using: parameters) else { ready(nil); return }
        self.listener = listener
        var answered = false
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.listener === listener else { return }
                switch state {
                case .ready:
                    if !answered { answered = true; ready(listener.port?.rawValue) }
                case .failed:
                    if !answered { answered = true; ready(nil) }
                default:
                    break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] inbound in
            MainActor.assumeIsolated { self?.accept(inbound) }
        }
        listener.start(queue: .main)
    }

    private func accept(_ inbound: NWConnection) {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_verify_block(security, { _, _, complete in complete(true) }, .main)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        let outbound = NWConnection(host: NWEndpoint.Host(host), port: 322, using: NWParameters(tls: tls, tcp: tcp))
        pairs.append((inbound, outbound))
        outbound.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed(let error) = state {
                    self?.problem = NetworkPrinterTransport.describe(error, host: self?.host ?? "")
                    inbound.cancel()
                }
            }
        }
        inbound.start(queue: .main)
        outbound.start(queue: .main)
        let localPort = listener?.port?.rawValue ?? 0
        let host = self.host
        pipe(from: inbound, to: outbound) { CameraStream.rewriteRequestLines($0, localPort: localPort, host: host) }
        pipe(from: outbound, to: inbound) { $0 }
    }

    private func pipe(from source: NWConnection, to destination: NWConnection, transform: @escaping (Data) -> Data) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                if let data, !data.isEmpty {
                    destination.send(content: transform(data), completion: .contentProcessed { _ in })
                }
                if isComplete || error != nil {
                    source.cancel()
                    destination.cancel()
                } else {
                    self?.pipe(from: source, to: destination, transform: transform)
                }
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for (a, b) in pairs { a.cancel(); b.cancel() }
        pairs = []
    }
}
