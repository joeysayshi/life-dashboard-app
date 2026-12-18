import SwiftUI

// MARK: - Recent apps

struct RecentApp: Identifiable {
    var id: String
    var name: String
    var url: URL
    var icon: NSImage
    /// Pinned on the Tap In screen, so it always comes first.
    var pinned = false
}

/// The apps you've used most recently, noticed as you switch between them while Life
/// Dashboard runs. Kept on this Mac only.
@MainActor
final class RecentApps: ObservableObject {
    static let shared = RecentApps()

    @Published private(set) var ids: [String]

    private var observer: NSObjectProtocol?
    private static let key = "tapIn.recentApps"
    /// Bits of macOS that come to the front but aren't apps you'd open.
    private static let skip: Set<String> = [
        "com.apple.loginwindow", "com.apple.ScreenSaver.Engine", "com.apple.dock",
        "com.apple.systemuiserver", "com.apple.notificationcenterui", "com.apple.controlcenter",
        "com.apple.Spotlight", "com.apple.UserNotificationCenter", "com.apple.SecurityAgent"
    ]

    private init() {
        ids = UserDefaults.standard.stringArray(forKey: RecentApps.key) ?? []
    }

    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            let regular = app?.activationPolicy == .regular
            MainActor.assumeIsolated {
                if let id, regular { RecentApps.shared.note(id) }
            }
        }
    }

    private func note(_ id: String) {
        guard id != Bundle.main.bundleIdentifier, !RecentApps.skip.contains(id) else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > 16 { ids.removeLast(ids.count - 16) }
        UserDefaults.standard.set(ids, forKey: RecentApps.key)
    }

    /// Up to eight apps: your pinned ones first (in your order), then the recent ones, then
    /// whatever is open, then your quick apps.
    var launchpad: [RecentApp] {
        var seen = Set<String>()
        var out: [RecentApp] = []
        for id in PinnedApps.shared.ids where out.count < 8 {
            // A pinned app that's no longer on this Mac is skipped, not shown broken.
            guard !seen.contains(id), let app = PinnedApps.app(for: id) else { continue }
            seen.insert(id)
            out.append(app)
        }
        func add(_ id: String) {
            guard out.count < 8, !seen.contains(id), id != Bundle.main.bundleIdentifier,
                  !RecentApps.skip.contains(id),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
            seen.insert(id)
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            out.append(RecentApp(id: id, name: name, url: url, icon: NSWorkspace.shared.icon(forFile: url.path)))
        }
        ids.forEach(add)
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .forEach(add)
        for name in AppStore.shared.data.settings.quickApps where out.count < 8 {
            let candidates = ["/Applications/\(name).app", "/System/Applications/\(name).app",
                              "/System/Applications/Utilities/\(name).app"]
            if let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
               let id = Bundle(path: path)?.bundleIdentifier {
                add(id)
            }
        }
        return out
    }
}

// MARK: - The welcome screen

struct WelcomeView: View {
    let awayFor: TimeInterval?
    let close: () -> Void

    @EnvironmentObject var store: AppStore
    @EnvironmentObject var weather: WeatherService
    @EnvironmentObject var calendar: CalendarService
    @EnvironmentObject var timer: FocusTimer
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var layout = WelcomeLayout.shared
    @ObservedObject private var pinned = PinnedApps.shared

    @State private var greetingText = ""
    @State private var apps: [RecentApp] = []
    @State private var volume: Double = 50
    @State private var muted = false
    @State private var appeared = false
    /// Worked out once when the welcome shows (only after being Away).
    @State private var awaySummary: AwaySummary? = nil
    /// Photos of who was seen while you were out, shown first thing (TapIn/WelcomeSeenPhotos.swift).
    @State private var seenPhotos: [TapIn.Sighting] = []
    /// The first tap in of the day shows the brief (weather, first event, what's due) instead
    /// of the usual line under the greeting. Decided once when the welcome opens.
    @State private var showBrief = false

    var body: some View {
        ZStack {
            // A click on the empty space around everything goes to the desktop.
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)

            VStack(spacing: 36) {
                header
                // Someone was seen while you were out (the Stream Deck's Away key went red):
                // their photos come first, before anything else (TapIn/WelcomeSeenPhotos.swift).
                if !seenPhotos.isEmpty {
                    WelcomeSeenPhotosRow(sightings: seenPhotos, close: close)
                }
                // Older photos still waiting for "Me" or "Not me" (TapIn/WelcomeOlderUnchecked.swift).
                WelcomeOlderUncheckedLink(shown: seenPhotos, close: close)
                if showBrief {
                    WelcomeMorningBrief(close: close)
                }
                // The blocks below the greeting, in the order chosen on the Tap In screen.
                ForEach(layout.blocks) { section in
                    block(section)
                }
            }
            .padding(48)
            .frame(maxWidth: 1000)
            .contentShape(Rectangle())
            .onTapGesture {}
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 18)

            // A tiny "?" in the top-right corner opens the Keys card with a click
            // (TapIn/WelcomeKeysCardButton.swift). The empty frame around it lets clicks through.
            WelcomeKeysCardButton()
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .opacity(appeared ? 1 : 0)

            // A Seen photo opened large with Space (TapIn/WelcomeBigLook.swift).
            WelcomeBigLookOverlay()

            // The "Keys" card, shown with ? (TapIn/WelcomeKeysCard.swift).
            WelcomeKeysCardOverlay(seen: seenPhotos)
        }
        // Pinning or unpinning from a tile's right-click menu reshuffles the launchpad straight away.
        .onChange(of: pinned.ids) { _, _ in
            withAnimation(.easeOut(duration: 0.2)) { apps = RecentApps.shared.launchpad }
        }
        // The welcome closed: the big look forgets its photos (TapIn/WelcomeOlderBigLook.swift).
        .onDisappear {
            WelcomeBigLook.shared.resetAll()
            // The older photos' keys forget their Undo too (TapIn/WelcomeMarkOlderKeys.swift).
            WelcomeMarkOlderKeys.shared.forget()
            // Return for a quiet welcome lets go too (TapIn/WelcomeQuietReturn.swift).
            WelcomeQuietReturn.shared.forget()
        }
        .onAppear {
            apps = RecentApps.shared.launchpad
            showBrief = MorningBrief.shared.claim(awayFor: awayFor)
            // "Due today" under the habits starts again from what's due now (TapIn/WelcomeDue.swift).
            WelcomeDue.shared.refresh()
            // "Tomorrow" under it in the evening (TapIn/WelcomeTomorrow.swift).
            WelcomeTomorrow.shared.refresh()
            // Picked once each time the welcome shows, so it doesn't change while you look at it.
            // With the brief showing, the usual "Welcome home" becomes "Good morning".
            let fallback = showBrief ? MorningBrief.greeting(name: tapIn.firstName) : tapIn.greeting
            greetingText = layout.greeting(name: tapIn.firstName, fallback: fallback)
            // Joey's spoken greeting says the same words (TapIn/SpokenGreeting.swift).
            SpokenGreeting.shared.noteShown(greetingText)
            if let awayFor, awayFor >= 60 {
                awaySummary = AwaySummary.since(Date().addingTimeInterval(-awayFor))
                seenPhotos = WelcomeSeenPhotos.photos(from: awaySummary)
            }
            // Older photos still waiting go after these in the big look (TapIn/WelcomeOlderBigLook.swift).
            WelcomeOlderBigLook.prepare(leavingOut: seenPhotos)
            // Shift-M / Shift-N leave the Seen row's photos out too (TapIn/WelcomeMarkOlderKeys.swift).
            WelcomeMarkOlderKeys.shared.prepare(leavingOut: seenPhotos)
            // Return closes the welcome when there's nothing to check (TapIn/WelcomeQuietReturn.swift).
            WelcomeQuietReturn.shared.prepare(seen: seenPhotos)
            withAnimation(.spring(duration: 0.6)) { appeared = true }
            Task {
                if let level = await MacActions.volume() { volume = Double(level) }
                let result = await Shell.appleScript("output muted of (get volume settings)")
                muted = result.text == "true"
            }
        }
    }

    // MARK: Pieces

    /// One of the blocks below the greeting.
    @ViewBuilder
    private func block(_ section: WelcomeSection) -> some View {
        switch section {
        case .apps: launchpad
        case .habits: WelcomeHabitsRow(close: close)
        case .capture: WelcomeCaptureRow(close: close)
        case .mail: WelcomeMailRow(close: close)
        case .ask: WelcomeAskRow(close: close)
        case .actions: actions
        case .volume: volumeRow
        case .brightness:
            VStack(alignment: .leading, spacing: 10) {
                BrightnessSlider()
                // "Dim for the evening" / "Back on schedule", when Brightness by time of day is on.
                WelcomeBrightnessRow()
            }
        case .music: WelcomeMusicRow(close: close)
        case .hint:
            // "Return closes it." joins this line on a quiet welcome (TapIn/WelcomeQuietReturnHintLine.swift).
            WelcomeHintLineText(base: (layout.shows(.apps)
                 ? "Esc or a click outside goes to your desktop.  1 to \(max(1, apps.count)) opens an app."
                 : "Esc or a click outside goes to your desktop.")
                 + (layout.shows(.capture) ? "  / types a task or note." : "")
                 + (layout.shows(.ask) ? "  ? asks Joey." : ""),
                                seen: seenPhotos)
                .font(.callout)
                .foregroundStyle(.secondary)
        case .date, .weather, .calendar: EmptyView()
        }
    }

    /// One of the small pieces on the line under the greeting.
    @ViewBuilder
    private func underGreeting(_ section: WelcomeSection) -> some View {
        switch section {
        case .date:
            Text(Date(), format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
        case .weather:
            if let snapshot = weather.snapshot {
                Label("\(Int(snapshot.temperature.rounded()))°  \(WeatherCode.text(snapshot.code))",
                      systemImage: WeatherCode.symbol(snapshot.code, isDay: snapshot.isDay))
            }
        case .calendar:
            if let next = calendar.nextEvent() {
                Label("\(next.title) at \(next.start.formatted(date: .omitted, time: .shortened))",
                      systemImage: "calendar")
                    .lineLimit(1)
            }
        case .apps, .habits, .capture, .mail, .ask, .actions, .volume, .brightness, .music, .hint: EmptyView()
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Text(greetingText.isEmpty ? tapIn.greeting : greetingText)
                .font(.display(64))
                .multilineTextAlignment(.center)
            // The brief already has the weather and the next event, so this line steps aside for it.
            if !showBrief, !layout.underGreeting.isEmpty {
                HStack(spacing: 18) {
                    ForEach(layout.underGreeting) { section in
                        underGreeting(section)
                    }
                }
                .font(.title3)
                .foregroundStyle(.secondary)
            }
            if layout.showAwayTime, let awayFor, awayFor >= 60 {
                Text("You were out for \(Duration.seconds(awayFor).formatted(.units(allowed: [.hours, .minutes], width: .wide)))")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            if layout.showAwaySummary, let awaySummary {
                WelcomeAwaySummaryRow(summary: awaySummary, close: close)
                    .padding(.top, 2)
            }
            // "3 new features since you left", with "What's new" (TapIn/WelcomeNewFeatures.swift).
            WelcomeNewFeaturesLine(awayFor: awayFor)
                .padding(.top, 2)
            // What Joey just said about photos to check, with "Hear it again" (TapIn/WelcomeSpokenPhotos.swift).
            WelcomeSpokenPhotosChip(close: close)
                .padding(.top, 2)
            // "Hear the greeting again" (TapIn/WelcomeGreetingReplay.swift).
            WelcomeGreetingReplayButton()
                .padding(.top, 2)
            // A faint "↩ Close" when Return would close a quiet welcome (TapIn/WelcomeQuietReturnHint.swift).
            WelcomeQuietReturnHintView(seen: seenPhotos)
                .padding(.top, 2)
            // With Quick actions hidden, the evening "Goodnight" sits here instead (TapIn/WelcomeGoodnight.swift).
            if !layout.shows(.actions) {
                WelcomeGoodnightChip()
                    .padding(.top, 4)
            }
        }
    }

    private var launchpad: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Jump back in")
                .font(.headline)
                .foregroundStyle(.secondary)
            if apps.isEmpty {
                Text("Apps you use will show up here.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
                    ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                        AppTile(app: app, number: index + 1) {
                            WelcomeWindow.open(app)
                        }
                        .contextMenu {
                            if app.pinned {
                                Button("Unpin from the welcome screen") { pinned.unpin(app.id) }
                                Button("Move earlier") { pinned.move(app.id, by: -1) }
                                    .disabled(pinned.ids.first == app.id)
                                Button("Move later") { pinned.move(app.id, by: 1) }
                                    .disabled(pinned.ids.last == app.id)
                            } else {
                                Button("Pin to the welcome screen") { pinned.pin(app.id) }
                                    .disabled(pinned.isFull)
                            }
                        }
                    }
                }
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick actions")
                .font(.headline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ForEach(store.data.modes.prefix(4)) { mode in
                    ActionChip(title: mode.name, symbol: mode.symbol) {
                        Task { await MacActions.run(mode) }
                        close()
                    }
                }
                ActionChip(title: "Talk to Joey", symbol: Pane.joey.symbol) {
                    Router.shared.pane = .joey
                    close()
                    TapIn.openMainWindow()
                }
                if !timer.isActive {
                    ActionChip(title: "Start focus", symbol: "timer") {
                        timer.start()
                        close()
                    }
                }
                ActionChip(title: "Today", symbol: Pane.today.symbol) {
                    Router.shared.pane = .today
                    close()
                    TapIn.openMainWindow()
                }
                // "Goodnight" in the evening, when switched on (TapIn/WelcomeGoodnight.swift).
                WelcomeGoodnightChip()
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var volumeRow: some View {
        HStack(spacing: 14) {
            Button {
                muted.toggle()
                let now = muted
                Task { await MacActions.setMuted(now) }
            } label: {
                Image(systemName: muted || volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.title2)
                    .frame(width: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(muted ? "Unmute" : "Mute")

            Slider(value: $volume, in: 0...100) { editing in
                if !editing {
                    let level = Int(volume)
                    Task { await MacActions.setVolume(level) }
                    if muted {
                        muted = false
                        Task { await MacActions.setMuted(false) }
                    }
                }
            }
            .accessibilityLabel("Mac volume")

            Text("\(Int(volume))")
                .font(.stat(16))
                .frame(width: 36, alignment: .trailing)
        }
        .frame(maxWidth: 460)
    }
}

private struct AppTile: View {
    let app: RecentApp
    let number: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .scaleEffect(hovering ? 1.07 : 1)
                Text(app.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.1 : 0.04))
            )
            .overlay(alignment: .topTrailing) {
                Text("\(number)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(10)
            }
            .overlay(alignment: .topLeading) {
                if app.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.ember)
                        .rotationEffect(.degrees(35))
                        .padding(10)
                        .help("Pinned")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .accessibilityLabel(app.pinned ? "Open \(app.name), pinned" : "Open \(app.name)")
    }
}

private struct ActionChip: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(Color.primary.opacity(hovering ? 0.14 : 0.07))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
    }
}
