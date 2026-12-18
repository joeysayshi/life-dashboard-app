import SwiftUI
import Network
import SystemConfiguration
import CoreImage
import CoreImage.CIFilterBuiltins

/// An iPhone that has been paired with this Mac.
struct PairedDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// The key shared with this phone, base64url.
    var key: String
    var addedAt: Date
    var lastSeen: Date?
    /// False until the phone has made its first request with the key.
    var confirmed: Bool
    /// "browser" for a web browser paired through the remote page; missing for an iPhone.
    var kind: String? = nil

    /// A browser may only see and control the screen; the iPhone app may use everything.
    var isBrowser: Bool { kind == "browser" }
}

/// The Mac's end of the link to the iPhone app.
///
/// When switched on, it listens on one port for the phone. Every request must be sealed with
/// a key that only a paired phone holds; anything else gets a bare "401" and nothing more.
/// It is off until an iPhone is paired, and can be switched off again at any time.
final class PhoneLink: ObservableObject {
    static let shared = PhoneLink()

    enum Status: Equatable {
        case off
        case starting
        case listening
        case failed(String)
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var devices: [PairedDevice] = []
    /// The pairing code being shown right now, if the pairing sheet is open.
    @Published private(set) var offer: PairingOffer? = nil

    let port = LinkSpec.defaultPort
    let macName: String

    private var listener: NWListener?
    /// After an update the old copy can still hold the port for a few seconds; keep trying.
    private var retries = 0
    private var retryTask: Task<Void, Never>?
    private let queue = DispatchQueue(label: "com.joey.LifeDashboard.phonelink")
    private let fileURL: URL

    // Read on the listener's queue, written on the main thread.
    private let lock = NSLock()
    private var keyTable: [String: Data] = [:]
    private var browserIDs: Set<String> = []
    // Only touched on the listener's queue.
    private var gate = LinkGate()

    private init() {
        macName = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
        fileURL = AppStore.shared.folderURL.appendingPathComponent("devices.json")
        if let raw = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            // Pairings that were never completed don't survive a restart.
            devices = ((try? decoder.decode([PairedDevice].self, from: raw)) ?? []).filter { $0.confirmed }
        }
        rebuildKeys()
        if isOn { startListening() }
    }

    // MARK: Switching on and off

    var isOn: Bool {
        UserDefaults.standard.bool(forKey: "phoneLinkOn")
    }

    /// Whether the iPhone may see and control the screen.
    var allowsScreen: Bool {
        get { UserDefaults.standard.object(forKey: "phoneLinkScreen") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "phoneLinkScreen")
            objectWillChange.send()
        }
    }

    /// Whether the iPhone may see the security camera and arm or disarm it.
    var allowsCamera: Bool {
        get { UserDefaults.standard.object(forKey: "phoneLinkCamera") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "phoneLinkCamera")
            objectWillChange.send()
        }
    }

    /// Call on the main thread.
    func setOn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "phoneLinkOn")
        if on {
            startListening()
        } else {
            stopListening()
            status = .off
        }
    }

    private func startListening() {
        stopListening()
        status = .starting
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            status = .failed("Port \(port) isn't usable.")
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: endpointPort)
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async { self?.listenerChanged(state, for: listener) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            status = .failed("Couldn't start listening: \(error.localizedDescription)")
        }
    }

    private func stopListening() {
        retryTask?.cancel()
        retryTask = nil
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
    }

    private func listenerChanged(_ state: NWListener.State, for source: NWListener) {
        guard source === listener else { return }
        switch state {
        case .ready:
            retries = 0
            status = .listening
        case .failed(let error), .waiting(let error):
            let text = "\(error)"
            if text.contains("48") || text.lowercased().contains("in use") {
                retries += 1
                // Every 3 seconds for the first minute, then every 15 seconds, for as long as it's on.
                let wait: Double = retries <= 20 ? 3 : 15
                status = .failed(retries <= 20
                    ? "Waiting for port \(port): the previous copy of Life Dashboard is still closing."
                    : "Port \(port) is being used by something else on this Mac. If another copy of Life Dashboard is open, quit it; this one keeps trying.")
                stopListening()
                retryTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(wait))
                    guard let self, !Task.isCancelled, self.isOn, self.listener == nil else { return }
                    self.startListening()
                }
            } else {
                status = .failed("Couldn't listen for the iPhone: \(error.localizedDescription)")
            }
        case .cancelled:
            status = .off
        default:
            break
        }
    }

    // MARK: Paired phones

    private func rebuildKeys() {
        var table: [String: Data] = [:]
        var browsers: Set<String> = []
        for device in devices {
            if let key = Base64URL.decode(device.key), key.count == 32 {
                table[device.id] = key
                if device.isBrowser { browsers.insert(device.id) }
            }
        }
        lock.lock()
        keyTable = table
        browserIDs = browsers
        lock.unlock()
    }

    private func isBrowser(_ device: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return browserIDs.contains(device)
    }

    private func key(for device: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return keyTable[device]
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let raw = try? encoder.encode(devices) else { return }
        try? raw.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Makes a new identity and key for a phone (or a web browser) and shows them as a pairing code.
    @MainActor
    func beginPairing(browser: Bool = false) {
        cancelPendingOffer()
        let device = PairedDevice(id: LinkCodec.newDeviceID(), name: browser ? "Web browser" : "iPhone",
                                  key: Base64URL.encode(LinkCodec.newKey()),
                                  addedAt: Date(), lastSeen: nil, confirmed: false, kind: browser ? "browser" : nil)
        devices.append(device)
        rebuildKeys()
        save()
        offer = PairingOffer(v: LinkSpec.version, name: macName, hosts: PhoneLink.hosts(), port: port,
                             device: device.id, key: device.key)
        if !isOn { setOn(true) }
    }

    /// Called when the pairing sheet closes. A code nobody used is thrown away.
    @MainActor
    func endPairing() {
        cancelPendingOffer()
        offer = nil
    }

    @MainActor
    private func cancelPendingOffer() {
        guard let offer else { return }
        if let device = devices.first(where: { $0.id == offer.device }), !device.confirmed {
            devices.removeAll { $0.id == device.id }
            rebuildKeys()
            save()
        }
    }

    /// True once the phone holding the code on screen has connected.
    var offerWasAccepted: Bool {
        guard let offer else { return false }
        return devices.first { $0.id == offer.device }?.confirmed ?? false
    }

    @MainActor
    func remove(_ id: String) {
        devices.removeAll { $0.id == id }
        rebuildKeys()
        save()
        queue.async { self.gate.forget(id) }
        if offer?.device == id { offer = nil }
    }

    @MainActor
    func rename(_ id: String, to name: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty, let index = devices.firstIndex(where: { $0.id == id }), devices[index].name != trimmed else { return }
        devices[index].name = trimmed
        save()
    }

    @MainActor
    private func noteSeen(_ id: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        let wasConfirmed = devices[index].confirmed
        // The time is only written every minute or so; a phone polls every few seconds.
        if wasConfirmed, let last = devices[index].lastSeen, now.timeIntervalSince(last) < 60 { return }
        devices[index].confirmed = true
        devices[index].lastSeen = now
        save()
    }

    // MARK: Where the phone can find this Mac

    /// The Mac's Bonjour name ("Joeys-Mac-mini.local") first, then its current addresses.
    static func hosts() -> [String] {
        var out: [String] = []
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String?, !local.isEmpty {
            out.append("\(local).local")
        }
        for address in addresses() where !out.contains(address) {
            out.append(address)
        }
        return out
    }

    /// IPv4 addresses of the interfaces that are up, home-network ones first.
    static func addresses() -> [String] {
        interfaces().map { $0.address }
    }

    /// The same addresses, each with the name of the network interface it belongs to ("en0", "utun4").
    static func interfaces() -> [(address: String, interface: String)] {
        var found: [(address: String, interface: String)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let interface = current.pointee
            cursor = interface.ifa_next
            guard let address = interface.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            guard status == 0 else { continue }
            let text = String(cString: host)
            if text.hasPrefix("169.254.") || found.contains(where: { $0.address == text }) { continue }
            found.append((text, String(cString: interface.ifa_name)))
        }
        func rank(_ address: String) -> Int {
            if address.hasPrefix("192.168.") || address.hasPrefix("10.") { return 0 }
            if address.hasPrefix("172.") { return 1 }
            return 2
        }
        return found.sorted { rank($0.address) < rank($1.address) }
    }

    enum HostKind {
        /// The Mac's Bonjour name.
        case name
        /// An address on the home network.
        case home
        /// An address on a VPN's tunnel, such as Tailscale.
        case vpn
        /// An address from a mobile carrier (a USB modem or hotspot). Nothing outside can reach it.
        case carrier
        case other
    }

    /// What sort of address this is. `interface` is the network interface it was found on, when known.
    static func kind(ofHost host: String, interface: String? = nil) -> HostKind {
        if host.hasSuffix(".local") { return .name }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return .other }
        // VPNs put their addresses on tunnel interfaces; that is what tells a Tailscale address
        // apart from a mobile carrier's, which come from the same 100.64.0.0/10 range.
        let tunnel = interface.map { name in
            ["utun", "tun", "tap", "ipsec", "ppp", "wg", "feth", "zt"].contains { name.hasPrefix($0) }
        }
        let shared = parts[0] == 100 && (64...127).contains(parts[1])
        if tunnel == true { return .vpn }
        if shared { return tunnel == nil ? .vpn : .carrier }
        if parts[0] == 192, parts[1] == 168 { return .home }
        if parts[0] == 10 { return .home }
        if parts[0] == 172, (16...31).contains(parts[1]) { return .home }
        return .other
    }

    /// Every address a browser could be given, with what sort it is.
    static func hostChoices() -> [(host: String, kind: HostKind)] {
        var out: [(host: String, kind: HostKind)] = []
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String?, !local.isEmpty {
            out.append(("\(local).local", .name))
        }
        for entry in interfaces() where !out.contains(where: { $0.host == entry.address }) {
            out.append((entry.address, kind(ofHost: entry.address, interface: entry.interface)))
        }
        return out
    }

    /// The link a browser opens to pair, for the pairing on screen and the chosen address.
    func browserLink(host: String) -> String? {
        guard let offer else { return nil }
        return BrowserLink.url(host: host, port: port, device: offer.device, key: offer.key)
    }

    /// Where the iPhone app's Xcode project is kept.
    static var phoneProject: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/LifeDashboardPhone/LifeDashboardPhone.xcodeproj")
    }

    /// Opens the iPhone app's project in Xcode. Returns false if it isn't there.
    @discardableResult
    static func openPhoneProject() -> Bool {
        guard FileManager.default.fileExists(atPath: phoneProject.path) else { return false }
        return NSWorkspace.shared.open(phoneProject)
    }

    /// The pairing code as a QR image.
    static func qrImage(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    // MARK: Connections (on the listener's queue)

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        // Nothing legitimate takes this long; a stuck or idle connection is dropped.
        queue.asyncAfter(deadline: .now() + 120) {
            connection.cancel()
        }
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var buffer = buffer
            if let data { buffer.append(data) }
            let ended = isComplete || error != nil

            switch HTTPParse.parse(buffer) {
            case .needMore:
                if ended {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            case .invalid:
                // Seen in Xcode's console only. No request body or key is ever printed.
                let start = buffer.prefix(4).map { String(format: "%02x", $0) }.joined(separator: " ")
                print("PhoneLink: not an HTTP request (starts \(start)) from \(connection.endpoint)")
                self.reply(connection, 400)
            case .tooLarge:
                self.reply(connection, 413)
            case .head(let head):
                let have = buffer.count - head.headLength
                if have < head.contentLength {
                    if ended {
                        connection.cancel()
                    } else {
                        self.receive(on: connection, buffer: buffer)
                    }
                } else {
                    let start = buffer.startIndex + head.headLength
                    let body = buffer.subdata(in: start..<(start + head.contentLength))
                    self.route(head, body, connection)
                }
            }
        }
    }

    /// Carries out one checked request and seals nothing: the caller seals the answer.
    @MainActor
    private func answer(_ request: LinkRequest, device: String) async -> LinkResponse {
        noteSeen(device)
        do {
            if isBrowser(device), !PhoneRPC.browserMethods.contains(request.method) {
                throw LinkError("A paired browser can only see and control the screen.")
            }
            let result = try await PhoneRPC.handle(request.method, request.params, device: device)
            return LinkResponse(id: request.id, ok: true, result: result, error: nil)
        } catch {
            return LinkResponse(id: request.id, ok: false, result: nil, error: error.localizedDescription)
        }
    }

    /// A request that came through the away-from-home relay (RemoteRelay). It goes through exactly
    /// the same gate as one over Wi-Fi: the pairing key, the replay guard and the same answers.
    /// Only /hello and /rpc; the web page is never served this way.
    func relayed(path: String, device: String?, body: Data) async -> (status: Int, body: Data) {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.listener != nil, path == "/hello" || path == "/rpc" else {
                    continuation.resume(returning: (503, Data()))
                    return
                }
                var headers: [String: String] = [:]
                if let device { headers[LinkSpec.deviceHeader.lowercased()] = device }
                let head = HTTPHead(method: path == "/hello" ? "GET" : "POST", target: path, headers: headers,
                                    headLength: 0, contentLength: body.count)
                let decision = self.gate.decide(head: head, body: body, macName: self.macName,
                                                now: Date().timeIntervalSince1970) { device in
                    self.key(for: device)
                }
                switch decision {
                case .reply(let status, _, let bytes):
                    continuation.resume(returning: (status, bytes))
                case .run(let request, let device, let key):
                    Task { @MainActor in
                        // Through the relay: Flick says no (files only go straight across the Wi-Fi).
                        let finished = await FlickStation.$overRelay.withValue(true) {
                            await self.answer(request, device: device)
                        }
                        self.queue.async {
                            if case .reply(let status, _, let bytes) = LinkGate.sealed(finished, device: device, key: key) {
                                continuation.resume(returning: (status, bytes))
                            } else {
                                continuation.resume(returning: (500, Data()))
                            }
                        }
                    }
                }
            }
        }
    }

    private func reply(_ connection: NWConnection, _ status: Int, contentType: String = "application/octet-stream", body: Data = Data()) {
        let bytes = HTTPParse.response(status: status, contentType: contentType, body: body)
        connection.send(content: bytes, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func route(_ head: HTTPHead, _ body: Data, _ connection: NWConnection) {
        // The page is only handed out while seeing the screen is allowed at all.
        gate.page = allowsScreen ? RemotePage.data : nil
        let decision = gate.decide(head: head, body: body, macName: macName, now: Date().timeIntervalSince1970) { device in
            self.key(for: device)
        }
        switch decision {
        case .reply(let status, let contentType, let bytes):
            reply(connection, status, contentType: contentType, body: bytes)

        case .run(let request, let device, let key):
            Task { @MainActor in
                let finished = await self.answer(request, device: device)
                self.queue.async {
                    if case .reply(let status, let contentType, let bytes) = LinkGate.sealed(finished, device: device, key: key) {
                        self.reply(connection, status, contentType: contentType, body: bytes)
                    } else {
                        connection.cancel()
                    }
                }
            }
        }
    }
}
