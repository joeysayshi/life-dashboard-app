import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the window leaves the app in the menu bar (and the Dock) with timers still running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Only one copy runs at a time, because every copy reads and writes the same data file.
    /// The newest launch wins: an older copy is asked to quit, and closed if it doesn't answer.
    /// Clicking the Dock icon brings back whichever window is chosen in Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard JoeyInterface.fullScreen else { return true }
        MainActor.assumeIsolated { Jarvis.shared.open() }
        return false
    }

    /// The Dock icon's right-click menu: "Start the usual: Pasta · 12 min" at the top when a saved
    /// timer is usually started around now (Services/JoeyTimerDockMenu.swift; off until switched on).
    /// Otherwise nil, so the Dock menu is the same as always.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        MainActor.assumeIsolated { JoeyTimerDockMenu.refresh() }
        return JoeyTimerDockMenu.current
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let identifier = Bundle.main.bundleIdentifier else { return }
        let mine = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { $0.processIdentifier != mine }
        for other in others {
            other.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if !other.isTerminated { other.forceTerminate() }
            }
        }
        // The Fish Audio voice was chosen for the assistant; make it the voice once.
        // (It falls back to this Mac's voice until a Fish Audio key is saved.)
        if !UserDefaults.standard.bool(forKey: "fishVoiceChosen") {
            UserDefaults.standard.set(true, forKey: "fishVoiceChosen")
            AppStore.shared.data.settings.voiceEngine = "fish"
        }
        // In "menu bar only" mode there is no Dock icon; the menu bar panel is the way in.
        MenuBarMode.apply()
        // .joey files: make sure Finder knows this copy opens them.
        JoeyFile.registerWithFinder()
        // Texting starts listening if it has been set up.
        TextLink.shared.start()
        // The 3D printer connects if one has been set up.
        BambuPrinter.shared.start()
        // Data and settings follow the Life Dashboard account when signed in.
        CloudSync.shared.start()
        // Tap In: the NFC tag's listener, and the recent apps its launchpad shows.
        MainActor.assumeIsolated {
            // Themes: light, dark or automatic, as chosen in Settings, General, Appearance.
            AppTheme.shared.apply()
            RecentApps.shared.start()
            TapIn.shared.start()
            // Tap In in the menu bar panel: notes when you come home, for "Home for 2 h".
            _ = TapInMenuBar.shared
            // Arrival music: Spotify starts when you tap in (only once switched on, on the Tap In screen).
            _ = ArrivalMusic.shared
            // Spoken greeting: Joey says hello out loud when you tap in (switch on the Tap In screen).
            _ = SpokenGreeting.shared
            // Leaving checklist: a short "Before you go" list on the lock screen when you tap out.
            _ = LeavingChecklist.shared
            // Away at bedtime: Tap In locks the Mac by itself at bedtime (off until switched on).
            _ = BedtimeAway.shared
            // Leave with a keyboard shortcut: ⌃⌥L (or your own keys) in any app locks the Mac like the tag.
            _ = LeaveShortcut.shared
            // Time at your desk: how long Tap In has you home and away each day, for the Review screen.
            _ = DeskTime.shared
            // Nightly recap: a summary of the day sent to your phone through ntfy (off until switched on, on the Review screen).
            _ = NightlyRecap.shared
            // Focus goal: a daily focus target with rings on Today and in the menu bar, and a notification when it's reached.
            _ = FocusGoal.shared
            // Focus goal streak: records on the Focus screen, the streak in the menu bar and an evening reminder (off until switched on).
            _ = FocusStreak.shared
            // Area goal reminder: a Sunday evening notification when an area goal run would end (off until switched on, Focus screen, Area goals, Settings).
            _ = FocusAreaGoalReminder.shared
            // Focus area: puts the last area back on the timer and guesses it from what you type (switches under the Focus timer).
            _ = FocusAreaMemory.shared
            // Focus quiet: dims the display and turns on Do Not Disturb while a focus block runs (off until switched on, on the Focus screen).
            _ = FocusQuiet.shared
            // Breathe after focus: offers a one-minute breathing break when a focus block ends (off until switched on, Settings, General, Focus timer).
            _ = BreatheAfterFocus.shared
            // Afternoon breather: a small card once a day if no breathing break yet (off until switched on, Settings, General, Focus timer).
            _ = BreatheNudge.shared
            // Music while focusing: a Spotify playlist starts with a focus block and pauses when it ends (off until switched on, on the Focus screen).
            _ = FocusMusic.shared
            // What played in that block: writes down the songs each block's own music plays, for Joey (switch in Music while focusing).
            _ = FocusMusicPlayed.shared
            // Habit nudge: an evening notification for habits still to do (off until switched on, on the Habits screen).
            _ = HabitNudge.shared
            // New features since you left: counts FEATURES-LOG.md when you tap out, for the welcome (off until switched on).
            _ = WelcomeNewFeatures.shared
            // The same in the menu bar panel: counts FEATURES-LOG.md when you tap out (off until switched on, Settings, General, "Menu bar panel").
            _ = MenuBarNewFeatures.shared
            // "What's New" in the ⌘K box: counts FEATURES-LOG.md when you tap out (off until switched on, Settings, Search, "Updates from the search box").
            _ = WhatsNewPalette.shared
            // Due today in the morning: one notification with Tick and Tomorrow buttons (off until switched on, Settings, General, "Due today").
            _ = DueMorning.shared
            // "Photos to check" as a quiet notification a few minutes after tapping in (off until switched on, Tap In screen, Status panel).
            _ = NotifyPhotosToCheck.shared
            // Weekly review: the week in one card on Review, and a notification on Sunday evening (switch on the card).
            _ = WeeklyReview.shared
            // Monthly review on the 1st: a notification when last month is ready, and saving it to the Journal (switches on the "Your month" card).
            _ = MonthlyWrapUp.shared
            // Yearly review: a notification on 31 Dec when the year is ready, and saving it to the Journal (switches on the "Your year" card).
            _ = YearlyReview.shared
            // Year in review on your phone: the "Your year" summary sent through ntfy on 31 Dec (off until switched on, in the nightly recap panel).
            _ = YearRecap.shared
            // Brightness by time of day: the Studio Display dims in the evening by itself (off until switched on, on the Control screen).
            _ = BrightnessSchedule.shared
            // Security camera: picks up watching again if it was left armed (Security Camera screen).
            _ = SecurityCam.shared
            // Warmer colours with it: Night Shift follows the same parts of the day (off until switched on, in the same panel).
            _ = NightWarmth.shared
            // The usual timer from the menu bar icon: a right-click offers “Start the usual: Pasta 12 min” (off until switched on, Settings, General, "Menu bar panel").
            _ = JoeyTimerMenuBarIcon.shared
            // Tap In for your room: your phone's Bluetooth signal, measured against your room.
            RoomPresence.shared.start()
            // Rebuilds and restarts by itself when the code in its project folder changes.
            SelfUpdate.shared.start()
            PhoneUpdate.shared.start()
            RemoteRelay.shared.start()
            PhoneAnywhere.start()
            // The Stream Deck key's live state, and keeping the Mac awake for Hey Joey.
            HeyJoeyStatus.shared.start()
            // "Joey notices": a remark now and then while you're at the desk (opt-in).
            DeskBuddy.shared.start()
            // Joey as a little desktop buddy you can drag, poke and throw (Settings, Joey, Voice).
            JoeyBuddy.shared.start()
            // Which apps you've switched to lately, for Joey's "what you're doing" (Services/JoeyNow.swift).
            JoeyNow.shared.start()
            // "Coach during focus blocks" (Services/JoeyPersona.swift).
            if UserDefaults.standard.bool(forKey: JoeyPersona.focusKey) { JoeyPersonaFocusWatch.shared.start() }
            // Timers Joey set keep running across restarts and self-updates (Services/JoeyTimers.swift).
            JoeyTimers.shared.start()
            // Toolbox alarms, and sticky notes that were open (Views/ToolboxTimers.swift, Views/ToolboxCalm.swift).
            AlarmClock.shared.start()
            StickyNotes.shared.restore()
            // Stretch, water and eye-rest nudges and the evening summary, each off until switched on (Services/GentleReminders.swift).
            GentleReminders.shared.start()
            // Use this Mac from a work computer's browser: listen for one while the switch is on.
            if ScreenShare.isOn { ScreenShare.shared.start() }
            // Parcels checks deliveries every two hours (only once online checking is turned on).
            Parcels.shared.start()
            // Hey Joey: listens hands-free only if it was switched on in Settings, Joey.
            HeyJoey.shared.startIfOn()
            // Full-screen Joey instead of the classic window, if that's the choice (Settings).
            if JoeyInterface.fullScreen {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if TapIn.shared.state != .away { Jarvis.shared.open() }
                }
            }
            // The Kokoro voice loads ahead of time when it's the chosen one, so his first words aren't slow.
            if AppStore.shared.data.settings.voiceEngine == "kokoro" { KokoroVoice.shared.warmUp() }
            // The search and commands box from any app, on the shortcut chosen in Settings.
            GlobalSearch.shared.start()
            // Raycast-style extras for it: the app list, clipboard history, window shortcuts.
            Launcher.shared.start()
            // About You: Joey learns who you are from what you switch on, and gets better when corrected.
            AboutMe.shared.start()
            // Morning: the routine's reminder when the morning starts.
            MorningRoutine.shared.start()
            // Gym Quest: counts Morning's workout steps and finished mornings.
            GymQuest.shared.start()
            // Home Control: lights and scenes through Shortcuts, and the scene when you come and go.
            HomeControl.shared.start()
        }
    }

    /// While Tap In's Away mode is on, quitting is refused so the lock can't simply be closed.
    /// A shutdown or restart still goes ahead.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let tapIn = TapIn.shared
            return (tapIn.state == .away && !tapIn.poweringOff) ? .terminateCancel : .terminateNow
        }
    }

    /// lifedashboard:// links, such as the account page sending you back after you sign in.
    /// Each one just brings Life Dashboard to the front; the sign-in itself finishes on its own.
    func application(_ application: NSApplication, open urls: [URL]) {
        // A .joey file opens Joey's latest conversation (Services/JoeyFile.swift).
        if let file = urls.first(where: JoeyFile.isJoeyFile) {
            MainActor.assumeIsolated { JoeyFile.open(file) }
        }
        guard urls.contains(where: { $0.scheme?.lowercased() == "lifedashboard" }) else { return }
        MainActor.assumeIsolated {
            // lifedashboard://spotify?code=... finishes signing in to Spotify.
            for url in urls where url.host?.lowercased() == "spotify" {
                SpotifyWeb.shared.handleCallback(url)
            }
            // lifedashboard://heyjoey: the Stream Deck key. Listens (or stops Joey) without bringing a window up.
            if urls.contains(where: { $0.host?.lowercased() == "heyjoey" }) {
                HeyJoey.shared.button()
                return
            }
            // lifedashboard://goodnight: "Goodnight" from Shortcuts and Siri (TapIn/ShortcutGoodnight.swift).
            // Does what the menu bar's moon does, without bringing a window up. Lock only, never unlocks.
            if urls.contains(where: ShortcutGoodnight.matches) {
                ShortcutGoodnight.open()
                return
            }
            // lifedashboard://photos-to-check: Visitor history on "Not checked" from Shortcuts and Siri
            // (TapIn/ShortcutPhotosToCheck.swift). Does nothing while Away.
            if urls.contains(where: ShortcutPhotosToCheck.matches) {
                ShortcutPhotosToCheck.open()
                return
            }
            TapIn.openMainWindow()
        }
    }

    /// Anything changed in the last moment is written before the app goes.
    func applicationWillTerminate(_ notification: Notification) {
        AppStore.shared.saveNow()
    }
}

/// "Menu bar only": Life Dashboard leaves the Dock and the app switcher and lives in the menu bar.
/// The window can still be opened from the panel; timers, Joey and texting keep running.
enum MenuBarMode {
    static let key = "menuBarOnly"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    static func apply() {
        if isOn {
            // The icon must stay, or there would be no way back in.
            UserDefaults.standard.set(true, forKey: "showMenuBarExtra")
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }
    }
}

/// Hands every shared object to a view tree in one go.
struct SharedObjects: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environmentObject(AppStore.shared)
            .environmentObject(Router.shared)
            .environmentObject(CalendarService.shared)
            .environmentObject(WeatherService.shared)
            .environmentObject(FocusTimer.shared)
            .environmentObject(Assistant.shared)
            .environmentObject(VoiceInput.shared)
            .environmentObject(VoiceOutput.shared)
            .environmentObject(Secrets.shared)
            .environmentObject(GmailService.shared)
            .environmentObject(SpotifyService.shared)
            .environmentObject(SystemStats.shared)
            .environmentObject(HealthBridge.shared)
            .environmentObject(GoogleSignIn.shared)
            .environmentObject(PhoneLink.shared)
            .environmentObject(TextLink.shared)
            .environmentObject(Account.shared)
            .environmentObject(BambuPrinter.shared)
            // Themes: the accent colour chosen in Settings, General, Appearance.
            .modifier(ThemedAccent())
    }
}

extension View {
    func sharedObjects() -> some View {
        modifier(SharedObjects())
    }
}

@main
struct LifeDashboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    var body: some Scene {
        Window("Life Dashboard", id: "main") {
            RootView()
                .sharedObjects()
                .frame(minWidth: 940, minHeight: 640)
        }
        .defaultSize(width: 1400, height: 920)
        .commands {
            CommandMenu("Go") {
                Button("Search and Commands…") {
                    CommandPalette.shared.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)
                Button("Take the Tour") {
                    Router.shared.pane = .home
                    Tour.shared.start()
                }
                Divider()
                ForEach(Pane.allCases) { pane in
                    if let key = pane.shortcut {
                        Button(pane.title) {
                            Router.shared.pane = pane
                        }
                        .keyboardShortcut(key, modifiers: .command)
                    } else {
                        Button(pane.title) {
                            Router.shared.pane = pane
                        }
                    }
                }
            }
            CommandMenu("Timer") {
                Button("Start or Pause") {
                    FocusTimer.shared.toggle()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Stop and Keep Time") {
                    FocusTimer.shared.finishEarly()
                }
            }
            CommandMenu("Joey") {
                Button("Talk to Joey") {
                    Router.shared.pane = .joey
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                Button("Full-Screen Joey") {
                    Jarvis.shared.toggle()
                }
                .keyboardShortcut("j", modifiers: [.command, .option])
                Button("Put a Joey File on the Desktop") {
                    JoeyFile.makeOnDesktop()
                }
                Button("Stop Joey") {
                    Assistant.shared.stop()
                }
                .keyboardShortcut(".", modifiers: .command)
            }
        }

        Settings {
            SettingsView()
                .sharedObjects()
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarView()
                .sharedObjects()
        } label: {
            MenuBarLabel()
                .environmentObject(FocusTimer.shared)
        }
        .menuBarExtraStyle(.window)
    }
}
