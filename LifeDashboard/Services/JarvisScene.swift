import SwiftUI
import SceneKit

// JARVIS mode's 3D: holographic models drawn with SceneKit (part of macOS). The mouse turns and
// zooms them; desk gestures grab, turn, resize and rotate them. The Systems model is built from
// the Mac's real CPU, memory and storage readings, and the Globe marks your home city from Settings.

@MainActor
final class JarvisScene: ObservableObject {
    static let shared = JarvisScene()

    enum Model: String, CaseIterable, Identifiable {
        case reactor, globe, systems, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .reactor: return "Arc reactor"
            case .globe: return "Globe"
            case .systems: return "Systems"
            case .custom: return JarvisScene.customTitle.isEmpty ? "Joey's model" : JarvisScene.customTitle
            }
        }
        var detail: String {
            switch self {
            case .reactor: return "A holographic arc reactor model, made of rotating rings and coils."
            case .globe: return "A wireframe globe with the user's home city marked."
            case .systems: return "A 3D chart of this Mac: CPU over the last minutes as a ring of bars, memory and storage as rings."
            case .custom: return "A 3D model Joey built when asked (show_3d_model)."
            }
        }
    }

    @Published private(set) var model: Model = .reactor
    /// The last model Joey built (JoeyModel3D), shown as the Models section's fourth choice.
    nonisolated(unsafe) static var customTitle = ""
    private var customNode: SCNNode?

    /// What your hands turn while holding the model (Services/ModelHands.swift).
    var heldNode: SCNNode { holder }

    func showCustom(_ node: SCNNode, title: String) {
        customNode = node
        JarvisScene.customTitle = title
        show(.custom)
    }
    let scene = SCNScene()
    private let holder = SCNNode()
    private var baseScale: CGFloat = 1
    private var baseAngle: CGFloat = 0
    private var refresher: Timer?

    private init() {
        scene.background.contents = NSColor.clear
        scene.rootNode.addChildNode(holder)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.wantsHDR = true
        camera.camera?.bloomIntensity = 1.2
        camera.camera?.bloomThreshold = 0.3
        camera.position = SCNVector3(0, 0, 9)
        scene.rootNode.addChildNode(camera)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = NSColor(calibratedRed: 0.3, green: 0.6, blue: 0.9, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        // Light for Joey's own models (the holograms glow by themselves and ignore it).
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1200
        sun.eulerAngles = SCNVector3(-0.8, 0.6, 0)
        scene.rootNode.addChildNode(sun)
        scene.lightingEnvironment.contents = NSColor(white: 0.5, alpha: 1)
        show(.reactor)
    }

    private static func glow(_ alpha: CGFloat = 1, white: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        let color = white ? NSColor.white : NSColor(calibratedRed: 0.25, green: 0.86, blue: 1.0, alpha: alpha)
        m.diffuse.contents = color
        m.emission.contents = color
        m.lightingModel = .constant
        m.transparency = alpha
        m.isDoubleSided = true
        m.blendMode = .add
        return m
    }

    func show(_ model: Model) {
        ModelHands.shared.stop()
        ModelHands.shared.modelChanged()
        self.model = model
        holder.childNodes.forEach { $0.removeFromParentNode() }
        holder.scale = SCNVector3(1, 1, 1)
        holder.eulerAngles = SCNVector3(0.35, 0, 0)
        holder.removeAllActions()
        refresher?.invalidate()
        refresher = nil
        switch model {
        case .reactor: holder.addChildNode(reactor())
        case .globe: holder.addChildNode(globe())
        case .custom:
            holder.eulerAngles = SCNVector3(0.15, 0, 0)
            if let customNode { holder.addChildNode(customNode); spin(holder, 40, axis: SCNVector3(0, 1, 0)) }
        case .systems:
            holder.addChildNode(systems())
            refresher = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard JarvisScene.shared.model == .systems, Jarvis.shared.isOpen else { return }
                    JarvisScene.shared.holder.childNodes.forEach { $0.removeFromParentNode() }
                    JarvisScene.shared.holder.addChildNode(JarvisScene.shared.systems())
                }
            }
        }
    }

    func reset() { show(model) }

    private func spin(_ node: SCNNode, _ seconds: Double, axis: SCNVector3 = SCNVector3(0, 0, 1)) {
        node.runAction(.repeatForever(.rotate(by: .pi * 2, around: axis, duration: seconds)))
    }

    private func reactor() -> SCNNode {
        let root = SCNNode()
        for (i, radius) in [2.6, 2.1, 1.6].enumerated() {
            let torus = SCNTorus(ringRadius: radius, pipeRadius: 0.025 + 0.015 * CGFloat(i))
            torus.firstMaterial = JarvisScene.glow(0.85)
            let node = SCNNode(geometry: torus)
            node.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
            let wrap = SCNNode(); wrap.addChildNode(node)
            spin(wrap, 10 + Double(i) * 4, axis: SCNVector3(0, 0, i % 2 == 0 ? 1 : -1))
            root.addChildNode(wrap)
        }
        let coils = SCNNode()
        for k in 0..<10 {
            let box = SCNBox(width: 0.32, height: 0.7, length: 0.18, chamferRadius: 0.03)
            box.firstMaterial = JarvisScene.glow(0.6)
            let node = SCNNode(geometry: box)
            let angle = CGFloat(k) / 10 * .pi * 2
            node.position = SCNVector3(cos(angle) * 1.85, sin(angle) * 1.85, 0)
            node.eulerAngles = SCNVector3(0, 0, angle + .pi / 2)
            coils.addChildNode(node)
        }
        spin(coils, 24)
        root.addChildNode(coils)
        let core = SCNNode(geometry: SCNSphere(radius: 0.75))
        core.geometry?.firstMaterial = JarvisScene.glow(1, white: true)
        core.runAction(.repeatForever(.sequence([.scale(to: 1.08, duration: 1.2), .scale(to: 0.95, duration: 1.2)])))
        root.addChildNode(core)
        let tri = SCNNode(geometry: SCNTorus(ringRadius: 1.0, pipeRadius: 0.03))
        tri.geometry?.firstMaterial = JarvisScene.glow(0.9)
        tri.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        root.addChildNode(tri)
        return root
    }

    private func globe() -> SCNNode {
        let root = SCNNode()
        let sphere = SCNSphere(radius: 2.4)
        sphere.segmentCount = 36
        let wire = JarvisScene.glow(0.35)
        wire.fillMode = .lines
        sphere.firstMaterial = wire
        let ball = SCNNode(geometry: sphere)
        root.addChildNode(ball)
        let haze = SCNNode(geometry: SCNSphere(radius: 2.36))
        haze.geometry?.firstMaterial = JarvisScene.glow(0.06)
        root.addChildNode(haze)
        let settings = AppStore.shared.data.settings
        if let lat = settings.latitude, let lon = settings.longitude {
            let phi = (90 - lat) * .pi / 180, theta = (lon + 180) * .pi / 180
            let r = 2.45
            let pin = SCNNode(geometry: SCNSphere(radius: 0.08))
            pin.geometry?.firstMaterial = JarvisScene.glow(1, white: true)
            pin.position = SCNVector3(-r * sin(phi) * cos(theta), r * cos(phi), r * sin(phi) * sin(theta))
            let beam = SCNNode(geometry: SCNCylinder(radius: 0.012, height: 0.9))
            beam.geometry?.firstMaterial = JarvisScene.glow(0.9)
            beam.position = SCNVector3(0, 0.45, 0)
            pin.addChildNode(beam)
            let label = SCNText(string: settings.city.isEmpty ? "HOME" : settings.city.uppercased(), extrusionDepth: 0)
            label.font = NSFont.monospacedSystemFont(ofSize: 0.28, weight: .medium)
            label.firstMaterial = JarvisScene.glow(1)
            let text = SCNNode(geometry: label)
            text.position = SCNVector3(0.1, 0.95, 0)
            text.constraints = [SCNBillboardConstraint()]
            pin.addChildNode(text)
            ball.addChildNode(pin)
        }
        spin(ball, 40, axis: SCNVector3(0, 1, 0))
        return root
    }

    func systems() -> SCNNode {
        let root = SCNNode()
        let stats = SystemStats.shared
        let history = stats.cpuHistory.isEmpty ? [stats.cpu] : stats.cpuHistory
        for (i, value) in history.suffix(48).enumerated() {
            let count = min(history.count, 48)
            let angle = CGFloat(i) / CGFloat(max(count, 1)) * .pi * 2
            let height = 0.1 + CGFloat(value) * 2.6
            let bar = SCNNode(geometry: SCNBox(width: 0.12, height: height, length: 0.12, chamferRadius: 0.01))
            bar.geometry?.firstMaterial = JarvisScene.glow(0.4 + CGFloat(value) * 0.6)
            bar.position = SCNVector3(cos(angle) * 2.6, height / 2 - 1.2, sin(angle) * 2.6)
            root.addChildNode(bar)
        }
        for (radius, value, y) in [(1.5, stats.memory, 0.2), (1.0, stats.disk, 0.7)] as [(CGFloat, Double, CGFloat)] {
            let track = SCNNode(geometry: SCNTorus(ringRadius: radius, pipeRadius: 0.02))
            track.geometry?.firstMaterial = JarvisScene.glow(0.2)
            track.position = SCNVector3(0, y, 0)
            root.addChildNode(track)
            let fill = SCNNode(geometry: SCNTube(innerRadius: radius - 0.06, outerRadius: radius + 0.06, height: 0.08))
            fill.geometry?.firstMaterial = JarvisScene.glow(CGFloat(0.25 + value * 0.75))
            fill.position = SCNVector3(0, y, 0)
            fill.scale = SCNVector3(1, CGFloat(0.2 + value * 3), 1)
            root.addChildNode(fill)
        }
        let label = SCNText(string: String(format: "CPU %d%%  MEM %d%%  DISK %d%%", Int(stats.cpu * 100), Int(stats.memory * 100), Int(stats.disk * 100)), extrusionDepth: 0)
        label.font = NSFont.monospacedSystemFont(ofSize: 0.26, weight: .medium)
        label.firstMaterial = JarvisScene.glow(1)
        let text = SCNNode(geometry: label)
        text.position = SCNVector3(-2.3, 1.7, 0)
        root.addChildNode(text)
        return root
    }

    // MARK: Gestures

    /// Pinch-and-move: turn the model.
    func drag(dx: CGFloat, dy: CGFloat) {
        guard Jarvis.shared.section == .models else { return }
        holder.eulerAngles.y += dx * 0.01
        holder.eulerAngles.x += dy * 0.01
    }

    /// Both hands: resize, twist and nudge.
    func twoHand(scale: Double, rotate: Double, move: CGPoint) {
        guard Jarvis.shared.section == .models else { return }
        let s = min(max(holder.scale.x * CGFloat(scale), 0.3), 3)
        holder.scale = SCNVector3(s, s, s)
        holder.eulerAngles.z -= CGFloat(rotate)
        holder.position.x += move.x * 8
        holder.position.y -= move.y * 8
    }

    func endTwoHand() {}
}

struct JarvisSceneView: NSViewRepresentable {
    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = JarvisScene.shared.scene
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60
        return view
    }
    func updateNSView(_ nsView: SCNView, context: Context) {}
}
