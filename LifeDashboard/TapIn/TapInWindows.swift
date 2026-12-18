import SwiftUI

/// A borderless window that can still take typing, for the lock and the welcome.
final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Away mode's lock

/// Covers every screen while you're away. It sits above other windows, hides the Dock and
/// menu bar, and turns off app switching and Force Quit until you tap back in or type your
/// password. It's Life Dashboard's own lock, so it is only as strong as the app: restarting
/// the Mac gets past it (to the real login window, which still asks for your password).
@MainActor
final class AwayLock {
    static let shared = AwayLock()

    private var windows: [NSWindow] = []
    private var observers: [NSObjectProtocol] = []
    private var savedOptions: NSApplication.PresentationOptions = []

    var isShowing: Bool { !windows.isEmpty }

    /// The paired iPhone is using the Mac while you're away (PhoneAnywhere): the lock stays on the
    /// screen here, lets clicks through, and is left out of what the phone sees. Tap In stays Away.
    private(set) var remoteSession = false
    var remoteWindowIDs: [CGWindowID] { remoteSession ? windows.map { CGWindowID($0.windowNumber) } : [] }

    func beginRemote() {
        guard isShowing, !remoteSession else { return }
        remoteSession = true
        windows.forEach { $0.ignoresMouseEvents = true }
        // App switching on again, so what the phone clicks can take the keyboard.
        NSApp.presentationOptions = savedOptions
    }

    func endRemote() {
        guard remoteSession else { return }
        remoteSession = false
        windows.forEach { $0.ignoresMouseEvents = false }
        bringToFront()
    }

    private init() {}

    func show() {
        guard windows.isEmpty else {
            bringToFront()
            return
        }
        savedOptions = NSApp.presentationOptions
        build()
        NSApp.activate(ignoringOtherApps: true)
        applyOptions()
        let center = NotificationCenter.default
        observers = [
            // If anything else comes forward, the lock goes back on top.
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard AwayLock.shared.isShowing else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        MainActor.assumeIsolated { AwayLock.shared.bringToFront() }
                    }
                }
            },
            // A screen plugged in or taken away: cover the new arrangement.
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AwayLock.shared.rebuild() }
            }
        ]
    }

    func hide() {
        remoteSession = false
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        guard !windows.isEmpty else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        NSApp.presentationOptions = savedOptions
    }

    private func applyOptions() {
        NSApp.presentationOptions = [
            .hideDock, .hideMenuBar, .disableProcessSwitching,
            .disableForceQuit, .disableSessionTermination, .disableHideApplication
        ]
    }

    private func bringToFront() {
        guard isShowing else { return }
        if remoteSession {
            // Stay on top here, but leave the keyboard with whatever the phone is using.
            windows.forEach { $0.orderFrontRegardless() }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        applyOptions()
        windows.forEach { $0.orderFrontRegardless() }
        windows.first { ($0.contentView as? NSHostingView<LockRoot>)?.rootView.showsPassword == true }?.makeKey()
    }

    private func rebuild() {
        guard isShowing else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        build()
        if remoteSession { windows.forEach { $0.ignoresMouseEvents = true } }
        bringToFront()
    }

    private func build() {
        let main = NSScreen.main ?? NSScreen.screens.first
        for screen in NSScreen.screens {
            let window = KeyableWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            let isMain = screen == main
            window.contentView = NSHostingView(rootView: LockRoot(showsPassword: isMain))
            window.orderFrontRegardless()
            if isMain { window.makeKey() }
            windows.append(window)
        }
    }
}

/// What each lock window shows. Only the main screen has the password field.
struct LockRoot: View {
    let showsPassword: Bool

    var body: some View {
        AwayLockView(showsPassword: showsPassword)
            .environmentObject(TapIn.shared)
    }
}

struct AwayLockView: View {
    let showsPassword: Bool
    @EnvironmentObject var tapIn: TapIn
    /// Themes: the lock can match the app's light look and use the accent colour (looks only).
    @ObservedObject private var theme = AppTheme.shared
    /// Leaving checklist: "Before you go", shown for a few seconds after you tap out (looks only).
    @ObservedObject private var checklist = LeavingChecklist.shared

    @State private var password = ""
    @State private var checking = false
    @State private var message = ""
    @State private var failures = 0
    @State private var waitUntil: Date? = nil
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: light ? [Color(white: 0.98), Color(white: 0.86)] : [Color(white: 0.09), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if showsPassword {
                VStack(spacing: 30) {
                    Spacer()
                    clock
                    // "Due today" on the lock screen: a count under the clock (looks only; TapIn/LockDue.swift).
                    LockDueLine(ink: ink)
                    // "Tomorrow" on the lock screen in the evening, off at first (looks only; TapIn/LockTomorrow.swift).
                    LockTomorrowLine(ink: ink)
                        .padding(.top, -18)
                    if let message = tapIn.screenMessage {
                        banner(message)
                    }
                    if checklist.isShowing {
                        LeavingChecklistCard(
                            lines: checklist.shown, ticked: checklist.ticked,
                            from: checklist.shownFrom, until: checklist.shownUntil,
                            ink: ink, light: light, highlight: highlight
                        ) { index in
                            checklist.toggle(index)
                            fieldFocused = true
                        }
                        .transition(.opacity)
                    }
                    VStack(spacing: 10) {
                        Label {
                            Text("Away")
                        } icon: {
                            Image(systemName: "lock.fill").foregroundStyle(highlight)
                        }
                        .font(.title3.weight(.semibold))
                        Text(faceUnlockReady
                             ? "Tap your tag, look at the camera, or type your Mac password."
                             : "Tap your tag to come back in, or type your Mac password.")
                            .font(.title3)
                            .foregroundStyle(ink.opacity(0.65))
                    }
                    passwordField
                    Spacer()
                    footer
                }
                .padding(48)
                .foregroundStyle(ink)
            } else if let message = tapIn.screenMessage {
                banner(message)
                    .padding(48)
            }
        }
        .preferredColorScheme(light ? .light : .dark)
        .onAppear {
            fieldFocused = true
            // "Tomorrow" on the lock screen: read tomorrow again as the lock goes up (looks only).
            if showsPassword { LockTomorrow.shared.refresh() }
        }
    }

    /// Drawn light only when "Lock screen: Match the app" is chosen and the app is light.
    private var light: Bool { theme.lockIsLight }

    /// The text colour: white on the dark lock, near-black on the light one.
    private var ink: Color { light ? Color(white: 0.08) : .white }

    /// The unlock arrow and the lock symbol: the accent colour, or plain text colour.
    private var highlight: Color { theme.accentOnLock ? Theme.accent : ink }

    /// Words sent from your phone, big enough to read from across the room.
    private func banner(_ message: String) -> some View {
        VStack(spacing: 12) {
            if tapIn.alarmRinging {
                Label("Alarm sounding", systemImage: "bell.and.waves.left.and.right.fill")
                    .font(.title3.weight(.semibold))
            }
            Text(message)
                .font(.system(size: 40, weight: .bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 36)
        .padding(.vertical, 24)
        .frame(maxWidth: 900)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.warn))
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 6) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 104, weight: .thin, design: .rounded))
                    .monospacedDigit()
                Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.title2)
                    .foregroundStyle(ink.opacity(0.6))
            }
        }
    }

    private var passwordField: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                SecureField("Mac password", text: $password)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .frame(width: 300)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ink.opacity(light ? 0.06 : 0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ink.opacity(0.18)))
                    .focused($fieldFocused)
                    .onSubmit(check)
                    .disabled(checking)
                    .accessibilityLabel("Mac password")
                Button(action: check) {
                    Image(systemName: checking ? "ellipsis.circle.fill" : "arrow.right.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(highlight)
                }
                .buttonStyle(.plain)
                .disabled(password.isEmpty || checking)
                .accessibilityLabel("Unlock")
            }
            Text(message.isEmpty ? " " : message)
                .font(.callout)
                .foregroundStyle(Theme.warn)
        }
    }

    /// Face unlock is switched on, your face is learned and the camera is watching.
    private var faceUnlockReady: Bool {
        tapIn.unlockOnFace && tapIn.watchWhileAway && tapIn.faces.isEnrolled
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if tapIn.watchWhileAway {
                Circle()
                    .fill(Theme.warn)
                    .frame(width: 8, height: 8)
                Text(faceUnlockReady && !tapIn.watchStatus.isEmpty
                     ? "The camera is watching this desk. \(tapIn.watchStatus)"
                     : "The camera is watching this desk.")
            } else {
                Text("Life Dashboard is locked.")
            }
        }
        .font(.callout)
        .foregroundStyle(ink.opacity(0.5))
    }

    private func check() {
        guard !password.isEmpty, !checking else { return }
        if let waitUntil, waitUntil > Date() {
            let seconds = Int(waitUntil.timeIntervalSinceNow.rounded(.up))
            message = "Too many tries. Wait \(seconds) seconds."
            password = ""
            return
        }
        checking = true
        let attempt = password
        Task {
            let ok = await MacPassword.check(attempt)
            checking = false
            password = ""
            if ok {
                failures = 0
                message = ""
                tapIn.arrive(.password)
            } else {
                failures += 1
                if failures >= 5 {
                    let wait = 30 * (failures - 4)
                    waitUntil = Date().addingTimeInterval(Double(wait))
                    message = "That isn't the password. Wait \(wait) seconds before trying again."
                } else {
                    message = "That isn't the password."
                }
                fieldFocused = true
            }
        }
    }
}

// MARK: - The welcome

/// The full-screen welcome with the launchpad, shown on the main screen when you tap in.
/// Esc, a click outside, or opening something puts it away; it also goes by itself after two minutes.
@MainActor
final class WelcomeWindow {
    static let shared = WelcomeWindow()

    private var window: NSWindow?
    private var monitor: Any?
    private var idle: Task<Void, Never>?

    var isShowing: Bool { window != nil }

    private init() {}

    func show(awayFor: TimeInterval?) {
        hide(animated: false)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        let window = KeyableWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false

        let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: screen.frame.size))
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.autoresizingMask = [.width, .height]
        let host = NSHostingView(rootView: WelcomeView(awayFor: awayFor) {
            WelcomeWindow.shared.hide()
        }.sharedObjects())
        host.frame = blur.bounds
        host.autoresizingMask = [.width, .height]
        blur.addSubview(host)
        window.contentView = blur

        window.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            window.animator().alphaValue = 1
        }
        self.window = window
        // The Quick capture box mustn't take the keys before you ask for it, so 1 to 8 still open apps.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            if window.firstResponder is NSTextView { window.makeFirstResponder(nil) }
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { WelcomeWindow.shared.key(event) }
        }
        idle = Task { @MainActor in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            WelcomeWindow.shared.hide()
        }
    }

    func hide(animated: Bool = true) {
        idle?.cancel()
        idle = nil
        // The second Return's "↩ Close" goes with the welcome (TapIn/WelcomeSeenCloseKey.swift).
        WelcomeSeenCloseKey.shared.disarm()
        // So does the "Keys" card (TapIn/WelcomeKeysCard.swift).
        WelcomeKeysCard.shared.forget()
        // And the Missed yesterday numbers start again next time (TapIn/WelcomeMissedYesterdayKeys.swift).
        WelcomeMissedYesterdayKeys.shared.forget()
        // And the brief's Shift-T for "Tick it" (TapIn/MorningBriefSkipDayKey.swift).
        MorningBriefSkipDayKey.shared.forget()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let window else { return }
        self.window = nil
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                window.animator().alphaValue = 0
            } completionHandler: {
                MainActor.assumeIsolated { window.orderOut(nil) }
            }
        } else {
            window.orderOut(nil)
        }
    }

    /// Typing in the welcome's Quick capture box keeps it up for another two minutes.
    func stayOpen() {
        guard window != nil else { return }
        idle?.cancel()
        idle = Task { @MainActor in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            WelcomeWindow.shared.hide()
        }
    }

    /// Esc closes; 1 to 8 opens that app from the launchpad (only while the apps section is shown).
    private func key(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        // While typing in the Quick capture box, keys are letters, not shortcuts:
        // Esc only leaves the box (a second Esc closes the welcome).
        if window.firstResponder is NSTextView {
            if event.keyCode == 53 {
                window.makeFirstResponder(nil)
                return nil
            }
            return event
        }
        // "?" shows a card of the keys that work right now; while it's open, Esc closes it and a
        // second "?" goes on to Ask Joey (TapIn/WelcomeKeysCard.swift). Off: every key below as before.
        if WelcomeKeysCard.shared.handle(event) { return nil }
        // A bigger look at the Seen photos takes Space, ←, →, M, N and Escape while it's open
        // (TapIn/WelcomeBigLook.swift); with it off or closed, every key below works as before.
        if WelcomeBigLook.shared.handle(event) { return nil }
        // Shift-M / Shift-N answer every Seen photo from this time away, Z undoes
        // (TapIn/WelcomeSeenMarkAllKeys.swift). It steps aside while older photos with their own
        // keys are waiting, so those go first, and Z takes back whichever came last.
        if WelcomeSeenMarkAllKeys.shared.handle(event) { return nil }
        // Shift-M / Shift-N answer every photo the "older photos to check" link counts, Z undoes
        // (TapIn/WelcomeMarkOlderKeys.swift). Before the "n" for Goodnight, which stays plain "n".
        if WelcomeMarkOlderKeys.shared.handle(event) { return nil }
        // Return puts the Seen row away once every photo has an answer, like its "Done" button
        // (TapIn/WelcomeSeenDoneKey.swift).
        if WelcomeSeenDoneKey.shared.handle(event) { return nil }
        // Then a second Return, within a few seconds, closes the welcome like Esc
        // (TapIn/WelcomeSeenCloseKey.swift).
        if WelcomeSeenCloseKey.shared.handle(event) { return nil }
        // With no photos to check at all, Return closes the welcome straight away, like Esc
        // (TapIn/WelcomeQuietReturn.swift).
        if WelcomeQuietReturn.shared.handle(event) { return nil }
        // Shift-1, Shift-2 … tick a habit missed yesterday, like its "I did it"
        // (TapIn/WelcomeMissedYesterdayKeys.swift). Plain numbers stay the launchpad's.
        if WelcomeMissedYesterdayKeys.shared.handle(event) { return nil }
        // Shift-T ticks the top habit in the brief's usual skip day nudge, like its "Tick it"
        // (TapIn/MorningBriefSkipDayKey.swift). Plain "t" does nothing new.
        if MorningBriefSkipDayKey.shared.handle(event) { return nil }
        // Shift-X hides that nudge until tomorrow, like its ×
        // (TapIn/MorningBriefSkipDayHideKey.swift). Plain "x" does nothing new.
        if MorningBriefSkipDayHideKey.shared.handle(event) { return nil }
        if event.keyCode == 53 {
            hide()
            return nil
        }
        // "?" puts the cursor in the Ask Joey box (TapIn/WelcomeAsk.swift).
        if WelcomeLayout.shared.shows(.ask), event.characters == "?",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            NotificationCenter.default.post(name: .welcomeFocusAsk, object: nil)
            return nil
        }
        // "/" puts the cursor in the Quick capture box (TapIn/WelcomeCapture.swift).
        if WelcomeLayout.shared.shows(.capture), event.charactersIgnoringModifiers == "/",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            NotificationCenter.default.post(name: .welcomeFocusCapture, object: nil)
            return nil
        }
        // "n" says goodnight while the evening "Goodnight" chip shows (TapIn/WelcomeGoodnight.swift).
        if WelcomeGoodnight.isShowing, event.charactersIgnoringModifiers?.lowercased() == "n",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            WelcomeGoodnight.goodnight()
            return nil
        }
        if WelcomeLayout.shared.shows(.apps),
           let characters = event.charactersIgnoringModifiers, let number = Int(characters), (1...8).contains(number) {
            let apps = RecentApps.shared.launchpad
            if number <= apps.count {
                WelcomeWindow.open(apps[number - 1])
            }
            return nil
        }
        return event
    }

    static func open(_ app: RecentApp) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        WelcomeWindow.shared.hide()
    }
}
