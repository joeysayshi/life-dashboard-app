import SwiftUI

/// A focus/break timer. Finished focus blocks are written to the store as sessions.
final class FocusTimer: ObservableObject {
    static let shared = FocusTimer()

    enum Phase {
        case focus, rest
    }

    enum Status {
        case idle, running, paused
    }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var status: Status = .idle
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var total: TimeInterval = 0
    @Published var label: String = ""
    @Published var area: LifeArea? = nil

    private var endDate: Date?
    private var startedAt: Date?
    private var timer: Timer?
    /// A one-off length for the next focus block, set by start(minutes:) (for example the
    /// welcome screen's streak saver). Used once, then the usual length from settings is back.
    private var nextLength: TimeInterval?

    private init() {}

    private func length(of phase: Phase) -> TimeInterval {
        let settings = AppStore.shared.data.settings
        let minutes = phase == .focus ? settings.focusMinutes : settings.breakMinutes
        return Double(max(1, minutes)) * 60
    }

    /// Seconds left to show; while idle this follows the length set in settings.
    var displayRemaining: TimeInterval {
        status == .idle ? length(of: phase) : remaining
    }

    var progress: Double {
        guard status != .idle, total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / total))
    }

    var timeText: String {
        let seconds = Int(displayRemaining.rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var phaseTitle: String {
        phase == .focus ? "Focus" : "Break"
    }

    var isActive: Bool {
        status != .idle
    }

    /// Minutes of the current focus block already spent.
    var elapsedMinutes: Int {
        guard phase == .focus, status != .idle else { return 0 }
        return Int((total - remaining) / 60)
    }

    func start() {
        switch status {
        case .idle:
            total = nextLength ?? length(of: phase)
            nextLength = nil
            remaining = total
            startedAt = Date()
        case .paused:
            break
        case .running:
            return
        }
        endDate = Date().addingTimeInterval(remaining)
        status = .running
        let ticker = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    /// Starts a focus block of a set length (1 to 180 minutes) instead of the usual one.
    /// Only while nothing is running; if a break is waiting it's skipped, so this is always focus.
    /// The block logs its real length when it finishes, like any other.
    func start(minutes: Int, label newLabel: String? = nil) {
        guard status == .idle else { return }
        phase = .focus
        nextLength = Double(max(1, min(180, minutes))) * 60
        if let newLabel { label = newLabel }
        start()
    }

    /// The longest a block can be stretched to with extend(minutes:), in seconds (4 hours).
    static let longestBlock: TimeInterval = 240 * 60

    /// Adds minutes to the focus block that's running or paused ("add 15 minutes" in ⌘K or to Joey).
    /// The block then logs its full new length when it ends. Never past four hours in all.
    /// Returns the minutes actually added (0 when idle, on a break, or already at four hours).
    @discardableResult
    func extend(minutes: Int) -> Int {
        guard status != .idle, phase == .focus else { return 0 }
        let room = max(0, Self.longestBlock - total)
        let added = min(Double(max(1, minutes)) * 60, room)
        guard added >= 60 else { return 0 }
        total += added
        if status == .running, let endDate {
            let newEnd = endDate.addingTimeInterval(added)
            self.endDate = newEnd
            remaining = max(0, newEnd.timeIntervalSinceNow)
        } else {
            remaining += added
        }
        return Int((added / 60).rounded())
    }

    /// When the block will end if it carries on now (nil while idle or paused).
    var endsAt: Date? {
        status == .running ? endDate : nil
    }

    func pause() {
        guard status == .running else { return }
        if let endDate { remaining = max(0, endDate.timeIntervalSinceNow) }
        stopTicking()
        status = .paused
    }

    func toggle() {
        if status == .running { pause() } else { start() }
    }

    /// Stops without saving anything.
    func discard() {
        stopTicking()
        status = .idle
        remaining = 0
        total = 0
        startedAt = nil
    }

    /// Ends a focus block early and keeps the minutes done so far.
    func finishEarly() {
        if status == .running, let endDate { remaining = max(0, endDate.timeIntervalSinceNow) }
        let minutes = elapsedMinutes
        if phase == .focus, minutes >= 1 {
            AppStore.shared.logFocus(minutes: minutes, label: label, area: area, start: startedAt ?? Date())
        }
        discard()
    }

    func skipBreak() {
        guard phase == .rest else { return }
        discard()
        phase = .focus
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
        endDate = nil
    }

    private func tick() {
        guard status == .running, let endDate else { return }
        let left = endDate.timeIntervalSinceNow
        if left <= 0 {
            complete()
        } else {
            remaining = left
        }
    }

    private func complete() {
        let finishedPhase = phase
        let minutes = Int((total / 60).rounded())
        let began = startedAt ?? Date()
        stopTicking()
        status = .idle
        remaining = 0
        total = 0
        startedAt = nil
        NSSound(named: NSSound.Name("Glass"))?.play()
        if finishedPhase == .focus {
            AppStore.shared.logFocus(minutes: minutes, label: label, area: area, start: began)
            NotificationCenter.default.post(name: .focusBlockFinished, object: nil, userInfo: ["minutes": minutes, "label": label])
            phase = .rest
        } else {
            phase = .focus
        }
    }
}
