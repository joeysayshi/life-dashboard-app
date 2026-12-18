import SwiftUI
import UIKit

/// Sends finger movements to the computer as fast as the link allows. Movements that arrive
/// while one is on its way are added together and sent as one, so the pointer never lags behind.
@MainActor
final class PadSender: ObservableObject {
    static let shared = PadSender()

    @Published var problem: String?
    @Published var speed: Double {
        didSet { UserDefaults.standard.set(speed, forKey: "pad.speed") }
    }
    @Published var naturalScrolling: Bool {
        didSet { UserDefaults.standard.set(naturalScrolling, forKey: "pad.natural") }
    }

    private enum Event {
        case click(String, Int)
        case button(Bool)
        case key(String, Bool)
        case move(Double, Double)
        case scroll(Double, Double)
    }

    private var moveX = 0.0, moveY = 0.0
    private var scrollX = 0.0, scrollY = 0.0
    private var queue: [Event] = []
    private var busy = false

    private init() {
        let saved = UserDefaults.standard.double(forKey: "pad.speed")
        speed = saved == 0 ? 2.2 : saved
        naturalScrolling = UserDefaults.standard.object(forKey: "pad.natural") as? Bool ?? true
    }

    func move(_ dx: Double, _ dy: Double) {
        // Faster swipes go further, like a real trackpad.
        let length = (dx * dx + dy * dy).squareRoot()
        let boost = speed * (1 + min(2.5, length / 10))
        moveX += dx * boost
        moveY += dy * boost
        pump()
    }

    /// Movement as is, with no swipe boost (Motion mode does its own scaling).
    func moveRaw(_ dx: Double, _ dy: Double) {
        moveX += dx
        moveY += dy
        pump()
    }

    func scrollRaw(_ dx: Double, _ dy: Double) {
        scrollX += dx
        scrollY += dy
        pump()
    }

    /// Holds a key down or lets it go (Motion mode, games).
    func key(_ name: String, down: Bool) {
        flushPending()
        queue.append(.key(name, down))
        pump()
    }

    func scroll(_ dx: Double, _ dy: Double) {
        let sign = naturalScrolling ? 1.0 : -1.0
        scrollX += dx * 2 * sign
        scrollY += dy * 2 * sign
        pump()
    }

    func click(_ button: String, count: Int = 1) {
        flushPending()
        queue.append(.click(button, count))
        pump()
    }

    func hold(_ down: Bool) {
        flushPending()
        queue.append(.button(down))
        pump()
    }

    /// Keeps the order right: movement so far goes before a click.
    private func flushPending() {
        if moveX != 0 || moveY != 0 { queue.append(.move(moveX, moveY)); moveX = 0; moveY = 0 }
        if scrollX != 0 || scrollY != 0 { queue.append(.scroll(scrollX, scrollY)); scrollX = 0; scrollY = 0 }
    }

    private func next() -> Event? {
        if !queue.isEmpty { return queue.removeFirst() }
        if moveX != 0 || moveY != 0 {
            defer { moveX = 0; moveY = 0 }
            return .move(moveX, moveY)
        }
        if scrollX != 0 || scrollY != 0 {
            defer { scrollX = 0; scrollY = 0 }
            return .scroll(scrollX, scrollY)
        }
        return nil
    }

    private func pump() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            while let event = next() {
                let method: String
                var params: [String: JSONValue] = [:]
                switch event {
                case .move(let x, let y):
                    method = "pad.move"; params = ["dx": .number(x), "dy": .number(y)]
                case .scroll(let x, let y):
                    method = "pad.scroll"; params = ["dx": .number(x), "dy": .number(y)]
                case .click(let button, let count):
                    method = "pad.click"; params = ["button": .string(button), "count": .number(Double(count))]
                case .button(let down):
                    method = "pad.button"; params = ["down": .bool(down)]
                case .key(let name, let down):
                    method = "pad.key"; params = ["key": .string(name), "down": .bool(down)]
                }
                do {
                    _ = try await LinkClient.shared.call(method, params, as: NoteDTO.self, timeout: 4)
                    problem = nil
                } catch {
                    problem = error.localizedDescription
                    queue.removeAll()
                    moveX = 0; moveY = 0; scrollX = 0; scrollY = 0
                }
            }
            busy = false
        }
    }

    /// Typing goes through the same "screen.do" the remote screen uses.
    func type(_ text: String) async {
        guard !text.isEmpty else { return }
        do {
            _ = try await LinkClient.shared.run("screen.do", ["action": .string("type"), "text": .string(text)])
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    func key(_ name: String) async {
        do {
            _ = try await LinkClient.shared.run("screen.do", ["action": .string("key"), "text": .string(name)])
        } catch {
            problem = error.localizedDescription
        }
    }
}

// MARK: - The touch surface

/// Reads raw touches so it can tell one finger from two:
/// one finger moves, two fingers scroll, a tap clicks, a two-finger tap right-clicks,
/// and touch-and-hold then move drags.
private final class PadSurface: UIView {
    var sender: PadSender?
    var onTouchState: ((Int) -> Void)?

    private var startTime = Date()
    private var startPoints: [CGPoint] = []
    private var travelled: CGFloat = 0
    private var maxFingers = 0
    private var dragging = false
    private var holdTimer: Timer?
    private var lastTap = Date.distantPast
    private let tapFeel = UIImpactFeedbackGenerator(style: .light)
    private let holdFeel = UIImpactFeedbackGenerator(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func activeTouches(_ event: UIEvent?) -> [UITouch] {
        (event?.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let active = activeTouches(event)
        if maxFingers == 0 {
            startTime = Date()
            travelled = 0
            tapFeel.prepare()
        }
        maxFingers = max(maxFingers, active.count)
        onTouchState?(active.count)
        holdTimer?.invalidate()
        if active.count == 1 {
            // Hold still for half a second to pick something up and drag it.
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.travelled < 10, self.maxFingers == 1 else { return }
                    self.dragging = true
                    self.holdFeel.impactOccurred()
                    self.sender?.hold(true)
                }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let active = activeTouches(event)
        guard !active.isEmpty else { return }
        var dx: CGFloat = 0, dy: CGFloat = 0
        for touch in active {
            let now = touch.location(in: self)
            let before = touch.previousLocation(in: self)
            dx += now.x - before.x
            dy += now.y - before.y
        }
        dx /= CGFloat(active.count)
        dy /= CGFloat(active.count)
        travelled += abs(dx) + abs(dy)
        if travelled > 10 { holdTimer?.invalidate() }
        if active.count >= 2 && !dragging {
            sender?.scroll(Double(dx), Double(dy))
        } else if maxFingers == 1 || dragging {
            sender?.move(Double(dx), Double(dy))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(event)
    }

    private func finish(_ event: UIEvent?) {
        let remaining = activeTouches(event).count
        onTouchState?(remaining)
        guard remaining == 0 else { return }
        holdTimer?.invalidate()
        if dragging {
            dragging = false
            sender?.hold(false)
        } else if Date().timeIntervalSince(startTime) < 0.3 && travelled < 10 {
            if maxFingers >= 2 {
                sender?.click("right")
            } else {
                let double = Date().timeIntervalSince(lastTap) < 0.35
                sender?.click("left", count: double ? 2 : 1)
                lastTap = Date()
            }
            tapFeel.impactOccurred()
        }
        maxFingers = 0
    }
}

private struct PadArea: UIViewRepresentable {
    let sender: PadSender
    @Binding var fingers: Int

    func makeUIView(context: Context) -> PadSurface {
        let view = PadSurface()
        view.sender = sender
        view.onTouchState = { count in fingers = count }
        return view
    }

    func updateUIView(_ view: PadSurface, context: Context) {
        view.sender = sender
    }
}

// MARK: - Screen

struct TrackpadScreen: View {
    @ObservedObject private var pad = PadSender.shared
    /// Touch: a trackpad. Motion: move the phone itself (MotionPad.swift).
    @AppStorage("pad.mode") private var mode = "touch"
    @State private var fingers = 0
    @State private var text = ""
    @State private var showSettings = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $mode) {
                Label("Touch", systemImage: "hand.point.up.left").tag("touch")
                Label("Motion", systemImage: "iphone.gen3.radiowaves.left.and.right").tag("motion")
            }
            .pickerStyle(.segmented)
            if mode == "motion" {
                MotionPadView()
            } else {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Palette.card)
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(fingers > 0 ? Color.accentColor.opacity(0.6) : Palette.hairline, lineWidth: fingers > 0 ? 2 : 1)
                VStack(spacing: 6) {
                    Image(systemName: fingers >= 2 ? "hand.draw" : "hand.point.up.left")
                        .font(.system(size: 34, weight: .light))
                    Text(fingers >= 2 ? "Scrolling" : "Trackpad")
                        .font(.headline)
                    Text("One finger moves. Tap to click, two fingers to scroll or right-click. Touch and hold, then move, to drag.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                }
                .foregroundStyle(.secondary)
                .opacity(fingers > 0 ? 0.25 : 1)
                .allowsHitTesting(false)
                PadArea(sender: pad, fingers: $fingers)
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 10) {
                clickButton("Click", "left")
                clickButton("Right click", "right")
            }
            .frame(height: 56)

            HStack(spacing: 8) {
                TextField("Type on the \(Words.computer)", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit {
                        let sending = text
                        text = ""
                        Task {
                            await pad.type(sending)
                            await pad.key("Return")
                        }
                        typing = true
                    }
                Button {
                    Task { await pad.key("BackSpace") }
                } label: {
                    Image(systemName: "delete.left")
                }
                .buttonStyle(.bordered)
            }
            }

            if let problem = pad.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Palette.warn)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .pageWash()
        .navigationTitle("Trackpad")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Section("Pointer speed") {
                        Slider(value: $pad.speed, in: 0.8...5)
                    }
                    Section {
                        Toggle("Natural scrolling", isOn: $pad.naturalScrolling)
                    } footer: {
                        Text("On: content follows your fingers, like an iPhone and a Mac trackpad.")
                    }
                }
                .navigationTitle("Trackpad")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } }
                }
            }
            .presentationDetents([.medium])
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func clickButton(_ title: String, _ button: String) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            pad.click(button)
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(16)
        }
        .buttonStyle(.plain)
    }
}
