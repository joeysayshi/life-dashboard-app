import SwiftUI
import AVFoundation
import Combine

// MARK: - Live desk view (14 Dec)

/// Full-screen Joey's desk view, from the JARVIS desk video Joey sent: the desk camera (the one
/// DeskGestures uses, looking down at the desk) fills the screen, Joey's core moves to the
/// bottom-right corner, and a glowing ring follows each fingertip. Point at something and say
/// "Hey Joey, what's this?": Joey's look_through_camera (Services/JoeyVision.swift) then takes one
/// picture from this camera with the fingertip ringed, so "this" means what you're pointing at. He
/// can tag what he recognised (label_desk, below) and draw a workbench card for a part with
/// draw_screen (Views/Joey/JarvisCards.swift).
///
/// Opens when you raise an open palm over the desk and gestures come on (switch jarvis.deskView,
/// on; not for a camera that faces you), and closes again on a fist or after 25 s with no hand in
/// use. "Show the desk" keeps it up until "hide the desk", Esc or Close. While it's up your hand
/// doesn't move the cursor or press anything underneath.
///
/// Showing the picture is on this Mac only: nothing is recorded or saved. A picture goes to Claude
/// only when you ask Joey to look, and only with "Let Joey look through the camera" on. Nothing
/// while Tap In is Away.
enum JarvisDeskSettings {
    nonisolated static let palmKey = "jarvis.deskView"
    nonisolated static var opensOnPalm: Bool { UserDefaults.standard.object(forKey: palmKey) as? Bool ?? true }
}

/// A name tag Joey put on something in the desk view. `point` is 0…1 from the picture's top-left.
struct DeskLabel: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var detail: String
    var point: CGPoint
}

@MainActor
final class JarvisDesk: ObservableObject {
    static let shared = JarvisDesk()

    @Published private(set) var shown = false
    @Published private(set) var labels: [DeskLabel] = []
    /// When Joey last took a picture, for a short flash on screen.
    @Published private(set) var lookedAt: Date?
    /// Opened by voice or a tag: stays up when the gestures rest.
    private var pinned = false
    private var watch: AnyCancellable?
    private var labelsClear: Task<Void, Never>?

    nonisolated static let labelsTool = "label_desk"

    private init() {
        watch = DeskStatus.shared.$engaged.removeDuplicates().dropFirst().sink { engaged in
            Task { @MainActor in JarvisDesk.shared.handsChanged(engaged) }
        }
    }

    private func handsChanged(_ engaged: Bool) {
        if engaged {
            let stage = Jarvis.shared.stage
            if JarvisDeskSettings.opensOnPalm, !DeskGestures.shared.inAir, stage == .live || stage == .waking { show(pinned: false) }
        } else if !pinned {
            hide()
        }
    }

    func show(pinned: Bool) {
        guard TapIn.shared.state != .away, Jarvis.shared.isOpen else { return }
        if pinned { self.pinned = true }
        if !DeskGestures.shared.running { DeskGestures.shared.start() }
        guard !shown else { return }
        withAnimation(.easeInOut(duration: 0.45)) { shown = true }
    }

    func hide() {
        pinned = false
        labelsClear?.cancel()
        withAnimation(.easeInOut(duration: 0.4)) { shown = false; labels = [] }
    }

    /// Joey just took a picture of the desk.
    func looked() { lookedAt = Date() }

    // MARK: Joey's tags

    nonisolated static func labelsToolDefinition() -> [String: Any] {
        ClaudeAPI.tool(labelsTool, "Put name tags on things in the live desk view of full-screen Joey, right after look_through_camera gave you a picture from the desk camera. x and y are where the thing is in that picture, as fractions from its top-left corner (0 to 1). Up to 12 tags, short names. Use action clear to take them off.", [
            "action": ClaudeAPI.choice("show (default) or clear", ["show", "clear"]),
            "labels": ["type": "array", "description": "One per thing you recognised",
                       "items": ["type": "object", "properties": [
                        "name": ClaudeAPI.string("Short name, e.g. Jetson Orin Nano"),
                        "detail": ClaudeAPI.string("A few words under it (optional)"),
                        "x": ClaudeAPI.number("0 to 1 across the picture"),
                        "y": ClaudeAPI.number("0 to 1 down the picture")]]]
        ])
    }

    /// Joey's answer for label_desk.
    func joey(_ input: [String: Any]) -> String {
        guard TapIn.shared.state != .away else { return "Tap In is Away, so nothing is shown. Say so in one short sentence." }
        if (input["action"] as? String) == "clear" {
            withAnimation(.easeInOut(duration: 0.3)) { labels = [] }
            return "Tags cleared. Confirm in a few words."
        }
        let made: [DeskLabel] = ((input["labels"] as? [[String: Any]]) ?? []).prefix(12).compactMap { item in
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let x = (item["x"] as? NSNumber)?.doubleValue, let y = (item["y"] as? NSNumber)?.doubleValue else { return nil }
            return DeskLabel(name: String(name.prefix(40)),
                             detail: String((item["detail"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)),
                             point: CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1)))
        }
        guard !made.isEmpty else { return "No tags to show: give each a name, x and y." }
        // A projector over the desk shows the tags on the real desk (Views/Joey/JarvisProjector.swift).
        let projected = JarvisProjector.shared.mode == .desk
        guard Jarvis.shared.isOpen || projected else { return "Full-screen Joey isn't open, so there's no desk view to tag. Just say what you saw." }
        if Jarvis.shared.isOpen { show(pinned: true) }
        withAnimation(.spring(duration: 0.5)) { labels = made }
        // Things get moved about: the tags go after two minutes.
        labelsClear?.cancel()
        labelsClear = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.6)) { JarvisDesk.shared.labels = [] } }
        }
        return "Tagged \(made.count) thing\(made.count == 1 ? "" : "s") on the desk view. Don't read the tags out."
    }
}

// MARK: - The view

/// The live camera picture, filling its frame (edges cropped), never mirrored, so it matches the
/// picture Joey gets and the rings drawn on top.
struct DeskPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct JarvisDeskOverlay: View {
    var mood: JarvisMood
    @ObservedObject private var desk = JarvisDesk.shared
    @ObservedObject private var hands = DeskGestures.shared
    @State private var docked = false

    /// A point in the picture (0…1 from the top-left) on screen, matching the preview's fill.
    private func place(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let picture = hands.frameSize.width > 0 ? hands.frameSize : CGSize(width: 640, height: 480)
        let scale = max(size.width / picture.width, size.height / picture.height)
        let shown = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGPoint(x: (size.width - shown.width) / 2 + point.x * shown.width,
                       y: (size.height - shown.height) / 2 + point.y * shown.height)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                DeskPreview(session: hands.camera.session)
                // Joey's colours over the picture, darker at the edges.
                JarvisStyle.ink.opacity(0.25).blendMode(.multiply).allowsHitTesting(false)
                RadialGradient(colors: [.clear, .black.opacity(0.6)], center: .center,
                               startRadius: geo.size.height * 0.35, endRadius: geo.size.width * 0.75)
                    .allowsHitTesting(false)
                JarvisGrid().opacity(0.18).allowsHitTesting(false)

                // A ring on each fingertip; the pointing one brighter.
                ForEach(Array(hands.rawHands.enumerated()), id: \.offset) { _, hand in
                    if let tip = hand.indexTip {
                        let pointing = hand.fingersOut == 1
                        ZStack {
                            Circle().stroke(JarvisStyle.cyan.opacity(pointing ? 1 : 0.5), lineWidth: pointing ? 2 : 1)
                                .frame(width: 46, height: 46)
                            Circle().stroke(JarvisStyle.cyan.opacity(0.35), lineWidth: 1)
                                .frame(width: 70, height: 70)
                            Circle().fill(.white).frame(width: 5, height: 5)
                        }
                        .shadow(color: JarvisStyle.cyan, radius: pointing ? 12 : 4)
                        .position(place(CGPoint(x: tip.x, y: 1 - tip.y), in: geo.size))
                        .animation(.easeOut(duration: 0.1), value: tip)
                        .allowsHitTesting(false)
                    }
                }

                // Joey's tags.
                ForEach(desk.labels) { label in
                    DeskTag(label: label)
                        .position(place(label.point, in: geo.size))
                        .transition(.scale.combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                // A flash when Joey takes his picture.
                if let looked = desk.lookedAt {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        let age = context.date.timeIntervalSince(looked)
                        Rectangle().stroke(JarvisStyle.cyan, lineWidth: 6)
                            .opacity(age < 0.8 ? 0.9 * (1 - age / 0.8) : 0)
                    }
                    .allowsHitTesting(false)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("DESK").font(JarvisStyle.label(10)).tracking(5).foregroundStyle(JarvisStyle.cyan.opacity(0.7))
                    Text("Live desk view").font(JarvisStyle.title(30)).foregroundStyle(JarvisStyle.text)
                    Text(JoeyVision.isOn
                         ? "Point at something and say \u{201C}Hey \(Jarvis.displayName), what's this?\u{201D}"
                         : "Turn on \u{201C}Let Joey look through the camera\u{201D} in Settings, Joey, to ask about what you point at.")
                        .font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim)
                    HStack(spacing: 8) {
                        Button("Close  (Esc)") { JarvisDesk.shared.hide() }
                        if !desk.labels.isEmpty {
                            Button("Clear tags") { withAnimation { _ = JarvisDesk.shared.joey(["action": "clear"]) } }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(JarvisStyle.label(9))
                    .foregroundStyle(JarvisStyle.cyan)
                    .padding(.top, 6)
                    .labelStyle(.titleOnly)
                    Text(hands.running ? "CAMERA  ·  \(hands.cameraText.uppercased())" : "CAMERA STARTING…")
                        .font(JarvisStyle.label(9)).tracking(2).foregroundStyle(JarvisStyle.dim)
                        .padding(.top, 4)
                }
                .padding(.top, 56).padding(.leading, 40)

                // Joey's core: starts in the middle, then moves to the bottom-right corner.
                let core: CGFloat = docked ? 120 : 260
                Reactor(mood: mood, boot: 99, size: core)
                    .frame(width: core, height: core)
                    .position(docked ? CGPoint(x: geo.size.width - 100, y: geo.size.height - 100)
                                     : CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                    .allowsHitTesting(false)
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.15).delay(0.15)) { docked = true } }
    }
}

/// One of Joey's tags: a dot on the thing and its name above and to the right.
private struct DeskTag: View {
    var label: DeskLabel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle().fill(JarvisStyle.cyan).frame(width: 8, height: 8)
                .shadow(color: JarvisStyle.cyan, radius: 6)
                .offset(x: -4, y: -4)
            Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 26, y: -26)); p.addLine(to: CGPoint(x: 40, y: -26)) }
                .stroke(JarvisStyle.cyan.opacity(0.8), lineWidth: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(label.name.uppercased()).font(JarvisStyle.label(11)).tracking(1.5).foregroundStyle(JarvisStyle.text)
                if !label.detail.isEmpty {
                    Text(label.detail).font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
            }
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.5)))
            .offset(x: 42, y: -40)
        }
        .frame(width: 1, height: 1, alignment: .topLeading)
    }
}
