import SwiftUI
import AppKit

// MARK: - More ways to breathe (12 Dec)

/// Builds on the one-minute "Breathe" break in the ⌘K box (Services/Launcher/LauncherLog.swift):
/// - Three patterns: Box (in 4, hold 4, out 4, hold 4), Relax (4-7-8: in 4, hold 7, out 8)
///   and Calm (in 5, out 5).
/// - Longer breaks: "breathe 3" for three minutes, "breathe 478", "breathe calm 5", "breathe box 2".
/// - The usual pattern and length are picked in Settings, and the plain "Breathe" row uses them.
/// - An optional soft sound each time it's time to switch, so it can be done with eyes closed.
/// - The Breathe row says how many breaks were finished today (counted on this Mac only).
/// Switch: Settings, Search, "Handy tools", "More ways to breathe" (launcher.breathe.more, on).
/// With it off, "Breathe" is the original one-minute box break.
@MainActor
enum BreatheMore {
    static let key = "launcher.breathe.more"
    static let patternKey = "breathe.pattern"
    static let minutesKey = "breathe.minutes"
    static let soundKey = "breathe.sound"
    private static let doneDayKey = "breathe.doneDay"
    private static let doneCountKey = "breathe.doneCount"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var usualPattern: BreathePattern {
        BreathePattern(rawValue: UserDefaults.standard.string(forKey: patternKey) ?? "") ?? .box
    }
    static var usualMinutes: Int {
        let m = UserDefaults.standard.integer(forKey: minutesKey)
        return m == 0 ? 1 : min(10, max(1, m))
    }

    /// Breaks finished today on this Mac.
    static var doneToday: Int {
        UserDefaults.standard.string(forKey: doneDayKey) == dayString(Date())
            ? UserDefaults.standard.integer(forKey: doneCountKey) : 0
    }

    private static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    fileprivate static func recordFinished() {
        let today = dayString(Date())
        let count = doneToday + 1
        UserDefaults.standard.set(today, forKey: doneDayKey)
        UserDefaults.standard.set(count, forKey: doneCountKey)
    }

    /// What the plain "Breathe" row does.
    static func startUsual() {
        if isOn {
            BreatheGuidePanel.show(usualPattern, minutes: usualMinutes)
        } else {
            BreathePanel.show()
        }
    }

    /// The plain "Breathe" row's grey line.
    static var usualSubtitle: String {
        guard isOn else { return "A one-minute box-breathing break" }
        let m = usualMinutes
        var text = "\(m == 1 ? "A one-minute" : "A \(m)-minute") \(usualPattern.name.lowercased()) break"
        let done = doneToday
        if done > 0 { text += " · \(done) today" }
        return text
    }

    /// The other two patterns, as their own rows (they show when typing "breathe", "relax", "calm"…).
    static func commands() -> [PaletteCommand] {
        guard isOn, LauncherLog.isOn else { return [] }
        let minutes = usualMinutes
        return BreathePattern.allCases.filter { $0 != usualPattern }.map { pattern in
            PaletteCommand(id: "breathe.\(pattern.rawValue)", title: "Breathe: \(pattern.name)",
                           subtitle: "\(pattern.detail) · \(minutes) min",
                           symbol: pattern.symbol, group: "Calm",
                           keywords: "breathe breathing calm relax meditation stress pause \(pattern.keywords)",
                           accessory: "Calm", verb: "Start") {
                BreatheGuidePanel.show(pattern, minutes: minutes)
            }
        }
    }

    /// "breathe 3", "breathe 478", "breathe calm 5", "breathe box 2".
    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard isOn, LauncherLog.isOn else { return [] }
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard let first = words.first, ["breathe", "breath", "breathing"].contains(first), words.count >= 2 else { return [] }
        var pattern: BreathePattern?
        var minutes: Int?
        for word in words.dropFirst() {
            let trimmed = word.replacingOccurrences(of: "min", with: "").replacingOccurrences(of: "m", with: "")
            if let found = BreathePattern.allCases.first(where: { $0.matches(word) }) {
                pattern = found
            } else if let n = Int(trimmed), (1...10).contains(n) {
                minutes = n
            } else if word == "minutes" || word == "minute" || word == "for" {
                continue
            } else {
                return []
            }
        }
        guard pattern != nil || minutes != nil else { return [] }
        let p = pattern ?? usualPattern
        let m = minutes ?? usualMinutes
        return [PaletteCommand(id: "breathe.now", title: "Breathe: \(p.name) for \(m) Minute\(m == 1 ? "" : "s")",
                               subtitle: p.detail, symbol: p.symbol, group: "Calm",
                               accessory: "Calm", verb: "Start", remember: false) {
            BreatheGuidePanel.show(p, minutes: m)
        }]
    }
}

/// One way of breathing: a few steps that repeat.
enum BreathePattern: String, CaseIterable, Identifiable {
    case box, relax, calm

    var id: String { rawValue }

    var name: String {
        switch self {
        case .box: return "Box"
        case .relax: return "Relax (4-7-8)"
        case .calm: return "Calm"
        }
    }

    var detail: String {
        switch self {
        case .box: return "In 4, hold 4, out 4, hold 4"
        case .relax: return "In 4, hold 7, out 8 · good before sleep"
        case .calm: return "In 5, out 5 · slow and even"
        }
    }

    var symbol: String {
        switch self {
        case .box: return "square"
        case .relax: return "moon.zzz"
        case .calm: return "wind"
        }
    }

    var keywords: String {
        switch self {
        case .box: return "box square"
        case .relax: return "478 4-7-8 relax sleep"
        case .calm: return "calm coherent even slow"
        }
    }

    func matches(_ word: String) -> Bool {
        switch self {
        case .box: return word == "box" || word == "square"
        case .relax: return ["478", "4-7-8", "relax", "sleep"].contains(word)
        case .calm: return ["calm", "even", "coherent", "55", "5-5"].contains(word)
        }
    }

    /// Each step: the words shown, how long it lasts, and the circle's size at its start and end.
    var steps: [BreatheStep] {
        let small = 0.45, big = 1.0
        switch self {
        case .box:
            return [BreatheStep(words: "Breathe in", seconds: 4, from: small, to: big),
                    BreatheStep(words: "Hold", seconds: 4, from: big, to: big),
                    BreatheStep(words: "Breathe out", seconds: 4, from: big, to: small),
                    BreatheStep(words: "Hold", seconds: 4, from: small, to: small)]
        case .relax:
            return [BreatheStep(words: "Breathe in", seconds: 4, from: small, to: big),
                    BreatheStep(words: "Hold", seconds: 7, from: big, to: big),
                    BreatheStep(words: "Breathe out slowly", seconds: 8, from: big, to: small)]
        case .calm:
            return [BreatheStep(words: "Breathe in", seconds: 5, from: small, to: big),
                    BreatheStep(words: "Breathe out", seconds: 5, from: big, to: small)]
        }
    }

    var cycleSeconds: Double { steps.reduce(0) { $0 + $1.seconds } }
}

struct BreatheStep {
    let words: String
    let seconds: Double
    let from: Double
    let to: Double
}

/// A small floating window that guides a break of any pattern and length.
@MainActor
enum BreatheGuidePanel {
    private static var panel: NSPanel?

    static func show(_ pattern: BreathePattern, minutes: Int) {
        close()
        BreathePanel.close()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 360),
                        styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.contentView = NSHostingView(rootView: BreatheGuideView(pattern: pattern, minutes: minutes) { BreatheGuidePanel.close() })
        p.center()
        p.orderFrontRegardless()
        p.makeKey()
        panel = p
    }

    static func close() {
        panel?.close()
        panel = nil
    }
}

private struct BreatheGuideView: View {
    let pattern: BreathePattern
    let minutes: Int
    var done: () -> Void
    @State private var started = Date()
    @State private var recorded = false
    /// The habit a finished break just ticked, if any (Services/Launcher/BreatheHabit.swift).
    @State private var tickedHabit: String?
    @AppStorage(BreatheMore.soundKey) private var sound = false

    /// Whole cycles only, so a break never stops halfway through a breath.
    private var total: Double {
        let cycle = pattern.cycleSeconds
        return (Double(minutes * 60) / cycle).rounded(.up) * cycle
    }

    var body: some View {
        TimelineView(.animation) { context in
            let t = min(context.date.timeIntervalSince(started), total)
            let finished = t >= total
            let placed = place(t)
            let within = placed.1
            let step = pattern.steps[placed.0]
            let eased = 0.5 - 0.5 * cos(Double.pi * within / step.seconds)
            let scale = finished ? 0.45 : step.from + (step.to - step.from) * eased
            let left = Int((total - t).rounded(.up))
            VStack(spacing: 14) {
                Text(pattern.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ZStack {
                    Circle().fill(Theme.accent.opacity(0.12)).frame(width: 200, height: 200)
                    Circle().fill(Theme.accent.opacity(0.55)).frame(width: 200 * scale, height: 200 * scale)
                    if !finished {
                        Text("\(Int((step.seconds - within).rounded(.up)))")
                            .font(.stat(28))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                Text(finished ? "Nicely done" : step.words)
                    .font(.title3.weight(.medium))
                Text(finished ? (tickedHabit.map { "\($0) ticked off for today · click to close" } ?? "Click to close")
                              : "\(leftText(left)) left · Esc to stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { if finished { done() } }
            .onChange(of: finished ? -1 : stepNumber(t)) { _, number in
                // A soft sound at each switch, if wanted (Settings, Search, "Handy tools").
                if sound, number > 0 { NSSound(named: NSSound.Name("Tink"))?.play() }
            }
            .onChange(of: finished) { _, isDone in
                guard isDone, !recorded else { return }
                recorded = true
                BreatheMore.recordFinished()
                // Kept per day for the Today screen's Breathe panel (Views/Today/TodayBreathe.swift).
                BreatheHistory.shared.record(seconds: total)
                // Ticks the habit picked in Settings, General, "Habits", if that's switched on.
                tickedHabit = BreatheHabit.afterBreak()
                if sound { NSSound(named: NSSound.Name("Glass"))?.play() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { done() }
            }
        }
        .padding(20)
        .background(.regularMaterial)
        .onExitCommand { done() }
    }

    /// Which step we're in at time t, and how far into it.
    private func place(_ t: Double) -> (Int, Double) {
        var into = t.truncatingRemainder(dividingBy: pattern.cycleSeconds)
        for (i, step) in pattern.steps.enumerated() {
            if into < step.seconds { return (i, into) }
            into -= step.seconds
        }
        return (pattern.steps.count - 1, pattern.steps.last?.seconds ?? 0)
    }

    /// Counts every step since the start, so each switch changes it.
    private func stepNumber(_ t: Double) -> Int {
        let cycles = Int(t / pattern.cycleSeconds)
        return cycles * pattern.steps.count + place(t).0
    }

    private func leftText(_ seconds: Int) -> String {
        seconds >= 60 ? String(format: "%d:%02d", seconds / 60, seconds % 60) : "\(seconds) s"
    }
}

/// Settings, Search, "Handy tools", under "Log the day, stopwatch and breathing".
struct BreatheMoreSettings: View {
    @AppStorage(BreatheMore.key) private var isOn = true
    @AppStorage(BreatheMore.patternKey) private var pattern = BreathePattern.box.rawValue
    @AppStorage(BreatheMore.minutesKey) private var minutes = 1
    @AppStorage(BreatheMore.soundKey) private var sound = false

    var body: some View {
        Toggle("More ways to breathe", isOn: $isOn)
        Text("Box, Relax (4-7-8) and Calm (5 in, 5 out), and longer breaks: type \u{201C}breathe 3\u{201D}, \u{201C}breathe 478\u{201D} or \u{201C}breathe calm 5\u{201D}. The Breathe row counts today's finished breaks.")
            .font(.callout)
            .foregroundStyle(.secondary)
        if isOn {
            Picker("Usual pattern", selection: $pattern) {
                ForEach(BreathePattern.allCases) { p in
                    Text(p.name).tag(p.rawValue)
                }
            }
            Stepper("Usual length: \(max(1, minutes)) min", value: $minutes, in: 1...10)
            Toggle("A soft sound each time it's time to switch", isOn: $sound)
            HStack {
                Spacer()
                Button("Try It") { BreatheMore.startUsual() }
            }
        }
    }
}
