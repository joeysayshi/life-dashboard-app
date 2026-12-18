import SwiftUI
import Combine
import Carbon.HIToolbox

// MARK: - The shortcut

/// A key plus its modifier keys, kept the way macOS's system-wide hot keys want them.
struct HotKey: Equatable {
    var keyCode: UInt32
    /// Carbon modifier bits: cmdKey, optionKey, controlKey, shiftKey.
    var modifiers: UInt32

    /// Option-Space, out of the way of Spotlight (⌘Space) and of ⌘K inside other apps.
    static let standard = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// A key pressed while recording. Needs ⌘, ⌥ or ⌃ (or an F-key on its own), so ordinary
    /// typing can never be taken over.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        let code = Int(event.keyCode)
        let hasRealModifier = mods & UInt32(cmdKey | optionKey | controlKey) != 0
        guard hasRealModifier || HotKey.functionKeys[code] != nil else { return nil }
        guard HotKey.name(of: code) != nil else { return nil }
        self.init(keyCode: UInt32(code), modifiers: mods)
    }

    /// "⌥Space", "⌃⌘K", "F5".
    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + (HotKey.name(of: Int(keyCode)) ?? "Key \(keyCode)")
    }

    static func name(of code: Int) -> String? {
        if let name = functionKeys[code] { return name }
        return keyNames[code]
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20"
    ]

    /// Key names on a US/Australian keyboard.
    private static let keyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",",
        kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"
    ]
}

// MARK: - Search from anywhere

/// Opens the ⌘K search and commands box from any app, with a shortcut you choose in Settings
/// (Option-Space unless you change it). Over another app it floats on top without switching
/// away from it; anything that shows a screen brings Life Dashboard forward. Uses macOS's
/// system-wide hot keys, so it needs no extra permission. It never opens while Tap In is Away.
@MainActor
final class GlobalSearch: ObservableObject {
    static let shared = GlobalSearch()

    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "globalSearch.on")
            register()
        }
    }

    @Published private(set) var hotKey: HotKey
    @Published private(set) var problem: String? = nil

    /// While Settings is listening for a new shortcut, the old one is let go so it can be recorded.
    @Published var isRecording = false {
        didSet { register() }
    }

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    /// Other system-wide shortcuts, such as the window ones: id → what it does.
    private var extraHotKeys: [UInt32: (ref: EventHotKeyRef, run: @MainActor () -> Void)] = [:]
    private var panel: SearchPanel?
    private var watchers: Set<AnyCancellable> = []
    private var resignObserver: NSObjectProtocol?
    private var floatingClosedAt: Date = .distantPast
    private var started = false

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.object(forKey: "globalSearch.on") as? Bool ?? true
        if let code = defaults.object(forKey: "globalSearch.keyCode") as? Int,
           let mods = defaults.object(forKey: "globalSearch.modifiers") as? Int {
            hotKey = HotKey(keyCode: UInt32(code), modifiers: UInt32(mods))
        } else {
            hotKey = .standard
        }
    }

    func start() {
        guard !started else { return }
        started = true
        installHandler()
        register()
        // The floating box goes away when the palette closes (Esc, Return, or a click elsewhere).
        CommandPalette.shared.$isShowing
            .sink { showing in
                guard !showing else { return }
                MainActor.assumeIsolated { GlobalSearch.shared.paletteClosed() }
            }
            .store(in: &watchers)
        // A command from the floating box that shows a screen brings the main window forward.
        Router.shared.$pane
            .dropFirst()
            .sink { _ in
                MainActor.assumeIsolated { GlobalSearch.shared.paneChanged() }
            }
            .store(in: &watchers)
    }

    func setHotKey(_ key: HotKey) {
        hotKey = key
        UserDefaults.standard.set(Int(key.keyCode), forKey: "globalSearch.keyCode")
        UserDefaults.standard.set(Int(key.modifiers), forKey: "globalSearch.modifiers")
        register()
    }

    // MARK: Hot key

    private func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ -> OSStatus in
            // Which of Life Dashboard's shortcuts was pressed: 1 is the search box.
            var hotKeyID = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id: UInt32 = read == noErr ? hotKeyID.id : 1
            Task { @MainActor in GlobalSearch.shared.pressed(id: id) }
            return noErr
        }, 1, &spec, nil, &handlerRef)
        if status != noErr {
            problem = "Couldn't listen for the shortcut (error \(status))."
        }
    }

    private func register() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        guard started, isOn, !isRecording else {
            if !isOn { problem = nil }
            return
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4C44_5348), id: 1) // "LDSH"
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, id, GetEventDispatcherTarget(), 0, &ref)
        if status == noErr, let ref {
            hotKeyRef = ref
            problem = nil
        } else {
            problem = "\(hotKey.display) is already used by macOS or another app. Pick another shortcut."
        }
    }

    // MARK: Opening

    /// Adds another system-wide shortcut. False if macOS or another app already has it.
    func addExtraHotKey(id: UInt32, key: HotKey, run: @escaping @MainActor () -> Void) -> Bool {
        installHandler()
        if let old = extraHotKeys[id] {
            UnregisterEventHotKey(old.ref)
            extraHotKeys[id] = nil
        }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C44_5348), id: id)
        let status = RegisterEventHotKey(key.keyCode, key.modifiers, hotKeyID, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        extraHotKeys[id] = (ref: ref, run: run)
        return true
    }

    /// Lets go of the window shortcuts (ids 100 and up). Life Dashboard's own fixed shortcuts below
    /// 100, like Tap In's Leave keys (id 2), stay; they're let go one at a time with removeExtraHotKey.
    func removeExtraHotKeys() {
        for (id, entry) in extraHotKeys where id >= 100 {
            UnregisterEventHotKey(entry.ref)
            extraHotKeys[id] = nil
        }
    }

    /// Lets go of one extra shortcut, if it's registered.
    func removeExtraHotKey(id: UInt32) {
        guard let entry = extraHotKeys[id] else { return }
        UnregisterEventHotKey(entry.ref)
        extraHotKeys[id] = nil
    }

    private func pressed(id: UInt32) {
        if id == 1 {
            pressed()
            return
        }
        // Nothing moves or runs while Tap In's Away lock is up.
        guard TapIn.shared.state != .away, let entry = extraHotKeys[id] else { return }
        entry.run()
    }

    func pressed() {
        guard isOn else { return }
        // Tap In's Away lock stays in charge: nothing opens over it.
        guard TapIn.shared.state != .away else {
            NSSound.beep()
            return
        }
        let palette = CommandPalette.shared
        if palette.isShowing {
            palette.close()
            return
        }
        if NSApp.isActive, let key = NSApp.keyWindow, isMainWindow(key) {
            // Already in Life Dashboard: the same as ⌘K.
            palette.toggle()
        } else {
            showFloating()
        }
    }

    /// Opens the floating box (the one this shortcut shows over other apps and the welcome screen),
    /// for Settings, Search, "Try it on the welcome" (Services/Launcher/KeysCardsWelcomeTryIt.swift).
    /// Never while Away, and only if the box isn't already open.
    func openFloating() {
        guard TapIn.shared.state != .away, !CommandPalette.shared.isShowing else { return }
        showFloating()
    }

    private func isMainWindow(_ window: NSWindow) -> Bool {
        window.canBecomeMain && !(window is NSPanel) && !(window is KeyableWindow)
    }

    private func showFloating() {
        let palette = CommandPalette.shared
        palette.isFloating = true
        palette.isShowing = true
        AppIndex.shared.refreshIfStale()

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(rootView: FloatingPalette())
        place(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> SearchPanel {
        let made = SearchPanel(contentRect: NSRect(x: 0, y: 0, width: FloatingPalette.width, height: FloatingPalette.height),
                               styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                               backing: .buffered, defer: false)
        made.isFloatingPanel = true
        made.level = .modalPanel
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        made.backgroundColor = .clear
        made.isOpaque = false
        made.hasShadow = false
        made.hidesOnDeactivate = false
        made.isReleasedWhenClosed = false
        // Clicking anywhere else closes it, like Spotlight.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: made, queue: .main) { _ in
            MainActor.assumeIsolated {
                let palette = CommandPalette.shared
                if palette.isFloating && palette.isShowing { palette.close() }
            }
        }
        return made
    }

    /// Centred on the screen the pointer is on, a little above the middle.
    private func place(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = NSSize(width: FloatingPalette.width, height: FloatingPalette.height)
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.maxY - size.height - visible.height * 0.12)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func paletteClosed() {
        let palette = CommandPalette.shared
        guard palette.isFloating else { return }
        palette.isFloating = false
        floatingClosedAt = Date()
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func paneChanged() {
        let fromFloating = panel?.isVisible == true || Date().timeIntervalSince(floatingClosedAt) < 1.5
        guard fromFloating, TapIn.shared.state != .away else { return }
        floatingClosedAt = .distantPast
        TapIn.openMainWindow()
    }
}

/// A borderless panel that can take typing without making Life Dashboard the active app.
final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The ⌘K box on its own, for the floating panel.
private struct FloatingPalette: View {
    static let width: CGFloat = 720
    static let height: CGFloat = 540

    var body: some View {
        CommandPaletteView()
            .sharedObjects()
            .padding(.top, 16)
            .frame(width: FloatingPalette.width, height: FloatingPalette.height, alignment: .top)
    }
}

// MARK: - Settings

/// Settings, General: switch it on or off and record a new shortcut.
struct GlobalSearchSettings: View {
    @ObservedObject private var search = GlobalSearch.shared

    var body: some View {
        Toggle("Open search and commands from any app", isOn: $search.isOn)
        LabeledContent("Keyboard shortcut") {
            HStack(spacing: 8) {
                ShortcutRecorder()
                if search.hotKey != .standard && !search.isRecording {
                    Button("Reset") { search.setHotKey(.standard) }
                        .help("Back to \(HotKey.standard.display)")
                }
            }
        }
        .disabled(!search.isOn)
        if let problem = search.problem, search.isOn {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warn)
        } else {
            Text(search.isRecording
                 ? "Press the keys you want, with ⌘, ⌥ or ⌃ (or an F-key on its own). Esc to cancel."
                 : "Press \(search.hotKey.display) in any app to find and run anything in Life Dashboard, or ask Joey (Tab), without switching to it. ⌘K still works inside Life Dashboard. It doesn't open while Tap In is Away.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Click, then press the new shortcut.
private struct ShortcutRecorder: View {
    @ObservedObject private var search = GlobalSearch.shared
    @State private var monitor: Any? = nil

    var body: some View {
        Button {
            if search.isRecording { stop() } else { start() }
        } label: {
            Text(search.isRecording ? "Press keys…" : search.hotKey.display)
                .font(.body.weight(.medium))
                .frame(minWidth: 110)
        }
        .buttonStyle(.bordered)
        .tint(search.isRecording ? Theme.accent : nil)
        .help(search.isRecording ? "Press the new shortcut, or Esc to cancel" : "Click to change the shortcut")
        .onDisappear { stop() }
    }

    private func start() {
        search.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isEscape = Int(event.keyCode) == kVK_Escape
            let pressed = HotKey(event: event)
            MainActor.assumeIsolated {
                if isEscape {
                    stop()
                } else if let key = pressed {
                    GlobalSearch.shared.setHotKey(key)
                    stop()
                } else {
                    NSSound.beep()
                }
            }
            // The keys are for the recorder, not for whatever has focus.
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if search.isRecording { search.isRecording = false }
    }
}
