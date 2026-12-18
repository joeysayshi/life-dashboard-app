import SwiftUI

// MARK: - One projector for the desk, the wall and movies (14 Dec)

/// Joey plans a ceiling projector that he turns between his desk, a wall and the other wall for
/// movies (his blinds are always down). The Mac sees it as a screen: pick it in "Open full-screen
/// Joey on" (JarvisTV.screenKey). Three modes, by voice ("desk mode", "wall mode", "movie mode",
/// "projector off") or the buttons in Settings, Joey, "Full-screen Joey look". The projector itself
/// is turned by hand or its own remote; the Mac can't move it.
///
/// - Desk: a black, click-through window fills the projector screen and draws on the real desk: a
///   ring on each fingertip the desk camera sees and Joey's name tags (JarvisDesk.labels, from
///   label_desk). Full-screen Joey opens on the main screen meanwhile. Starting desk mode lines the
///   projector up with the camera by itself (calibrate()): four dots, one at a time, each found by
///   comparing a camera frame with and without it (DeskCamera.grayFrame), about 3 seconds. The
///   result (camera point → projector point) is kept in UserDefaults jarvis.projector.map.
/// - Wall: full-screen Joey on the projector (the TV setup).
/// - Movie: Joey's projector windows close and the desk camera stops, so the screen is free for a film.
///
/// Camera frames are only compared in memory; nothing is saved or sent. Nothing while Tap In is Away.
@MainActor
final class JarvisProjector: ObservableObject {
    static let shared = JarvisProjector()

    enum Mode: String { case off, desk, wall, movie }

    @Published private(set) var mode: Mode = .off
    @Published private(set) var calibrating = false
    /// The dot being shown during calibration (0…1 on the projector), or nil.
    @Published private(set) var dot: CGPoint?
    @Published private(set) var status = ""
    private var window: NSWindow?

    nonisolated static let mapKey = "jarvis.projector.map"
    /// Where the four calibration dots go on the projector picture.
    static let dots = [CGPoint(x: 0.15, y: 0.15), CGPoint(x: 0.85, y: 0.15), CGPoint(x: 0.85, y: 0.85), CGPoint(x: 0.15, y: 0.85)]

    private init() {}

    /// The projector, if one is picked and connected.
    var screen: NSScreen? {
        let name = UserDefaults.standard.string(forKey: JarvisTV.screenKey) ?? ""
        guard !name.isEmpty else { return nil }
        return NSScreen.screens.first { $0.localizedName == name }
    }

    // MARK: Modes

    /// Switches mode; the sentence is what Joey says back.
    @discardableResult
    func set(_ new: Mode) -> String {
        guard TapIn.shared.state != .away else { return "Not while you're away." }
        if new != .off, screen == nil {
            return "Pick the projector first: Settings, Joey, \u{201C}Open full-screen Joey on\u{201D}."
        }
        closeWindow()
        let wasDesk = mode == .desk
        mode = new
        switch new {
        case .desk:
            // Full-screen Joey moves to the main screen (JarvisTV.screen is nil in desk mode).
            if Jarvis.shared.isOpen { Jarvis.shared.shutDown() }
            openWindow()
            Task { @MainActor in
                // Let Joey's window close first, then line up.
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                guard self.mode == .desk else { return }
                _ = await self.calibrate()
            }
            return "Desk mode. Lining up with the camera."
        case .wall:
            if Jarvis.shared.isOpen { Jarvis.shared.shutDown() }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if self.mode == .wall { Jarvis.shared.open() }
            }
            return "Wall mode."
        case .movie, .off:
            if Jarvis.shared.isOpen { Jarvis.shared.shutDown() }
            if wasDesk || DeskGestures.shared.running { DeskGestures.shared.stop() }
            return new == .movie ? "Movie mode. Enjoy." : "Projector screen cleared."
        }
    }

    private func openWindow() {
        guard let screen else { return }
        let made = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        made.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        made.backgroundColor = .black
        made.isOpaque = true
        made.ignoresMouseEvents = true
        made.isReleasedWhenClosed = false
        made.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        made.contentView = NSHostingView(rootView: ProjectorDeskView())
        made.setFrame(screen.frame, display: true)
        made.orderFrontRegardless()
        window = made
        if !DeskGestures.shared.running { DeskGestures.shared.start() }
    }

    private func closeWindow() {
        window?.orderOut(nil)
        window = nil
        dot = nil
        calibrating = false
    }

    // MARK: Lining up

    /// Camera point (0…1 from the picture's top-left) → projector point (0…1 from its top-left).
    var map: [Double]? {
        let values = (UserDefaults.standard.string(forKey: JarvisProjector.mapKey) ?? "").split(separator: ",").compactMap { Double($0) }
        return values.count == 8 ? values : nil
    }

    func toProjector(_ camera: CGPoint) -> CGPoint? {
        guard let h = map else { return nil }
        let x = Double(camera.x), y = Double(camera.y)
        let w = h[6] * x + h[7] * y + 1
        guard abs(w) > 1e-9 else { return nil }
        return CGPoint(x: (h[0] * x + h[1] * y + h[2]) / w, y: (h[3] * x + h[4] * y + h[5]) / w)
    }

    /// Shows four dots one after another and finds each in the camera. Returns what to say.
    func calibrate() async -> String {
        guard mode == .desk, window != nil, !calibrating else { return mode == .desk ? "Already lining up." : "Say \u{201C}desk mode\u{201D} first." }
        calibrating = true
        defer { calibrating = false; dot = nil }
        status = "Lining up with the camera…"
        // The camera may still be starting.
        for _ in 0..<50 where !DeskGestures.shared.running { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard DeskGestures.shared.running else { status = "The desk camera isn't on."; return status }
        var found: [CGPoint] = []
        for (index, place) in JarvisProjector.dots.enumerated() {
            dot = nil
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let dark = await DeskGestures.shared.camera.grayFrame() else { status = "No picture from the desk camera."; return status }
            dot = place
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let lit = await DeskGestures.shared.camera.grayFrame() else { status = "No picture from the desk camera."; return status }
            guard let spot = JarvisProjector.brightest(dark, lit) else {
                status = "I couldn't see dot \(index + 1). Point the projector and the camera at the same part of the desk, then say \u{201C}line up the projector\u{201D}."
                return status
            }
            found.append(spot)
        }
        guard let h = JarvisProjector.solve(from: found, to: JarvisProjector.dots) else {
            status = "Those dots didn't make a shape. Try again."
            return status
        }
        UserDefaults.standard.set(h.map { String($0) }.joined(separator: ","), forKey: JarvisProjector.mapKey)
        status = ""
        NSSound(named: "Tink")?.play()
        return "Lined up."
    }

    /// Where a dot appeared: the middle of the pixels that got much brighter. Nil if nothing did.
    static func brightest(_ dark: DeskGray, _ lit: DeskGray) -> CGPoint? {
        guard dark.width == lit.width, dark.height == lit.height, !dark.pixels.isEmpty else { return nil }
        var diff = [Int](repeating: 0, count: lit.pixels.count)
        var top = 0
        for i in 0..<diff.count {
            let d = Int(lit.pixels[i]) - Int(dark.pixels[i])
            diff[i] = d
            if d > top { top = d }
        }
        guard top >= 40 else { return nil }
        let cut = top * 6 / 10
        var sx = 0.0, sy = 0.0, n = 0.0
        for y in 0..<lit.height {
            for x in 0..<lit.width where diff[y * lit.width + x] >= cut {
                sx += Double(x); sy += Double(y); n += 1
            }
        }
        // A real dot is a small patch; most of the frame changing means the room light changed.
        guard n > 0, n < Double(diff.count) * 0.15 else { return nil }
        return CGPoint(x: (sx / n + 0.5) / Double(lit.width), y: (sy / n + 0.5) / Double(lit.height))
    }

    /// The perspective transform taking four points to four others.
    static func solve(from a: [CGPoint], to b: [CGPoint]) -> [Double]? {
        guard a.count == 4, b.count == 4 else { return nil }
        var m = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let x = Double(a[i].x), y = Double(a[i].y), u = Double(b[i].x), v = Double(b[i].y)
            m[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            m[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        for col in 0..<8 {
            guard let pivot = (col..<8).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }), abs(m[pivot][col]) > 1e-9 else { return nil }
            m.swapAt(col, pivot)
            for row in 0..<8 where row != col {
                let f = m[row][col] / m[col][col]
                for k in col..<9 { m[row][k] -= f * m[col][k] }
            }
        }
        return (0..<8).map { m[$0][8] / m[$0][$0] }
    }

    // MARK: Voice

    /// "desk mode", "wall mode", "movie mode", "projector off", "line up the projector". Nil if it isn't one.
    func command(_ text: String) -> String? {
        switch text {
        case "desk mode", "projector desk mode", "projector on the desk", "project on the desk": return set(.desk)
        case "wall mode", "projector wall mode", "projector on the wall": return set(.wall)
        case "movie mode", "projector movie mode", "cinema mode", "film mode": return set(.movie)
        case "projector off", "turn off the projector screen", "clear the projector": return set(.off)
        case "line up the projector", "calibrate the projector", "recalibrate the projector", "align the projector":
            guard mode == .desk else { return "Say \u{201C}desk mode\u{201D} first." }
            Task { @MainActor in _ = await JarvisProjector.shared.calibrate() }
            return "Lining up."
        default: return nil
        }
    }
}

// MARK: - What the projector draws on the desk

struct ProjectorDeskView: View {
    @ObservedObject private var projector = JarvisProjector.shared
    @ObservedObject private var hands = DeskGestures.shared
    @ObservedObject private var desk = JarvisDesk.shared

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                Color.black
                if projector.calibrating {
                    if let dot = projector.dot {
                        Circle().fill(.white)
                            .frame(width: min(size.width, size.height) * 0.07, height: min(size.width, size.height) * 0.07)
                            .position(x: dot.x * size.width, y: dot.y * size.height)
                    }
                } else if projector.map != nil {
                    // A ring round each fingertip, on the real desk.
                    ForEach(Array(hands.rawHands.enumerated()), id: \.offset) { _, hand in
                        if let tip = hand.indexTip, let p = projector.toProjector(CGPoint(x: tip.x, y: 1 - tip.y)) {
                            let pointing = hand.fingersOut == 1
                            ZStack {
                                Circle().stroke(JarvisStyle.cyan.opacity(pointing ? 1 : 0.5), lineWidth: pointing ? 3 : 1.5).frame(width: 60, height: 60)
                                Circle().stroke(JarvisStyle.cyan.opacity(0.35), lineWidth: 1).frame(width: 92, height: 92)
                            }
                            .shadow(color: JarvisStyle.cyan, radius: pointing ? 14 : 4)
                            .position(x: p.x * size.width, y: p.y * size.height)
                        }
                    }
                    // Joey's tags beside the real things.
                    ForEach(desk.labels) { label in
                        if let p = projector.toProjector(label.point) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label.name.uppercased()).font(JarvisStyle.label(16)).tracking(2).foregroundStyle(JarvisStyle.cyan)
                                if !label.detail.isEmpty {
                                    Text(label.detail).font(.system(size: 14, weight: .light)).foregroundStyle(JarvisStyle.text)
                                }
                            }
                            .fixedSize()
                            .padding(8)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.6)))
                            .position(x: p.x * size.width + 90, y: p.y * size.height - 50)
                        }
                    }
                }
                if !projector.status.isEmpty {
                    Text(projector.status.uppercased())
                        .font(JarvisStyle.label(14)).tracking(2).foregroundStyle(JarvisStyle.cyan)
                        .frame(maxWidth: size.width * 0.8)
                        .position(x: size.width / 2, y: size.height / 2)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// The three mode buttons, in Settings, Joey, under "Open full-screen Joey on".
struct JarvisProjectorSettings: View {
    @ObservedObject private var projector = JarvisProjector.shared

    var body: some View {
        HStack {
            Text("Projector")
            Spacer()
            Button("Desk") { JarvisProjector.shared.set(.desk) }
            Button("Wall") { JarvisProjector.shared.set(.wall) }
            Button("Movie") { JarvisProjector.shared.set(.movie) }
            Button("Off") { JarvisProjector.shared.set(.off) }
        }
        Text("For a projector picked above that you turn between the desk, a wall and movies. Desk draws rings on your fingertips and Joey's tags on the real desk, and lines itself up with the desk camera each time (about 3 seconds). Or say \u{201C}desk mode\u{201D}, \u{201C}wall mode\u{201D}, \u{201C}movie mode\u{201D}, \u{201C}line up the projector\u{201D}. Now: \(projector.mode.rawValue).")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
