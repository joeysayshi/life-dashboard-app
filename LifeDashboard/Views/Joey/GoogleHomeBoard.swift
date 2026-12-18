import SwiftUI

// The Google Home control board in full-screen Joey (Home). Google doesn't let Mac apps list or read
// Google Home devices, so you add each device once by the name it has in the Google Home app, and
// its buttons send the matching Google Assistant command ("set the bedroom lamp to 40%"). What each
// tile shows under its name is Google Assistant's real reply to the last command, nothing guessed.

struct HomeDevice: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case light, plug, fan, thermostat, tv, speaker, blinds, vacuum, sensor, routine
        var id: String { rawValue }
        var title: String {
            switch self {
            case .light: return "Light"
            case .plug: return "Plug or switch"
            case .fan: return "Fan"
            case .thermostat: return "Heating / air con"
            case .tv: return "TV"
            case .speaker: return "Speaker"
            case .blinds: return "Blinds or curtains"
            case .vacuum: return "Robot vacuum"
            case .sensor: return "Sensor or appliance"
            case .routine: return "Routine or scene"
            }
        }
        var symbol: String {
            switch self {
            case .light: return "lightbulb.fill"
            case .plug: return "poweroutlet.type.i.fill"
            case .fan: return "fan.fill"
            case .thermostat: return "thermometer.medium"
            case .tv: return "tv.fill"
            case .speaker: return "hifispeaker.fill"
            case .blinds: return "blinds.horizontal.closed"
            case .vacuum: return "fan.ceiling.fill"
            case .sensor: return "sensor.fill"
            case .routine: return "sparkles"
            }
        }
    }

    var id = UUID()
    /// Exactly as the Google Home app names it, e.g. "Bedroom lamp". For a routine, its starter phrase.
    var name: String
    var room: String
    var kind: Kind
}

@MainActor
final class HomeBoard: ObservableObject {
    static let shared = HomeBoard()

    @Published var devices: [HomeDevice] = [] { didSet { save() } }
    /// Google Assistant's last reply for each device.
    @Published private(set) var replies: [UUID: String] = [:]
    @Published private(set) var busy: Set<UUID> = []
    /// The last brightness/volume/temperature sent from here (so the slider starts where you left it).
    @Published var levels: [UUID: Double] = [:] { didSet { UserDefaults.standard.set(levels.reduce(into: [String: Double]()) { $0[$1.key.uuidString] = $1.value }, forKey: "google.levels") } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: "google.devices"), let saved = try? JSONDecoder().decode([HomeDevice].self, from: data) {
            devices = saved
        } else {
            // Rooms added before the board existed become light tiles.
            devices = GoogleHome.shared.rooms.map { HomeDevice(name: "\($0) lights", room: $0, kind: .light) }
        }
        importFile()
        if let saved = UserDefaults.standard.dictionary(forKey: "google.levels") as? [String: Double] {
            levels = saved.reduce(into: [:]) { result, item in if let id = UUID(uuidString: item.key) { result[id] = item.value } }
        }
    }

    /// Devices read from the Google Home website by Claude land in this file; they're merged once
    /// (skipping any already on the board) and the file is renamed so it isn't read again.
    private func importFile() {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/LifeDashboard/.staging/google-devices.json")
        guard let data = try? Data(contentsOf: url), let found = try? JSONDecoder().decode([HomeDevice].self, from: data) else { return }
        for device in found where !devices.contains(where: { $0.name.caseInsensitiveCompare(device.name) == .orderedSame && $0.room == device.room }) {
            devices.append(HomeDevice(name: device.name, room: device.room, kind: device.kind))
        }
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("imported.json"))
    }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) { UserDefaults.standard.set(data, forKey: "google.devices") }
    }

    var rooms: [String] {
        var seen: [String] = []
        for device in devices where !seen.contains(device.room) { seen.append(device.room) }
        return seen
    }

    func add(name: String, room: String, kind: HomeDevice.Kind) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let room = room.trimmingCharacters(in: .whitespaces)
        devices.append(HomeDevice(name: name, room: room.isEmpty ? "Home" : room, kind: kind))
    }

    func remove(_ device: HomeDevice) {
        devices.removeAll { $0.id == device.id }
        replies[device.id] = nil
        levels[device.id] = nil
    }

    func setKind(_ device: HomeDevice, _ kind: HomeDevice.Kind) {
        guard let index = devices.firstIndex(where: { $0.id == device.id }) else { return }
        devices[index].kind = kind
    }

    func send(_ command: String, for device: HomeDevice?) {
        if let device { busy.insert(device.id) }
        Task {
            let answer = await GoogleHome.shared.ask(command)
            if let device {
                self.replies[device.id] = answer
                self.busy.remove(device.id)
            }
        }
    }

    // The commands, in the words Google Assistant understands.
    func on(_ d: HomeDevice) { send("turn on the \(d.name)", for: d) }
    func off(_ d: HomeDevice) { send("turn off the \(d.name)", for: d) }
    func check(_ d: HomeDevice) {
        switch d.kind {
        case .thermostat: send("what is the \(d.name) set to", for: d)
        case .blinds: send("are the \(d.name) open", for: d)
        case .sensor:
            let n = d.name.lowercased()
            send(n.contains("hub") || n.contains("thermo") || n.contains("temp")
                 ? "what's the temperature on the \(d.name)" : "what's the status of the \(d.name)", for: d)
        case .vacuum: send("what is the \(d.name) doing", for: d)
        default: send("is the \(d.name) on", for: d)
        }
    }
    func level(_ d: HomeDevice, _ value: Double) {
        levels[d.id] = value
        switch d.kind {
        case .thermostat: send("set the \(d.name) to \(Int(value)) degrees", for: d)
        case .tv, .speaker: send("set the volume on the \(d.name) to \(Int(value)) percent", for: d)
        default: send("set the \(d.name) to \(Int(value)) percent", for: d)
        }
    }
    func colour(_ d: HomeDevice, _ colour: String) { send("set the \(d.name) to \(colour)", for: d) }
    func mode(_ d: HomeDevice, _ mode: String) { send("set the \(d.name) to \(mode)", for: d) }
    func media(_ d: HomeDevice, _ action: String) { send("\(action) on the \(d.name)", for: d) }
    func blinds(_ d: HomeDevice, open: Bool) { send("\(open ? "open" : "close") the \(d.name)", for: d) }
    func run(_ d: HomeDevice) { send(d.name, for: d) }
}

struct GoogleHomeBoard: View {
    @ObservedObject private var board = HomeBoard.shared
    @State private var editing = false
    @State private var newName = ""
    @State private var newRoom = ""
    @State private var newKind: HomeDevice.Kind = .light

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                quick("ALL LIGHTS ON", "lightbulb.fill") { board.send("turn on all the lights", for: nil) }
                quick("ALL LIGHTS OFF", "lightbulb.slash") { board.send("turn off all the lights", for: nil) }
                Spacer()
                if !editing && !board.devices.isEmpty {
                    Text("Right-click a tile to remove it").font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
                Button(editing ? "DONE" : "EDIT / REMOVE") { editing.toggle() }
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
            }

            if board.devices.isEmpty {
                Text("Add your devices below, named exactly as they are in the Google Home app, and each one gets its own controls here.")
                    .font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim)
            }

            ForEach(board.rooms, id: \.self) { room in
                VStack(alignment: .leading, spacing: 8) {
                    Text(room.uppercased()).font(JarvisStyle.label(11)).tracking(2).foregroundStyle(JarvisStyle.dim)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                        ForEach(board.devices.filter { $0.room == room }) { device in tile(device) }
                    }
                }
            }

            if editing || board.devices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ADD A DEVICE").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.dim)
                    HStack(spacing: 10) {
                        field("Name in Google Home (e.g. Bedroom lamp)", $newName)
                        field("Room", $newRoom).frame(width: 150)
                        Picker("", selection: $newKind) {
                            ForEach(HomeDevice.Kind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                        .labelsHidden().frame(width: 190)
                        Button("ADD") { addNew() }.buttonStyle(.plain).font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                    }
                    Text("For a routine, type the words that start it (e.g. Good night).")
                        .font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
            }
        }
    }

    private func addNew() {
        board.add(name: newName, room: newRoom, kind: newKind)
        newName = ""
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundColor(JarvisStyle.dim))
            .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
            .padding(7).overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.3)))
            .onSubmit { addNew() }
    }

    private func quick(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.35)))
            .gestureTarget("gh.\(title)", title: title.capitalized, action: action)
    }

    private func tile(_ d: HomeDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: d.kind.symbol).font(.system(size: 16)).foregroundStyle(JarvisStyle.cyan)
                Text(d.name).font(.system(size: 14, weight: .medium)).foregroundStyle(JarvisStyle.text).lineLimit(1)
                Spacer()
                if board.busy.contains(d.id) { ProgressView().controlSize(.small) }
                if editing {
                    Button { board.remove(d) } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundStyle(JarvisStyle.amber)
                }
            }
            controls(d)
            Text(board.replies[d.id] ?? (d.kind == .routine ? "Tap Run to start it." : "Tap Check for Google's latest."))
                .font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.03, green: 0.09, blue: 0.14).opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(JarvisStyle.cyan.opacity(0.25)))
        .contextMenu {
            Button(role: .destructive) { board.remove(d) } label: { Label("Remove \(d.name)", systemImage: "trash") }
            Menu("Change type") {
                ForEach(HomeDevice.Kind.allCases) { kind in
                    Button { board.setKind(d, kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            }
        }
        .gestureTarget("gh.\(d.id)", title: d.name, detail: { board.replies[d.id] ?? "" }) {
            d.kind == .routine ? board.run(d) : board.check(d)
        }
    }

    @ViewBuilder
    private func controls(_ d: HomeDevice) -> some View {
        switch d.kind {
        case .light:
            buttons([("ON", { board.on(d) }), ("OFF", { board.off(d) }), ("CHECK", { board.check(d) })])
            slider(d, label: "BRIGHTNESS", range: 1...100, unit: "%", start: 60)
            HStack(spacing: 8) {
                ForEach([("warm white", Color(red: 1, green: 0.8, blue: 0.55)), ("cool white", .white), ("red", .red),
                         ("orange", .orange), ("green", .green), ("blue", .blue), ("purple", .purple), ("pink", .pink)], id: \.0) { item in
                    Button { board.colour(d, item.0) } label: {
                        Circle().fill(item.1).frame(width: 16, height: 16).overlay(Circle().stroke(Color.white.opacity(0.3)))
                    }
                    .buttonStyle(.plain).help(item.0.capitalized)
                }
            }
        case .plug, .fan:
            buttons([("ON", { board.on(d) }), ("OFF", { board.off(d) }), ("CHECK", { board.check(d) })])
        case .thermostat:
            buttons([("HEAT", { board.mode(d, "heat") }), ("COOL", { board.mode(d, "cool") }), ("OFF", { board.off(d) }), ("CHECK", { board.check(d) })])
            slider(d, label: "SET TO", range: 16...30, unit: "°", start: 22)
        case .tv, .speaker:
            buttons([("ON", { board.on(d) }), ("OFF", { board.off(d) }), ("PAUSE", { board.media(d, "pause") }), ("PLAY", { board.media(d, "resume") })])
            slider(d, label: "VOLUME", range: 0...100, unit: "%", start: 30)
        case .blinds:
            buttons([("OPEN", { board.blinds(d, open: true) }), ("CLOSE", { board.blinds(d, open: false) }), ("CHECK", { board.check(d) })])
            slider(d, label: "OPEN BY", range: 0...100, unit: "%", start: 50)
        case .vacuum:
            buttons([("START", { board.send("start the \(d.name)", for: d) }), ("STOP", { board.send("stop the \(d.name)", for: d) }),
                     ("DOCK", { board.send("send the \(d.name) back to its dock", for: d) }), ("CHECK", { board.check(d) })])
        case .sensor:
            buttons([("CHECK", { board.check(d) })])
        case .routine:
            buttons([("RUN", { board.run(d) })])
        }
    }

    private func buttons(_ items: [(String, () -> Void)]) -> some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                Button(items[index].0, action: items[index].1)
                    .buttonStyle(.plain).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(JarvisStyle.cyan.opacity(0.35)))
            }
        }
    }

    private func slider(_ d: HomeDevice, label: String, range: ClosedRange<Double>, unit: String, start: Double) -> some View {
        SendingSlider(label: label, range: range, unit: unit, value: board.levels[d.id] ?? start) { board.level(d, $0) }
    }
}

/// A slider that only sends when you let go, so dragging doesn't fire a dozen commands.
private struct SendingSlider: View {
    let label: String
    let range: ClosedRange<Double>
    let unit: String
    @State var value: Double
    let send: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.dim).frame(width: 74, alignment: .leading)
            Slider(value: $value, in: range, step: 1) { editing in if !editing { send(value) } }
                .tint(JarvisStyle.cyan)
            Text("\(Int(value))\(unit)").font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.text).frame(width: 40, alignment: .trailing)
        }
    }
}
