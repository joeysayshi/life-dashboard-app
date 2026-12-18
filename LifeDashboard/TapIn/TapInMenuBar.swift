import SwiftUI
import AppKit
import Combine

/// Tap In in the menu bar panel: whether you're home, for how long, and a Leave now button,
/// plus "Leave in…" so the lock goes up a minute or a few after you've walked off.
/// It can only ever lock the Mac (the same TapIn.leave() as the tag and the Tap In screen);
/// coming back in still needs the tag, the password or the other usual ways.
@MainActor
final class TapInMenuBar: ObservableObject {
    static let shared = TapInMenuBar()

    /// UserDefaults: show the Tap In row in the menu bar panel (on by default).
    static let showKey = "tapIn.menuBar"
    /// UserDefaults: when you last came home, for "Home for 2 h".
    private static let homeSinceKey = "tapIn.menuBar.homeSince"

    /// When a "Leave in…" will lock the Mac, if one is waiting.
    @Published private(set) var leaveAt: Date? = nil
    /// The time left on a waiting leave, like "4:59", updated every second.
    @Published private(set) var countdown: String = ""
    /// When you last came home (tag, password, location…), if Life Dashboard saw it happen.
    @Published private(set) var homeSince: Date? = nil

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var watching: AnyCancellable?

    private init() {
        let saved = defaults.double(forKey: Self.homeSinceKey)
        homeSince = saved > 0 ? Date(timeIntervalSince1970: saved) : nil
        // Notes the moment you come home, and drops a waiting leave once you've left some other way.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in self?.stateChanged(state) }
            }
    }

    private func stateChanged(_ state: TapIn.State) {
        if state == .home {
            let now = Date()
            homeSince = now
            defaults.set(now.timeIntervalSince1970, forKey: Self.homeSinceKey)
        } else {
            cancelLeave()
        }
    }

    /// Locks the Mac now, exactly like tapping the tag on your way out.
    func leaveNow() {
        cancelLeave()
        guard TapIn.shared.isOn, TapIn.shared.state == .home else { return }
        TapIn.shared.leave()
    }

    /// Locks the Mac after this many minutes, unless it's cancelled first.
    func leave(inMinutes minutes: Int) {
        guard TapIn.shared.isOn, TapIn.shared.state == .home else { return }
        leaveAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func cancelLeave() {
        timer?.invalidate()
        timer = nil
        leaveAt = nil
        countdown = ""
    }

    private func tick() {
        guard let leaveAt else { return }
        // Tap In switched off, or already Away: nothing left to do.
        guard TapIn.shared.isOn, TapIn.shared.state == .home else {
            cancelLeave()
            return
        }
        let left = Int(leaveAt.timeIntervalSinceNow.rounded(.up))
        if left <= 0 {
            leaveNow()
        } else {
            countdown = String(format: "%d:%02d", left / 60, left % 60)
        }
    }

    /// "2 h 5 min", "12 min" or "under a minute".
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// How you came in, in plain words.
    static func words(_ way: TapIn.Way) -> String {
        switch way {
        case .tag: return "the tag"
        case .password: return "your password"
        case .face: return "your face"
        case .button: return "the button"
        case .location: return "your iPhone's location"
        case .room: return "your room"
        }
    }
}

/// The Tap In row in the menu bar panel. Shows only while Tap In is on and the row is switched on.
struct TapInMenuBarRow: View {
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var bar = TapInMenuBar.shared
    @AppStorage(TapInMenuBar.showKey) private var show = true
    let openScreen: () -> Void

    var body: some View {
        if show, tapIn.isOn {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(dotColor.opacity(0.16))
                        Image(systemName: tapIn.state == .home ? "house.fill" : "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(dotColor)
                    }
                    .frame(width: 24, height: 24)
                    Button(action: openScreen) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                                .lineLimit(1)
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open the Tap In screen")
                    Spacer(minLength: 4)
                    if tapIn.state == .home {
                        leaveButtons
                    }
                }
                // "3 photos to check" after you tap in (TapIn/MenuBarUnchecked.swift), off at first.
                MenuBarUncheckedLine(openScreen: openScreen)
                // The waiting photos with "Me" and "Not me", folded open from that line (TapIn/MenuBarAnswerStrip.swift), off at first.
                MenuBarAnswerStripView(openScreen: openScreen)
                // "Hear the greeting again" for 30 min after Joey says hello (TapIn/MenuBarGreetingReplay.swift), off at first.
                MenuBarGreetingReplayLine()
                // What the moon just did, for a few seconds (TapIn/MenuBarGoodnight.swift).
                MenuBarGoodnightNote()
                if let _ = bar.leaveAt {
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .foregroundStyle(Theme.ember)
                        Text("Locking in \(bar.countdown)")
                            .font(.callout)
                            .monospacedDigit()
                        Spacer(minLength: 4)
                        Button("Lock now") { bar.leaveNow() }
                        Button("Cancel") { bar.cancelLeave() }
                    }
                    .padding(8)
                    .background(Theme.ember.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    /// Leave now, with "Leave in…" times in the little menu beside it.
    private var leaveButtons: some View {
        HStack(spacing: 4) {
            // "Goodnight" in the evening, like "Hey Joey, goodnight" (TapIn/MenuBarGoodnight.swift, off at first).
            MenuBarGoodnightButton()
            Button {
                bar.leaveNow()
            } label: {
                Label("Leave", systemImage: "lock.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Lock the Mac and watch the desk, like tapping the tag on your way out")
            Menu {
                ForEach([1, 5, 15, 30], id: \.self) { minutes in
                    Button("Leave in \(minutes) min") { bar.leave(inMinutes: minutes) }
                }
                if bar.leaveAt != nil {
                    Divider()
                    Button("Don't leave") { bar.cancelLeave() }
                }
            } label: {
                Image(systemName: "clock")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Lock the Mac in a few minutes")
        }
    }

    private var dotColor: Color {
        if case .failed = tapIn.serverStatus { return Theme.warn }
        return tapIn.state == .home ? Theme.good : Theme.ember
    }

    private var title: String {
        guard tapIn.state == .home else { return "Away" }
        if let since = bar.homeSince {
            return "Home for \(TapInMenuBar.span(Date().timeIntervalSince(since)))"
        }
        return "Home"
    }

    private var detail: String {
        if case .failed = tapIn.serverStatus { return "Tap In isn't listening for the tag" }
        var bits: [String] = []
        if tapIn.state == .home, let since = bar.homeSince {
            var line = "In at \(since.formatted(date: .omitted, time: .shortened))"
            if let way = tapIn.lastWay { line += " with \(TapInMenuBar.words(way))" }
            bits.append(line)
        } else if tapIn.state == .home, let way = tapIn.lastWay {
            bits.append("Came in with \(TapInMenuBar.words(way))")
        }
        if tapIn.phoneNearby == true { bits.append("iPhone nearby") }
        let seenToday = tapIn.sightings.filter { Calendar.current.isDateInToday($0.date) }.count
        if seenToday > 0 { bits.append("seen \(seenToday)× today") }
        return bits.isEmpty ? "Tap In is on" : bits.joined(separator: " · ")
    }
}
