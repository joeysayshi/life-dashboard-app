import SwiftUI

// The JARVIS look on the iPhone (Joey, 18 Dec 2026): Joey's live core (on every screen, in the HUD
// strip at the top), the boot animation, and Mission Control at the top of Today: the time, weather,
// next event, what's due, habits left and the Mac's status, with gauges. Cyan on navy, like
// full-screen Joey on the Mac (Views/Joey/JarvisView.swift).

enum HUD {
    static let cyan = Color(lookHex: 0x4FD8F5)
    static let amber = Color(lookHex: 0xF5B94F)
    static let coral = Color(lookHex: 0xF5736A)
    static let navy = Color(lookHex: 0x061019)

    static func color(_ mode: PhoneBrain.Mode) -> Color {
        switch mode {
        case .idle: return cyan
        case .listening: return coral
        case .thinking: return amber
        case .talking: return cyan
        }
    }

    static func word(_ mode: PhoneBrain.Mode) -> String {
        switch mode {
        case .idle: return "Ready"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .talking: return "Talking"
        }
    }
}

// MARK: - The core

/// Joey's core: rings that turn, a glowing centre that breathes, pulses while listening, spins
/// faster while thinking and moves with the words while talking.
struct JoeyCore: View {
    var mode: PhoneBrain.Mode
    var size: CGFloat = 120

    var body: some View {
        let color = HUD.color(mode)
        // Only redraws at 30 fps; slower when idle to save battery.
        TimelineView(.animation(minimumInterval: mode == .idle ? 1.0 / 15 : 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let speed: Double = mode == .thinking ? 2.4 : (mode == .idle ? 0.25 : 0.8)
            let pulse: Double = {
                switch mode {
                case .listening: return 0.5 + 0.5 * sin(t * 6)
                case .talking: return 0.5 + 0.5 * abs(sin(t * 9) * cos(t * 3.7))
                case .thinking: return 0.5 + 0.5 * sin(t * 3)
                case .idle: return 0.5 + 0.5 * sin(t * 1.2)
                }
            }()
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [color.opacity(0.35 + 0.25 * pulse), .clear], center: .center,
                                         startRadius: 0, endRadius: size * 0.55))
                Circle()
                    .stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: max(1, size * 0.012), dash: [size * 0.02, size * 0.035]))
                    .rotationEffect(.radians(t * speed * 0.6))
                    .padding(size * 0.02)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(color.opacity(0.8), style: StrokeStyle(lineWidth: max(1.5, size * 0.025), lineCap: .round))
                    .rotationEffect(.radians(-t * speed))
                    .padding(size * 0.12)
                Circle()
                    .trim(from: 0.1, to: 0.35)
                    .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.03), lineCap: .round))
                    .rotationEffect(.radians(t * speed * 1.7))
                    .padding(size * 0.2)
                Circle()
                    .fill(color.opacity(0.9))
                    .frame(width: size * (0.2 + 0.08 * pulse), height: size * (0.2 + 0.08 * pulse))
                    .shadow(color: color, radius: size * 0.12)
            }
            .frame(width: size, height: size)
        }
        .accessibilityElement()
        .accessibilityLabel("Joey: \(HUD.word(mode))")
    }
}

/// The core, following Joey's state on this phone (the mic, a reply being worked on, talking).
struct LiveJoeyCore: View {
    var size: CGFloat = 120
    @ObservedObject private var brain = PhoneBrain.shared
    @ObservedObject private var ears = Dictation.shared
    @ObservedObject private var speaker = Speaker.shared

    var body: some View {
        let _ = (brain.busy, brain.macBusy, ears.isListening, speaker.isSpeaking)
        JoeyCore(mode: brain.mode, size: size)
    }
}

// MARK: - The HUD strip on every screen

/// A thin strip across the top of every tab: the live core, Joey's state and the Mac's status.
/// Tapping the core opens Joey, listening.
struct JoeyStrip: View {
    var talk: () -> Void
    @ObservedObject private var brain = PhoneBrain.shared
    @ObservedObject private var ears = Dictation.shared
    @ObservedObject private var speaker = Speaker.shared
    @ObservedObject private var mac = MacStatus.shared
    @EnvironmentObject var client: LinkClient

    var body: some View {
        let _ = (brain.busy, brain.macBusy, ears.isListening, speaker.isSpeaking)
        let mode = brain.mode
        HStack(spacing: 8) {
            Button(action: talk) {
                HStack(spacing: 6) {
                    JoeyCore(mode: mode, size: 26)
                    Text(HUD.word(mode).uppercased())
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(HUD.color(mode))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Talk to \(Words.assistant)")
            Spacer(minLength: 8)
            Circle()
                .fill(mac.dotColor(client))
                .frame(width: 7, height: 7)
            Text(mac.line(client))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial.opacity(JoeyLook.isOn ? 0 : 1))
        .background(JoeyLook.isOn ? HUD.navy.opacity(0.85) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(HUD.cyan.opacity(JoeyLook.isOn ? 0.25 : 0.08)).frame(height: 0.5) }
    }
}

// MARK: - The Mac's status

/// Whether the Mac answers, Tap In's state, the printer and the Mac's Joey, checked every 20
/// seconds while the app is open (and paired). Also written to the widgets' snapshot.
@MainActor
final class MacStatus: ObservableObject {
    static let shared = MacStatus()

    @Published private(set) var away: Bool?
    @Published private(set) var printer: PrinterDTO?
    @Published private(set) var joey: String?
    private var loop: Task<Void, Never>?

    func foreground(_ active: Bool) {
        loop?.cancel()
        loop = nil
        guard active else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func check() async {
        let client = LinkClient.shared
        guard client.isPaired else {
            WidgetSnapshot.update { $0.mac = "notPaired"; $0.macName = nil }
            return
        }
        if let tap = try? await client.call("tapin.get", as: TapInDTO.self, timeout: 6) {
            away = tap.away
            joey = (try? await client.call("joey.state", as: JoeyStateDTO.self, timeout: 6))?.state
            printer = try? await client.call("printer.get", as: PrinterDTO.self, timeout: 6)
        }
        let reachable = client.reach == .connected
        WidgetSnapshot.update { snapshot in
            snapshot.macName = client.macName
            snapshot.mac = reachable ? "connected" : "unreachable"
            snapshot.macAway = reachable ? away : nil
            snapshot.macJoey = reachable ? joey : nil
            if reachable, let printer, printer.setUp {
                snapshot.printer = printer.busy ? (printer.job ?? printer.state) : printer.state
                snapshot.printerPercent = printer.busy ? printer.percent : nil
            } else {
                snapshot.printer = nil
                snapshot.printerPercent = nil
            }
        }
    }

    func dotColor(_ client: LinkClient) -> Color {
        guard client.isPaired else { return .gray }
        switch client.reach {
        case .connected: return away == true ? HUD.amber : Palette.good
        case .unknown: return .gray
        default: return HUD.coral
        }
    }

    func line(_ client: LinkClient) -> String {
        guard client.isPaired else { return "NO \(Words.computer.uppercased()) PAIRED" }
        switch client.reach {
        case .connected:
            var text = client.macName.uppercased()
            text += away == true ? " · AWAY" : " · ONLINE"
            if let printer, printer.setUp, printer.busy { text += " · PRINT \(printer.percent)%" }
            return text
        case .unknown: return "CHECKING \(client.macName.uppercased())"
        case .unreachable: return "\(client.macName.uppercased()) OUT OF REACH"
        case .refused: return "NOT PAIRED ANY MORE"
        }
    }
}

// MARK: - Boot animation

/// A short start-up sequence when the app opens (under a second and a half; tap to skip).
struct BootOverlay: View {
    @Binding var done: Bool
    @State private var progress = 0.0
    @State private var fade = false

    var body: some View {
        ZStack {
            HUD.navy.ignoresSafeArea()
            Scanlines().ignoresSafeArea()
            VStack(spacing: 18) {
                JoeyCore(mode: .thinking, size: 150)
                    .scaleEffect(0.6 + 0.4 * progress)
                Text("\(Words.assistant.uppercased()) ONLINE")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(HUD.cyan)
                    .opacity(progress)
                Capsule()
                    .fill(HUD.cyan.opacity(0.15))
                    .frame(width: 160, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(HUD.cyan).frame(width: 160 * progress, height: 3)
                    }
            }
        }
        .opacity(fade ? 0 : 1)
        .onTapGesture { finish() }
        .task {
            withAnimation(.easeOut(duration: 0.9)) { progress = 1 }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            finish()
        }
    }

    private func finish() {
        guard !fade else { return }
        Sounds.play(.done)
        withAnimation(.easeIn(duration: 0.3)) { fade = true }
        Task {
            try? await Task.sleep(nanoseconds: 320_000_000)
            done = true
        }
    }
}

/// Faint horizontal lines, like an old HUD screen.
struct Scanlines: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var y: CGFloat = 0
            while y < size.height {
                path.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                y += 4
            }
            context.fill(path, with: .color(HUD.cyan.opacity(0.035)))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Mission Control (top of Today)

struct MissionControl: View {
    /// The Mac's Today, when it answers.
    var today: TodayDTO?
    var talk: () -> Void
    @ObservedObject private var store = PhoneStore.shared
    @ObservedObject private var weather = PhoneWeather.shared
    @ObservedObject private var calendar = PhoneCalendar.shared
    @EnvironmentObject var client: LinkClient
    @ObservedObject private var mac = MacStatus.shared

    var body: some View {
        let _ = store.version
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                Button(action: talk) { LiveJoeyCore(size: 116) }
                    .buttonStyle(PressScale())
                    .accessibilityLabel("Talk to \(Words.assistant)")
                VStack(alignment: .leading, spacing: 4) {
                    TimelineView(.everyMinute) { context in
                        Text(context.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 40, weight: .semibold, design: .monospaced))
                            .foregroundStyle(HUD.cyan)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                    }
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    weatherLine
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                gauge("DUE", value: tasksLeft, total: tasksTotal, detail: tasksLeft == 0 ? "clear" : "\(tasksLeft) left")
                gauge("HABITS", value: habitsDone, total: habitsTotal, detail: habitsTotal == 0 ? "none" : "\(habitsTotal - habitsDone) left", fill: true)
                gauge("WATER", value: checkIn.water, total: max(1, checkIn.waterTarget), detail: "\(checkIn.water)/\(checkIn.waterTarget)", fill: true)
            }

            if let next = nextEvent {
                hudRow("calendar", "NEXT", "\(next.title) · \(next.allDay ? "all day" : TimeText.time(next.start))")
            }
            hudRow(Words.isPC ? "pc" : "desktopcomputer", Words.computer.uppercased(), mac.line(client).capitalized, dot: mac.dotColor(client))
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(HUD.navy.opacity(JoeyLook.isOn ? 0.75 : 0.92))
                .overlay(Scanlines().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(HUD.cyan.opacity(0.35), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .padding(.top, 8)
    }

    // What's shown comes from the account's copy when signed in, otherwise from the Mac.
    private var useStore: Bool { store.isOn && store.hasCopy }
    private var tasks: [TaskDTO] { useStore ? store.taskCards : (today?.tasks ?? []) }
    private var habits: [HabitDTO] { useStore ? store.habitCards : (today?.habits ?? []) }
    private var checkIn: CheckInDTO {
        if useStore { return store.checkIn }
        return today?.checkIn ?? CheckInDTO(mood: nil, energy: nil, sleep: nil, water: 0, coffee: 0, waterTarget: 8, sleepTarget: 8, steps: nil)
    }
    private var tasksTotal: Int { tasks.count }
    private var tasksLeft: Int { tasks.filter { !$0.done }.count }
    private var habitsTotal: Int { habits.count }
    private var habitsDone: Int { habits.filter(\.done).count }

    private var nextEvent: EventDTO? {
        let now = Date().timeIntervalSince1970
        if let today, let event = today.events.first(where: { !$0.allDay && $0.end > now }) { return event }
        return calendar.next
    }

    @ViewBuilder
    private var weatherLine: some View {
        if let mac = today?.weather {
            Label("\(Int(mac.temperature.rounded()))° \(mac.summary.lowercased())", systemImage: mac.symbol)
                .font(.subheadline)
                .symbolRenderingMode(.multicolor)
        } else if let temperature = weather.temperature {
            Label("\(Int(temperature.rounded()))° \(weather.summary.lowercased())", systemImage: weather.symbol)
                .font(.subheadline)
                .symbolRenderingMode(.multicolor)
        }
    }

    /// A ring gauge. With `fill`, it shows how much is done; otherwise how much is still to do.
    private func gauge(_ title: String, value: Int, total: Int, detail: String, fill: Bool = false) -> some View {
        let share = total == 0 ? (fill ? 0 : 1) : Double(fill ? value : total - value) / Double(total)
        return VStack(spacing: 6) {
            ZStack {
                Circle().stroke(HUD.cyan.opacity(0.15), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, share)))
                    .stroke(HUD.cyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: share)
                Text(detail)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(6)
            }
            .frame(width: 64, height: 64)
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func hudRow(_ symbol: String, _ title: String, _ value: String, dot: Color? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(HUD.cyan)
                .frame(width: 20)
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
            Text(value)
                .font(.subheadline)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Loading, by Joey's rules

/// Nothing for the first second, a placeholder from one to ten seconds, then progress with an
/// estimate of the time left.
struct PatientLoading: View {
    var since: Date
    /// About how long this usually takes, for the "time left" line.
    var usual: TimeInterval = 20
    var what = "Loading"

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let elapsed = context.date.timeIntervalSince(since)
            if elapsed < 1 {
                Color.clear.frame(height: 1)
            } else if elapsed < 10 {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(0..<3, id: \.self) { row in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Palette.track)
                            .frame(height: 14)
                            .frame(maxWidth: row == 2 ? 160 : .infinity, alignment: .leading)
                    }
                }
                .redacted(reason: .placeholder)
            } else {
                let left = max(5, usual - elapsed)
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: min(0.95, elapsed / max(usual, elapsed + 5)))
                    Text("\(what)… about \(Int(left.rounded())) seconds left")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
