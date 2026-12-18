import SwiftUI
import AppKit
import Combine

/// Joey as a little desktop buddy (28 Nov). Joey's orb with a face, in a small floating panel that sits
/// over every app (bottom-right of the screen until you move it) without ever taking the keyboard.
///
/// - It shows Hey Joey's state (the same states as HeyJoeyStatus): ready, listening (coral, ring),
///   thinking (amber, dots), talking (its mouth moves), asleep (late at night when you've stopped using
///   the Mac) and off (grey, with a muted mic).
/// - Idle, it blinks, looks around, yawns, stretches and hops, and glances over when you switch apps.
/// - Click = the same as saying "Hey Joey" (HeyJoey.button). Double-click = poke. Drag = move it (the spot
///   is remembered); let go mid-drag = throw it (it bounces off the screen edges and gets dizzy).
///   Rub slowly over it = pet, wiggle fast over it = tickle, swipe straight through it = slap.
///   Right-click for all of those plus "Put back in the corner" and "Hide the buddy".
///
/// Hidden while Tap In is Away and while full-screen Joey is in front (it stays open behind other apps). Light on CPU: it only draws frames
/// while something is moving (talking, listening, thinking, asleep, dizzy, giggling, petted); otherwise
/// it redraws a few times a minute for a blink. Nothing is saved but its spot; nothing goes online.
/// Switches: UserDefaults buddy.on (on), buddy.antics (on), buddy.apps (on); spot in buddy.x / buddy.y.
@MainActor
final class JoeyBuddy: ObservableObject {
    static let shared = JoeyBuddy()
    static let key = "buddy.on"
    static let anticsKey = "buddy.antics"
    static let appsKey = "buddy.apps"

    // The panel and where the body sits inside it (window coordinates, origin bottom-left).
    static let size = NSSize(width: 170, height: 144)
    static let bubbleHeight: CGFloat = 42
    static let bodySize: CGFloat = 72
    static let bodyCentre = CGPoint(x: 85, y: 4 + bodySize * 0.7)
    static var bodyRadius: CGFloat { bodySize / 2 }

    enum Mood: String {
        case ready, listening, thinking, speaking, asleep, off

        var label: String {
            switch self {
            case .ready: return "ready. Click to talk"
            case .listening: return "listening"
            case .thinking: return "thinking"
            case .speaking: return "talking"
            case .asleep: return "asleep"
            case .off: return "off (Hey Joey is switched off)"
            }
        }
    }

    enum Expression {
        case none, blink, perk, surprised, held, flying, ouch, giggle, love, dizzy, yawn, poked
    }

    @Published private(set) var mood: Mood = .ready
    @Published private(set) var expression: Expression = .none
    /// Where the eyes look, -1...1 each way (height: negative is up).
    @Published private(set) var look = CGSize.zero
    @Published private(set) var squash = CGSize(width: 1, height: 1)
    @Published private(set) var tilt: Double = 0
    @Published private(set) var hop: CGFloat = 0
    @Published private(set) var caption: String?
    /// Which cheek got slapped: -1 left, 1 right, 0 none.
    @Published private(set) var slapSide: CGFloat = 0

    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key); shared.refresh() }
    }
    static var antics: Bool { UserDefaults.standard.object(forKey: anticsKey) as? Bool ?? true }
    static var reactsToApps: Bool { UserDefaults.standard.object(forKey: appsKey) as? Bool ?? true }

    /// Only these need a frame clock; everything else is a one-off animation.
    var needsFrames: Bool {
        switch expression {
        case .dizzy, .love, .giggle: return true
        default: break
        }
        switch mood {
        case .listening, .thinking, .speaking, .asleep: return true
        case .ready, .off: return false
        }
    }

    var colour: Color {
        switch mood {
        case .ready, .speaking: return OrbState.idle.color
        case .listening: return OrbState.listening.color
        case .thinking: return OrbState.thinking.color
        case .asleep: return Color(red: 0.36, green: 0.58, blue: 0.82)
        case .off: return Color(white: 0.66)
        }
    }

    private var panel: NSPanel?
    private var showing = false
    private var statusTimer: Timer?
    private var anticsTask: Task<Void, Never>?
    private var expressionTask: Task<Void, Never>?
    private var captionTask: Task<Void, Never>?
    private var watchers = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    // Dragging and throwing.
    private(set) var handsOn = false
    private var flight: Timer?
    private var velocity = CGVector.zero
    private var lastStep = Date()
    private var flightStarted = Date()
    private var bounces = 0
    private var peakSpeed: CGFloat = 0
    private var lastBoing = Date.distantPast

    // Hovering (pet, tickle, slap).
    private var lastHover: (t: TimeInterval, p: CGPoint)?
    private var lastDX: CGFloat = 0
    private var reversals: [TimeInterval] = []
    private var petPath: CGFloat = 0
    private var lastTouch = Date.distantPast
    private var lastAppGlance = Date.distantPast
    private var lastAppLine = Date.distantPast

    private init() {}

    func start() {
        guard statusTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { JoeyBuddy.shared.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        // Away and full-screen Joey hide it at once, not on the next tick.
        TapIn.shared.$state.removeDuplicates().sink { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { JoeyBuddy.shared.refresh() } }
        }.store(in: &watchers)
        Jarvis.shared.$stage.sink { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { JoeyBuddy.shared.refresh() } }
        }.store(in: &watchers)
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { JoeyBuddy.shared.appSwitched(app) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { JoeyBuddy.shared.keepOnScreen() }
        })
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { JoeyBuddy.shared.refresh() }
            })
        }
        startAntics()
        refresh()
    }

    // MARK: State

    func refresh() {
        // Full-screen Joey stays open behind other apps, so it only hides the buddy while it's in front.
        let fullScreenJoeyInFront = Jarvis.shared.isOpen && NSApp.isActive
        let shouldShow = JoeyBuddy.isOn && TapIn.shared.state != .away && !fullScreenJoeyInFront
        guard shouldShow else { hidePanel(); return }
        showPanel()
        guard !handsOn else { return }
        let next = currentMood()
        if next != mood { moodChanged(to: next) }
    }

    private func currentMood() -> Mood {
        switch HeyJoeyStatus.shared.state {
        case "listening": return .listening
        case "thinking": return .thinking
        case "speaking": return .speaking
        case "off": return .off
        default:
            // Late at night, once you've left the Mac alone for two minutes, it nods off.
            let hour = Calendar.current.component(.hour, from: Date())
            let late = hour >= 23 || hour < 6
            let anyInput = CGEventType(rawValue: ~0) ?? .null
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
            return late && idle > 120 ? .asleep : .ready
        }
    }

    private func moodChanged(to next: Mood) {
        let before = mood
        withAnimation(.easeInOut(duration: 0.3)) { mood = next }
        updateAccessibility()
        if before == .asleep && next == .ready {
            react(.yawn, "Oh! I'm up, I'm up", for: 1.6)
            after(1.7) { self.stretch() }
            // "Photos to check" once it's awake (TapIn/BuddyPhotosLine.swift); off at first.
            after(1.8) { self.photosLine() }
        } else if next == .listening {
            react(.perk, nil, for: 0.5)
            jump(10)
        } else if before == .speaking && next == .ready {
            withAnimation(.easeInOut(duration: 0.3)) { look = .zero }
        }
    }

    // MARK: Idle antics

    private func startAntics() {
        anticsTask?.cancel()
        anticsTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Double.random(in: 2.5...6.5) * 1_000_000_000))
                guard let self else { return }
                self.idleAntic()
            }
        }
    }

    private func idleAntic() {
        guard showing, !handsOn, expression == .none, mood == .ready || mood == .off else { return }
        let roll = Double.random(in: 0..<1)
        if mood == .off || !JoeyBuddy.antics || roll < 0.55 {
            blink()
            return
        }
        let hour = Calendar.current.component(.hour, from: Date())
        let sleepy = hour >= 21 || hour < 7
        switch roll {
        case ..<0.75: glance(CGSize(width: .random(in: -1...1), height: .random(in: -0.8...0.6)), hold: .random(in: 1...2.2))
        case ..<(sleepy ? 0.87 : 0.81):
            react(.yawn, Double.random(in: 0..<1) < 0.4 ? "*yawn*" : nil, for: 1.5)
            squish(0.96, 1.08, hold: 1.2)
        case ..<0.92: stretch()
        default:
            jump(12)
            after(0.35) { self.blink() }
        }
    }

    private func blink() {
        expression = .blink
        after(0.13) { if self.expression == .blink { self.expression = .none } }
    }

    private func glance(_ to: CGSize, hold: Double) {
        withAnimation(.easeInOut(duration: 0.3)) { look = to }
        after(hold) {
            guard !self.handsOn else { return }
            withAnimation(.easeInOut(duration: 0.35)) { self.look = .zero }
        }
    }

    private func stretch() {
        withAnimation(.easeInOut(duration: 0.5)) { squash = CGSize(width: 0.9, height: 1.16) }
        after(0.75) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.45)) { self.squash = CGSize(width: 1, height: 1) }
        }
    }

    private func jump(_ height: CGFloat) {
        withAnimation(.easeOut(duration: 0.16)) { hop = -height }
        after(0.17) { withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { self.hop = 0 } }
    }

    private func appSwitched(_ app: NSRunningApplication?) {
        guard JoeyBuddy.reactsToApps, showing, !handsOn, mood == .ready, expression == .none,
              let app, app.bundleIdentifier != Bundle.main.bundleIdentifier,
              Date().timeIntervalSince(lastAppGlance) > 6 else { return }
        lastAppGlance = Date()
        glance(CGSize(width: Bool.random() ? 0.9 : -0.9, height: -0.3), hold: 0.9)
        // Only now and then a word about it, so it doesn't get old.
        if let name = app.localizedName, Date().timeIntervalSince(lastAppLine) > 90, Double.random(in: 0..<1) < 0.35 {
            lastAppLine = Date()
            say(["Ooh, \(name)", "Righto, \(name)", "\(name)? Good choice.", "Off to \(name), are we?"].randomElement()!, for: 2.2)
        }
    }

    // MARK: Things you do to it

    /// One click: the same as saying "Hey Joey" (or stopping Joey while he's talking, like the Stream Deck key).
    func clicked() {
        if mood == .off {
            // "Photos to check" while Hey Joey is off (TapIn/BuddyOffPhotos.swift); off at first.
            switch BuddyOffPhotos.clicked() {
            case .offer(let line)?:
                react(.perk, nil, for: 0.5)
                glance(CGSize(width: 0, height: -0.4), hold: 1.2)
                say(line, for: BuddyOffPhotos.offerFor)
            case .opened?:
                react(.perk, nil, for: 0.5)
                jump(8)
                say("Here they are", for: 1.6)
            case nil:
                react(.surprised, nil, for: 0.8)
                say("Hey Joey is off. Switch it on in Settings, Joey, Voice.", for: 3.5)
            }
            return
        }
        react(.perk, nil, for: 0.5)
        jump(8)
        HeyJoey.shared.button()
    }

    func poke() {
        guard touchAllowed() else { return }
        if mood == .asleep {
            react(.surprised, "Huh? Who's there?", for: 1.4)
            // Poked awake: "Photos to check" after (TapIn/BuddyPhotosLine.swift); off at first.
            after(1.7) { self.photosLine() }
        } else {
            react(.poked, ["Hey!", "Oi!", "Boop", "Yes? Can I help?"].randomElement()!, for: 0.9)
        }
        squish(1.16, 0.84, hold: 0.1)
    }

    func slap(from side: CGFloat) {
        guard touchAllowed() else { return }
        react(.ouch, ["Ouch!", "Oww!", "What was that for?", "Rude!"].randomElement()!, for: 1.5)
        slapSide = side
        withAnimation(.easeOut(duration: 0.07)) { tilt = Double(side) * 22 }
        after(0.12) { withAnimation(.spring(response: 0.45, dampingFraction: 0.35)) { self.tilt = 0 } }
    }

    func tickle() {
        guard touchAllowed() else { return }
        react(.giggle, ["Hehehe", "Stop it, that tickles!", "Hahaha no!"].randomElement()!, for: 1.8)
    }

    func pet() {
        guard touchAllowed() else { return }
        react(.love, ["Aww", "Mmm, nice", "Thanks, mate"].randomElement()!, for: 2.4)
        squish(1.05, 0.95, hold: 0.4)
        // Petted: "Photos to check" after (TapIn/BuddyPhotosLine.swift); off at first.
        after(2.5) { self.photosLine() }
    }

    /// "3 photos to check" in the bubble, once, if photos are waiting (TapIn/BuddyPhotosLine.swift).
    /// Not while it's being dragged or Joey is listening or talking, and never while hidden (Away).
    private func photosLine() {
        guard showing, !handsOn, mood == .ready, let line = BuddyPhotosLine.take() else { return }
        glance(CGSize(width: 0, height: -0.4), hold: 1.2)
        say(line, for: 3.5)
    }

    private func touchAllowed() -> Bool {
        guard !handsOn, Date().timeIntervalSince(lastTouch) > 0.9 else { return false }
        lastTouch = Date()
        return true
    }

    /// The mouse moving over it with no button down: slow rubs pet it, fast wiggles tickle, a fast swipe slaps.
    func hovered(at point: CGPoint, inside: Bool) {
        guard inside, !handsOn, showing else { lastHover = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        // The eyes follow the pointer while it's over the buddy.
        let toward = CGSize(width: max(-1, min(1, (point.x - JoeyBuddy.bodyCentre.x) / JoeyBuddy.bodyRadius)),
                            height: max(-1, min(1, (JoeyBuddy.bodyCentre.y - point.y) / JoeyBuddy.bodyRadius)))
        if expression == .none || expression == .blink { look = toward }
        defer { lastHover = (now, point) }
        guard let last = lastHover else { return }
        let dt = max(0.001, now - last.t)
        if dt > 0.5 { petPath = 0; reversals.removeAll(); return }
        let dx = point.x - last.p.x, dy = point.y - last.p.y
        let distance = hypot(dx, dy)
        let speed = distance / dt
        if speed > 2600 && distance > 14 {
            slap(from: dx > 0 ? 1 : -1)
            petPath = 0; reversals.removeAll()
            return
        }
        if abs(dx) > 1.5 {
            if lastDX != 0 && (dx > 0) != (lastDX > 0) { reversals.append(now) }
            lastDX = dx
        }
        reversals.removeAll { now - $0 > 0.9 }
        if reversals.count >= 4 && speed > 350 {
            tickle()
            reversals.removeAll(); petPath = 0
        } else if speed < 450 {
            petPath += distance
            if petPath > 260 { pet(); petPath = 0 }
        }
    }

    func hoverEnded() {
        lastHover = nil
        petPath = 0
        reversals.removeAll()
        if expression == .none { withAnimation(.easeInOut(duration: 0.3)) { look = .zero } }
    }

    func beginDrag() {
        stopFlight()
        handsOn = true
        react(.held, ["Whoa!", "Where are we going?", "Up we go"].randomElement()!, for: 60)
    }

    func dragged(xSpeed: CGFloat) {
        withAnimation(.easeOut(duration: 0.15)) { tilt = Double(max(-20, min(20, xSpeed / 60))) }
    }

    func endDrag(velocity: CGVector) {
        if hypot(velocity.dx, velocity.dy) > 900 {
            throwIt(velocity)
        } else {
            handsOn = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { tilt = 0 }
            react(.none, nil, for: 0)
            say(nil)
            squish(1.1, 0.9, hold: 0.08)
            savePosition()
        }
    }

    /// Thrown from the right-click menu: a hop up and away.
    func throwFromMenu() {
        stopFlight()
        handsOn = true
        throwIt(CGVector(dx: Bool.random() ? 1100 : -1100, dy: 1500))
    }

    // MARK: Flying

    private func throwIt(_ v: CGVector) {
        let speed = hypot(v.dx, v.dy)
        let scale = speed > 3200 ? 3200 / speed : 1
        velocity = CGVector(dx: v.dx * scale, dy: v.dy * scale)
        peakSpeed = speed * scale
        bounces = 0
        handsOn = true
        react(.flying, ["Wheee!", "Aaaah!", "Yeeew!"].randomElement()!, for: 60)
        lastStep = Date()
        flightStarted = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            MainActor.assumeIsolated { JoeyBuddy.shared.step() }
        }
        RunLoop.main.add(timer, forMode: .common)
        flight = timer
    }

    private func step() {
        guard let panel else { stopFlight(); return }
        let now = Date()
        let dt = min(1.0 / 30.0, now.timeIntervalSince(lastStep))
        lastStep = now
        let area = screenArea(for: panel.frame)
        let size = JoeyBuddy.size
        let side = JoeyBuddy.bodyCentre.x - JoeyBuddy.bodyRadius
        let minX = area.minX - side, maxX = area.maxX - size.width + side
        let minY = area.minY - (JoeyBuddy.bodyCentre.y - JoeyBuddy.bodyRadius)
        let maxY = area.maxY - (JoeyBuddy.bodyCentre.y + JoeyBuddy.bodyRadius)

        velocity.dy -= 2400 * dt
        var origin = panel.frame.origin
        origin.x += velocity.dx * dt
        origin.y += velocity.dy * dt

        if origin.x < minX {
            origin.x = minX
            if velocity.dx < 0 { hitEdge(-velocity.dx, sideways: true); velocity.dx = -velocity.dx * 0.6 }
        } else if origin.x > maxX {
            origin.x = maxX
            if velocity.dx > 0 { hitEdge(velocity.dx, sideways: true); velocity.dx = -velocity.dx * 0.6 }
        }
        if origin.y > maxY {
            origin.y = maxY
            if velocity.dy > 0 { hitEdge(velocity.dy, sideways: false); velocity.dy = -velocity.dy * 0.5 }
        }
        var onFloor = false
        if origin.y <= minY {
            origin.y = minY
            onFloor = true
            if velocity.dy < -250 { hitEdge(-velocity.dy, sideways: false) }
            velocity.dy = velocity.dy < 0 ? -velocity.dy * 0.5 : velocity.dy
            if velocity.dy < 140 { velocity.dy = 0 }
            velocity.dx *= 0.9
        }
        panel.setFrameOrigin(origin)
        tilt = Double(max(-25, min(25, velocity.dx / 40)))
        let settled = onFloor && velocity.dy == 0 && abs(velocity.dx) < 40
        if settled || now.timeIntervalSince(flightStarted) > 6 { land() }
    }

    private func hitEdge(_ speed: CGFloat, sideways: Bool) {
        bounces += 1
        if sideways { squish(0.82, 1.12, hold: 0.06) } else { squish(1.18, 0.82, hold: 0.06) }
        if speed > 500, Date().timeIntervalSince(lastBoing) > 0.8 {
            lastBoing = Date()
            say(["Boing!", "Bonk!", "Oof!"].randomElement()!, for: 1.4)
        }
    }

    private func land() {
        stopFlight()
        handsOn = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.45)) { tilt = 0 }
        if bounces >= 2 || peakSpeed > 1700 {
            react(.dizzy, ["Woah… the room's spinning", "Which way is up?", "Again! No, wait…"].randomElement()!, for: 3)
        } else {
            react(.surprised, "Again!", for: 1)
        }
        savePosition()
    }

    private func stopFlight() {
        flight?.invalidate()
        flight = nil
    }

    // MARK: Expressions and words

    private func react(_ next: Expression, _ line: String?, for seconds: Double) {
        expressionTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { expression = next }
        if let line { say(line, for: max(seconds, 1.6)) }
        guard next != .none else { slapSide = 0; return }
        expressionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                self.expression = .none
                self.slapSide = 0
            }
        }
    }

    private func say(_ line: String?, for seconds: Double = 2) {
        captionTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { caption = line }
        guard line != nil else { return }
        captionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.caption = nil }
        }
    }

    private func squish(_ x: CGFloat, _ y: CGFloat, hold: Double) {
        withAnimation(.easeOut(duration: 0.08)) { squash = CGSize(width: x, height: y) }
        after(hold) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { self.squash = CGSize(width: 1, height: 1) }
        }
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            work()
        }
    }

    // MARK: The panel

    private func showPanel() {
        if panel == nil {
            let made = BuddyPanel(contentRect: NSRect(origin: savedOrigin(), size: JoeyBuddy.size),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            made.isFloatingPanel = true
            made.level = .floating
            made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            made.backgroundColor = .clear
            made.isOpaque = false
            made.hasShadow = false
            made.hidesOnDeactivate = false
            made.contentView = BuddyHostView(rootView: JoeyBuddyView())
            panel = made
            updateAccessibility()
        }
        guard !showing, let panel else { return }
        showing = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = 1
        }
    }

    private func hidePanel() {
        guard showing else { return }
        showing = false
        stopFlight()
        handsOn = false
        panel?.orderOut(nil)
    }

    private func savedOrigin() -> NSPoint {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "buddy.x") != nil {
            let point = NSPoint(x: defaults.double(forKey: "buddy.x"), y: defaults.double(forKey: "buddy.y"))
            let frame = NSRect(origin: point, size: JoeyBuddy.size).insetBy(dx: 50, dy: 40)
            if NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) { return point }
        }
        return cornerOrigin()
    }

    private func cornerOrigin() -> NSPoint {
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        return NSPoint(x: area.maxX - JoeyBuddy.size.width - 6, y: area.minY + 2)
    }

    private func savePosition() {
        guard let origin = panel?.frame.origin else { return }
        UserDefaults.standard.set(Double(origin.x), forKey: "buddy.x")
        UserDefaults.standard.set(Double(origin.y), forKey: "buddy.y")
    }

    func backToCorner() {
        UserDefaults.standard.removeObject(forKey: "buddy.x")
        UserDefaults.standard.removeObject(forKey: "buddy.y")
        stopFlight()
        handsOn = false
        panel?.setFrameOrigin(cornerOrigin())
    }

    private func keepOnScreen() {
        guard let panel else { return }
        let frame = panel.frame.insetBy(dx: 50, dy: 40)
        if !NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) { backToCorner() }
    }

    private func screenArea(for frame: NSRect) -> NSRect {
        let centre = NSPoint(x: frame.midX, y: frame.minY + JoeyBuddy.bodyCentre.y)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? frame
    }

    /// True when a point in the panel (window coordinates, origin bottom-left) is on the
    /// "photos to check" badge, and the badge is showing (TapIn/BuddyPhotosBadge.swift).
    func onPhotosBadge(_ point: CGPoint) -> Bool {
        guard BuddyPhotosBadge.count > 0 else { return false }
        let centre = CGPoint(x: JoeyBuddy.bodyCentre.x + BuddyPhotosBadge.offset.width,
                             y: JoeyBuddy.bodyCentre.y + BuddyPhotosBadge.offset.height - hop)
        return hypot(point.x - centre.x, point.y - centre.y) < BuddyPhotosBadge.size / 2 + 5
    }

    private func updateAccessibility() {
        panel?.contentView?.setAccessibilityLabel("\(Jarvis.displayName), \(mood.label)")
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ run: @escaping @MainActor () -> Void) {
            let action = BuddyMenuAction(run)
            let entry = NSMenuItem(title: title, action: #selector(BuddyMenuAction.go), keyEquivalent: "")
            entry.target = action
            entry.representedObject = action
            menu.addItem(entry)
        }
        item(mood == .off ? "Hey Joey is off" : "Hey Joey (same as clicking)") { JoeyBuddy.shared.clicked() }
        // "Photos to check" badge (TapIn/BuddyPhotosBadge.swift): the same as clicking the badge.
        let unchecked = BuddyPhotosBadge.count
        if unchecked > 0 {
            item("\(VisitorUnchecked.title(unchecked)) (opens Visitor history)") { BuddyPhotosBadge.open() }
        }
        menu.addItem(.separator())
        item("Poke") { JoeyBuddy.shared.lastTouch = .distantPast; JoeyBuddy.shared.poke() }
        item("Tickle") { JoeyBuddy.shared.lastTouch = .distantPast; JoeyBuddy.shared.tickle() }
        item("Pet") { JoeyBuddy.shared.lastTouch = .distantPast; JoeyBuddy.shared.pet() }
        item("Slap") { JoeyBuddy.shared.lastTouch = .distantPast; JoeyBuddy.shared.slap(from: Bool.random() ? 1 : -1) }
        item("Throw") { JoeyBuddy.shared.throwFromMenu() }
        menu.addItem(.separator())
        item("Put back in the corner") { JoeyBuddy.shared.backToCorner() }
        item("Hide the buddy (Settings, Joey, Voice brings it back)") { JoeyBuddy.isOn = false }
        return menu
    }
}

private final class BuddyMenuAction: NSObject {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func go() { MainActor.assumeIsolated { run() } }
}

/// Never becomes key or main, so the app you're using keeps the keyboard.
private final class BuddyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel's view: turns mouse clicks, drags and hovering into what the buddy does.
private final class BuddyHostView: NSHostingView<JoeyBuddyView> {
    private var downAt = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private var dragging = false
    private var pressed = false
    /// The press started on the "photos to check" badge (TapIn/BuddyPhotosBadge.swift).
    private var pressedBadge = false
    private var samples: [(t: TimeInterval, p: NSPoint)] = []
    private var pendingClick: DispatchWorkItem?
    private var hoverArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    /// Window coordinates (origin bottom-left), whatever way the view is flipped.
    private func onBody(_ event: NSEvent) -> (point: CGPoint, inside: Bool) {
        let p = event.locationInWindow
        let d = hypot(p.x - JoeyBuddy.bodyCentre.x, p.y - JoeyBuddy.bodyCentre.y)
        return (p, d < JoeyBuddy.bodyRadius + 8)
    }

    override func mouseDown(with event: NSEvent) {
        let onBadge = JoeyBuddy.shared.onPhotosBadge(event.locationInWindow)
        guard onBody(event).inside || onBadge, let window else { pressed = false; pressedBadge = false; return }
        pressed = true
        pressedBadge = onBadge
        downAt = NSEvent.mouseLocation
        startOrigin = window.frame.origin
        dragging = false
        samples = [(ProcessInfo.processInfo.systemUptime, downAt)]
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed, let window else { return }
        let now = NSEvent.mouseLocation
        if !dragging && hypot(now.x - downAt.x, now.y - downAt.y) > 4 {
            dragging = true
            pendingClick?.cancel()
            JoeyBuddy.shared.beginDrag()
        }
        guard dragging else { return }
        window.setFrameOrigin(NSPoint(x: startOrigin.x + now.x - downAt.x, y: startOrigin.y + now.y - downAt.y))
        let t = ProcessInfo.processInfo.systemUptime
        samples.append((t, now))
        samples.removeAll { t - $0.t > 0.12 }
        if let first = samples.first, samples.count > 1, t - first.t > 0.005 {
            JoeyBuddy.shared.dragged(xSpeed: (now.x - first.p.x) / (t - first.t))
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        defer { pressedBadge = false }
        if dragging {
            dragging = false
            let t = ProcessInfo.processInfo.systemUptime
            var velocity = CGVector.zero
            // Only a pointer still moving when you let go throws it.
            if let first = samples.first, let last = samples.last, t - last.t < 0.06, last.t - first.t > 0.01 {
                let dt = last.t - first.t
                velocity = CGVector(dx: (last.p.x - first.p.x) / dt, dy: (last.p.y - first.p.y) / dt)
            }
            JoeyBuddy.shared.endDrag(velocity: velocity)
        } else if pressedBadge {
            // A click on the badge opens the photos straight away, instead of "Hey Joey".
            pendingClick?.cancel()
            pendingClick = nil
            BuddyPhotosBadge.open()
        } else if event.clickCount >= 2 {
            pendingClick?.cancel()
            pendingClick = nil
            JoeyBuddy.shared.poke()
        } else {
            let work = DispatchWorkItem { MainActor.assumeIsolated { JoeyBuddy.shared.clicked() } }
            pendingClick = work
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard onBody(event).inside || JoeyBuddy.shared.onPhotosBadge(event.locationInWindow) else { return }
        NSMenu.popUpContextMenu(JoeyBuddy.shared.menu(), with: event, for: self)
    }

    override func mouseMoved(with event: NSEvent) {
        let spot = onBody(event)
        JoeyBuddy.shared.hovered(at: spot.point, inside: spot.inside)
    }

    override func mouseExited(with event: NSEvent) {
        JoeyBuddy.shared.hoverEnded()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        JoeyBuddy.shared.clicked()
        return true
    }
}

// MARK: - Drawing

struct JoeyBuddyView: View {
    @ObservedObject private var buddy = JoeyBuddy.shared

    private let d = JoeyBuddy.bodySize
    private let ink = Color(red: 0.05, green: 0.09, blue: 0.17)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !buddy.needsFrames)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            VStack(spacing: 0) {
                bubble
                    .frame(height: JoeyBuddy.bubbleHeight, alignment: .bottom)
                character(t)
                    .frame(height: JoeyBuddy.size.height - JoeyBuddy.bubbleHeight, alignment: .bottom)
            }
            .frame(width: JoeyBuddy.size.width, height: JoeyBuddy.size.height)
        }
    }

    @ViewBuilder private var bubble: some View {
        if let caption = buddy.caption {
            Text(caption)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                .frame(maxWidth: JoeyBuddy.size.width - 8)
                .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
        }
    }

    private func character(_ t: Double) -> some View {
        let colour = buddy.colour
        let breathe: CGFloat = buddy.mood == .asleep ? 1 + 0.03 * CGFloat(sin(t * 1.4)) : 1
        let shake: CGFloat = buddy.expression == .giggle ? CGFloat(sin(t * 38)) * 2.5 : 0
        return ZStack {
            if buddy.mood == .listening {
                let pulse = (sin(t * 4) + 1) / 2
                Circle()
                    .stroke(colour.opacity(0.7 - 0.4 * pulse), lineWidth: 2.5)
                    .frame(width: d * 1.18, height: d * 1.18)
                    .scaleEffect(1 + 0.1 * pulse)
            }
            Circle()
                .fill(colour.opacity(0.2))
                .frame(width: d * 1.3, height: d * 1.3)
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.9), colour, colour.opacity(0.8)],
                                     center: UnitPoint(x: 0.38, y: 0.3), startRadius: 2, endRadius: d * 0.62))
                .frame(width: d, height: d)
                .shadow(color: colour.opacity(0.45), radius: 8)
            cheeks
            face(t)
            extras(t)
            // "Photos to check" badge on the head (TapIn/BuddyPhotosBadge.swift); off at first.
            BuddyPhotosBadgeView()
                .offset(x: BuddyPhotosBadge.offset.width, y: -BuddyPhotosBadge.offset.height)
        }
        .frame(width: d * 1.4, height: d * 1.4)
        .scaleEffect(x: buddy.squash.width * breathe, y: buddy.squash.height * breathe, anchor: .bottom)
        .rotationEffect(.degrees(buddy.tilt), anchor: .bottom)
        .offset(x: shake, y: buddy.hop)
        .padding(.bottom, 4)
    }

    // MARK: Face

    private enum Eye { case open, wide, closed, happy, cross, spiral, half, squint }
    private enum Mouth { case smile, grin, open(CGFloat), o, flat, yawn, tiny, wobble }

    private var eye: Eye {
        switch buddy.expression {
        case .blink: return .closed
        case .perk, .surprised, .held: return .wide
        case .flying: return .wide
        case .ouch: return .cross
        case .giggle, .love: return .happy
        case .dizzy: return .spiral
        case .yawn, .poked: return .squint
        case .none:
            switch buddy.mood {
            case .asleep: return .closed
            case .off: return .half
            case .listening: return .wide
            case .ready, .thinking, .speaking: return .open
            }
        }
    }

    private func mouth(_ t: Double) -> Mouth {
        switch buddy.expression {
        case .perk, .love: return .smile
        case .surprised, .held, .poked: return .o
        case .flying, .giggle: return .grin
        case .ouch: return .open(0.45)
        case .dizzy: return .wobble
        case .yawn: return .yawn
        case .blink, .none:
            switch buddy.mood {
            case .asleep: return .tiny
            case .off: return .flat
            case .listening: return .o
            case .thinking: return .flat
            case .ready: return .smile
            case .speaking:
                // No sound level to read, so a natural-looking chatter while Joey's voice plays.
                let chatter = abs(sin(t * 11)) * (0.6 + 0.4 * sin(t * 2.3))
                return .open(CGFloat(max(0.1, chatter)))
            }
        }
    }

    private func face(_ t: Double) -> some View {
        var look = buddy.look
        if buddy.mood == .thinking && buddy.expression == .none { look = CGSize(width: 0.6, height: -0.7) }
        return VStack(spacing: 9) {
            HStack(spacing: 15) {
                eyeView(t)
                eyeView(t)
            }
            .frame(height: 16)
            mouthView(mouth(t))
                .frame(height: 18)
        }
        .offset(x: look.width * 5, y: look.height * 4 + 2)
    }

    @ViewBuilder private func eyeView(_ t: Double) -> some View {
        switch eye {
        case .open:
            Capsule().fill(ink).frame(width: 9, height: 13)
                .overlay(Circle().fill(.white.opacity(0.85)).frame(width: 3, height: 3).offset(x: 1.5, y: -3))
        case .wide:
            Ellipse().fill(ink).frame(width: 11, height: 15)
                .overlay(Circle().fill(.white.opacity(0.9)).frame(width: 4, height: 4).offset(x: 2, y: -3))
        case .closed:
            BuddyArc(up: false).stroke(ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).frame(width: 11, height: 4)
        case .happy:
            BuddyArc(up: true).stroke(ink, style: StrokeStyle(lineWidth: 2.8, lineCap: .round)).frame(width: 11, height: 5)
        case .cross:
            Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(ink)
        case .spiral:
            Image(systemName: "hurricane").font(.system(size: 12, weight: .bold)).foregroundStyle(ink)
                .rotationEffect(.degrees(t * 400))
        case .half:
            Capsule().fill(ink).frame(width: 10, height: 5).offset(y: 3)
        case .squint:
            Capsule().fill(ink).frame(width: 11, height: 3.5)
        }
    }

    @ViewBuilder private func mouthView(_ mouth: Mouth) -> some View {
        switch mouth {
        case .smile:
            BuddyArc(up: false).stroke(ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).frame(width: 16, height: 5)
        case .grin:
            BuddyGrin().fill(ink).frame(width: 18, height: 9)
        case .open(let amount):
            Ellipse().fill(ink).frame(width: 11 + amount * 3, height: 3 + amount * 11)
        case .o:
            Circle().fill(ink).frame(width: 8, height: 8)
        case .flat:
            Capsule().fill(ink).frame(width: 11, height: 2.5).offset(x: 3)
        case .yawn:
            Ellipse().fill(ink).frame(width: 14, height: 18)
        case .tiny:
            Circle().fill(ink).frame(width: 5, height: 5)
        case .wobble:
            Image(systemName: "water.waves").font(.system(size: 11, weight: .bold)).foregroundStyle(ink)
        }
    }

    @ViewBuilder private var cheeks: some View {
        if buddy.expression == .love || buddy.expression == .giggle {
            HStack(spacing: 36) {
                Ellipse().fill(Color.pink.opacity(0.45)).frame(width: 11, height: 6)
                Ellipse().fill(Color.pink.opacity(0.45)).frame(width: 11, height: 6)
            }
            .offset(y: 8)
        }
        if buddy.slapSide != 0 {
            Ellipse().fill(Color.red.opacity(0.5)).frame(width: 15, height: 10)
                .offset(x: buddy.slapSide * -22, y: 6)
        }
    }

    // MARK: Around the head

    @ViewBuilder private func extras(_ t: Double) -> some View {
        if buddy.mood == .thinking {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(buddy.colour)
                    .frame(width: 6, height: 6)
                    .opacity(0.3 + 0.7 * max(0, sin(t * 4 - Double(i) * 0.8)))
                    .offset(x: d * 0.42 + CGFloat(i) * 8, y: -d * 0.5 - CGFloat(i) * 7)
            }
        }
        if buddy.mood == .asleep && buddy.expression == .none {
            ForEach(0..<3, id: \.self) { i in
                let phase = CGFloat((t * 0.35 + Double(i) / 3).truncatingRemainder(dividingBy: 1))
                Text("z")
                    .font(.system(size: 10 + phase * 8, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.4), radius: 1)
                    .opacity(Double(1 - phase))
                    .offset(x: d * 0.35 + phase * 16, y: -d * 0.35 - phase * 30)
            }
        }
        if buddy.expression == .love {
            ForEach(0..<2, id: \.self) { i in
                let phase = CGFloat((t * 0.6 + Double(i) / 2).truncatingRemainder(dividingBy: 1))
                Image(systemName: "heart.fill")
                    .font(.system(size: 10 + phase * 4))
                    .foregroundStyle(Color.pink)
                    .opacity(Double(1 - phase))
                    .offset(x: (i == 0 ? -1 : 1) * (d * 0.3 + phase * 6), y: -d * 0.45 - phase * 22)
            }
        }
        if buddy.expression == .dizzy {
            ForEach(0..<3, id: \.self) { i in
                let angle = t * 4 + Double(i) * 2 * .pi / 3
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.yellow)
                    .shadow(color: .black.opacity(0.3), radius: 1)
                    .offset(x: CGFloat(cos(angle)) * d * 0.42, y: -d * 0.52 + CGFloat(sin(angle)) * 6)
            }
        }
        if buddy.mood == .off && buddy.expression == .none {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(4)
                .background(Circle().fill(Color(white: 0.35)))
                .offset(x: d * 0.36, y: d * 0.32)
        }
    }
}

/// A curved stroke: up = an upside-down U (happy eyes), down = a smile.
private struct BuddyArc: Shape {
    var up: Bool
    func path(in rect: CGRect) -> Path {
        var path = Path()
        if up {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY + rect.height))
        }
        return path
    }
}

/// A big open "D" grin.
private struct BuddyGrin: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY + rect.height))
        path.closeSubpath()
        return path
    }
}

/// The switches, in Settings, Joey, Voice.
struct JoeyBuddySetting: View {
    @AppStorage(JoeyBuddy.key) private var on = true
    @AppStorage(JoeyBuddy.anticsKey) private var antics = true
    @AppStorage(JoeyBuddy.appsKey) private var apps = true

    var body: some View {
        Toggle("Show \(Jarvis.displayName) as a desktop buddy you can drag anywhere", isOn: Binding(
            get: { on }, set: { on = $0; JoeyBuddy.shared.refresh() }))
        if on {
            Toggle("Do silly things while idle (blink, yawn, stretch, nod off late at night)", isOn: $antics)
                .padding(.leading, 18)
            Toggle("Glance over when I switch apps", isOn: $apps)
                .padding(.leading, 18)
            HStack {
                Button("Put it back in the corner") { JoeyBuddy.shared.backToCorner() }
                Spacer()
            }
            .padding(.leading, 18)
            // "Photos to check" badge on the buddy (TapIn/BuddyPhotosBadge.swift).
            BuddyPhotosBadgeSettings()
                .padding(.leading, 18)
            // "Photos to check" in the buddy's bubble when it wakes or is petted (TapIn/BuddyPhotosLine.swift).
            BuddyPhotosLineSettings()
                .padding(.leading, 18)
            // "Photos to check" when it's clicked while Hey Joey is off (TapIn/BuddyOffPhotos.swift).
            BuddyOffPhotosSettings()
                .padding(.leading, 18)
            Text("Click it: the same as saying \u{201C}Hey Joey\u{201D}. Double-click: poke. Drag it anywhere; let go mid-drag to throw it. Rub slowly over it to pet it, wiggle fast to tickle it, swipe straight through to slap it. Right-click for the lot. It hides while Tap In is Away and while full-screen \(Jarvis.displayName) is in front.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 18)
        }
    }
}
