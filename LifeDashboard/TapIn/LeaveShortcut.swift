import SwiftUI
import AppKit
import Carbon.HIToolbox

/// Leave with a keyboard shortcut: press ⌃⌥L (or the keys you pick) in any app and Tap In goes
/// Away, exactly like tapping the tag on your way out. It can count down first (the menu bar's
/// "Locking in 4:59" strip, where Cancel stops it), and pressing the keys again during a
/// countdown locks straight away. It can only ever lock the Mac; coming back in still needs the
/// tag, your password or the other usual ways. Uses macOS's system-wide hot keys (through
/// GlobalSearch), so it needs no permission, and it does nothing while Tap In is Away or off.
@MainActor
final class LeaveShortcut: ObservableObject {
    static let shared = LeaveShortcut()

    /// The id this shortcut uses among Life Dashboard's system-wide shortcuts (1 is the search box,
    /// 100 and up are the window ones).
    private static let hotKeyID: UInt32 = 2
    /// Control-Option-L: out of the way of the window shortcuts (⌃⌥ arrows and letters) and ⌥Space.
    static let standard = HotKey(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey))
    /// How long a first press waits for the second when "Press twice" is on.
    private static let twiceWindow: TimeInterval = 2

    private enum K {
        static let on = "leaveKey.on"
        static let keyCode = "leaveKey.keyCode"
        static let modifiers = "leaveKey.modifiers"
        static let delay = "leaveKey.delay"
        static let twice = "leaveKey.twice"
    }

    @Published var isOn: Bool {
        didSet { defaults.set(isOn, forKey: K.on); register() }
    }
    /// Minutes to count down before locking; 0 locks straight away.
    @Published var delay: Int {
        didSet { defaults.set(delay, forKey: K.delay) }
    }
    /// Needs two presses close together, so a stray press never locks the Mac.
    @Published var twice: Bool {
        didSet { defaults.set(twice, forKey: K.twice) }
    }
    @Published private(set) var hotKey: HotKey
    /// Set when macOS or another app already has the keys.
    @Published private(set) var problem: String? = nil
    /// What happened the last time the keys were pressed, for the panel's footer.
    @Published private(set) var lastResult: String? = nil
    /// While the panel is listening for new keys, the old ones are let go so they can be recorded.
    @Published var isRecording = false {
        didSet { register() }
    }

    private let defaults = UserDefaults.standard
    private var firstPressAt: Date? = nil

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.object(forKey: K.on) as? Bool ?? true
        delay = defaults.object(forKey: K.delay) as? Int ?? 0
        twice = defaults.bool(forKey: K.twice)
        if let code = defaults.object(forKey: K.keyCode) as? Int,
           let mods = defaults.object(forKey: K.modifiers) as? Int {
            hotKey = HotKey(keyCode: UInt32(code), modifiers: UInt32(mods))
        } else {
            hotKey = Self.standard
        }
        register()
    }

    func setHotKey(_ key: HotKey) {
        hotKey = key
        defaults.set(Int(key.keyCode), forKey: K.keyCode)
        defaults.set(Int(key.modifiers), forKey: K.modifiers)
        register()
    }

    /// Takes the keys from macOS (or lets them go when switched off or recording).
    private func register() {
        GlobalSearch.shared.removeExtraHotKey(id: Self.hotKeyID)
        guard isOn, !isRecording else {
            if !isOn { problem = nil }
            return
        }
        if hotKey == GlobalSearch.shared.hotKey && GlobalSearch.shared.isOn {
            problem = "\(hotKey.display) already opens the search box. Pick another shortcut."
            return
        }
        let ok = GlobalSearch.shared.addExtraHotKey(id: Self.hotKeyID, key: hotKey) {
            LeaveShortcut.shared.pressed()
        }
        problem = ok ? nil : "\(hotKey.display) is already used by macOS or another app. Pick another shortcut."
    }

    /// The keys were pressed in some app. (GlobalSearch already ignores them while Away.)
    func pressed() {
        let tapIn = TapIn.shared
        guard isOn, tapIn.isOn, tapIn.state == .home else {
            NSSound.beep()
            if !tapIn.isOn { LauncherHUD.show("Tap In is off", symbol: "lock.slash") }
            return
        }
        let bar = TapInMenuBar.shared
        // Already counting down: a second press means "lock now".
        if bar.leaveAt != nil {
            firstPressAt = nil
            lastResult = "Locked early with \(hotKey.display) at \(Self.now())."
            bar.leaveNow()
            return
        }
        if twice {
            if let first = firstPressAt, Date().timeIntervalSince(first) <= Self.twiceWindow {
                firstPressAt = nil
            } else {
                firstPressAt = Date()
                LauncherHUD.show("Press \(hotKey.display) again to leave", symbol: "lock")
                return
            }
        }
        if delay == 0 {
            lastResult = "Left with \(hotKey.display) at \(Self.now())."
            bar.leaveNow()
        } else {
            bar.leave(inMinutes: delay)
            lastResult = "Started a \(delay) min countdown with \(hotKey.display) at \(Self.now())."
            NSSound(named: "Pop")?.play()
            LauncherHUD.show("Locking in \(delay) min · \(hotKey.display) again locks now", symbol: "timer")
        }
    }

    private static func now() -> String {
        Date().formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - The Tap In screen's panel

/// "Leave with a keyboard shortcut" on the Tap In screen: the switch, the keys, a countdown and
/// "Press twice".
struct LeaveShortcutPanel: View {
    @ObservedObject private var shortcut = LeaveShortcut.shared
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        Panel("Leave with a keyboard shortcut") {
            Toggle("Leave with a keyboard shortcut", isOn: $shortcut.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Press the keys in any app to lock the Mac, like tapping the tag")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortcut.isOn ? "Press \(shortcut.hotKey.display) to leave" : "Off: leave with the tag or the menu bar")
                            .font(.body.weight(.semibold))
                        Text("Works in any app, no tag needed: the lock goes up, the display sleeps and the camera watches the desk, just like tapping the tag on your way out.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Keys")
                        LeaveShortcutRecorder()
                        if shortcut.hotKey != LeaveShortcut.standard && !shortcut.isRecording {
                            Button("Reset") { shortcut.setHotKey(LeaveShortcut.standard) }
                                .help("Back to \(LeaveShortcut.standard.display)")
                        }
                    }
                    Picker("When pressed", selection: $shortcut.delay) {
                        Text("Lock straight away").tag(0)
                        Text("Count down 1 min").tag(1)
                        Text("Count down 2 min").tag(2)
                        Text("Count down 5 min").tag(5)
                    }
                    .fixedSize()
                    Toggle("Press twice to leave, so a stray press never locks the Mac", isOn: $shortcut.twice)
                }
                .disabled(!shortcut.isOn)
                .opacity(shortcut.isOn ? 1 : 0.55)
                if let problem = shortcut.problem, shortcut.isOn {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                }
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: String {
        if shortcut.isRecording {
            return "Press the keys you want, with ⌘, ⌥ or ⌃ (or an F-key on its own). Esc to cancel."
        }
        if let last = shortcut.lastResult { return last }
        if !tapIn.isOn { return "Tap In is off, so the keys won't lock anything." }
        if shortcut.delay > 0 {
            return "During the countdown, cancel from the menu bar or press the keys again to lock now. It only ever locks; settings stay on this Mac."
        }
        return "It only ever locks; coming back in still needs the tag, your password or the other usual ways. Settings stay on this Mac."
    }
}

/// Click, then press the new keys (the same rules as the search box's shortcut).
private struct LeaveShortcutRecorder: View {
    @ObservedObject private var shortcut = LeaveShortcut.shared
    @State private var monitor: Any? = nil

    var body: some View {
        Button {
            if shortcut.isRecording { stop() } else { start() }
        } label: {
            Text(shortcut.isRecording ? "Press keys…" : shortcut.hotKey.display)
                .font(.body.weight(.medium))
                .frame(minWidth: 110)
        }
        .buttonStyle(.bordered)
        .tint(shortcut.isRecording ? Theme.accent : nil)
        .help(shortcut.isRecording ? "Press the new keys, or Esc to cancel" : "Click to change the keys")
        .onDisappear { stop() }
    }

    private func start() {
        shortcut.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isEscape = Int(event.keyCode) == kVK_Escape
            let pressed = HotKey(event: event)
            MainActor.assumeIsolated {
                if isEscape {
                    stop()
                } else if let key = pressed {
                    LeaveShortcut.shared.setHotKey(key)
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
        if shortcut.isRecording { shortcut.isRecording = false }
    }
}
