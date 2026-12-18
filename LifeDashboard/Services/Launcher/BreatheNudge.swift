import SwiftUI
import AppKit
import Combine

// MARK: - Afternoon breather (13 Dec)

/// Once a day, from a time you pick (3 pm at first), a small card in the top corner of the screen
/// asks for a breathing break if none has been finished yet today: "No breather yet today".
/// "Breathe" starts your usual break (pattern and length from Settings, Search, "Handy tools",
/// "More ways to breathe", Services/Launcher/BreatheMore.swift), "In an hour" asks once more an
/// hour later, and "Not today" (or Esc) puts it away until tomorrow. It tidies itself away after
/// three minutes if nobody answers, and that counts as answered.
/// It stays quiet:
/// - when a guided break has already been finished today (any way: ⌘K, menu bar, Today, Joey…),
/// - while Tap In has you away, and while a focus block is running (it waits until the block ends),
/// - when the Mac hasn't been used for two minutes (nobody at the desk),
/// - after 10 pm.
/// Switch: Settings, General, "Focus timer", "A nudge in the afternoon if I haven't had a breathing
/// break yet" (breatheNudge.on, off at first), with "From" (breatheNudge.minutes, 3 pm).
/// Everything stays on this Mac; Tap In is only read.
@MainActor
final class BreatheNudge {
    static let shared = BreatheNudge()
    nonisolated static let key = "breatheNudge.on"
    nonisolated static let minutesKey = "breatheNudge.minutes"
    private static let handledDayKey = "breatheNudge.handledDay"
    private static let laterDayKey = "breatheNudge.laterDay"
    private static let snoozeKey = "breatheNudge.snoozeUntil"

    /// The times offered in Settings, in minutes after midnight (noon to 6 pm).
    static let fromChoices = [12 * 60, 13 * 60, 14 * 60, 15 * 60, 16 * 60, 17 * 60, 18 * 60]

    private var timer: Timer?
    private var watching: AnyCancellable?

    private init() {
        UserDefaults.standard.register(defaults: [Self.key: false, Self.minutesKey: 15 * 60])
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in BreatheNudge.shared.check() }
        }
        // Coming home: a little after the welcome screen, in case the time passed while away.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .filter { $0 == .home }
            .sink { _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(90))
                    BreatheNudge.shared.check()
                }
            }
    }

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// When the nudge may start, in minutes after midnight.
    static var fromMinutes: Int {
        let m = UserDefaults.standard.integer(forKey: minutesKey)
        return m == 0 ? 15 * 60 : max(0, min(23 * 60, m))
    }

    private static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// "3 pm", "12 pm", "3:30 pm".
    static func timeText(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        let hour12 = h % 12 == 0 ? 12 : h % 12
        let half = h < 12 ? "am" : "pm"
        return m == 0 ? "\(hour12) \(half)" : String(format: "%d:%02d %@", hour12, m, half)
    }

    /// Whether "In an hour" is still on offer today (it's offered once).
    static var laterAllowed: Bool {
        UserDefaults.standard.string(forKey: laterDayKey) != dayString(Date())
    }

    /// Runs every minute.
    func check() {
        guard Self.isOn else { return }
        let d = UserDefaults.standard
        let now = Date()
        let today = Self.dayString(now)
        guard d.string(forKey: Self.handledDayKey) != today else { return }

        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard nowMinutes >= Self.fromMinutes, nowMinutes < max(22 * 60, Self.fromMinutes + 60) else { return }

        // "In an hour" was pressed: wait for that.
        let snooze = d.double(forKey: Self.snoozeKey)
        if snooze > 0, now.timeIntervalSince1970 < snooze { return }

        // Already had a breather today: nothing to ask, done for the day.
        if BreatheMore.doneToday > 0 {
            d.set(today, forKey: Self.handledDayKey)
            return
        }
        // Not while away, not in the middle of a focus block, and only when someone's at the Mac.
        guard TapIn.shared.state == .home else { return }
        let focus = FocusTimer.shared
        if focus.status == .running && focus.phase == .focus { return }
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        guard idle < 120 else { return }

        d.set(today, forKey: Self.handledDayKey)
        BreatheNudgePanel.show()
    }

    /// "Breathe" on the card.
    static func breathe() {
        BreatheNudgePanel.close()
        BreatheMore.startUsual()
    }

    /// "In an hour" on the card: asks once more an hour from now.
    static func later() {
        BreatheNudgePanel.close()
        let d = UserDefaults.standard
        d.set(dayString(Date()), forKey: laterDayKey)
        d.set(Date().addingTimeInterval(3600).timeIntervalSince1970, forKey: snoozeKey)
        d.removeObject(forKey: handledDayKey)
    }

    /// "Not today" on the card (or Esc).
    static func notToday() {
        BreatheNudgePanel.close()
        UserDefaults.standard.set(dayString(Date()), forKey: handledDayKey)
    }
}

/// The small floating card, the same shape as the one after a focus block.
@MainActor
enum BreatheNudgePanel {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(tryingIt: Bool = false) {
        close()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 120),
                        styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: BreatheNudgeView(tryingIt: tryingIt))
        p.contentView = hosting
        p.setContentSize(hosting.fittingSize)
        // Top right of the screen, out of the way, like a notification.
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let size = p.frame.size
            p.setFrameOrigin(NSPoint(x: f.maxX - size.width - 20, y: f.maxY - size.height - 20))
        } else {
            p.center()
        }
        p.orderFrontRegardless()
        panel = p
        // Puts itself away if nobody answers (counts as answered for today).
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled else { return }
            BreatheNudgePanel.close()
        }
    }

    static func close() {
        hideTask?.cancel()
        hideTask = nil
        panel?.close()
        panel = nil
    }
}

private struct BreatheNudgeView: View {
    /// Shown from Settings' "Try It": the buttons only close the card, nothing is remembered.
    let tryingIt: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wind")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 30)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text("No breather yet today")
                    .font(.headline)
                Text("A short pause to breathe before the rest of the afternoon?")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Breathe") { BreatheNudge.breathe() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    if tryingIt || BreatheNudge.laterAllowed {
                        Button("In an hour") {
                            if tryingIt { BreatheNudgePanel.close() } else { BreatheNudge.later() }
                        }
                    }
                    Button("Not today") {
                        if tryingIt { BreatheNudgePanel.close() } else { BreatheNudge.notToday() }
                    }
                    Spacer(minLength: 4)
                }
                .controlSize(.small)
                .padding(.top, 6)
                Text(patternText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(16)
        .frame(width: 330)
        .background(.regularMaterial)
        .onExitCommand {
            if tryingIt { BreatheNudgePanel.close() } else { BreatheNudge.notToday() }
        }
    }

    /// "Box · 1 min", the break that "Breathe" starts.
    private var patternText: String {
        guard BreatheMore.isOn else { return "Box · 1 min" }
        return "\(BreatheMore.usualPattern.name) · \(BreatheMore.usualMinutes) min"
    }
}

/// The switches, in Settings, General, "Focus timer", under "Breathe after focus".
struct BreatheNudgeSettings: View {
    @AppStorage(BreatheNudge.key) private var isOn = false
    @AppStorage(BreatheNudge.minutesKey) private var fromMinutes = 15 * 60

    var body: some View {
        Toggle("A nudge in the afternoon if I haven\u{2019}t had a breathing break yet", isOn: $isOn)
        if isOn {
            Picker("From", selection: $fromMinutes) {
                ForEach(BreatheNudge.fromChoices, id: \.self) { m in
                    Text(BreatheNudge.timeText(m)).tag(m)
                }
            }
            .padding(.leading, 20)
            .frame(maxWidth: 260)
            HStack {
                Text("Once a day, only when no guided break is done yet, never while away, mid-focus or after 10 pm.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Try It") { BreatheNudgePanel.show(tryingIt: true) }
                    .help("Show the card the way it appears in the afternoon")
            }
            .padding(.leading, 20)
        }
    }
}
