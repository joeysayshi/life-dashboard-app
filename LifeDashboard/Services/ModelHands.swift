import SwiftUI
import SceneKit

// MARK: - Hold Joey's 3D models in your hands (15 Dec 2026)
/// "Let me hold it": the camera that faces you (the Studio Display's) watches your hands and you
/// handle Joey's 3D model in the air, like JARVIS's holograms.
///
///   Pinch and move              → turn it
///   Both hands pinching         → pull apart to make it bigger, together to shrink, twist to rotate
///   Both palms open, spread     → explode it (the parts fly apart); bring them together to rebuild
///   Open palm, quick flick      → throw it away (closes the model)
///
/// Works on the model in its own window (classic look) and in full-screen Joey's Models section.
/// Starts only when asked (voice, or the "Use my hands" button) and the camera goes off again when you
/// say "put it down", close the model, show no hands for a minute, or Tap In goes Away. It uses the
/// existing hand tracking (Services/DeskGestures.swift): frames are looked at on this Mac and never
/// saved or sent anywhere. "Explode it" / "put it back together" also work by voice without the camera.
@MainActor
final class ModelHands: ObservableObject {
    static let shared = ModelHands()

    @Published private(set) var active = false
    @Published private(set) var handsSeen = 0
    @Published private(set) var exploded = false

    private var startedCamera = false
    private var lastSeen = Date()
    private var startedAt = Date()
    private var grab: CGPoint?
    private var pinchingNow = false
    private var twoHand: (distance: Double, angle: Double)?
    private var palms: (distance: Double, at: Date)?
    private var trail: [(Date, CGPoint)] = []
    private var cooldown = Date.distantPast
    private var watchdog: Timer?
    /// Where each part of the model belongs, so an exploded model can be put back together.
    private var homes: [ObjectIdentifier: SCNVector3] = [:]

    private init() {}

    // MARK: What's being held

    /// The node to turn and resize: full-screen Joey's model while its Models section is showing,
    /// otherwise the model's own window.
    private var target: SCNNode? {
        if Jarvis.shared.isOpen, Jarvis.shared.section == .models { return JarvisScene.shared.heldNode }
        return JoeyModel3D.shared.heldNode
    }

    /// True when the model in view is one Joey built (the only kind that comes apart).
    private var targetIsBuilt: Bool {
        if Jarvis.shared.isOpen, Jarvis.shared.section == .models { return JarvisScene.shared.model == .custom }
        return JoeyModel3D.shared.heldNode != nil
    }

    var hasModel: Bool {
        JoeyModel3D.shared.heldNode != nil || (Jarvis.shared.isOpen && JarvisScene.shared.model == .custom)
    }

    /// In full-screen Joey with no model window, show the Models section so there's something to act on.
    private func bringIntoView() {
        if Jarvis.shared.isOpen, JoeyModel3D.shared.heldNode == nil, JarvisScene.shared.model == .custom {
            Jarvis.shared.section = .models
        }
    }

    /// A new model was shown: forget the old one's parts.
    func modelChanged() {
        homes = [:]
        exploded = false
    }

    // MARK: On and off

    @discardableResult
    func start() -> String {
        guard TapIn.shared.state != .away else { return "Tap In is Away, so the camera stays off." }
        bringIntoView()
        guard let node = target else { return "There's no model open. Ask for one first, like \u{201C}show me a 3D model of Big Ben\u{201D}." }
        if active { return "Already holding it." }
        // Stop the slow turntable spin so the model stays where your hands put it.
        node.removeAllActions()
        if !DeskGestures.shared.running {
            DeskGestures.shared.start(preferFacingYou: true)
            startedCamera = true
        }
        active = true
        startedAt = Date()
        lastSeen = Date()
        cooldown = Date().addingTimeInterval(1)
        reset()
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { ModelHands.shared.check() }
        }
        NSSound(named: "Tink")?.play()
        return "Hold your hands up in front of the screen: pinch and move to turn it, pinch with both hands to resize, spread both open palms to explode it, flick an open palm to throw it away. Say \u{201C}put it down\u{201D} when you're done."
    }

    func stop() {
        guard active else { return }
        active = false
        handsSeen = 0
        watchdog?.invalidate()
        watchdog = nil
        if startedCamera { DeskGestures.shared.stop() }
        startedCamera = false
        reset()
    }

    private func reset() {
        grab = nil
        pinchingNow = false
        twoHand = nil
        palms = nil
        trail = []
    }

    /// Every few seconds: let go when the model's gone, nobody's there, or Tap In is Away.
    private func check() {
        guard active else { return }
        let now = Date()
        if TapIn.shared.state == .away || target == nil { stop(); return }
        if now.timeIntervalSince(startedAt) > 6, !DeskGestures.shared.running { stop(); return }
        if now.timeIntervalSince(lastSeen) > 60 { stop() }
    }

    // MARK: Voice

    /// "Let me hold it", "put it down", "explode it", "put it back together", "throw it away".
    /// Nil when it isn't one of these or there's no model to act on.
    func command(_ text: String) -> String? {
        let hold = ["let me hold it", "hold it", "i want to hold it", "let me hold the model", "hold the model", "use my hands", "hands on"]
        let drop = ["put it down", "let go", "stop holding", "stop holding it", "put the model down", "hands off"]
        let apart = ["explode it", "explode the model", "explode", "take it apart", "exploded view", "blow it apart", "pull it apart"]
        let together = ["put it back together", "assemble it", "rebuild it", "put it together", "back together", "reassemble it"]
        let away = ["throw it away", "throw the model away", "get rid of it", "bin it"]
        guard (hold + drop + apart + together + away).contains(text), hasModel else { return nil }
        guard TapIn.shared.state != .away else { return nil }
        if hold.contains(text) { return start() }
        if drop.contains(text) {
            guard active else { return "You weren't holding it." }
            stop()
            return "Put it down."
        }
        if apart.contains(text) { return explode(true) }
        if together.contains(text) { return explode(false) }
        throwAway(direction: 1)
        return "Gone."
    }

    // MARK: Hands

    /// Called by DeskGestures for every camera frame while holding.
    func handle(_ hands: [TrackedHand]) {
        guard active else { return }
        guard TapIn.shared.state != .away, let node = target else { stop(); return }
        let now = Date()
        handsSeen = hands.count
        if !hands.isEmpty { lastSeen = now }
        if Jarvis.shared.isOpen { Jarvis.shared.touched(by: "Gestures") }
        let mirror = DeskGestures.shared.mirror
        // Camera points, x flipped like a mirror when that's on; y goes up.
        func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: mirror ? 1 - p.x : p.x, y: p.y) }
        let threshold = DeskGestures.shared.pinchThreshold
        // A little hysteresis so a near-pinch doesn't flicker.
        let limit = pinchingNow ? threshold * 1.35 : threshold
        let pinchers = hands.filter { ($0.pinchRatio ?? 1) < limit && $0.indexTip != nil }
        pinchingNow = !pinchers.isEmpty

        // Both hands pinching: resize and twist.
        if pinchers.count >= 2 {
            let a = pt(pinchers[0].indexTip!), b = pt(pinchers[1].indexTip!)
            let distance = Double(hypot(a.x - b.x, a.y - b.y))
            let angle = Double(atan2(b.y - a.y, b.x - a.x))
            if let start = twoHand, start.distance > 0.02 {
                let s = min(max(node.scale.x * CGFloat(distance / start.distance), 0.3), 3)
                node.scale = SCNVector3(s, s, s)
                var turn = angle - start.angle
                if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
                node.eulerAngles.z += CGFloat(turn)
            }
            twoHand = (distance, angle)
            grab = nil
            return
        }
        twoHand = nil

        // One hand pinching: turn it, as if holding it between your fingers.
        if let hand = pinchers.first {
            let p = pt(hand.indexTip!)
            if let g = grab {
                let dx = p.x - g.x, dy = p.y - g.y
                if abs(dx) > 0.002 || abs(dy) > 0.002 {
                    node.eulerAngles.y += dx * .pi * 1.6
                    node.eulerAngles.x -= dy * .pi * 1.2
                }
            }
            grab = p
            trail = []
            return
        }
        grab = nil

        let open = hands.filter(\.openPalm)
        // Both palms open: spread them to explode, bring them together to rebuild.
        if open.count >= 2, let w0 = open[0].wrist ?? open[0].middleMCP, let w1 = open[1].wrist ?? open[1].middleMCP {
            let distance = Double(hypot(w0.x - w1.x, w0.y - w1.y))
            if let base = palms, now.timeIntervalSince(base.at) < 0.9, base.distance > 0.02 {
                let ratio = distance / base.distance
                if now > cooldown, ratio > 1.6, !exploded, targetIsBuilt {
                    _ = explode(true); palms = nil; cooldown = now.addingTimeInterval(1)
                } else if now > cooldown, ratio < 0.6, exploded {
                    _ = explode(false); palms = nil; cooldown = now.addingTimeInterval(1)
                }
            } else {
                palms = (distance, now)
            }
            trail = []
            return
        }
        palms = nil

        // One open palm swept quickly sideways: throw it away.
        if open.count == 1, let w = open[0].wrist ?? open[0].middleMCP {
            let p = pt(w)
            trail.append((now, p))
            trail.removeAll { now.timeIntervalSince($0.0) > 0.35 }
            if now > cooldown, let first = trail.first {
                let dx = p.x - first.1.x, dy = p.y - first.1.y
                if abs(dx) > 0.35, abs(dy) < 0.15 {
                    throwAway(direction: dx > 0 ? 1 : -1)
                    trail = []
                }
            }
        } else {
            trail = []
        }
    }

    // MARK: Explode, rebuild, throw away

    /// Pulls the parts out from the middle (apart) or back home (together). Only Joey's built models.
    func explode(_ apart: Bool) -> String {
        bringIntoView()
        guard targetIsBuilt, let node = target, let root = Self.partsRoot(in: node) else {
            return "Only models Joey built can come apart. Ask for one first."
        }
        if apart == exploded { return apart ? "It's already in pieces." : "It's already in one piece." }
        let parts = root.childNodes
        for part in parts where homes[ObjectIdentifier(part)] == nil { homes[ObjectIdentifier(part)] = part.position }
        let homesNow = parts.map { homes[ObjectIdentifier($0)] ?? $0.position }
        let n = CGFloat(max(homesNow.count, 1))
        let centre = SCNVector3(homesNow.map(\.x).reduce(0, +) / n, homesNow.map(\.y).reduce(0, +) / n, homesNow.map(\.z).reduce(0, +) / n)
        for (part, home) in zip(parts, homesNow) {
            let to = apart
                ? SCNVector3(home.x + (home.x - centre.x) * 1.3, home.y + (home.y - centre.y) * 1.3, home.z + (home.z - centre.z) * 1.3)
                : home
            let move = SCNAction.move(to: to, duration: 0.7)
            move.timingMode = .easeInEaseOut
            part.runAction(move)
        }
        exploded = apart
        NSSound(named: apart ? "Pop" : "Tink")?.play()
        return apart ? "Exploded: every part pulled out from the middle." : "Put back together."
    }

    /// Flies the model off the side of the screen and closes it.
    func throwAway(direction: CGFloat) {
        guard let node = target else { return }
        cooldown = Date().addingTimeInterval(1.2)
        let fly = SCNAction.group([.moveBy(x: 18 * direction, y: 2, z: -4, duration: 0.45), .fadeOut(duration: 0.45)])
        fly.timingMode = .easeIn
        NSSound(named: "Pop")?.play()
        let inJarvis = Jarvis.shared.isOpen && Jarvis.shared.section == .models
        node.runAction(fly) {
            Task { @MainActor in
                ModelHands.shared.stop()
                ModelHands.shared.modelChanged()
                if inJarvis { JarvisScene.shared.show(.reactor) } else { JoeyModel3D.shared.close() }
            }
        }
    }

    /// The node holding the model's shapes (JoeyModel3D.build: holder → scaled root → parts).
    private static func partsRoot(in node: SCNNode) -> SCNNode? {
        if node.childNodes.count > 1, node.childNodes.allSatisfy({ $0.geometry != nil }) { return node }
        for child in node.childNodes { if let found = partsRoot(in: child) { return found } }
        return nil
    }
}

/// The small "holding" line under a model while your hands are on it, with the button to start or stop.
struct ModelHandsBar: View {
    @ObservedObject private var hands = ModelHands.shared
    var jarvisLook = false

    var body: some View {
        HStack(spacing: 10) {
            if hands.active {
                Image(systemName: "hand.raised.fill")
                Text(hands.handsSeen == 0 ? "Holding: hold your hands up in front of the screen"
                     : "Holding · \(hands.handsSeen) hand\(hands.handsSeen == 1 ? "" : "s") · pinch to turn · both pinch to resize · spread palms to explode · flick to throw away")
                    .lineLimit(1)
                Button("Put it down") { hands.stop() }
            } else {
                Button { _ = hands.start() } label: { Label("Use my hands", systemImage: "hand.raised") }
            }
            Button(hands.exploded ? "Put back together" : "Explode") { _ = hands.explode(!hands.exploded) }
        }
        .font(jarvisLook ? JarvisStyle.label(11) : .caption)
        .foregroundStyle(jarvisLook ? JarvisStyle.cyan : .white.opacity(0.85))
        .buttonStyle(.plain)
    }
}
