import SwiftUI
import SceneKit

/// "Show me a 3D model of Big Ben" (Joey, 13 Dec 2026). Joey's show_3d_model tool: Claude builds the
/// thing out of simple 3D shapes (boxes, cylinders, cones, spheres, pyramids, rings), each with a
/// place, size, turn and colour, and this draws it with SceneKit (part of macOS) in its own window
/// you can turn, zoom and spin, or in full-screen Joey's Models section when that's open.
/// Nothing is downloaded and nothing goes anywhere new: the model comes back in Joey's own reply.
@MainActor
final class JoeyModel3D: ObservableObject {
    static let shared = JoeyModel3D()
    nonisolated static let toolName = "show_3d_model"

    @Published private(set) var title = ""
    private(set) var node: SCNNode?
    private var window: NSPanel?
    /// The model in the window, inside its turntable.
    private var shown: SCNNode?

    /// What your hands turn while holding it (Services/ModelHands.swift): the window's turntable, or
    /// nil when the window isn't open.
    var heldNode: SCNNode? { window?.isVisible == true ? shown?.parent : nil }

    func close() {
        ModelHands.shared.stop()
        window?.close()
        window = nil
        shown = nil
    }

    nonisolated static func toolDefinition() -> [String: Any] {
        let part: [String: Any] = [
            "type": "object",
            "properties": [
                "shape": ["type": "string", "enum": ["box", "cylinder", "cone", "sphere", "pyramid", "torus", "tube", "capsule"]],
                "at": ["type": "array", "items": ["type": "number"], "description": "Centre [x, y, z] in metres. Y is up; the ground is y = 0."],
                "size": ["type": "array", "items": ["type": "number"],
                         "description": "box/pyramid: [width, height, depth]. cylinder/tube/capsule: [diameter, height]. cone: [bottom diameter, height, top diameter]. sphere: [diameter]. torus: [diameter, thickness]."],
                "turn": ["type": "array", "items": ["type": "number"], "description": "Optional rotation [x, y, z] in degrees."],
                "color": ["type": "string", "description": "#RRGGBB"],
                "shine": ["type": "number", "description": "Optional 0 (matte) to 1 (metal/glass)."],
                "glow": ["type": "boolean", "description": "Optional: lit from inside (lamps, screens, clock faces at night)."],
            ],
            "required": ["shape", "at", "size", "color"],
        ]
        return ClaudeAPI.tool(toolName,
            "Show a 3D model of anything on the user's screen: a building (Big Ben, the Eiffel Tower, the Opera House), a vehicle, an animal, an object, a molecule. " +
            "You build it yourself from simple shapes. Make it clearly recognisable: real proportions (metres), realistic colours, and the details people know it by " +
            "(for Big Ben: the tall square stone tower, four white clock faces with black hands and numerals as small boxes, the belfry, the green-grey spire and corner pinnacles). " +
            "Use 60 to 300 parts; more for detailed things. Build it standing on y = 0. Use close for \u{201C}close the model\u{201D}; hold when the user wants to hold or handle it with their hands; explode or assemble to take it apart or put it back. " +
            "After showing it, say one or two sentences about the real thing.", [
                "action": ClaudeAPI.choice("show, close, hold (\u{201C}let me hold it\u{201D}: turn it with my hands in the air through the camera), let_go, explode (parts pulled apart), or assemble (back together)",
                                           ["show", "close", "hold", "let_go", "explode", "assemble"]),
                "title": ClaudeAPI.string("What it is, e.g. \u{201C}Big Ben\u{201D}"),
                "parts": ["type": "array", "items": part, "description": "The shapes that make up the model."],
            ], required: ["action"])
    }

    /// Joey's answer for show_3d_model.
    func joey(_ input: [String: Any]) async -> String {
        guard TapIn.shared.state != .away else { return "Tap In is Away, so nothing is shown. Say so in one short sentence." }
        switch input["action"] as? String {
        case "close":
            close()
            return "Closed the model. Confirm in a few words."
        case "hold":
            return ModelHands.shared.start() + " Tell the user this in your own short words."
        case "let_go":
            ModelHands.shared.stop()
            return "Stopped holding it; the camera is off. Confirm in a few words."
        case "explode":
            return ModelHands.shared.explode(true) + " Confirm in a few words."
        case "assemble":
            return ModelHands.shared.explode(false) + " Confirm in a few words."
        default: break
        }
        let parts = (input["parts"] as? [[String: Any]]) ?? []
        guard !parts.isEmpty else { return "No parts were given. Build the model from parts and call show_3d_model again." }
        let name = (input["title"] as? String) ?? "Model"
        let built = Self.build(parts.prefix(600))
        guard built.childNodes.count > 0 else { return "None of the parts could be drawn. Check each has shape, at, size and color, then try again." }
        title = name
        node = built
        ModelHands.shared.modelChanged()
        // On full-screen Joey, filling the screen (18 Dec), not a small window.
        if JarvisMap.shared.shown != nil { JarvisMap.shared.close() }
        if JarvisCards.shared.shown != nil { JarvisCards.shared.close() }
        JarvisScene.shared.showCustom(built.clone(), title: name)
        Jarvis.shared.present(section: .models)
        if !Jarvis.shared.isOpen { open(built, title: name) }   // only if full-screen Joey couldn't open
        return "Showing a 3D model of \(name) (\(built.childNodes.count) parts) on full-screen Joey. The user can drag to turn it and scroll to zoom, or say \u{201C}let me hold it\u{201D} to handle it with their hands. Say one or two sentences about the real \(name)."
    }

    // MARK: Building

    static func build<S: Sequence>(_ parts: S) -> SCNNode where S.Element == [String: Any] {
        let root = SCNNode()
        for part in parts {
            guard let shape = part["shape"] as? String else { continue }
            let at = numbers(part["at"])
            let size = numbers(part["size"])
            guard at.count >= 3, let first = size.first, first > 0 else { continue }
            let a = size.count > 1 ? size[1] : first
            let b = size.count > 2 ? size[2] : a
            let geometry: SCNGeometry
            switch shape {
            case "box": geometry = SCNBox(width: first, height: a, length: b, chamferRadius: 0)
            case "cylinder": geometry = SCNCylinder(radius: first / 2, height: a)
            case "tube": geometry = SCNTube(innerRadius: first * 0.4, outerRadius: first / 2, height: a)
            case "capsule": geometry = SCNCapsule(capRadius: first / 2, height: max(a, first))
            case "cone": geometry = SCNCone(topRadius: size.count > 2 ? size[2] / 2 : 0, bottomRadius: first / 2, height: a)
            case "sphere": geometry = SCNSphere(radius: first / 2)
            case "pyramid": geometry = SCNPyramid(width: first, height: a, length: b)
            case "torus": geometry = SCNTorus(ringRadius: first / 2, pipeRadius: max(0.001, (size.count > 1 ? size[1] : first * 0.1) / 2))
            default: continue
            }
            let material = SCNMaterial()
            let color = Self.color(part["color"] as? String)
            material.diffuse.contents = color
            material.lightingModel = .physicallyBased
            let shine = min(1, max(0, (part["shine"] as? NSNumber)?.doubleValue ?? 0.1))
            material.metalness.contents = shine * 0.8
            material.roughness.contents = 1 - shine * 0.7
            if (part["glow"] as? Bool) == true { material.emission.contents = color }
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            // A pyramid's origin is its base; everything else is centred.
            node.position = SCNVector3(at[0], shape == "pyramid" ? at[1] - a / 2 : at[1], at[2])
            let turn = numbers(part["turn"])
            if turn.count >= 3 {
                node.eulerAngles = SCNVector3(turn[0] * .pi / 180, turn[1] * .pi / 180, turn[2] * .pi / 180)
            }
            root.addChildNode(node)
        }
        // Fit it in view: about 6 units tall or wide, centred, standing on the floor.
        let (low, high) = root.boundingBox
        let span = max(high.x - low.x, high.y - low.y, high.z - low.z)
        if span > 0 {
            let scale = 6 / span
            root.scale = SCNVector3(scale, scale, scale)
            root.position = SCNVector3(-(low.x + high.x) / 2 * scale, -low.y * scale - 3, -(low.z + high.z) / 2 * scale)
        }
        let holder = SCNNode()
        holder.addChildNode(root)
        return holder
    }

    private static func numbers(_ value: Any?) -> [CGFloat] {
        ((value as? [Any]) ?? []).compactMap { ($0 as? NSNumber).map { CGFloat($0.doubleValue) } }
    }

    private static func color(_ hex: String?) -> NSColor {
        var text = (hex ?? "#999999").trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return .gray }
        return NSColor(calibratedRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    // MARK: The window

    static func scene(for model: SCNNode) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.11, alpha: 1)
        scene.lightingEnvironment.contents = NSColor(white: 0.55, alpha: 1)
        scene.lightingEnvironment.intensity = 1.2
        let turntable = SCNNode()
        turntable.addChildNode(model)
        turntable.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 40)))
        scene.rootNode.addChildNode(turntable)
        let floor = SCNNode(geometry: SCNCylinder(radius: 4.5, height: 0.04))
        floor.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.18, alpha: 1)
        floor.position = SCNVector3(0, -3.02, 0)
        scene.rootNode.addChildNode(floor)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1400
        sun.light?.castsShadow = true
        sun.light?.shadowRadius = 4
        sun.eulerAngles = SCNVector3(-0.9, 0.6, 0)
        scene.rootNode.addChildNode(sun)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 45
        camera.position = SCNVector3(0, 1, 11)
        camera.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(camera)
        return scene
    }

    private func open(_ model: SCNNode, title: String) {
        ModelHands.shared.stop()
        window?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "\(title) · 3D"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: Model3DView(scene: Self.scene(for: model), title: title))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = panel
        shown = model
    }
}

private struct Model3DView: View {
    let scene: SCNScene
    let title: String

    var body: some View {
        ZStack(alignment: .bottom) {
            SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
            VStack(spacing: 6) {
                ModelHandsBar()
                Text("Drag to turn · scroll or pinch to zoom · or say \u{201C}let me hold it\u{201D} · \u{201C}close the model\u{201D} to close")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.black.opacity(0.35)))
            .padding(12)
        }
        .frame(minWidth: 420, minHeight: 360)
    }
}
