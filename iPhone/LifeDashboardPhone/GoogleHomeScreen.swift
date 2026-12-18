import SwiftUI

// More, Google Home: the same board as full-screen Joey on the Mac. Each button goes to the Mac,
// which sends the matching command to Google Assistant; under each device is Google's real reply.
// Works from anywhere the phone can reach the Mac (home Wi-Fi, Tailscale or the away relay).

struct GoogleHomeScreen: View {
    @StateObject private var feed = Feed<HomeBoardDTO>("ghome.get", every: 20, timeout: 30)
    @EnvironmentObject var client: LinkClient

    var body: some View {
        // Without the Mac, straight to Google from this phone (Settings, Account, Google).
        if GoogleCore.isSignedIn && (!client.isPaired || client.reach == .unreachable || client.reach == .refused) {
            PhoneHomeBoard()
        } else {
            macBoard
        }
    }

    private var macBoard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ConnectionStrip()
                if let board = feed.value {
                    if !board.connected {
                        Hint(symbol: "house", title: "Google Home isn't connected",
                             message: "On your \(Words.computer), open full-screen Joey, go to Home and press Connect Google Home.")
                    }
                    HStack(spacing: 10) {
                        quick("All lights on", "lightbulb.fill") { act(nil, "allOn") }
                        quick("All lights off", "lightbulb.slash") { act(nil, "allOff") }
                    }
                    if board.devices.isEmpty {
                        Hint(symbol: "plus.circle", title: "No devices yet",
                             message: "Add them on the \(Words.computer): full-screen Joey, Home, Edit.")
                    }
                    ForEach(rooms(board), id: \.self) { room in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(room.uppercased())
                                .font(.caption.weight(.semibold)).tracking(1.5)
                                .foregroundStyle(.secondary)
                            ForEach(board.devices.filter { $0.room == room }) { device in
                                DeviceCard(device: device) { action, value in act(device, action, value) }
                            }
                        }
                    }
                    if let notice = feed.notice {
                        Text(notice).font(.footnote).foregroundStyle(Palette.warn)
                    }
                } else {
                    Loading(problem: feed.problem)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Google Home")
        .refreshable { await feed.refresh() }
        .polling(feed)
    }

    private func rooms(_ board: HomeBoardDTO) -> [String] {
        var seen: [String] = []
        for d in board.devices where !seen.contains(d.room) { seen.append(d.room) }
        return seen
    }

    private func act(_ device: HomeDeviceDTO?, _ action: String, _ value: JSONValue? = nil) {
        Haptics.tap()
        var params: [String: JSONValue] = ["action": .string(action)]
        if let device { params["id"] = .string(device.id) }
        if let value { params["value"] = value }
        if let device {
            feed.adjust { board in
                if let i = board.devices.firstIndex(where: { $0.id == device.id }) { board.devices[i].busy = true }
            }
        }
        Task { await feed.send("ghome.do", params, timeout: 40) }
    }

    private func quick(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(PressScale())
        .glassCard(14)
    }
}

private struct DeviceCard: View {
    var device: HomeDeviceDTO
    var act: (String, JSONValue?) -> Void
    @State private var level: Double = -1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.accentColor.opacity(0.15)))
                Text(device.name).font(.headline).lineLimit(1)
                Spacer()
                if device.busy { ProgressView() }
            }
            controls
            if let reply = device.reply, !reply.isEmpty {
                Text(reply).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .glassCard(18)
        .onAppear { if level < 0 { level = device.level ?? defaultLevel } }
    }

    private var symbol: String {
        switch device.kind {
        case "light": return "lightbulb.fill"
        case "plug": return "poweroutlet.type.i.fill"
        case "fan": return "fan.fill"
        case "thermostat": return "thermometer.medium"
        case "tv": return "tv.fill"
        case "speaker": return "hifispeaker.fill"
        case "blinds": return "blinds.horizontal.closed"
        case "vacuum": return "fan.ceiling.fill"
        case "sensor": return "sensor.fill"
        default: return "sparkles"
        }
    }

    private var defaultLevel: Double {
        switch device.kind {
        case "thermostat": return 22
        case "tv", "speaker": return 30
        case "blinds": return 50
        default: return 60
        }
    }

    @ViewBuilder private var controls: some View {
        switch device.kind {
        case "light":
            buttons([("On", "on"), ("Off", "off"), ("Check", "check")])
            slider("Brightness", 1...100, "%")
            HStack(spacing: 10) {
                ForEach([("warm white", Color(red: 1, green: 0.8, blue: 0.55)), ("cool white", Color.white), ("red", Color.red),
                         ("orange", Color.orange), ("green", Color.green), ("blue", Color.blue), ("purple", Color.purple), ("pink", Color.pink)], id: \.0) { item in
                    Button { act("colour", .string(item.0)) } label: {
                        Circle().fill(item.1).frame(width: 26, height: 26).overlay(Circle().stroke(Color.primary.opacity(0.2)))
                    }
                    .buttonStyle(PressScale())
                }
            }
        case "plug", "fan":
            buttons([("On", "on"), ("Off", "off"), ("Check", "check")])
        case "thermostat":
            buttons([("Heat", "mode:heat"), ("Cool", "mode:cool"), ("Off", "off"), ("Check", "check")])
            slider("Set to", 16...30, "°")
        case "tv", "speaker":
            buttons([("On", "on"), ("Off", "off"), ("Pause", "pause"), ("Play", "resume")])
            slider("Volume", 0...100, "%")
        case "blinds":
            buttons([("Open", "open"), ("Close", "close"), ("Check", "check")])
            slider("Open by", 0...100, "%")
        case "vacuum":
            buttons([("Start", "start"), ("Stop", "stop"), ("Dock", "dock"), ("Check", "check")])
        case "sensor":
            buttons([("Check", "check")])
        default:
            buttons([("Run", "run")])
        }
    }

    private func buttons(_ items: [(String, String)]) -> some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.1) { item in
                Button {
                    if item.1.hasPrefix("mode:") { act("mode", .string(String(item.1.dropFirst(5)))) } else { act(item.1, nil) }
                } label: {
                    Text(item.0)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(PressScale())
            }
        }
    }

    private func slider(_ label: String, _ range: ClosedRange<Double>, _ unit: String) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            Slider(value: Binding(get: { max(range.lowerBound, min(range.upperBound, level)) }, set: { level = $0 }),
                   in: range, step: 1) { editing in
                if !editing { act("level", .number(level)) }
            }
            Text("\(Int(max(range.lowerBound, level)))\(unit)").font(.caption.monospacedDigit()).frame(width: 42, alignment: .trailing)
        }
    }
}
