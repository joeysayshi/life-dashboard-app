import SwiftUI
import AppKit
import Combine

// MARK: - Focus quiets the Mac

/// Focus quiet: while a focus block runs, the Mac gets quieter by itself. The Studio Display dims
/// to a level you pick (it only ever goes dimmer, never brighter) and, if you've made the two
/// shortcuts for it, Do Not Disturb comes on through Shortcuts (macOS doesn't let other apps switch
/// Focus directly). When the block ends, is finished early or thrown away, everything goes back:
/// the display eases back to where it was (or to where Brightness by time of day wants it now) and
/// the "off" shortcut runs. If you changed the brightness yourself during the block, it's left alone.
/// If Life Dashboard restarts mid-block (an update), it puts things back the next time it opens.
/// Off by default. Mac-only settings in UserDefaults (focusQuiet.*); nothing goes online.
@MainActor
final class FocusQuiet: ObservableObject {
    static let shared = FocusQuiet()

    private enum K {
        static let on = "focusQuiet.on"
        static let dim = "focusQuiet.dim"
        static let level = "focusQuiet.level"
        static let dnd = "focusQuiet.dnd"
        static let onShortcut = "focusQuiet.onShortcut"
        static let offShortcut = "focusQuiet.offShortcut"
        static let whilePaused = "focusQuiet.whilePaused"
        static let last = "focusQuiet.last"
        // What to put back, kept in case the app restarts mid-block.
        static let savedLevel = "focusQuiet.savedLevel"
        static let dimmedTo = "focusQuiet.dimmedTo"
        static let dndActive = "focusQuiet.dndActive"
    }

    /// The names the panel suggests for the two shortcuts.
    static let suggestedOn = "Focus Quiet On"
    static let suggestedOff = "Focus Quiet Off"
    static let levelChoices = [0.2, 0.3, 0.4, 0.5, 0.6]

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: K.on)
            if !isOn {
                if isQuiet { end(saying: "Switched off, so the Mac was put back") } else { note("Switched off.") }
            } else {
                note("Switched on. It starts with your next focus block.")
                evaluate()
            }
        }
    }
    /// Dim the display during a block.
    @Published var dim: Bool { didSet { defaults.set(dim, forKey: K.dim) } }
    /// How dim, 0.1 to 0.8.
    @Published var level: Double { didSet { defaults.set(level, forKey: K.level) } }
    /// Run the Do Not Disturb shortcuts.
    @Published var dnd: Bool { didSet { defaults.set(dnd, forKey: K.dnd) } }
    @Published var onShortcut: String { didSet { defaults.set(onShortcut, forKey: K.onShortcut) } }
    @Published var offShortcut: String { didSet { defaults.set(offShortcut, forKey: K.offShortcut) } }
    /// Stay quiet while the block is paused (otherwise pausing puts things back until you resume).
    @Published var whilePaused: Bool { didSet { defaults.set(whilePaused, forKey: K.whilePaused); evaluate() } }

    /// True while a block has the Mac quiet.
    @Published private(set) var isQuiet = false
    /// The level the display was dimmed to this block (nil when it wasn't dimmed).
    @Published private(set) var dimmedTo: Double?
    /// True while the "on" shortcut ran this block.
    @Published private(set) var dndActive = false
    /// True during a 10-second try from the panel.
    @Published private(set) var trying = false
    /// What happened last time, for the panel's footer.
    @Published private(set) var last: String?

    /// While true, Brightness by time of day leaves the display alone (dimmed, or easing back).
    var holdsDisplay: Bool { dimmedTo != nil || easing != nil }

    private let defaults = UserDefaults.standard
    private var savedLevel: Double?
    private var watching: Set<AnyCancellable> = []
    private var easing: Task<Void, Never>?
    private var tryTask: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.dim: true, K.level: 0.4, K.dnd: false,
            K.onShortcut: Self.suggestedOn, K.offShortcut: Self.suggestedOff, K.whilePaused: true,
        ])
        isOn = d.bool(forKey: K.on)
        dim = d.bool(forKey: K.dim)
        level = max(0.1, min(0.8, d.double(forKey: K.level)))
        dnd = d.bool(forKey: K.dnd)
        onShortcut = d.string(forKey: K.onShortcut) ?? Self.suggestedOn
        offShortcut = d.string(forKey: K.offShortcut) ?? Self.suggestedOff
        whilePaused = d.bool(forKey: K.whilePaused)
        last = d.string(forKey: K.last)

        // Follows the focus timer (only read).
        let timer = FocusTimer.shared
        Publishers.CombineLatest(timer.$phase, timer.$status)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .sink { _ in
                Task { @MainActor in FocusQuiet.shared.evaluate() }
            }
            .store(in: &watching)

        // Left quiet by a restart (a self-update mid-block)? Put things back once the app has settled.
        if d.object(forKey: K.dimmedTo) != nil || d.bool(forKey: K.dndActive) {
            let saved = d.object(forKey: K.savedLevel) as? Double
            let dimmed = d.object(forKey: K.dimmedTo) as? Double
            let dndWasOn = d.bool(forKey: K.dndActive)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                FocusQuiet.shared.recover(saved: saved, dimmed: dimmed, dndWasOn: dndWasOn)
            }
        }
    }

    // MARK: Deciding

    /// Whether the timer wants the Mac quiet right now.
    private var wanted: Bool {
        let timer = FocusTimer.shared
        guard timer.phase == .focus else { return false }
        switch timer.status {
        case .running: return true
        case .paused: return whilePaused
        case .idle: return false
        }
    }

    func evaluate() {
        if trying { return }
        let want = isOn && wanted
        if want && !isQuiet {
            begin()
        } else if !want && isQuiet {
            end(saying: FocusTimer.shared.status == .paused ? "Paused, so the Mac was put back" : "Focus block over, so the Mac was put back")
        }
    }

    // MARK: Quiet and back

    private func begin() {
        isQuiet = true
        var parts: [String] = []
        let display = DisplayBrightness.shared
        if dim, display.available {
            display.reread()
            let now = display.level
            if now > level + 0.01 {
                savedLevel = now
                dimmedTo = level
                defaults.set(now, forKey: K.savedLevel)
                defaults.set(level, forKey: K.dimmedTo)
                ease(to: level) { }
                parts.append("display \(Self.percent(now)) → \(Self.percent(level))")
            } else {
                parts.append("display already at \(Self.percent(now)), left as it was")
            }
        }
        if dnd, !onShortcut.trimmingCharacters(in: .whitespaces).isEmpty {
            dndActive = true
            defaults.set(true, forKey: K.dndActive)
            parts.append("Do Not Disturb on")
            runShortcut(onShortcut)
        }
        note("Quiet from \(Self.time(Date()))" + (parts.isEmpty ? "." : ": " + parts.joined(separator: ", ") + "."))
    }

    private func end(saying reason: String) {
        isQuiet = false
        var parts: [String] = []
        if let dimmed = dimmedTo {
            let display = DisplayBrightness.shared
            display.reread()
            if display.available, abs(display.level - dimmed) <= 0.04 {
                let back = backLevel()
                parts.append("display back to \(Self.percent(back))")
                dimmedTo = nil
                ease(to: back) {
                    BrightnessSchedule.shared.forgetLastLevel()
                }
            } else {
                // Changed by hand during the block: leave it, and let the schedule see it as a hand change.
                dimmedTo = nil
                parts.append("display left where you put it")
            }
        }
        if dndActive {
            dndActive = false
            parts.append("Do Not Disturb off")
            if !offShortcut.trimmingCharacters(in: .whitespaces).isEmpty { runShortcut(offShortcut) }
        }
        clearSaved()
        note("\(reason) at \(Self.time(Date()))" + (parts.isEmpty ? "." : ": " + parts.joined(separator: ", ") + "."))
    }

    /// Where the display goes back to: where Brightness by time of day wants it now (when it's on and
    /// not resting or held), otherwise the level from before the block.
    private func backLevel() -> Double {
        let schedule = BrightnessSchedule.shared
        if schedule.isOn, schedule.pausedUntil == nil { return schedule.level() }
        return savedLevel ?? 0.6
    }

    private func recover(saved: Double?, dimmed: Double?, dndWasOn: Bool) {
        // A block can't still be running after a restart (the timer starts idle), so put everything back.
        guard !isQuiet else { return }
        var parts: [String] = []
        if let dimmed, let saved {
            let display = DisplayBrightness.shared
            display.reread()
            if display.available, abs(display.level - dimmed) <= 0.04 {
                savedLevel = saved
                let back = backLevel()
                parts.append("display back to \(Self.percent(back))")
                ease(to: back) { BrightnessSchedule.shared.forgetLastLevel() }
            }
        }
        if dndWasOn, !offShortcut.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append("Do Not Disturb off")
            runShortcut(offShortcut)
        }
        clearSaved()
        if !parts.isEmpty {
            note("Life Dashboard restarted during a focus block, so the Mac was put back at \(Self.time(Date())): " + parts.joined(separator: ", ") + ".")
        }
    }

    private func clearSaved() {
        savedLevel = nil
        defaults.removeObject(forKey: K.savedLevel)
        defaults.removeObject(forKey: K.dimmedTo)
        defaults.removeObject(forKey: K.dndActive)
    }

    /// "Try it": quiet for 10 seconds, then back (not while a focus block is running).
    func tryIt() {
        guard !isQuiet, !trying else { return }
        trying = true
        begin()
        tryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            let quiet = FocusQuiet.shared
            quiet.trying = false
            if quiet.isQuiet { quiet.end(saying: "Tried for 10 seconds, then put back") }
            quiet.evaluate()
        }
    }

    // MARK: Pieces

    /// A quick, smooth change (about a second and a half), so the screen never jumps.
    private func ease(to target: Double, then done: @escaping @MainActor () -> Void) {
        easing?.cancel()
        let display = DisplayBrightness.shared
        guard display.available else { done(); return }
        display.reread()
        let start = display.level
        easing = Task { @MainActor in
            let steps = 20
            for i in 1...steps {
                if Task.isCancelled { return }
                let t = Double(i) / Double(steps)
                display.set(start + (target - start) * t * t * (3 - 2 * t))
                try? await Task.sleep(for: .milliseconds(70))
            }
            FocusQuiet.shared.easing = nil
            done()
        }
    }

    private func runShortcut(_ name: String) {
        Task { @MainActor in
            let result = await Shell.run("/usr/bin/shortcuts", ["run", name], timeout: 60)
            if !result.ok {
                FocusQuiet.shared.note("The shortcut \"\(name)\" didn't run. Check it's in Shortcuts with exactly that name. \(result.error.prefix(140))")
            }
        }
    }

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// The line at the top of the panel.
    var headline: String {
        if !isOn { return "Off: focus blocks leave the Mac as it is" }
        if trying { return "Trying it for 10 seconds" }
        if isQuiet {
            var parts: [String] = []
            if let dimmedTo { parts.append("display at \(Self.percent(dimmedTo))") }
            if dndActive { parts.append("Do Not Disturb on") }
            return parts.isEmpty ? "Focus block running: nothing to quiet" : "Quiet now: " + parts.joined(separator: ", ")
        }
        var parts: [String] = []
        if dim { parts.append("dims the display to \(Self.percent(level))") }
        if dnd { parts.append("turns on Do Not Disturb") }
        return parts.isEmpty ? "On, but nothing is chosen below" : "Your next focus block " + parts.joined(separator: " and ")
    }
}

// MARK: - Focus screen

/// "Focus quiets the Mac" on the Focus screen, under the timer: the switch and the options.
struct FocusQuietPanel: View {
    @ObservedObject private var quiet = FocusQuiet.shared
    @ObservedObject private var shortcuts = ShortcutsService.shared
    @ObservedObject private var display = DisplayBrightness.shared

    var body: some View {
        Panel("Quiet the Mac while focusing") {
            Toggle("Quiet the Mac while focusing", isOn: $quiet.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Dim the display and turn on Do Not Disturb while a focus block runs")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: quiet.isQuiet ? "moon.fill" : "moon")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(quiet.isQuiet ? Theme.good : Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(quiet.headline)
                            .font(.body.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Everything goes back when the block ends.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        quiet.tryIt()
                    } label: {
                        Label("Try it", systemImage: "play.circle")
                    }
                    .disabled(!quiet.isOn || quiet.isQuiet || quiet.trying)
                    .help("Quiet the Mac for 10 seconds, then put it back")
                }

                VStack(alignment: .leading, spacing: 12) {
                    dimSection
                    Divider()
                    dndSection
                    Divider()
                    Toggle("Stay quiet while the block is paused", isOn: $quiet.whilePaused)
                        .help("Off: pausing puts the Mac back until you resume")
                }
                .disabled(!quiet.isOn)
                .opacity(quiet.isOn ? 1 : 0.55)

                Text(quiet.last ?? "If you change the brightness yourself during a block, it's left where you put it. Settings stay on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { shortcuts.refreshIfNeeded() }
    }

    private var dimSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Dim the display", isOn: $quiet.dim)
            if display.available {
                HStack(spacing: 10) {
                    Image(systemName: "sun.min")
                        .foregroundStyle(.secondary)
                    Slider(value: $quiet.level, in: 0.1...0.8, step: 0.05)
                    Image(systemName: "sun.max")
                        .foregroundStyle(.secondary)
                    Text(FocusQuiet.percent(quiet.level))
                        .font(.callout.monospacedDigit())
                        .frame(width: 42, alignment: .trailing)
                }
                .disabled(!quiet.dim)
                Text("Only ever dimmer: if the display is already at or below this, it's left alone." +
                     (BrightnessSchedule.shared.isOn ? " Brightness by time of day waits during the block and carries on after." : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This display's brightness can't be set directly, so dimming is skipped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var dndSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Turn on Do Not Disturb (through Shortcuts)", isOn: $quiet.dnd)
            if quiet.dnd {
                HStack(spacing: 12) {
                    shortcutPicker("Turn on with", selection: $quiet.onShortcut)
                    shortcutPicker("Turn off with", selection: $quiet.offShortcut)
                }
                let missing = [quiet.onShortcut, quiet.offShortcut].filter { !$0.isEmpty && !shortcuts.names.isEmpty && !shortcuts.names.contains($0) }
                if !missing.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Not in Shortcuts yet: " + missing.map { "\"\($0)\"" }.joined(separator: " and "), systemImage: "exclamationmark.triangle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.ember)
                        Text("macOS doesn't let other apps switch Focus, so make two shortcuts in the Shortcuts app: \"\(FocusQuiet.suggestedOn)\" with the action Set Focus, Do Not Disturb, On; and \"\(FocusQuiet.suggestedOff)\" with Set Focus, Do Not Disturb, Off. Or pick shortcuts you already have above.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button {
                                if let url = URL(string: "shortcuts://create-shortcut") { NSWorkspace.shared.open(url) }
                            } label: {
                                Label("Open Shortcuts", systemImage: "square.stack.3d.up")
                            }
                            Button {
                                Task { await shortcuts.refresh() }
                            } label: {
                                Label("Check again", systemImage: "arrow.clockwise")
                            }
                            .disabled(shortcuts.isLoading)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.ember.opacity(0.1)))
                } else if let problem = shortcuts.problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func shortcutPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            let names = shortcuts.names.contains(selection.wrappedValue) || selection.wrappedValue.isEmpty
                ? shortcuts.names : [selection.wrappedValue] + shortcuts.names
            ForEach(names, id: \.self) { name in
                Text(name).tag(name)
            }
        }
        .frame(maxWidth: 260)
    }
}
