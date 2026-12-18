import SwiftUI
import ActivityKit

// The Mac's timers and the evening Goodnight moon, on the Mac tab (18 Dec).
// Timers are Joey's timers on the Mac (timers.get / timers.do in the Mac's PhoneRPCExtras.swift):
// they ring on the Mac, so this card just shows and changes them. Saved timers are one tap, and the
// one you usually start around now has an orange ring, like the Mac's chips.
// Goodnight is the same as the moon in the Mac's menu bar (goodnight.get / goodnight.do, which need
// "Goodnight on the iPhone" switched on on the Mac). It can only ever start the bedtime lock.

/// Keeps a Live Activity for each of the Mac's running timers (the two ending soonest), so the
/// countdown shows on the Lock Screen and in the Dynamic Island. Updated whenever the app sees the
/// timers; each one goes stale when its time is up, in case the app isn't open to end it.
/// Switch: Settings, Joey, "Mac timers on the Lock Screen" (timers.liveActivity, on).
@MainActor
enum MacTimerLive {
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "timers.liveActivity") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "timers.liveActivity") }
    }

    static func sync(_ running: [TimerDTO]) {
        let wanted = isOn && ActivityAuthorizationInfo().areActivitiesEnabled
            ? Array(running.sorted { $0.ends < $1.ends }.prefix(2)) : []
        let ids = Set(wanted.map(\.id))
        for old in Activity<MacTimerAttributes>.activities where !ids.contains(old.attributes.timerID) {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
        for timer in wanted {
            let state = MacTimerAttributes.ContentState(title: timer.title, ends: Date(timeIntervalSince1970: timer.ends),
                                                        paused: timer.paused, left: timer.left)
            // A paused one never goes stale; a running one is stale a few seconds after it rings.
            let content = ActivityContent(state: state, staleDate: timer.paused ? nil : state.ends.addingTimeInterval(5))
            if let current = Activity<MacTimerAttributes>.activities.first(where: { $0.attributes.timerID == timer.id }) {
                // Paused ones' end time moves with the clock, so only compare what's shown.
                let shown = current.content.state
                if shown.paused != state.paused || shown.title != state.title
                    || (!state.paused && abs(shown.ends.timeIntervalSince(state.ends)) > 1) {
                    Task { await current.update(content) }
                }
            } else {
                _ = try? Activity.request(attributes: MacTimerAttributes(timerID: timer.id), content: content)
            }
        }
    }
}

/// Joey's timers on the Mac. Hidden while the Mac has timers off or is too old to know about them.
struct MacTimersCard: View {
    @StateObject private var feed = Feed<TimersDTO>("timers.get", every: 5)
    private static let quick: [Double] = [60, 300, 600, 900]

    var body: some View {
        Group {
            if let timers = feed.value, timers.on {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Timers", systemImage: "timer")
                        .font(.headline)
                    if timers.running.isEmpty {
                        Text("Nothing running. Tap one to start it on the \(Words.computer).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(timers.running) { row($0) }
                    chips(timers)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(18)
            }
        }
        .polling(feed)
        .onChange(of: feed.value) { _, fresh in
            if let fresh { MacTimerLive.sync(fresh.on ? fresh.running : []) }
        }
        .alert("That didn't work", isPresented: Binding(get: { feed.notice != nil }, set: { if !$0 { feed.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(feed.notice ?? "")
        }
    }

    private func row(_ timer: TimerDTO) -> some View {
        HStack(spacing: 12) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = timer.paused ? timer.left : max(0, timer.ends - context.date.timeIntervalSince1970)
                ZStack {
                    Ring(progress: timer.length > 0 ? left / timer.length : 0, color: timer.paused ? .secondary : .orange, lineWidth: 4)
                    Text(TimeText.clock(left))
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.6)
                }
                .frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(timer.title).font(.subheadline.weight(.semibold))
                Text(timer.paused ? "Paused" : "Rings at \(TimeText.time(timer.ends))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            button(timer.paused ? "play.fill" : "pause.fill", label: timer.paused ? "Carry on" : "Pause") {
                change(timer.paused ? "resume" : "pause", id: timer.id)
            }
            button("plus", label: "One more minute") { change("add", id: timer.id, ["seconds": .number(60)]) }
            button("xmark", label: "Cancel \(timer.title)") { change("cancel", id: timer.id) }
        }
    }

    private func button(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }

    /// Saved timers first (the usual one ringed in orange), then a few plain lengths.
    private func chips(_ timers: TimersDTO) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(timers.saved) { saved in
                    chip("\(saved.name) \(Self.length(saved.seconds))", usual: saved.id == timers.usual) {
                        start(["name": .string(saved.id)])
                    }
                }
                ForEach(Self.quick, id: \.self) { seconds in
                    chip(Self.length(seconds), usual: false) {
                        start(["name": .string(""), "seconds": .number(seconds)])
                    }
                }
            }
        }
    }

    private func chip(_ title: String, usual: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.success()
            action()
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .overlay(Capsule().strokeBorder(Color.orange, lineWidth: usual ? 2 : 0))
        }
        .buttonStyle(PressScale())
        .foregroundStyle(Color.primary)
        .accessibilityLabel(usual ? "Start \(title), usually started around now" : "Start \(title)")
    }

    private func start(_ params: [String: JSONValue]) {
        var all = params
        all["action"] = .string("start")
        Task { await feed.send("timers.do", all) }
    }

    private func change(_ action: String, id: String, _ extra: [String: JSONValue] = [:]) {
        // Shown straight away, then the Mac's answer replaces it.
        feed.adjust { value in
            switch action {
            case "cancel": value.running.removeAll { $0.id == id }
            case "pause", "resume":
                if let index = value.running.firstIndex(where: { $0.id == id }) { value.running[index].paused = action == "pause" }
            default: break
            }
        }
        var params = extra
        params["action"] = .string(action)
        params["id"] = .string(id)
        Task { await feed.send("timers.do", params) }
    }

    /// "12m", "1h 30m", "45s".
    static func length(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let hours = total / 3600, minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }
}

/// The evening moon: tomorrow at the top of the Mac's screen, then the bedtime countdown if it's bedtime.
/// Only shown when the Mac says it would do something (its switch is on, it's evening, you're home).
struct GoodnightCard: View {
    @StateObject private var feed = Feed<GoodnightDTO>("goodnight.get", every: 60)
    @State private var note: String?

    var body: some View {
        Group {
            if let night = feed.value, night.on, night.show || note != nil {
                Button {
                    Haptics.success()
                    Task {
                        if await feed.send("goodnight.do") {
                            note = feed.value?.note ?? "Goodnight"
                            try? await Task.sleep(nanoseconds: 8_000_000_000)
                            note = nil
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "moon.stars.fill")
                            .font(.title2)
                            .foregroundStyle(Color(red: 0.75, green: 0.72, blue: 1))
                            .frame(width: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note ?? "Goodnight")
                                .font(.headline)
                                .foregroundStyle(Color.primary)
                            if note == nil {
                                Text(night.hint.replacingOccurrences(of: "Goodnight: ", with: "").capitalizedFirst)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .glassCard(18)
                }
                .buttonStyle(PressScale())
            }
        }
        .polling(feed)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
