import SwiftUI
import UniformTypeIdentifiers

/// The 3D printer: what it's doing right now, live, with its camera behind it; temperatures;
/// the filament loaded; and a queue of sliced files to print one after another.
struct PrinterView: View {
    @EnvironmentObject var printer: BambuPrinter
    @State private var showingSetup = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    PageHeader(printer.isSetUp ? printer.name : "Printer", subtitle: subtitle) {
                        if printer.isSetUp {
                            LinkPill(link: printer.link)
                            Menu {
                                Button("Refresh") { printer.refresh() }
                                Button("Reconnect") { printer.reconnect() }
                                Divider()
                                Button("Printer details…") { showingSetup = true }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }

                    if !printer.isSetUp {
                        PrinterSetupCard(onDone: {})
                    } else {
                        if let notice = printer.notice {
                            NoticeBar(text: notice) { printer.notice = nil }
                        }
                        if geo.size.width >= 1040 {
                            HStack(alignment: .top, spacing: Theme.gap) {
                                VStack(spacing: Theme.gap) {
                                    PrintHero()
                                    TemperaturePanel()
                                    FilamentPanel()
                                    ProblemsPanel()
                                }
                                .frame(maxWidth: .infinity)
                                VStack(spacing: Theme.gap) {
                                    QueuePanel()
                                    PrinterDetailsPanel(showingSetup: $showingSetup)
                                }
                                .frame(width: min(440, geo.size.width * 0.4))
                            }
                        } else {
                            PrintHero()
                            QueuePanel()
                            TemperaturePanel()
                            FilamentPanel()
                            ProblemsPanel()
                            PrinterDetailsPanel(showingSetup: $showingSetup)
                        }
                    }
                }
                .padding(Theme.pagePadding)
                .frame(minHeight: geo.size.height, alignment: .top)
            }
        }
        .pageBackground()
        .onAppear { printer.startCamera() }
        .onDisappear { printer.stopCamera() }
        .onChange(of: printer.link) { _, link in
            if link == .online { printer.startCamera() }
        }
        .onChange(of: printer.status.cameraURL) { _, _ in
            if printer.camera == .needsLiveview || printer.camera == .off { printer.startCamera() }
        }
        .sheet(isPresented: $showingSetup) {
            VStack(alignment: .leading, spacing: 0) {
                PrinterSetupCard(onDone: { showingSetup = false })
                    .padding(20)
            }
            .frame(width: 560)
        }
    }

    private var subtitle: String {
        guard printer.isSetUp else { return "Watch and run your Bambu Lab printer from here." }
        switch printer.link {
        case .off, .connecting: return "Connecting to \(printer.host)…"
        case .problem(let reason): return reason
        case .online:
            let s = printer.status
            switch s.state {
            case .printing, .preparing, .paused:
                return "\(s.state.label) \(s.jobName ?? "")".trimmingCharacters(in: .whitespaces)
            case .finished: return printer.plateNeedsClearing ? "Finished. Clear the plate for the next one." : "Finished."
            case .failed: return "The last print didn't finish."
            case .idle: return printer.nextJob.map { "Ready. Next up: \($0.name)." } ?? "Ready to print."
            case .offline: return "Waiting for the printer…"
            }
        }
    }
}

// MARK: - Colours and small pieces

extension PrinterStatus.State {
    var color: Color {
        switch self {
        case .printing, .preparing: return Theme.ember
        case .paused: return .yellow
        case .finished: return Theme.good
        case .failed: return Theme.warn
        case .idle: return .secondary
        case .offline: return .secondary
        }
    }
}

extension Color {
    /// From the printer's RRGGBBAA (or #RRGGBB).
    init(printerHex hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(clean.prefix(8), radix: 16) ?? 0x888888FF
        let hasAlpha = clean.count >= 8
        let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(value & 0xFF) / 255 : 1
        self.init(.sRGB, red: r, green: g, blue: b, opacity: max(a, 0.25))
    }
}

private struct LinkPill: View {
    let link: PrinterEngine.Link

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.14)))
    }

    private var color: Color {
        switch link {
        case .online: return Theme.good
        case .connecting, .off: return .secondary
        case .problem: return Theme.warn
        }
    }

    private var text: String {
        switch link {
        case .online: return "Connected"
        case .connecting, .off: return "Connecting"
        case .problem: return "Not connected"
        }
    }
}

private struct NoticeBar: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warn)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.warn.opacity(0.1)))
    }
}

/// A dot that breathes while the printer works.
private struct PulseDot: View {
    let color: Color
    let active: Bool
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if active {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: 18, height: 18)
                    .scaleEffect(pulsing ? 1.4 : 0.6)
                    .opacity(pulsing ? 0 : 1)
            }
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
        }
        .frame(width: 18, height: 18)
        .onAppear {
            guard active else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulsing = true }
        }
    }
}

// MARK: - Now printing

private struct PrintHero: View {
    @EnvironmentObject var printer: BambuPrinter
    @State private var confirmStop = false

    private var s: PrinterStatus { printer.status }
    private var busy: Bool { s.state.isBusy }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            backdrop
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 16) {
                topRow
                Spacer(minLength: 0)
                if busy || s.state == .finished || s.state == .failed {
                    jobRow
                } else {
                    idleRow
                }
                controls
            }
            .padding(22)
            .foregroundStyle(.white)
        }
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .confirmationDialog("Stop this print?", isPresented: $confirmStop) {
            Button("Stop print", role: .destructive) { printer.stop() }
        } message: {
            Text("The printer can't carry on from where it stopped.")
        }
    }

    // The camera when there is one, otherwise a drawn build plate.
    @ViewBuilder
    private var backdrop: some View {
        if let frame = printer.frame {
            Image(nsImage: frame)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else {
            PlateBackdrop(progress: Double(s.percent) / 100, active: busy, tint: s.state.color)
        }
    }

    private var topRow: some View {
        HStack(spacing: 10) {
            PulseDot(color: s.state == .idle ? Theme.good : s.state.color, active: s.state == .printing || s.state == .preparing)
            Text(printer.link == .online ? s.state.label.uppercased() : "OFFLINE")
                .font(.caption.weight(.bold))
                .tracking(1.2)
            if let stage = s.stageText {
                Text("·").opacity(0.6)
                Text(stage)
                    .font(.callout)
                    .opacity(0.85)
            }
            Spacer()
            CameraChip()
        }
    }

    private var jobRow: some View {
        HStack(alignment: .bottom, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(s.jobName ?? "Print")
                    .font(.display(28))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 14) {
                    if s.totalLayers > 0 {
                        Label("Layer \(s.layer) of \(s.totalLayers)", systemImage: "square.3.layers.3d")
                    }
                    if let minutes = s.remainingMinutes {
                        Label(BambuPrinter.duration(minutes) + " left", systemImage: "hourglass")
                        Label("Done \(Date().addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened))", systemImage: "flag.checkered")
                    }
                }
                .font(.callout)
                .opacity(0.9)
                ProgressBar(progress: Double(s.percent) / 100, color: s.state.color, height: 6)
                    .frame(maxWidth: 520)
            }
            Spacer(minLength: 0)
            ZStack {
                ProgressRing(progress: Double(s.percent) / 100, color: s.state.color, lineWidth: 10)
                VStack(spacing: 0) {
                    Text("\(s.percent)")
                        .font(.stat(40))
                        .contentTransition(.numericText())
                    Text("percent")
                        .font(.caption2)
                        .opacity(0.7)
                }
            }
            .frame(width: 128, height: 128)
            .animation(.easeOut(duration: 0.4), value: s.percent)
        }
    }

    private var idleRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if printer.plateNeedsClearing {
                Text("Clear the plate")
                    .font(.display(28))
                Text("Take the last print off, then let the printer know it's empty.")
                    .opacity(0.85)
            } else if let next = printer.nextJob {
                Text("Up next")
                    .font(.callout.weight(.semibold))
                    .opacity(0.8)
                Text(next.name)
                    .font(.display(28))
                    .lineLimit(2)
            } else {
                Text(printer.link == .online ? "Ready when you are" : "Waiting for the printer")
                    .font(.display(28))
                Text("Drop a sliced .3mf into the queue to print it.")
                    .opacity(0.85)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if s.state == .printing || s.state == .preparing {
                Button { printer.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                    .buttonStyle(HeroButton(prominent: true))
            } else if s.state == .paused {
                Button { printer.resume() } label: { Label("Resume", systemImage: "play.fill") }
                    .buttonStyle(HeroButton(prominent: true))
            } else if printer.plateNeedsClearing {
                Button { printer.confirmPlateClear() } label: { Label("Plate is clear", systemImage: "checkmark") }
                    .buttonStyle(HeroButton(prominent: true))
                    .disabled(printer.link != .online)
            } else if printer.nextJob != nil {
                Button { printer.startNext() } label: { Label("Print next", systemImage: "play.fill") }
                    .buttonStyle(HeroButton(prominent: true))
                    .disabled(printer.whyNotReady != nil)
                    .help(printer.whyNotReady ?? "Send the next file and start it")
            }
            if busy {
                Button { confirmStop = true } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(HeroButton(prominent: false))
            }
            Spacer()
            if let light = s.chamberLightOn {
                Button { printer.setLight(!light) } label: {
                    Image(systemName: light ? "lightbulb.fill" : "lightbulb")
                }
                .buttonStyle(HeroButton(prominent: false, square: true))
                .help(light ? "Turn the light off" : "Turn the light on")
            }
            if busy {
                Menu {
                    ForEach(PrinterStatus.Speed.allCases) { speed in
                        Button {
                            printer.setSpeed(speed)
                        } label: {
                            if speed == s.speed {
                                Label("\(speed.label) (\(speed.percent)%)", systemImage: "checkmark")
                            } else {
                                Text("\(speed.label) (\(speed.percent)%)")
                            }
                        }
                    }
                } label: {
                    // Drawn by hand so it stays white on the dark card (a stock menu greys out).
                    HStack(spacing: 6) {
                        Image(systemName: "speedometer")
                        Text(s.speed.label)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Print speed")
            }
        }
        .disabled(printer.link != .online)
    }
}

private struct HeroButton: ButtonStyle {
    var prominent: Bool
    var square = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, square ? 11 : 16)
            .padding(.vertical, 8)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(Capsule().fill(prominent ? Color.white : Color.white.opacity(0.14)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// When there's no camera: a build plate seen from the front, filling up with layers.
private struct PlateBackdrop: View {
    let progress: Double
    let active: Bool
    let tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            Canvas { g, size in
                g.fill(Path(CGRect(origin: .zero, size: size)),
                       with: .linearGradient(Gradient(colors: [Color(white: 0.16), Color(white: 0.06)]),
                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                // Grid on the plate.
                let plateTop = size.height * 0.78
                for i in 0...24 {
                    let x = size.width * CGFloat(i) / 24
                    var line = Path()
                    line.move(to: CGPoint(x: size.width / 2 + (x - size.width / 2) * 0.55, y: plateTop))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    g.stroke(line, with: .color(.white.opacity(0.05)), lineWidth: 1)
                }
                // The part, layer by layer.
                let maxHeight = size.height * 0.42
                let built = maxHeight * CGFloat(min(max(progress, 0), 1))
                let width = size.width * 0.22
                let left = size.width * 0.62
                let layers = Int(built / 4)
                for layer in 0..<max(layers, 0) {
                    let y = plateTop - CGFloat(layer + 1) * 4
                    let rect = CGRect(x: left, y: y, width: width, height: 3)
                    g.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(tint.opacity(0.35 + 0.5 * Double(layer) / Double(max(layers, 1)))))
                }
                // The nozzle sweeping across the top layer.
                if active {
                    let t = context.date.timeIntervalSinceReferenceDate
                    let sweep = (sin(t * 2.2) + 1) / 2
                    let nx = left + width * CGFloat(sweep)
                    let ny = plateTop - CGFloat(layers) * 4 - 6
                    var nozzle = Path()
                    nozzle.move(to: CGPoint(x: nx - 9, y: ny - 14))
                    nozzle.addLine(to: CGPoint(x: nx + 9, y: ny - 14))
                    nozzle.addLine(to: CGPoint(x: nx + 3, y: ny))
                    nozzle.addLine(to: CGPoint(x: nx - 3, y: ny))
                    nozzle.closeSubpath()
                    g.fill(nozzle, with: .color(.white.opacity(0.75)))
                    g.fill(Path(ellipseIn: CGRect(x: nx - 10, y: ny - 2, width: 20, height: 8)), with: .color(tint.opacity(0.35)))
                }
            }
        }
    }
}

private struct CameraChip: View {
    @EnvironmentObject var printer: BambuPrinter
    @State private var showHelp = false

    var body: some View {
        Button { showHelp.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(text)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(.black.opacity(0.35)))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showHelp, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Camera").font(.headline)
                Text(help)
                    .fixedSize(horizontal: false, vertical: true)
                if printer.camera != .live {
                    Button("Try again") {
                        printer.stopCamera()
                        printer.startCamera()
                    }
                }
            }
            .padding(14)
            .frame(width: 300)
        }
    }

    private var icon: String {
        printer.camera == .live ? "video.fill" : "video.slash"
    }

    private var text: String {
        switch printer.camera {
        case .live: return "LIVE"
        case .starting: return "Starting camera"
        default: return "No camera"
        }
    }

    private var help: String {
        switch printer.camera {
        case .live: return "The printer's camera, a few pictures a second. It stops when you leave this screen."
        case .starting: return "Opening the printer's camera stream…"
        case .needsFFmpeg: return "macOS can't play the P2S camera stream by itself. Install ffmpeg once (in Terminal: brew install ffmpeg) and the picture shows up here."
        case .needsLiveview: return "On the printer, turn on LAN Only Liveview (Settings, Network). It's needed for the camera to be seen on your network."
        case .failed(let why): return "The camera didn't start: \(why)"
        case .off: return "The camera starts when the printer is connected."
        }
    }
}

// MARK: - Temperatures

private struct TemperaturePanel: View {
    @EnvironmentObject var printer: BambuPrinter

    var body: some View {
        let s = printer.status
        Panel("Temperatures") {
            HStack(spacing: 12) {
                TempGauge(title: "Nozzle", symbol: "flame.fill", value: s.nozzle, target: s.nozzleTarget, scale: 320)
                TempGauge(title: "Bed", symbol: "square.fill.on.square", value: s.bed, target: s.bedTarget, scale: 120)
                TempGauge(title: "Chamber", symbol: "cube.transparent", value: s.chamber, target: nil, scale: 65)
            }
        }
    }
}

private struct TempGauge: View {
    let title: String
    let symbol: String
    let value: Double?
    let target: Double?
    let scale: Double

    private var heating: Bool {
        guard let value, let target, target > 0 else { return false }
        return target - value > 3
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Arc(fraction: 1)
                    .stroke(Theme.track, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                Arc(fraction: min(max((value ?? 0) / scale, 0), 1))
                    .stroke(AngularGradient(colors: [Color(light: 0x3A8DDE, dark: 0x4C9BEB), Theme.ember, Theme.warn],
                                            center: .center, startAngle: .degrees(135), endAngle: .degrees(405)),
                            style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .animation(.easeOut(duration: 0.6), value: value)
                if let target, target > 0 {
                    TargetTick(fraction: min(target / scale, 1))
                        .stroke(Color.primary.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                VStack(spacing: 0) {
                    Text(value.map { "\(Int($0.rounded()))°" } ?? "–")
                        .font(.stat(26))
                        .contentTransition(.numericText())
                    if let target, target > 0 {
                        Text("→ \(Int(target))°")
                            .font(.caption)
                            .foregroundStyle(heating ? Theme.ember : .secondary)
                    }
                }
            }
            .frame(width: 110, height: 100)
            Label(title, systemImage: symbol)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A 270° arc opening at the bottom.
private struct Arc: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2 - 6
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY + 4), radius: radius,
                    startAngle: .degrees(135), endAngle: .degrees(135 + 270 * max(fraction, 0.0001)), clockwise: false)
        return path
    }
}

private struct TargetTick: Shape {
    var fraction: Double

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2 - 6
        let angle = Angle.degrees(135 + 270 * fraction).radians
        let center = CGPoint(x: rect.midX, y: rect.midY + 4)
        var path = Path()
        path.move(to: CGPoint(x: center.x + cos(angle) * (radius - 8), y: center.y + sin(angle) * (radius - 8)))
        path.addLine(to: CGPoint(x: center.x + cos(angle) * (radius + 8), y: center.y + sin(angle) * (radius + 8)))
        return path
    }
}

// MARK: - Filament

private struct FilamentPanel: View {
    @EnvironmentObject var printer: BambuPrinter

    var body: some View {
        let s = printer.status
        if !s.amsUnits.isEmpty || s.externalSpool != nil {
            Panel("Filament") {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(s.amsUnits) { unit in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(s.amsUnits.count > 1 ? "AMS \(["A", "B", "C", "D"][min(unit.id, 3)])" : "AMS")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if let humidity = unit.humidity {
                                    Label("\(humidity)%", systemImage: "humidity")
                                        .font(.caption)
                                        .foregroundStyle(humidity > 40 ? Theme.warn : .secondary)
                                        .help("Humidity inside the AMS")
                                }
                                if let temp = unit.temperature {
                                    Label("\(Int(temp))°", systemImage: "thermometer.medium")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            HStack(spacing: 10) {
                                ForEach(unit.trays) { tray in
                                    SpoolView(tray: tray, active: tray.id == s.activeTrayID)
                                }
                            }
                        }
                    }
                    if let spool = s.externalSpool, !spool.isEmpty {
                        HStack(spacing: 10) {
                            SpoolView(tray: spool, active: s.activeTrayID == 254 || s.activeTrayID == 255)
                                .frame(maxWidth: 120)
                            Text("Spool holder")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct SpoolView: View {
    let tray: PrinterStatus.Tray
    let active: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if tray.isEmpty {
                    Circle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        .foregroundStyle(.secondary.opacity(0.6))
                } else {
                    Circle()
                        .fill(Color(printerHex: tray.colorHex).gradient)
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                    Circle()
                        .fill(Theme.panel)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                }
                if active {
                    Circle()
                        .strokeBorder(Theme.ember, lineWidth: 3)
                        .padding(-5)
                        .shadow(color: Theme.ember.opacity(0.6), radius: 6)
                }
            }
            .frame(width: 54, height: 54)
            .padding(5)

            VStack(spacing: 2) {
                Text(tray.isEmpty ? "Empty" : tray.material)
                    .font(.callout.weight(.semibold))
                Text(tray.isEmpty ? tray.label : (tray.name.isEmpty ? tray.label : tray.name))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let remain = tray.remain, !tray.isEmpty {
                ProgressBar(progress: Double(remain) / 100, color: remain < 15 ? Theme.warn : Color(printerHex: tray.colorHex), height: 4)
                    .frame(width: 54)
                    .help("\(remain)% left")
            } else {
                Color.clear.frame(height: 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(active ? Theme.ember.opacity(0.08) : Color.clear)
        )
        .overlay(alignment: .topTrailing) {
            if active {
                Text("IN USE")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.ember))
                    .foregroundStyle(.white)
                    .offset(x: -4, y: 2)
            }
        }
    }
}

// MARK: - Problems

private struct ProblemsPanel: View {
    @EnvironmentObject var printer: BambuPrinter

    var body: some View {
        let problems = printer.status.problems
        if !problems.isEmpty {
            Panel("Printer messages") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(problems) { problem in
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .foregroundStyle(Theme.warn)
                            Text(problem.text)
                            Spacer()
                            Link("Look up", destination: URL(string: "https://www.google.com/search?q=Bambu+Lab+P2S+HMS+\(problem.code)")!)
                        }
                    }
                    Text("The printer's screen says what each one means and what to do.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Queue

private struct QueuePanel: View {
    @EnvironmentObject var printer: BambuPrinter
    @State private var importing = false
    @State private var dropTargeted = false

    private var threeMF: UTType { UTType(filenameExtension: "3mf") ?? .data }

    var body: some View {
        Panel("Queue", trailing: {
            HStack(spacing: 8) {
                if printer.queue.contains(where: { $0.status.isFinished }) {
                    Button("Clear finished") { printer.clearFinished() }
                        .buttonStyle(.borderless)
                        .font(.callout)
                }
                Button { importing = true } label: { Label("Add", systemImage: "plus") }
            }
        }) {
            VStack(alignment: .leading, spacing: 12) {
                if printer.plateNeedsClearing && printer.queue.contains(where: { $0.status == .waiting }) {
                    HStack(spacing: 10) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundStyle(Theme.ember)
                        Text("The next print waits until the plate is clear.")
                            .font(.callout)
                        Spacer()
                        Button("Plate is clear") { printer.confirmPlateClear() }
                            .buttonStyle(.borderedProminent)
                            .disabled(printer.link != .online)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.ember.opacity(0.1)))
                }

                if printer.queue.isEmpty {
                    dropZone
                } else {
                    VStack(spacing: 8) {
                        ForEach(printer.queue) { job in
                            QueueRow(job: job)
                        }
                    }
                    dropZone
                        .frame(height: 56)
                }

                Toggle(isOn: Binding(get: { printer.autoStart }, set: { printer.autoStart = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start the next one by itself")
                        Text("Once you've said the plate is clear and the printer is free.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [threeMF], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { printer.add(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.pathExtension.lowercased() == "3mf" }
            guard !files.isEmpty else { return false }
            printer.add(files)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.title2)
                .foregroundStyle(dropTargeted ? Theme.ember : .secondary)
            if printer.queue.isEmpty {
                Text("Drop sliced .3mf files here")
                    .font(.callout.weight(.medium))
                Text("In Bambu Studio: slice, then File, Export, Export plate sliced file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: printer.queue.isEmpty ? 140 : 56)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundStyle(dropTargeted ? Theme.ember : Color.secondary.opacity(0.4))
        )
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(dropTargeted ? Theme.ember.opacity(0.06) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { importing = true }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
    }
}

private struct QueueRow: View {
    @EnvironmentObject var printer: BambuPrinter
    let job: PrintJob
    @State private var showingOptions = false

    private var index: Int? { printer.queue.firstIndex { $0.id == job.id } }
    private var isNext: Bool { printer.nextJob?.id == job.id }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(job.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if isNext && job.status == .waiting {
                        Text("NEXT")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.ember.opacity(0.2)))
                            .foregroundStyle(Theme.ember)
                    }
                }
                meta
                filaments
                statusLine
            }
            Spacer(minLength: 0)
            actions
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(job.status == .printing ? 0.06 : 0.03)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(job.status == .printing ? Theme.ember.opacity(0.5) : Color.clear, lineWidth: 1.5)
        )
        .opacity(job.status.isFinished ? 0.7 : 1)
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
            if let image = printer.thumbnail(for: job) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(4)
            } else {
                Image(systemName: "cube")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 58, height: 58)
    }

    private var meta: some View {
        HStack(spacing: 10) {
            if job.plates.count > 1 {
                Menu {
                    ForEach(job.plates) { plate in
                        Button("Plate \(plate.index)") { printer.setPlate(plate.index, for: job.id) }
                    }
                } label: {
                    Text("Plate \(job.plate)")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(job.status != .waiting)
            }
            if let plate = job.currentPlate {
                if plate.seconds > 0 {
                    Label(BambuPrinter.duration(max(1, plate.seconds / 60)), systemImage: "clock")
                }
                if plate.grams > 0 {
                    Label(String(format: "%.0f g", plate.grams), systemImage: "scalemass")
                }
            }
            if job.copies > 1 {
                Text("×\(job.copies)")
                    .fontWeight(.semibold)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// Each filament the file needs, and which tray it'll come from.
    @ViewBuilder
    private var filaments: some View {
        let needs = job.currentPlate?.filaments ?? []
        if !needs.isEmpty {
            HStack(spacing: 6) {
                ForEach(Array(needs.enumerated()), id: \.offset) { offset, need in
                    let trayID = offset < job.trayMapping.count ? job.trayMapping[offset] : nil
                    let tray = printer.allTrays.first { $0.id == trayID }
                    Menu {
                        ForEach(printer.allTrays) { option in
                            Button("\(option.label): \(option.material) \(option.name)") {
                                printer.update(job.id) { j in
                                    var mapping = j.trayMapping
                                    while mapping.count < needs.count { mapping.append(option.id) }
                                    mapping[offset] = option.id
                                    j.trayMapping = mapping
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Circle().fill(Color(printerHex: need.color)).frame(width: 10, height: 10)
                            Image(systemName: "arrow.right").font(.system(size: 7, weight: .bold))
                            Circle().fill(tray.map { Color(printerHex: $0.colorHex) } ?? Color.secondary.opacity(0.3)).frame(width: 10, height: 10)
                            Text(tray?.label ?? "?").font(.caption2)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(job.status != .waiting || printer.allTrays.isEmpty)
                    .help("\(need.type) \(need.color) from \(tray.map { "\($0.label) (\($0.material))" } ?? "a tray chosen when sending")")
                }
            }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if job.status == .sending, let sending = printer.sending, sending.id == job.id {
            HStack(spacing: 6) {
                ProgressBar(progress: sending.progress, color: Theme.ember, height: 4)
                    .frame(width: 120)
                Text("Sending \(Int(sending.progress * 100))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if job.status != .waiting || job.message != nil {
            Text([job.status == .waiting ? nil : job.status.label, job.message].compactMap { $0 }.joined(separator: ". "))
                .font(.caption)
                .foregroundStyle(job.status == .failed ? Theme.warn : (job.status == .printing || job.status == .starting ? Theme.ember : .secondary))
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 2) {
            switch job.status {
            case .waiting:
                Button { printer.printNow(job.id) } label: { Image(systemName: "play.fill") }
                    .help(printer.whyNotReady ?? "Send and print now")
                    .disabled(printer.whyNotReady != nil)
                Menu {
                    Button("Move to top") { printer.moveToTop(job.id) }
                    Button("Move up") { printer.move(job.id, by: -1) }
                    Button("Move down") { printer.move(job.id, by: 1) }
                    Divider()
                    Picker("Copies", selection: Binding(get: { job.copies }, set: { v in printer.update(job.id) { $0.copies = v } })) {
                        ForEach([1, 2, 3, 4, 5, 6, 8, 10], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Divider()
                    Toggle("Level the bed first", isOn: Binding(get: { job.levelBed }, set: { v in printer.update(job.id) { $0.levelBed = v } }))
                    Toggle("Flow calibration", isOn: Binding(get: { job.flowCalibration }, set: { v in printer.update(job.id) { $0.flowCalibration = v } }))
                    Toggle("Timelapse", isOn: Binding(get: { job.timelapse }, set: { v in printer.update(job.id) { $0.timelapse = v } }))
                    Toggle("Use the AMS", isOn: Binding(get: { job.useAMS }, set: { v in printer.update(job.id) { $0.useAMS = v } }))
                    Divider()
                    Button("Remove", role: .destructive) { printer.remove(job.id) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            case .sending, .starting, .printing:
                ProgressView().controlSize(.small)
            case .done, .failed, .cancelled:
                Button { printer.requeue(job.id) } label: { Image(systemName: "arrow.clockwise") }
                    .help("Put it back in the queue")
                Button { printer.remove(job.id) } label: { Image(systemName: "xmark") }
                    .help("Remove")
            }
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Details and setup

private struct PrinterDetailsPanel: View {
    @EnvironmentObject var printer: BambuPrinter
    @Binding var showingSetup: Bool

    var body: some View {
        let s = printer.status
        Panel("Details", trailing: {
            Button("Edit…") { showingSetup = true }
                .buttonStyle(.borderless)
        }) {
            VStack(alignment: .leading, spacing: 6) {
                row("Address", printer.host)
                row("Serial number", printer.serial)
                if let wifi = s.wifiSignal { row("Wi-Fi", wifi) }
                if let nozzle = s.nozzleSize { row("Nozzle", "\(nozzle) mm") }
                if let fan = s.partFan { row("Part fan", "\(fan)%") }
                if let fan = s.auxFan { row("Aux fan", "\(fan)%") }
                if let fan = s.chamberFan { row("Chamber fan", "\(fan)%") }
                if !s.hasStorage {
                    Text("No USB drive or SD card in the printer, so files can't be sent to it.")
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).textSelection(.enabled)
        }
        .font(.callout)
    }
}

/// Setting up (or changing) the printer.
struct PrinterSetupCard: View {
    @EnvironmentObject var printer: BambuPrinter
    @EnvironmentObject var secrets: Secrets
    let onDone: () -> Void

    @State private var name = ""
    @State private var host = ""
    @State private var serial = ""
    @State private var code = ""
    @State private var confirmForget = false

    var body: some View {
        Surface(padding: 22) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.ember.gradient)
                            .frame(width: 52, height: 52)
                        Image(systemName: "cube.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(printer.isSetUp ? "Printer details" : "Add your Bambu Lab printer")
                            .font(.display(22))
                        Text("Live status, the camera, and printing from your queue, over your own network.")
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("On the printer first").font(.headline)
                    step(1, "Settings, Network: turn on **LAN Only mode**, then **Developer Mode**. Bambu's newer firmware only lets other apps connect with both on. While LAN Only is on, Bambu Handy and cloud printing don't reach the printer.")
                    step(2, "Turn on **LAN Only Liveview** too if you want the camera here.")
                    step(3, "Note the **IP address** and **access code** (Settings, Network) and the **serial number** (Settings, Device).")
                    step(4, "Put a USB drive or SD card in the printer: files are sent to it.")
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Name").foregroundStyle(.secondary)
                        TextField("P2S", text: $name).textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("IP address").foregroundStyle(.secondary)
                        TextField("192.168.1.50", text: $host).textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("Serial number").foregroundStyle(.secondary)
                        TextField("e.g. 22E…", text: $serial).textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("Access code").foregroundStyle(.secondary)
                        SecureField(secrets.has(.printerAccessCode) ? "Saved (type to replace)" : "8 characters", text: $code)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                HStack {
                    if printer.isSetUp {
                        Button("Remove printer", role: .destructive) { confirmForget = true }
                    }
                    Spacer()
                    if printer.isSetUp {
                        Button("Cancel") { onDone() }
                    }
                    Button(printer.isSetUp ? "Save" : "Connect") {
                        printer.save(name: name.isEmpty ? "P2S" : name, host: host, serial: serial, accessCode: code.isEmpty ? nil : code)
                        code = ""
                        onDone()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty
                              || serial.trimmingCharacters(in: .whitespaces).isEmpty
                              || (code.isEmpty && !secrets.has(.printerAccessCode)))
                }
                Text("The access code is kept in a file only your Mac user can read, and is never included in exports.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            name = printer.isSetUp ? printer.name : ""
            host = printer.host
            serial = printer.serial
        }
        .confirmationDialog("Remove this printer from Life Dashboard?", isPresented: $confirmForget) {
            Button("Remove", role: .destructive) {
                printer.forget()
                onDone()
            }
        } message: {
            Text("The queue stays; you can add the printer again later.")
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.ember.opacity(0.18)))
                .foregroundStyle(Theme.ember)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
