import SwiftUI
import CoreMotion

/// Trackpad, Motion: the iPhone as an air mouse and a motion game controller.
/// Turn it left and right and tilt it up and down: the pointer follows where the phone points
/// (the top of the phone held flat like a remote, or the back camera held up like a window).
/// Push it forward or pull it back: walk (W/S) in games, or scroll. Lean it left or right: strafe
/// (A/D). Tap the screen to click, two fingers to right-click, and the buttons for jump and the rest.
@MainActor
final class MotionPad: ObservableObject {
    static let shared = MotionPad()

    enum Style: String, CaseIterable, Identifiable {
        case mouse, game
        var id: String { rawValue }
        var title: String { self == .mouse ? "Air mouse" : "Game" }
    }

    enum Push: String, CaseIterable, Identifiable {
        case walk, scroll, click, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .walk: return "Walk (W / S)"
            case .scroll: return "Scroll"
            case .click: return "Click"
            case .off: return "Nothing"
            }
        }
    }

    enum Walking: Equatable { case still, forward, back }

    @Published private(set) var running = false
    @Published private(set) var walking: Walking = .still
    @Published private(set) var leaning: String?
    @Published var touching = false
    @Published var style: Style { didSet { save(style.rawValue, "motion.style"); applyDefaults(); releaseAll() } }
    @Published var push: Push { didSet { save(push.rawValue, "motion.push"); if push != .walk { setWalking(.still) } } }
    @Published var sensitivity: Double { didSet { UserDefaults.standard.set(sensitivity, forKey: "motion.sensitivity") } }
    @Published var invertX: Bool { didSet { UserDefaults.standard.set(invertX, forKey: "motion.invertX") } }
    @Published var invertY: Bool { didSet { UserDefaults.standard.set(invertY, forKey: "motion.invertY") } }
    /// Only move the pointer while a finger is on the screen (like lifting a mouse to reposition it).
    @Published var holdToAim: Bool { didSet { UserDefaults.standard.set(holdToAim, forKey: "motion.holdToAim") } }
    @Published var leanToStrafe: Bool { didSet { UserDefaults.standard.set(leanToStrafe, forKey: "motion.lean"); if !leanToStrafe { setLean(nil) } } }

    private let manager = CMMotionManager()
    private var neutralRoll: Double?
    private var lastPush = Date.distantPast
    private var held = Set<String>()
    private var keepAlive: Timer?
    private var smoothX = 0.0, smoothY = 0.0

    private init() {
        let d = UserDefaults.standard
        style = Style(rawValue: d.string(forKey: "motion.style") ?? "") ?? .mouse
        push = Push(rawValue: d.string(forKey: "motion.push") ?? "") ?? .scroll
        let s = d.double(forKey: "motion.sensitivity")
        sensitivity = s == 0 ? 1 : s
        invertX = d.bool(forKey: "motion.invertX")
        invertY = d.bool(forKey: "motion.invertY")
        holdToAim = d.bool(forKey: "motion.holdToAim")
        leanToStrafe = d.object(forKey: "motion.lean") as? Bool ?? true
    }

    private func save(_ value: String, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    /// Game style walks with a push; air mouse scrolls with it.
    private func applyDefaults() {
        push = style == .game ? .walk : .scroll
    }

    // MARK: Running

    func start() {
        guard !running, manager.isDeviceMotionAvailable else { return }
        running = true
        neutralRoll = nil
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated { self?.update(motion) }
        }
        // Held keys are repeated every second; the Mac lets go of any it stops hearing about.
        keepAlive = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                for key in MotionPad.shared.held { PadSender.shared.key(key, down: true) }
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        keepAlive?.invalidate()
        keepAlive = nil
        running = false
        releaseAll()
    }

    /// Takes how the phone is held now as straight (for leaning).
    func recenter() {
        neutralRoll = nil
        Haptics.select()
    }

    // MARK: Reading the phone

    private func update(_ m: CMDeviceMotion) {
        let dt = manager.deviceMotionUpdateInterval
        // Which way is down, in the phone's own axes.
        var g = (x: m.gravity.x, y: m.gravity.y, z: m.gravity.z)
        let length = max(0.0001, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
        g = (g.x / length, g.y / length, g.z / length)
        let w = (x: m.rotationRate.x, y: m.rotationRate.y, z: m.rotationRate.z)

        // Where the phone points: its top when held flat (remote), its back camera when held up (window).
        let p: (x: Double, y: Double, z: Double) = abs(g.z) > abs(g.y) ? (0, 1, 0) : (0, 0, -1)

        // Turning: rotation about the up-down line. Tilting: how fast the pointing direction rises.
        let yaw = w.x * g.x + w.y * g.y + w.z * g.z
        let cross = (x: w.y * p.z - w.z * p.y, y: w.z * p.x - w.x * p.z, z: w.x * p.y - w.y * p.x)
        let rise = -(g.x * cross.x + g.y * cross.y + g.z * cross.z)

        func dead(_ v: Double) -> Double { abs(v) < 0.025 ? 0 : v - 0.025 * (v > 0 ? 1 : -1) }
        let gain = 820 * sensitivity
        var dx = dead(yaw) * dt * gain * (invertX ? -1 : 1)
        var dy = -dead(rise) * dt * gain * (invertY ? -1 : 1)
        // A touch of smoothing for the mouse; games get it raw for quick aim.
        if style == .mouse {
            smoothX = smoothX * 0.35 + dx * 0.65
            smoothY = smoothY * 0.35 + dy * 0.65
            dx = smoothX
            dy = smoothY
        }
        if !holdToAim || touching, dx != 0 || dy != 0 {
            PadSender.shared.moveRaw(dx, dy)
        }

        // Push forward / pull back: a quick jolt along where the phone points.
        let a = m.userAcceleration
        let along = a.x * p.x + a.y * p.y + a.z * p.z
        if abs(along) > 0.42, Date().timeIntervalSince(lastPush) > 0.55, push != .off {
            lastPush = Date()
            along > 0 ? pushed() : pulled()
        }

        // Leaning left or right (rolling about where it points): strafe.
        if style == .game && leanToStrafe {
            let roll = asin(max(-1, min(1, g.x)))
            if neutralRoll == nil { neutralRoll = roll }
            let tilt = roll - (neutralRoll ?? 0)
            if tilt > 0.38 { setLean("d") } else if tilt < -0.38 { setLean("a") } else if abs(tilt) < 0.25 { setLean(nil) }
        }
    }

    private func pushed() {
        switch push {
        case .walk: setWalking(walking == .back ? .still : .forward)
        case .scroll: PadSender.shared.scrollRaw(0, 260)
        case .click: PadSender.shared.click("left")
        case .off: break
        }
        Haptics.tap()
    }

    private func pulled() {
        switch push {
        case .walk: setWalking(walking == .forward ? .still : .back)
        case .scroll: PadSender.shared.scrollRaw(0, -260)
        case .click: PadSender.shared.click("right")
        case .off: break
        }
        Haptics.tap()
    }

    // MARK: Keys

    func setWalking(_ new: Walking) {
        guard new != walking else { return }
        walking = new
        setKey("w", new == .forward)
        setKey("s", new == .back)
    }

    private func setLean(_ key: String?) {
        guard key != leaning else { return }
        leaning = key
        setKey("a", key == "a")
        setKey("d", key == "d")
        if key != nil { Haptics.select() }
    }

    func setKey(_ key: String, _ down: Bool) {
        if down {
            guard !held.contains(key) else { return }
            held.insert(key)
        } else {
            guard held.remove(key) != nil else { return }
        }
        PadSender.shared.key(key, down: down)
    }

    /// Taps a key (jump, use, reload...).
    func tapKey(_ key: String) {
        PadSender.shared.key(key, down: true)
        Task {
            try? await Task.sleep(nanoseconds: 90_000_000)
            PadSender.shared.key(key, down: false)
        }
        Haptics.tap()
    }

    func releaseAll() {
        for key in held { PadSender.shared.key(key, down: false) }
        held.removeAll()
        walking = .still
        leaning = nil
    }
}

// MARK: - The screen

struct MotionPadView: View {
    @ObservedObject private var motion = MotionPad.shared
    @State private var showSettings = false
    @State private var touchStart = Date()
    @State private var fingers = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("", selection: $motion.style) {
                    ForEach(MotionPad.Style.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.bordered)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Palette.card)
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(motion.touching ? Color.accentColor.opacity(0.6) : Palette.hairline, lineWidth: motion.touching ? 2 : 1)
                VStack(spacing: 10) {
                    Image(systemName: motion.style == .game ? "gamecontroller.fill" : "cursorarrow.motionlines")
                        .font(.system(size: 40, weight: .light))
                    Text(status).font(.headline)
                    Text(help)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 26)
                }
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !motion.touching { motion.touching = true; touchStart = Date() }
                    }
                    .onEnded { value in
                        motion.touching = false
                        // A quick tap clicks.
                        if Date().timeIntervalSince(touchStart) < 0.25, abs(value.translation.width) < 12, abs(value.translation.height) < 12 {
                            PadSender.shared.click("left")
                            Haptics.tap()
                        }
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2).onEnded { PadSender.shared.click("left", count: 2) }
            )
            .frame(maxHeight: .infinity)

            if motion.style == .game {
                HStack(spacing: 10) {
                    padButton("Jump", "arrow.up.to.line") { motion.tapKey("space") }
                    padButton("Use", "hand.raised") { motion.tapKey("e") }
                    padButton("Reload", "arrow.clockwise") { motion.tapKey("r") }
                    padButton(motion.walking == .still ? "Walk" : "Stop", motion.walking == .still ? "figure.walk" : "stop.fill") {
                        motion.setWalking(motion.walking == .still ? .forward : .still)
                    }
                }
                .frame(height: 64)
            }
            HStack(spacing: 10) {
                padButton("Click", "cursorarrow.click") { PadSender.shared.click("left") }
                padButton("Right click", "contextualmenu.and.cursorarrow") { PadSender.shared.click("right") }
                padButton("Straighten", "scope") { motion.recenter() }
            }
            .frame(height: 64)
        }
        .onAppear { motion.start() }
        .onDisappear { motion.stop() }
        .sheet(isPresented: $showSettings) { settings }
    }

    private var status: String {
        if motion.style == .game {
            var parts: [String] = []
            switch motion.walking {
            case .forward: parts.append("Walking forward")
            case .back: parts.append("Walking back")
            case .still: break
            }
            if let lean = motion.leaning { parts.append(lean == "a" ? "strafing left" : "strafing right") }
            return parts.isEmpty ? "Move the phone to look" : parts.joined(separator: ", ")
        }
        return motion.holdToAim && !motion.touching ? "Hold the screen to aim" : "Point to move the pointer"
    }

    private var help: String {
        if motion.style == .game {
            return "Turn and tilt to look. Push the phone forward to walk, pull back to stop or back up. Lean to strafe. Tap to shoot, buttons for the rest."
        }
        return "Turn and tilt the phone to move the pointer. Tap to click, double-tap to double-click. Push forward or pull back to scroll."
    }

    private func padButton(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassCard(16)
        }
        .buttonStyle(.plain)
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section("Sensitivity") {
                    Slider(value: $motion.sensitivity, in: 0.3...3)
                }
                Section {
                    Picker("Push and pull", selection: $motion.push) {
                        ForEach(MotionPad.Push.allCases) { Text($0.title).tag($0) }
                    }
                    if motion.style == .game {
                        Toggle("Lean to strafe (A / D)", isOn: $motion.leanToStrafe)
                    }
                    Toggle("Only move while holding the screen", isOn: $motion.holdToAim)
                } footer: {
                    Text("Holding the screen to aim lets you put the phone down or reposition it without the pointer moving.")
                }
                Section("Direction") {
                    Toggle("Flip left and right", isOn: $motion.invertX)
                    Toggle("Flip up and down", isOn: $motion.invertY)
                }
            }
            .navigationTitle("Motion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
