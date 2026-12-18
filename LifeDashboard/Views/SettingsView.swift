import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            JoeySettings()
                .tabItem { Label("Joey", systemImage: "circle.hexagongrid.circle") }
            PhoneSettings()
                .tabItem { Label("iPhone", systemImage: "iphone") }
            TextSettingsView()
                .tabItem { Label("Texts", systemImage: "message") }
            LauncherSettingsView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            WeatherSettings()
                .tabItem { Label("Weather", systemImage: "cloud.sun") }
            DataSettings()
                .tabItem { Label("Data", systemImage: "externaldrive") }
            UpdateSettings()
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: 580, height: 520)
    }
}

// MARK: - Settings inside the main window

/// The same settings as the Settings window, as a screen in the sidebar.
struct SettingsPane: View {
    enum Section: String, CaseIterable, Identifiable {
        case general, search, joey, iphone, texts, weather, data, updates

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "General"
            case .search: return "Search"
            case .joey: return "Joey"
            case .iphone: return "iPhone"
            case .texts: return "Texts"
            case .weather: return "Weather"
            case .data: return "Data"
            case .updates: return "Updates"
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .search: return "magnifyingglass"
            case .joey: return "circle.hexagongrid.circle"
            case .iphone: return "iphone"
            case .texts: return "message"
            case .weather: return "cloud.sun"
            case .data: return "externaldrive"
            case .updates: return "arrow.triangle.2.circlepath"
            }
        }
    }

    @AppStorage("settingsPane.section") private var section: Section = .general
    @ObservedObject private var waiting = WaitingToBuild.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader("Settings", subtitle: "Everything Life Dashboard can be set to, in one place.")

            // New code that hasn't been built and installed yet (off at first; Settings, Updates).
            WaitingToBuildLine(openUpdates: { section = .updates })

            SettingsBar(section: $section)

            Group {
                switch section {
                case .general: GeneralSettings()
                case .search: LauncherSettingsView()
                case .joey: JoeySettings()
                case .iphone: PhoneSettings()
                case .texts: TextSettingsView()
                case .weather: WeatherSettings()
                case .data: DataSettings()
                case .updates: UpdateSettings()
                }
            }
            .frame(maxWidth: 820, maxHeight: .infinity, alignment: .topLeading)
            .id(section)
            .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.15), value: section)
        .animation(.easeOut(duration: 0.2), value: waiting.pending)
        .task { await WaitingToBuild.shared.watch() }
        .padding(Theme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pageBackground()
    }
}

// MARK: - The section bar

/// The bar of sections along the top of Settings: Liquid Glass on macOS 26 (frosted before that, or
/// with Liquid Glass off in General), with the chosen section lit and sliding across when you pick another.
/// Shows icons only when the window is too narrow for the names.
private struct SettingsBar: View {
    @Binding var section: SettingsPane.Section
    @Namespace private var lit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(titles: true)
            bar(titles: false)
        }
    }

    private func bar(titles: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(SettingsPane.Section.allCases) { item in
                let chosen = section == item
                Button {
                    guard !chosen else { return }
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) { section = item }
                    Haptic.tap()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                        if titles {
                            Text(item.title)
                                .font(.system(size: 13, weight: chosen ? .semibold : .medium))
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(chosen ? Theme.accent : Color.primary.opacity(0.72))
                    .padding(.horizontal, titles ? 13 : 11)
                    .padding(.vertical, 8)
                    .background {
                        if chosen {
                            Capsule()
                                .fill(Theme.accent.opacity(0.16))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.6))
                                .shadow(color: Theme.accent.opacity(0.25), radius: 6, y: 2)
                                .matchedGeometryEffect(id: "chosen", in: lit)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(5)
        .glassBackground(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agenda: CalendarService
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage(TapInMenuBar.showKey) private var tapInMenuBar = true
    @AppStorage("launchPane") private var launchPane = "home"
    @AppStorage(MenuBarMode.key) private var menuBarOnly = false
    @AppStorage(LiquidGlass.key) private var liquidGlass = true
    @ObservedObject private var onThisDay = OnThisDay.shared
    @ObservedObject private var leaveBy = LeaveBy.shared
    @ObservedObject private var voiceNotes = VoiceNotes.shared
    @ObservedObject private var clocks = WorldClocks.shared

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: $store.data.settings.name, prompt: Text("Used in the greeting"))
                Toggle("Liquid Glass", isOn: $liquidGlass)
                    .disabled(!LiquidGlass.isAvailable)
                    .help(LiquidGlass.isAvailable ? "Cards and panels on every screen are made of Liquid Glass, over a soft wash of colour." : "Needs macOS 26 or later.")
                Picker("Open on", selection: $launchPane) {
                    Text("Home").tag("home")
                    Text("Today").tag("today")
                }
            }
            AppearanceSettingsSection()
            Section("Search from anywhere") {
                Text("The search box's shortcut, window shortcuts, clipboard history, quicklinks and snippets are in Settings, Search.")
                    .foregroundStyle(.secondary)
            }
            Section("Daily targets") {
                Stepper("Water: \(store.data.settings.waterTarget) glasses",
                        value: $store.data.settings.waterTarget, in: 1...12)
                Stepper("Sleep: \(store.data.settings.sleepTarget.trimmed) hours",
                        value: $store.data.settings.sleepTarget, in: 4...12, step: 0.5)
            }
            Section("Focus timer") {
                Stepper("Focus block: \(store.data.settings.focusMinutes) minutes",
                        value: $store.data.settings.focusMinutes, in: 5...120, step: 5)
                Stepper("Break: \(store.data.settings.breakMinutes) minutes",
                        value: $store.data.settings.breakMinutes, in: 1...30)
                // "+15" and Stop beside the running block (Views/Today/FocusQuickButtons.swift).
                FocusQuickButtonsSettings()
                // A one-minute breathing break offered when a block ends (Services/Launcher/BreatheAfterFocus.swift).
                BreatheAfterFocusSettings()
                // A nudge in the afternoon when no breathing break is done yet (Services/Launcher/BreatheNudge.swift).
                BreatheNudgeSettings()
                // The song of the year on the Today screen around New Year (Views/Today/TodaySongOfYear.swift).
                TodaySongOfYearSettings()
            }
            // Everything about the menu bar panel, in one place, so Focus timer stays short (28 Nov).
            Section("Menu bar panel") {
                Toggle("Show Life Dashboard in the menu bar", isOn: $showMenuBarExtra)
                    .disabled(menuBarOnly)
                Toggle("Tap In in the menu bar panel (home or away, Leave now)", isOn: $tapInMenuBar)
                    .disabled(!showMenuBarExtra)
                // The "Goodnight" moon beside Leave in the evening (TapIn/MenuBarGoodnight.swift).
                MenuBarGoodnightSettings()
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // "3 photos to check" on the Tap In row after you tap in (TapIn/MenuBarUnchecked.swift).
                MenuBarUncheckedSettings(showNeeds: true)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // "Me" and "Not me" right in the panel, under that line (TapIn/MenuBarAnswerStrip.swift).
                MenuBarAnswerStripSettings()
                    .padding(.leading, 20)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // M, N and Z in that strip (TapIn/MenuBarAnswerKeys.swift).
                MenuBarAnswerKeysSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // A bigger look at a photo before answering (TapIn/MenuBarAnswerPeek.swift).
                MenuBarAnswerPeekSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // Older photos in that strip too, with ‹ › on the bigger photo (TapIn/MenuBarAnswerBacklog.swift).
                MenuBarAnswerBacklogSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // One switch for the older photos' links and Shift-M / Shift-N (TapIn/MenuBarMarkOlderAll.swift).
                MenuBarMarkOlderAllSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // "All older ones were me" under "Older: 5" in that strip (TapIn/MenuBarMarkOlder.swift).
                MenuBarMarkOlderSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // Shift-M for that link, Z to undo it (TapIn/MenuBarMarkOlderKeys.swift).
                MenuBarMarkOlderKeysSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // Shift-N for "All older ones were not me", Z to undo it (TapIn/MenuBarMarkOlderNotMeKey.swift).
                MenuBarMarkOlderNotMeKeySettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // "None were me" beside "All older ones were me" (TapIn/MenuBarMarkOlderNotMeLink.swift).
                MenuBarMarkOlderNotMeLinkSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // One switch for this time away's links, Z and Shift-M / Shift-N (TapIn/MenuBarMarkRecentAll.swift).
                MenuBarMarkRecentAllSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // "All me" / "None were me" for this time away at the top of that strip (TapIn/MenuBarMarkRecent.swift).
                MenuBarMarkRecentSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // Z undoes this time away's "All me" / "None were me" too (TapIn/MenuBarMarkRecentKey.swift).
                MenuBarMarkRecentKeySettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // Shift-M / Shift-N for this time away's photos, Z to undo (TapIn/MenuBarMarkRecentShiftKeys.swift).
                MenuBarMarkRecentShiftKeysSettings()
                    .padding(.leading, 40)
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // "Hear the greeting again" on the Tap In row after Joey says hello (TapIn/MenuBarGreetingReplay.swift).
                MenuBarGreetingReplaySettings()
                    .disabled(!showMenuBarExtra || !tapInMenuBar)
                // What's due today above Today's list in the menu bar panel (Views/Today/MenuBarDue.swift).
                MenuBarDueSettings()
                // "Tomorrow: 3" under Due today in the evening (Views/Today/MenuBarTomorrow.swift).
                MenuBarTomorrowSettings()
                // The due count beside the menu bar icon (Views/Today/MenuBarDueCount.swift).
                MenuBarDueCountSettings()
                // Countdown to the next calendar event (Views/Today/MenuBarNextEvent.swift).
                MenuBarNextEventSettings()
                // Toolbox lines while something runs (Views/ToolboxMore.swift).
                ToolboxMenuBarSettings()
                // Joey's running timers in the panel (Services/JoeyTimersMore.swift).
                JoeyTimersMenuBarSettings()
                // Saved timers as one-click chips in the panel (Services/JoeyTimerChipsMenuBar.swift).
                JoeyTimerChipsMenuBarSettings()
                // The usual timer from a right-click on the menu bar icon (Services/JoeyTimerMenuBarIcon.swift).
                JoeyTimerMenuBarIconSettings()
                // The usual timer from a right-click on the Dock icon (Services/JoeyTimerDockMenu.swift).
                JoeyTimerDockMenuSettings()
                // The usual timer on a Stream Deck key (Services/JoeyTimerStreamDeck.swift).
                JoeyTimerStreamDeckSettings()
                // A Breathe button with today's count (Services/Launcher/BreatheMenuBar.swift).
                BreatheMenuBarSettings()
                // A dot and a line while new code is waiting to build (Services/MenuBarWaitingToBuild.swift).
                MenuBarWaitingToBuildSettings()
                    .disabled(!showMenuBarExtra)
                // A line when new features were added while you were out (Services/MenuBarNewFeatures.swift).
                MenuBarNewFeaturesSettings()
                    .disabled(!showMenuBarExtra)
                // "Turn It On" beside features in its "What's new" list (Services/Launcher/WhatsNewListTurnOn.swift).
                WhatsNewListTurnOnSettings(parentKey: MenuBarNewFeatures.key)
                    .disabled(!showMenuBarExtra)
                Toggle("Menu bar only (no Dock icon)", isOn: $menuBarOnly)
                    .onChange(of: menuBarOnly) { _, _ in
                        MenuBarMode.apply()
                        NSApp.activate(ignoringOtherApps: true)
                    }
                // Name the next block in the menu bar panel (Views/Today/MenuBarFocusName.swift).
                MenuBarFocusNameSettings()
                // The block's music with pause and skip in the menu bar panel (Views/Today/MenuBarFocusMusic.swift).
                MenuBarFocusMusicSettings()
                // "Use your saved Mind songs?" under the running block (Views/Today/MenuBarAreaMusicHint.swift).
                MenuBarAreaMusicHintSettings()
                // Songs that played twice in the last block, under the idle timer (Views/Today/MenuBarBlockSongs.swift).
                MenuBarBlockSongsSettings()
                // The song of the year under the idle timer around New Year (Views/Today/MenuBarSongOfYear.swift).
                MenuBarSongOfYearSettings()
                // Recent names under it (Views/Today/MenuBarRecentNames.swift).
                MenuBarRecentNamesSettings()
                // "tonight" in the name field shows the runs that end tonight (Views/Today/MenuBarTonightNames.swift).
                MenuBarTonightNamesSettings()
                // Area goals still to reach in the menu bar panel (Views/Today/MenuBarAreaGoalRuns.swift).
                MenuBarAreaGoalRunsSettings()
                // Target beside the menu bar icon on Sunday evening (Views/Today/MenuBarAreaGoalDot.swift).
                MenuBarAreaGoalDotSettings()
                // Area goals at the top of the panel while the target shows (Views/Today/MenuBarAreaGoalUrgent.swift).
                MenuBarAreaGoalUrgentSettings()
            }
            // Which screens show in the sidebar (Views/RootView.swift, SidebarLayout).
            SidebarSettingsSection()
            Section("Calendar and Reminders") {
                accessRow("Calendar", access: agenda.eventAccess) {
                    Task { await agenda.requestEvents() }
                }
                accessRow("Reminders", access: agenda.reminderAccess) {
                    Task { await agenda.requestReminders() }
                }
            }
            Section("Photos") {
                Toggle("On this day: show a photo from this date in past years on Today", isOn: $onThisDay.showOnToday)
                HStack {
                    Text("Photos library")
                    Spacer()
                    switch onThisDay.access {
                    case .granted:
                        Label("Connected", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    case .denied:
                        Text("Off in System Settings, Privacy & Security")
                            .foregroundStyle(.secondary)
                    case .notAsked:
                        Button("Connect") {
                            Task { await onThisDay.requestAccess() }
                        }
                    }
                }
            }
            Section("Maps") {
                Toggle("Leave by: travel time to your next event, and when to leave, on Today", isOn: $leaveBy.isOn)
                Text("Uses Apple Maps: the event's place and where the trip starts (home, or your iPhone when you're out) go to Apple to plan the route.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if leaveBy.isOn {
                    Toggle("Show the Leave by panel on Today", isOn: $leaveBy.showOnToday)
                    Picker("Travel by", selection: $leaveBy.travel) {
                        ForEach(LeaveBy.Travel.allCases) { mode in
                            Label(mode.name, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    Stepper("Spare time: \(leaveBy.spareMinutes) min", value: $leaveBy.spareMinutes, in: 0...30, step: 5)
                    Toggle("Remind me 10 minutes before it's time to leave", isOn: $leaveBy.remind)
                }
            }
            Section("Due today") {
                TodayDueSettings()
                TodayTomorrowSettings()
                DueMorningSettings()
                SpokenDueSettings(inSettings: true)
                SpokenTomorrowSettings(inSettings: true)
                LockDueSettings(inSettings: true)
                LockTomorrowSettings()
                RemoteDueSettings()
            }
            Section("Keys cards") {
                // One switch for the welcome's and Today's Keys cards and their "?" caps (Views/KeysCardsEverywhere.swift).
                KeysCardsEverywhereSettings()
            }
            Section("Habits") {
                // Habits missed yesterday on the Today screen (Views/Today/TodayMissedYesterday.swift).
                TodayMissedYesterdaySettings()
                // Shift-1, Shift-2 … for its "I did it" (Views/Today/TodayMissedYesterdayKeys.swift).
                TodayMissedYesterdayKeysSettings()
                // A short "Keys" hint under that block the first few days (Views/Today/TodayMissedYesterdayKeysHint.swift).
                TodayMissedYesterdayKeysHintSettings()
                // Press ? on Today for a card of its keys (Views/Today/TodayKeysCard.swift).
                TodayKeysCardSettings()
                // A "?" beside the date on Today that opens that card with a click (Views/Today/TodayKeysCardButton.swift).
                TodayKeysCardButtonSettings()
                // The search box's ⌘↩ and "keys" listed on Today's Keys card (Views/Today/TodayKeysCardPaletteLine.swift).
                TodayKeysCardPaletteLineSettings()
                // Usual skip day hint on the Today screen (Views/Today/TodayUsualSkipDay.swift).
                TodayUsualSkipDaySettings()
                // Most missed weekday in each habit's month calendar (Views/HabitMostMissed.swift).
                HabitMostMissedSettings()
                // A year of squares under each habit's calendar (Views/HabitYear.swift).
                HabitYearSettings()
                // A finished breathing break ticks a habit (Services/Launcher/BreatheHabit.swift).
                BreatheHabitSettings()
            }
            Section("Clocks") {
                Toggle("Clocks: world clocks and countdowns on Today", isOn: $clocks.showOnToday)
                Text("\(clocks.places.count) \(clocks.places.count == 1 ? "city" : "cities"), \(clocks.countdowns.count) \(clocks.countdowns.count == 1 ? "countdown" : "countdowns"). Add them with + on the Clocks panel; right-click one to move or remove it. Times come from this Mac; nothing goes online.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Gentle reminders") {
                // Stretch, water, eyes and the evening summary (Services/GentleReminders.swift).
                GentleRemindersSettings()
            }
            Section("Journal") {
                // Writing prompts and On this day (Views/JournalMore.swift).
                JournalMoreSettings()
            }
            Section("Tasks") {
                // Date words at the end of new tasks (Views/TasksMore.swift).
                TasksMoreSettings()
            }
            Section("Today screen extras") {
                // Progress, Sky, Scratchpad, Recently copied, Quicklinks, This Mac (Views/Today/TodayExtras.swift).
                TodayExtrasSettings()
            }
            Section("Voice notes") {
                Toggle("Voice notes: record a note into the Journal", isOn: $voiceNotes.isOn)
                if voiceNotes.isOn {
                    Toggle("Turn recordings into text on this Mac", isOn: $voiceNotes.transcribe)
                    Toggle("Add the text to that day's Journal notes", isOn: $voiceNotes.addToNotes)
                        .disabled(!voiceNotes.transcribe)
                    Text("Recordings stay on this Mac (Application Support, LifeDashboard, voice-notes) and are never synced. Text is only made with on-device speech; nothing is sent to Apple.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func accessRow(_ name: String, access: CalendarService.Access, connect: @escaping () -> Void) -> some View {
        HStack {
            Text(name)
            Spacer()
            switch access {
            case .granted:
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            case .denied:
                Text("Off in System Settings, Privacy & Security")
                    .foregroundStyle(.secondary)
            case .notAsked:
                Button("Connect", action: connect)
            }
        }
    }
}

// MARK: - Weather

private struct WeatherSettings: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var weather: WeatherService

    @State private var query = ""
    @State private var results: [PlaceResult] = []
    @State private var message = ""
    @State private var isSearching = false

    var body: some View {
        Form {
            Section("Location") {
                LabeledContent("Showing weather for", value: store.data.settings.city.isEmpty ? "Not set" : store.data.settings.city)
                HStack {
                    TextField("City", text: $query, prompt: Text("Search for a city"))
                        .labelsHidden()
                        .onSubmit(search)
                    Button("Search", action: search)
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                }
                if !message.isEmpty {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
                ForEach(results) { place in
                    Button {
                        choose(place)
                    } label: {
                        HStack {
                            Text(place.label)
                            Spacer()
                            Text("Use")
                                .foregroundStyle(Theme.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("Units") {
                Picker("Temperature", selection: $store.data.settings.useFahrenheit) {
                    Text("Celsius").tag(false)
                    Text("Fahrenheit").tag(true)
                }
                .pickerStyle(.segmented)
            }
            Section {
                Text("Weather comes from Open-Meteo. Only the city's coordinates are sent.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: store.data.settings.useFahrenheit) { _, _ in
            Task { await weather.refresh() }
        }
    }

    private func search() {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        isSearching = true
        message = ""
        Task { @MainActor in
            do {
                let found = try await weather.lookUp(name)
                results = found
                message = found.isEmpty ? "No places found for that name." : ""
            } catch {
                results = []
                message = "Couldn't search right now. Check your connection."
            }
            isSearching = false
        }
    }

    private func choose(_ place: PlaceResult) {
        store.data.settings.city = place.name
        store.data.settings.latitude = place.latitude
        store.data.settings.longitude = place.longitude
        results = []
        query = ""
        Task { await weather.refresh() }
    }
}

// MARK: - Data

private struct DataSettings: View {
    @EnvironmentObject var store: AppStore

    @State private var message = ""
    @State private var confirmDemo = false
    @State private var confirmErase = false
    @State private var hasBackup = false

    var body: some View {
        Form {
            Section("Where your data lives") {
                Text(store.fileURL.path)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                }
                // Tasks, habits, focus and days as CSV, the journal as Markdown (Services/DataExport.swift).
                DataExportButtons()
            }
            Section("Move it") {
                HStack {
                    Button("Export a copy…", action: export)
                    Button("Import from a file…", action: importFile)
                }
                Text("Importing replaces what's here. The current data is backed up next to the data file first.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Start over") {
                HStack {
                    Button("Load demo data…") { confirmDemo = true }
                    Button("Erase everything…", role: .destructive) { confirmErase = true }
                }
                if !message.isEmpty {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if hasBackup {
                    Button("Restore the last backup") {
                        if store.restoreLatestBackup() {
                            message = "Restored. Your data is back to how it was before the last replace."
                        } else {
                            message = "That backup couldn't be read."
                        }
                        hasBackup = store.latestBackupURL != nil
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { hasBackup = store.latestBackupURL != nil }
        .confirmationDialog("Replace your data with four months of made-up history?", isPresented: $confirmDemo) {
            Button("Load demo data") {
                store.loadDemoData()
                message = "Demo data loaded. Your previous data was backed up."
                hasBackup = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Useful for seeing what a lived-in dashboard looks like. Your current data is backed up first.")
        }
        .confirmationDialog("Erase all habits, goals, tasks, journal entries and metrics?", isPresented: $confirmErase) {
            Button("Erase everything", role: .destructive) {
                store.eraseEverything()
                message = "Everything erased. A backup was saved next to the data file."
                hasBackup = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Settings are kept. A backup is saved first.")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Life Dashboard \(Day.key()).json"
        panel.allowedContentTypes = [UTType.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportedData().write(to: url, options: .atomic)
            message = "Exported to \(url.lastPathComponent)."
        } catch {
            message = "Couldn't export: \(error.localizedDescription)"
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let raw = try Data(contentsOf: url)
            try store.importData(raw)
            message = "Imported \(url.lastPathComponent)."
            hasBackup = true
        } catch {
            message = "That file isn't a Life Dashboard export."
        }
    }
}

// MARK: - Joey

private struct JoeySettings: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var secrets: Secrets
    @EnvironmentObject var account: Account
    @EnvironmentObject var joey: Assistant
    @EnvironmentObject var voice: VoiceOutput

    @State private var keyDraft = ""
    @State private var fishDraft = ""
    @State private var isTestingVoice = false
    @State private var report: [String] = []
    @State private var canControl = MacControl.canControl
    @State private var canSee = MacControl.canSeeScreen

    var body: some View {
        Form {
            Section {
                if secrets.has(.accountToken) {
                    LabeledContent("Signed in as", value: account.email ?? "…")
                    LabeledContent("Joey credit left") {
                        Text(account.balanceText)
                            .monospacedDigit()
                            .foregroundStyle(account.isOutOfCredit ? Theme.warn : Color.primary)
                    }
                    SyncRow()
                    SyncMergeToggle()
                    HStack {
                        if !account.isUnlimited {
                            Button("Add $1") { account.buy(dollars: 1) }
                                .buttonStyle(.borderedProminent)
                            Button("Add $5") { account.buy(dollars: 5) }
                            Button("Add $10") { account.buy(dollars: 10) }
                        }
                        Spacer()
                        Button("Account page") { account.openAccountPage() }
                        Button("Sign out", role: .destructive) { account.signOut() }
                    }
                } else if account.isSigningIn {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Finish signing in in your browser…")
                        Spacer()
                        Button("Cancel") { account.cancelSignIn() }
                    }
                } else {
                    HStack {
                        Text("Not signed in")
                        Spacer()
                        Button("Sign in…") { account.signIn() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if let problem = account.problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                }
                Text(secrets.has(.anthropicKey)
                     ? "Your own API key below is being used, so Joey isn't spending account credit."
                     : "Joey runs on a shared Claude account. Each $1 buys about 90c of Claude use at cost (the rest is the card fee). Payments go through Square in your browser.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Life Dashboard account")
            }
            .task { await account.refresh() }

            Section("Your own Anthropic API key (optional)") {
                LabeledContent("Anthropic API key", value: secrets.has(.anthropicKey) ? "Saved" : "Not set")
                HStack {
                    SecureField("Paste a key", text: $keyDraft, prompt: Text("sk-ant-…"))
                        .labelsHidden()
                    Button("Save key") {
                        secrets.set(.anthropicKey, keyDraft)
                        keyDraft = ""
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    if secrets.has(.anthropicKey) {
                        Button("Remove", role: .destructive) {
                            secrets.set(.anthropicKey, nil)
                        }
                    }
                }
                Button("Import from joey-server…") {
                    report = JoeyImporter.chooseAndImport()
                }
                ForEach(report, id: \.self) { line in
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Picker("Model", selection: $store.data.settings.assistantModel) {
                    ForEach(ClaudeAPI.models) { model in
                        Text(model.name).tag(model.id)
                    }
                }
                Text(ClaudeAPI.models.first { $0.id == store.data.settings.assistantModel }?.note ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("With your own key, usage is billed to your Anthropic account instead of your Life Dashboard credit. The key is kept in a file only your Mac user can read, and is never included in exports.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ProtocolsSetting()
            Section("Voice") {
                HeyJoeySetting()
                JoeyPronounSetting()
                Toggle("Read replies aloud", isOn: $store.data.settings.speakReplies)
                Picker("Voice", selection: $store.data.settings.voiceEngine) {
                    Text("Kokoro (natural, on this Mac, fast)").tag("kokoro")
                    Text("Fish Audio voice").tag("fish")
                    Text("This Mac's British voice").tag("mac")
                    Text("joey-server's voice (when it's running)").tag("joey")
                }
                if store.data.settings.voiceEngine == "kokoro" {
                    KokoroSetting()
                }
                if store.data.settings.voiceEngine == "fish" {
                    LabeledContent("Fish Audio API key", value: secrets.has(.fishAudioKey) ? "Saved" : "Not set")
                    HStack {
                        SecureField("Paste a key", text: $fishDraft, prompt: Text("From fish.audio, under API keys"))
                            .labelsHidden()
                        Button("Save key") {
                            secrets.set(.fishAudioKey, fishDraft)
                            fishDraft = ""
                        }
                        .disabled(fishDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                        if secrets.has(.fishAudioKey) {
                            Button("Remove", role: .destructive) {
                                secrets.set(.fishAudioKey, nil)
                            }
                        }
                    }
                    TextField("Voice", text: $store.data.settings.fishVoiceID, prompt: Text("A fish.audio voice link or id"))
                    Text(fishVoiceNote)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Picker("Model", selection: $store.data.settings.fishModel) {
                        Text("Standard, or the free tier when there's no credit").tag("")
                        Text("Free tier only").tag(FishAudio.freeModel)
                    }
                    HStack {
                        Button(isTestingVoice ? "Speaking…" : "Test the voice") {
                            isTestingVoice = true
                            Task {
                                await voice.speak("Good day. All systems are running, and this is how I sound.")
                                isTestingVoice = false
                            }
                        }
                        .disabled(isTestingVoice || !secrets.has(.fishAudioKey))
                        if let problem = voice.lastProblem {
                            Text(problem)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Each reply read aloud is sent to Fish Audio and counted against your Fish Audio account. If it can't be reached, this Mac's voice is used instead.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Controlling the Mac") {
                Toggle("Let Joey see and control the screen", isOn: $store.data.settings.computerUse)
                Toggle("Ask me before every action", isOn: $store.data.settings.approveEveryAction)
                    .disabled(!store.data.settings.computerUse)
                LabeledContent("Accessibility") {
                    permissionControl(granted: canControl) {
                        MacControl.askToControl()
                        MacControl.openPrivacySettings("Privacy_Accessibility")
                    }
                }
                LabeledContent("Screen Recording") {
                    permissionControl(granted: canSee) {
                        MacControl.askToSeeScreen()
                        MacControl.openPrivacySettings("Privacy_ScreenCapture")
                    }
                }
                Text("Joey always asks before sending, deleting, buying or submitting anything, never types passwords or payment details, and stops when you press Esc. macOS forgets these two permissions whenever the app is rebuilt in Xcode.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                // Joey knows which app you're in (Services/JoeyNow.swift).
                JoeyNowSettings()
                // "Joey, what's this?" through the camera (Services/JoeyVision.swift).
                JoeyVisionSettings()
                // "Find it in my files" (Services/JoeyFiles.swift).
                JoeyFilesSettings()
                // Joey writes emails, sent after you approve (Services/JoeyEmail.swift).
                JoeyEmailSettings()
                // "Set a pasta timer for 12 minutes" (Services/JoeyTimers.swift).
                JoeyTimersSettings()
                // Timers under the standby clock and in ⌘K (Services/JoeyTimersMore.swift).
                JoeyTimersMoreSettings()
                // "Pasta" = 12 min, so "Joey, pasta timer" needs no minutes (Services/JoeyTimerPresets.swift).
                JoeyTimerPresetsSettings()
                // "Joey, let's breathe" (Services/JoeyBreathe.swift).
                JoeyBreatheSettings()
                // Scratchpad, clipboard, gentle reminders and exact answers (Services/JoeyExtraTools.swift).
                JoeyExtraToolsSettings()
                JoeyToolboxSettings()
            }
            Section("Full-screen Joey look") {
                // Standby clock, edge glow and maps (Views/Joey/JarvisStage.swift).
                JarvisStageSettingsView()
            }
            Section("Personality") {
                // Joey or the Focus coach (Services/JoeyPersona.swift).
                JoeyPersonaSettings()
                TextEditor(text: $store.data.settings.persona)
                    .font(.callout)
                    .frame(minHeight: 120)
                HStack {
                    Text(store.data.settings.persona.isEmpty ? "Using the built-in personality." : "Using your own wording.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Use the built-in one") {
                        store.data.settings.persona = ""
                    }
                    .disabled(store.data.settings.persona.isEmpty)
                }
            }
            Section("Memory and conversation") {
                LabeledContent("Things remembered", value: "\(store.data.memory.count)")
                JoeyQuickSettings()
                ChatCopySettings()
                Button("Clear the conversation") {
                    joey.clearConversation()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            canControl = MacControl.canControl
            canSee = MacControl.canSeeScreen
        }
    }

    private var fishVoiceNote: String {
        guard let id = FishVoice.id(from: store.data.settings.fishVoiceID) else {
            return "That doesn't look like a Fish Audio voice. Paste the link from the voice's page on fish.audio."
        }
        return id == FishVoice.defaultID ? "Using the Jarvis voice you chose." : "Using voice \(id.prefix(8))…"
    }

    @ViewBuilder
    private func permissionControl(granted: Bool, fix: @escaping () -> Void) -> some View {
        if granted {
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
        } else {
            Button("Allow…", action: fix)
        }
    }
}


/// Shows when data was last saved to the account, with a button to sync now.
struct SyncRow: View {
    @ObservedObject private var sync = CloudSync.shared
    @State private var busy = false

    var body: some View {
        LabeledContent("Saved to your account") {
            HStack(spacing: 8) {
                Text(sync.lastSynced.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet")
                    .foregroundStyle(.secondary)
                Button(busy ? "Syncing…" : "Sync now") {
                    busy = true
                    Task { await sync.syncNow(); busy = false }
                }
                .disabled(busy)
            }
        }
        .help(sync.status.isEmpty ? "Tasks, habits, goals, journal, Joey's memory, chats and settings follow your account to any Mac you sign in on." : sync.status)
    }
}

/// Settings, Joey, account: join the iPhone's tasks, habits and journal into this Mac's (CloudSync).
struct SyncMergeToggle: View {
    @AppStorage("sync.merge") private var on = true

    var body: some View {
        Toggle(isOn: $on) {
            Text("Sync tasks, habits and journal with the iPhone")
            Text("Every minute, changes made in the iPhone app (even while this Mac was off) are joined into this Mac's, item by item. Off: the account's copy is only taken when Life Dashboard opens.")
        }
    }
}
