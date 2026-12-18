import SwiftUI

// The newer screens on the phone: Deck, Printer, Shortcuts, Sound and Tap In, plus the grid
// of tiles at the top of More that leads to them.

// MARK: - The grid on More

/// The screens behind the tiles. More opens them with navigationDestination, because a
/// NavigationLink per tile inside one List row made one tap push every screen, one after another.
enum HubPage: String, Hashable, Identifiable, CaseIterable {
    case deck, flick, wingman, translate, parcels, weather, trackpad, printer, shortcuts, sound, tapIn, googleHome
    var id: String { rawValue }

    @ViewBuilder var screen: some View {
        switch self {
        case .deck: DeckScreen()
        case .flick: FlickScreen()
        case .wingman: WingmanScreen()
        case .translate: TranslateScreen()
        case .parcels: ParcelsScreen()
        case .weather: WeatherScreen()
        case .trackpad: TrackpadScreen()
        case .printer: PrinterScreen()
        case .shortcuts: ShortcutsScreen()
        case .sound: SoundScreen()
        case .tapIn: TapInScreen()
        case .googleHome: GoogleHomeScreen()
        }
    }
}

extension HubPage {
    struct Info {
        var title: String
        var subtitle: String
        var symbol: String
        var color: UInt32
    }

    var info: Info {
        switch self {
        case .deck: return Info(title: "Deck", subtitle: "Buttons for your \(Words.computer)", symbol: "square.grid.3x3.fill", color: 0x7B4FD6)
        case .flick: return Info(title: "Flick", subtitle: "Send to your \(Words.computer)", symbol: "paperplane.fill", color: 0xE8830C)
        case .wingman: return Info(title: "Wingman", subtitle: "What to say next", symbol: "bubble.left.and.text.bubble.right.fill", color: 0xD1408F)
        case .translate: return Info(title: "Translate", subtitle: "Any language", symbol: "character.bubble.fill", color: 0x2A78D6)
        case .parcels: return Info(title: "Parcels", subtitle: "Track deliveries", symbol: "shippingbox.fill", color: 0xB0743F)
        case .weather: return Info(title: "Weather", subtitle: "Colder or warmer", symbol: "cloud.sun.fill", color: 0x1E9AAE)
        case .trackpad: return Info(title: "Trackpad", subtitle: "Move and click", symbol: "rectangle.and.hand.point.up.left.filled", color: 0x16996A)
        case .printer: return Info(title: "Printer", subtitle: "Your 3D printer", symbol: "cube.fill", color: 0xD23F3A)
        case .shortcuts: return Info(title: "Shortcuts", subtitle: "Run on the \(Words.computer)", symbol: "square.stack.3d.up.fill", color: 0x9B5DE5)
        case .sound: return Info(title: "Sound", subtitle: "Speakers and volume", symbol: "speaker.wave.2.fill", color: 0x2F80ED)
        case .tapIn: return Info(title: "Tap In", subtitle: "Home or away", symbol: "sensor.tag.radiowaves.forward.fill", color: 0x4A4F5A)
        case .googleHome: return Info(title: "Google Home", subtitle: "Lights, TV and more", symbol: "homekit", color: 0x1A8F5C)
        }
    }
}

/// Which pages show on More, and in what order (More, Settings, Pages on More).
@MainActor
final class HubLayout: ObservableObject {
    static let shared = HubLayout()
    @Published private(set) var order: [HubPage]
    @Published private(set) var hidden: Set<HubPage>

    private init() {
        let saved = (UserDefaults.standard.string(forKey: "hub.order") ?? "").split(separator: ",").compactMap { HubPage(rawValue: String($0)) }
        order = saved + HubPage.allCases.filter { !saved.contains($0) }
        hidden = Set((UserDefaults.standard.string(forKey: "hub.hidden") ?? "").split(separator: ",").compactMap { HubPage(rawValue: String($0)) })
    }

    var visible: [HubPage] { order.filter { !hidden.contains($0) } }

    func set(_ page: HubPage, shown: Bool) {
        if shown { hidden.remove(page) } else { hidden.insert(page) }
        UserDefaults.standard.set(hidden.map(\.rawValue).joined(separator: ","), forKey: "hub.hidden")
    }

    func move(from: IndexSet, to: Int) {
        order.move(fromOffsets: from, toOffset: to)
        UserDefaults.standard.set(order.map(\.rawValue).joined(separator: ","), forKey: "hub.order")
    }
}

/// Opens one of your own pages from More.
struct MyPageRoute: Hashable, Identifiable {
    var id: UUID
}

/// Buttons that shrink a little under your finger.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Deck

/// The same colours as the deck on the Mac.
enum DeckColors {
    static let all: [Color] = [
        Color(light: 0x2A78D6, dark: 0x3987E5), Color(light: 0xE8830C, dark: 0xF09A2E),
        Color(light: 0x16996A, dark: 0x2DB884), Color(light: 0xD23F3A, dark: 0xF0706A),
        Color(light: 0x7B4FD6, dark: 0x9A74EB), Color(light: 0xD1408F, dark: 0xE868A9),
        Color(light: 0x1E9AAE, dark: 0x3BB7CB), Color(light: 0x4A4F5A, dark: 0x6B7180),
    ]
    static func color(_ index: Int) -> Color { all[abs(index) % all.count] }
}

struct DeckScreen: View {
    @StateObject private var feed = Feed<DeckDTO>("deck.get", every: 15)
    @State private var page = 0
    @State private var lit: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                if let deck = feed.value {
                    if deck.pages.count > 1 {
                        Picker("Page", selection: $page) {
                            ForEach(deck.pages.indices, id: \.self) { i in Text(deck.pages[i].name).tag(i) }
                        }
                        .pickerStyle(.segmented)
                    }
                    if deck.pages.indices.contains(page) {
                        grid(deck.pages[page])
                    }
                    if !deck.message.isEmpty {
                        Text(deck.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Text("Change buttons on the \(Words.computer), on the Deck screen.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Loading(problem: feed.problem)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Deck")
        .polling(feed)
    }

    private func grid(_ deck: DeckPageDTO) -> some View {
        // The Mac's deck is 5 across and 3 down; on the phone it's 3 across and 5 down, in the same order.
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(0..<15, id: \.self) { slot in
                if let key = deck.keys.first(where: { $0.slot == slot }) {
                    Button {
                        press(key)
                    } label: {
                        DeckTile(key: key, lit: lit == key.id)
                    }
                    .buttonStyle(PressScale())
                } else {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Palette.track, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
        }
    }

    private func press(_ key: DeckKeyDTO) {
        Haptics.tap()
        lit = key.id
        Task {
            await feed.send("deck.press", ["page": .number(Double(page)), "slot": .number(Double(key.slot))])
            try? await Task.sleep(nanoseconds: 250_000_000)
            if lit == key.id { lit = nil }
        }
    }
}

private struct DeckTile: View {
    let key: DeckKeyDTO
    let lit: Bool

    var body: some View {
        let tint = DeckColors.color(key.color)
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                .shadow(color: tint.opacity(lit ? 0.7 : 0.3), radius: lit ? 14 : 6, y: 3)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(lit ? 0.9 : 0.15), lineWidth: lit ? 2 : 1)
            VStack(spacing: 6) {
                Image(systemName: key.symbol)
                    .font(.system(size: 26, weight: .semibold))
                Text(key.title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 6)
            }
            .foregroundStyle(.white)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Printer

struct PrinterScreen: View {
    @StateObject private var feed = Feed<PrinterDTO>("printer.get", every: 4)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                if let p = feed.value {
                    if !p.setUp {
                        Card {
                            Hint(symbol: "cube", title: "No printer yet",
                                 message: "Set up your printer on the \(Words.computer), on the Printer screen.")
                        }
                    } else {
                        hero(p)
                        temperatures(p)
                        if !p.spools.isEmpty { spools(p) }
                        controls(p)
                    }
                } else {
                    Loading(problem: feed.problem)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle(feed.value?.name ?? "Printer")
        .polling(feed)
    }

    private func hero(_ p: PrinterDTO) -> some View {
        let tint: Color = !p.online ? .secondary : (p.paused ? Palette.ember : (p.busy ? Palette.good : Palette.water))
        return VStack(spacing: 14) {
            ZStack {
                Ring(progress: p.busy ? Double(p.percent) / 100 : (p.state == "Finished" ? 1 : 0), color: tint, lineWidth: 14)
                    .frame(width: 190, height: 190)
                VStack(spacing: 2) {
                    Text(p.busy ? "\(p.percent)%" : p.state)
                        .font(.stat(p.busy ? 44 : 26))
                    if let minutes = p.remainingMinutes, p.busy {
                        Text(Self.duration(minutes) + " left")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 6)
            VStack(spacing: 4) {
                Text(p.job ?? (p.online ? "Nothing printing" : "Printer offline"))
                    .font(.display(22))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Label(p.online ? p.state : "Offline", systemImage: "circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    if let stage = p.stage, p.busy {
                        Text("· \(stage)").font(.caption).foregroundStyle(.secondary)
                    }
                    if p.totalLayers > 0 && p.busy {
                        Text("· Layer \(p.layer) of \(p.totalLayers)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let minutes = p.remainingMinutes, p.busy {
                    Text("Done at \(Date().addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.18), Palette.card], startPoint: .top, endPoint: .bottom))
        )
    }

    private func temperatures(_ p: PrinterDTO) -> some View {
        HStack(spacing: 10) {
            gauge("Nozzle", p.nozzle, p.nozzleTarget, "flame.fill", Palette.ember)
            gauge("Bed", p.bed, p.bedTarget, "square.3.layers.3d.down.right", Palette.warn)
            gauge("Chamber", p.chamber, nil, "thermometer.medium", Palette.water)
        }
    }

    private func gauge(_ title: String, _ value: Double?, _ target: Double?, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value.map { "\(Int($0.rounded()))°" } ?? "–")
                .font(.stat(26))
            Text(target.map { $0 > 0 ? "to \(Int($0.rounded()))°" : "off" } ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard(16)
    }

    private func spools(_ p: PrinterDTO) -> some View {
        Card(title: "Filament") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(p.spools) { spool in
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().fill(Self.color(spool.color))
                                Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                                Circle().fill(Palette.card).frame(width: 14, height: 14)
                            }
                            .frame(width: 46, height: 46)
                            Text(spool.label).font(.caption.weight(.bold))
                            Text(spool.material).font(.caption2).foregroundStyle(.secondary)
                            if let remain = spool.remain, remain >= 0 {
                                Text("\(remain)%").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func controls(_ p: PrinterDTO) -> some View {
        VStack(spacing: 10) {
            if p.plateNeedsClearing {
                bigButton("Plate is clear", "checkmark.circle.fill", Palette.good) { act("plateClear") }
            }
            HStack(spacing: 10) {
                if p.busy {
                    if p.paused {
                        bigButton("Resume", "play.fill", Palette.good) { act("resume") }
                    } else {
                        bigButton("Pause", "pause.fill", Palette.ember) { act("pause") }
                    }
                } else if p.waiting > 0 && !p.plateNeedsClearing {
                    bigButton("Print next (\(p.waiting))", "printer.fill", Palette.water) { act("next") }
                }
                if let light = p.light {
                    bigButton(light ? "Light off" : "Light on", light ? "lightbulb.slash.fill" : "lightbulb.fill",
                              Color(light: 0xC9A100, dark: 0xF2C94C)) { act(light ? "lightOff" : "lightOn") }
                }
            }
            if p.busy {
                Text("To stop a print, use the \(Words.computer).")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func bigButton(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(color))
        }
        .buttonStyle(PressScale())
    }

    private func act(_ action: String) {
        Haptics.tap()
        Task { await feed.send("printer.do", ["action": .string(action)]) }
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    static func color(_ hex: String) -> Color {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6)
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return .gray }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Shortcuts

struct ShortcutsScreen: View {
    @StateObject private var feed = Feed<ShortcutsDTO>("shortcuts.get", every: 6)
    @State private var search = ""

    var body: some View {
        List {
            if let value = feed.value {
                if let running = value.running {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Running \(running)…")
                    }
                } else if let result = value.lastResult, !result.isEmpty {
                    Text(result).font(.footnote).foregroundStyle(.secondary)
                }
                let pinned = value.pinned.filter(matches)
                if !pinned.isEmpty {
                    Section("Pinned") {
                        ForEach(pinned, id: \.self) { row($0, pinned: true, running: value.running) }
                    }
                }
                Section(value.names.isEmpty ? "" : "All shortcuts") {
                    if value.names.isEmpty {
                        Hint(symbol: "square.stack.3d.up", title: "No shortcuts yet",
                             message: "Shortcuts made in the Shortcuts app on the \(Words.computer) appear here.")
                    }
                    ForEach(value.names.filter { matches($0) && !value.pinned.contains($0) }, id: \.self) {
                        row($0, pinned: false, running: value.running)
                    }
                }
            } else {
                Loading(problem: feed.problem)
            }
        }
        .searchable(text: $search)
        .navigationTitle("Shortcuts")
        .polling(feed)
    }

    private func matches(_ name: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search)
    }

    private func row(_ name: String, pinned: Bool, running: String?) -> some View {
        Button {
            Haptics.tap()
            Task { await feed.send("shortcuts.run", ["name": .string(name)]) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: pinned ? "pin.fill" : "square.stack.3d.up.fill")
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(DeckColors.color(name.unicodeScalars.reduce(0) { $0 + Int($1.value) })))
                Text(name).foregroundStyle(Color.primary)
                Spacer()
                if running == name {
                    ProgressView()
                } else {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .disabled(running != nil)
    }
}

// MARK: - Sound

struct SoundScreen: View {
    @StateObject private var feed = Feed<SoundDTO>("sound.get", every: 3)
    @State private var dragging: Double?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                if let s = feed.value {
                    volumeCard(s)
                    Card(title: "Play through") {
                        VStack(spacing: 8) {
                            ForEach(s.outputs) { device in
                                Button {
                                    Haptics.tap()
                                    Task { await feed.send("sound.do", ["action": .string("output"), "id": .number(Double(device.id))]) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: device.symbol)
                                            .font(.system(size: 17))
                                            .foregroundStyle(device.current ? Color.white : Color.primary)
                                            .frame(width: 36, height: 36)
                                            .background(Circle().fill(device.current ? Color.accentColor : Palette.track))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(device.name).foregroundStyle(Color.primary)
                                            Text(device.kind).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if device.current {
                                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !s.playing.isEmpty {
                        Card(title: "Playing now") {
                            ForEach(s.playing, id: \.self) { name in
                                Label(name, systemImage: "waveform")
                                    .symbolEffect(.variableColor.iterative, options: .repeating)
                            }
                        }
                    }
                } else {
                    Loading(problem: feed.problem)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Sound")
        .polling(feed)
    }

    private func volumeCard(_ s: SoundDTO) -> some View {
        let level = dragging ?? s.volume
        return VStack(spacing: 16) {
            ZStack {
                Ring(progress: s.muted ? 0 : level, color: s.muted ? .secondary : .accentColor, lineWidth: 14)
                    .frame(width: 170, height: 170)
                VStack(spacing: 0) {
                    Text(s.muted ? "Muted" : "\(Int((level * 100).rounded()))")
                        .font(.stat(s.muted ? 26 : 48))
                    if !s.muted { Text("volume").font(.caption).foregroundStyle(.secondary) }
                }
            }
            HStack(spacing: 14) {
                Button {
                    Haptics.tap()
                    Task { await feed.send("sound.do", ["action": .string("mute")]) }
                } label: {
                    Image(systemName: s.muted ? "speaker.slash.fill" : "speaker.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Palette.track))
                }
                .buttonStyle(.plain)
                Slider(value: Binding(get: { dragging ?? s.volume }, set: { dragging = $0 }), in: 0...1,
                       onEditingChanged: { editing in
                    if !editing, let value = dragging {
                        Task {
                            await feed.send("sound.do", ["action": .string("volume"), "value": .number(value)])
                            dragging = nil
                        }
                    }
                })
                .disabled(!s.hasVolume)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(24)
    }
}

// MARK: - Tap In

struct TapInScreen: View {
    @StateObject private var feed = Feed<TapInDTO>("tapin.get", every: 5)
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ConnectionStrip()
                if let t = feed.value {
                    let color = t.away ? Palette.ember : Palette.good
                    VStack(spacing: 14) {
                        Image(systemName: t.away ? "lock.fill" : "house.fill")
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 104, height: 104)
                            .background(Circle().fill(LinearGradient(colors: [color, color.opacity(0.7)],
                                                                     startPoint: .top, endPoint: .bottom)))
                            .shadow(color: color.opacity(0.4), radius: 16, y: 6)
                        Text(t.away ? "Away" : "Home")
                            .font(.display(32))
                        Text(t.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .glassCard(24)

                    if !t.away {
                        Button {
                            confirm = true
                        } label: {
                            Label("Lock the \(Words.computer) now", systemImage: "lock.fill")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.ember))
                        }
                        .buttonStyle(PressScale())
                    }
                    Text("Unlocking is only ever done at the \(Words.computer): with your tag, your face or your password.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                } else {
                    Loading(problem: feed.problem)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Tap In")
        .polling(feed)
        .confirmationDialog("Put the \(Words.computer) into Away mode?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Lock it") {
                Haptics.success()
                Task { await feed.send("tapin.leave") }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
