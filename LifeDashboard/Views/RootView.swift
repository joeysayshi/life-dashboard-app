import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case home
    case today, joey, habits, goals, tasks, focus, journal, metrics, review
    case mail, music, control, handMouse, securityCam, projects, apps, tapIn
    case notes, calendar, reminders, contacts, messages, shortcuts, homeControl, whatsapp, findMy, iPhone, printer
    case browser, sound, cleaner, deck, canva, aboutMe, morning, gymQuest, flick, wingman, translate, parcels, weather, designs, finds, toolbox, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .today: return "Today"
        case .joey: return "Joey"
        case .habits: return "Habits"
        case .goals: return "Goals"
        case .tasks: return "Tasks"
        case .journal: return "Journal"
        case .metrics: return "Metrics"
        case .focus: return "Focus"
        case .review: return "Review"
        case .mail: return "Mail"
        case .music: return "Music"
        case .control: return "Control"
        case .handMouse: return "Hand Mouse"
        case .securityCam: return "Security Camera"
        case .projects: return "Projects"
        case .apps: return "Apps"
        case .tapIn: return "Tap In"
        case .notes: return "Notes"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .messages: return "Messages"
        case .shortcuts: return "Shortcuts"
        case .homeControl: return "Home Control"
        case .whatsapp: return "WhatsApp"
        case .findMy: return "Find My"
        case .iPhone: return "iPhone"
        case .printer: return "Printer"
        case .browser: return "Browser"
        case .sound: return "Sound"
        case .cleaner: return "Cleaner"
        case .deck: return "Deck"
        case .canva: return "Canva"
        case .flick: return "Flick"
        case .wingman: return "Wingman"
        case .translate: return "Translate"
        case .parcels: return "Parcels"
        case .weather: return "Weather"
        case .designs: return "Designs"
        case .finds: return "Finds"
        case .toolbox: return "Toolbox"
        case .aboutMe: return "About You"
        case .morning: return "Morning"
        case .gymQuest: return "Gym Quest"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .today: return "sun.horizon.fill"
        case .joey: return "circle.hexagongrid.circle.fill"
        case .habits: return "repeat"
        case .goals: return "flag.fill"
        case .tasks: return "checklist"
        case .journal: return "book.closed.fill"
        case .metrics: return "chart.xyaxis.line"
        case .focus: return "timer"
        case .review: return "chart.bar.fill"
        case .mail: return "envelope.fill"
        case .music: return "music.note"
        case .control: return "switch.2"
        case .handMouse: return "hand.point.up.left.fill"
        case .securityCam: return "video.fill"
        case .projects: return "folder.fill"
        case .apps: return "square.grid.2x2.fill"
        case .tapIn: return "sensor.tag.radiowaves.forward.fill"
        case .notes: return "note.text"
        case .calendar: return "calendar"
        case .reminders: return "checklist.checked"
        case .contacts: return "person.crop.circle.fill"
        case .messages: return "bubble.left.and.bubble.right.fill"
        case .shortcuts: return "square.stack.3d.up.fill"
        case .homeControl: return "homekit"
        case .whatsapp: return "message.fill"
        case .findMy: return "location.circle.fill"
        case .iPhone: return "iphone"
        case .printer: return "cube.fill"
        case .browser: return "globe"
        case .sound: return "speaker.wave.2.fill"
        case .cleaner: return "sparkles"
        case .deck: return "square.grid.3x3.fill"
        case .canva: return "paintpalette.fill"
        case .flick: return "paperplane.fill"
        case .wingman: return "bubble.left.and.text.bubble.right.fill"
        case .translate: return "character.bubble.fill"
        case .parcels: return "shippingbox.fill"
        case .weather: return "cloud.sun.fill"
        case .designs: return "paintbrush.pointed.fill"
        case .finds: return "sparkles.rectangle.stack.fill"
        case .toolbox: return "wrench.and.screwdriver.fill"
        case .aboutMe: return "person.text.rectangle.fill"
        case .morning: return "sunrise.fill"
        case .gymQuest: return "figure.strengthtraining.traditional"
        case .settings: return "gearshape.fill"
        }
    }

    /// One line on what the screen is for, shown on Home.
    var blurb: String {
        switch self {
        case .home: return "Connections and a way into everything."
        case .today: return "Your day at a glance: list, agenda, habits and check-in."
        case .joey: return "Ask for anything by typing or talking."
        case .habits: return "Daily habits, streaks and a year of history."
        case .goals: return "Bigger aims broken into milestones."
        case .tasks: return "Everything on your list, by due date."
        case .focus: return "A timer for deep work, logged by area."
        case .journal: return "A note and a gratitude line for each day."
        case .metrics: return "Numbers you track over time."
        case .review: return "How the last weeks went, in charts."
        case .mail: return "Your Gmail inbox, searchable."
        case .music: return "Spotify: now playing, controls and history."
        case .control: return "Modes, apps and system shortcuts for this Mac."
        case .handMouse: return "Move the pointer with your hand."
        case .securityCam: return "A live look through the camera from your phone, and photos when something moves."
        case .projects: return "Your code projects in one list."
        case .apps: return "Your favourite apps: open them, Chrome tabs, Spotify and WhatsApp chats."
        case .tapIn: return "Tap your NFC tag to come home or leave."
        case .notes: return "Your Apple Notes: read, search and write."
        case .calendar: return "Your week from Apple Calendar: see it, add events and change them."
        case .reminders: return "All your Reminders lists: add, tick off, dates and priorities."
        case .contacts: return "Everyone in Apple Contacts: search, message or call in one click, and birthdays coming up."
        case .messages: return "Your favourite people, one click from a chat in Messages, WhatsApp or Telegram."
        case .shortcuts: return "Run any of your Shortcuts in one click."
        case .homeControl: return "Your lights and scenes as buttons, through Shortcuts, and a scene when you come and go."
        case .whatsapp: return "Your WhatsApp chats, and sending messages, right here."
        case .findMy: return "Your iPhone and Mac on a live map, ring your phone, and iCloud Find My."
        case .iPhone: return "Your iPhone in a window through iPhone Mirroring, and Joey can use it for you."
        case .printer: return "Your Bambu Lab printer: live status, camera and a print queue."
        case .browser: return "A full web browser with tabs, bookmarks and downloads, built in."
        case .sound: return "Speakers, headphones and microphones: switch, set volume, see what's playing."
        case .cleaner: return "Free up space from caches and build files, and lock the keyboard to wipe it."
        case .deck: return "Your own button deck for apps, keys, music, modes and more."
        case .canva: return "Canva, right inside Life Dashboard: design, edit and export."
        case .flick: return "Flick originals between your iPhone and this Mac: they land as papers on your screen."
        case .wingman: return "What to say next: replies from a chat screenshot, openers, bios and advice, in your voice."
        case .translate: return "Offline translation: text, conversations, photos, your screen and whole documents."
        case .parcels: return "Every delivery in one place: where it's up to and when it should arrive."
        case .weather: return "The full forecast: 48 hours, 10 days, rain soon, UV, wind and air quality."
        case .designs: return "Recent Figma, Canva and Affinity designs in one list."
        case .finds: return "Apps, products, places and recipes saved from TikTok, with a link to each."
        case .toolbox: return "Handy tools: interval timers, alarms, a metronome, dice, converters, colours, noise and more."
        case .aboutMe: return "What Joey has learned about you, how sure \(JoeyWords.he) is, and what \(JoeyWords.he) learns from."
        case .morning: return "Your morning routine, one step at a time, with Joey's brief and a streak."
        case .gymQuest: return "Log workouts, earn XP, level up your character and finish quests."
        case .settings: return "Everything Life Dashboard can be set to."
        }
    }

    /// ⌘0 for Home, then ⌘1 ... ⌘9 for the next nine screens.
    var shortcut: KeyEquivalent? {
        if self == .home { return KeyEquivalent("0") }
        let rest = Pane.allCases.filter { $0 != .home }
        guard let index = rest.firstIndex(of: self), index < 9 else { return nil }
        return KeyEquivalent(Character("\(index + 1)"))
    }
}

/// Which screen the main window is showing.
final class Router: ObservableObject {
    static let shared = Router()
    @Published var pane: Pane?

    /// Opens on Home unless Settings says to go straight to Today.
    private init() {
        pane = UserDefaults.standard.string(forKey: "launchPane") == "today" ? .today : .home
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var mail: GmailService
    @EnvironmentObject var secrets: Secrets
    @EnvironmentObject var printer: BambuPrinter

    var body: some View {
        if secrets.has(.anthropicKey) || secrets.has(.accountToken) {
            dashboard
        } else {
            SignInGate()
        }
    }

    private var dashboard: some View {
        NavigationSplitView {
            List(selection: $router.pane) {
                // Groups come from SidebarLayout.groups; screens hidden in Settings, General, Sidebar
                // are left out (they still open from ⌘K), and named groups fold away with their arrow.
                ForEach(SidebarLayout.groups, id: \.title) { group in
                    let panes = group.panes.filter { !hidden.contains($0) || $0 == current }
                    if !panes.isEmpty {
                        if group.title.isEmpty {
                            Section { ForEach(panes) { sidebarRow($0) } }
                        } else {
                            Section(group.title, isExpanded: expanded(group.title)) {
                                ForEach(panes) { sidebarRow($0) }
                            }
                        }
                    }
                }
                Section {
                    sidebarRow(.settings)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 260)
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarProfile()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarTimer()
            }
        } detail: {
            // Screens cross-fade into each other instead of snapping.
            ZStack {
                detail
                    .id(current)
                    .transition(.opacity)
            }
            .animation(.easeOut(duration: 0.18), value: current)
            .navigationTitle(current.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        CommandPalette.shared.toggle()
                    } label: {
                        Label("Search and commands", systemImage: "magnifyingglass")
                    }
                    .help("Search and commands (⌘K)")
                }
            }
        }
        // Colour behind the sidebar, so its Liquid Glass has something to show through.
        .background { SidebarGlassWash() }
        // Offline translation for every screen and for Joey (Services/Translator.swift).
        .background {
            if #available(macOS 15, *) { TranslationHost() }
        }
        // ⌘K: jump anywhere or run anything.
        .overlay {
            CommandPaletteOverlay()
        }
        // The first-run tour, filling the window (which goes full screen while it runs).
        .overlay {
            TourOverlay()
        }
        .onAppear { Tour.shared.startIfFirstTime() }
        .alert("Couldn't save your data", isPresented: saveErrorShown) {
            Button("OK") { store.saveError = nil }
        } message: {
            Text(store.saveError ?? "")
        }
    }

    private var current: Pane { router.pane ?? .home }

    private var saveErrorShown: Binding<Bool> {
        Binding(get: { store.saveError != nil }, set: { if !$0 { store.saveError = nil } })
    }

    private func sidebarRow(_ pane: Pane) -> some View {
        Label(pane.title, systemImage: pane.symbol)
            .badge(badge(for: pane))
            .tag(pane)
            .contextMenu {
                if SidebarLayout.canHide(pane) {
                    Button("Hide from Sidebar") { SidebarLayout.setHidden(pane, true) }
                }
                Button("Choose Sidebar Screens…") {
                    UserDefaults.standard.set("general", forKey: "settingsPane.section")
                    router.pane = .settings
                }
            }
    }

    @AppStorage(SidebarLayout.hiddenKey) private var hiddenRaw = ""
    @AppStorage(SidebarLayout.collapsedKey) private var collapsedRaw = ""

    private var hidden: Set<Pane> { SidebarLayout.panes(in: hiddenRaw) }

    private func expanded(_ title: String) -> Binding<Bool> {
        Binding(
            get: { !SidebarLayout.names(in: collapsedRaw).contains(title) },
            set: { open in
                var names = SidebarLayout.names(in: collapsedRaw)
                if open { names.remove(title) } else { names.insert(title) }
                collapsedRaw = names.sorted().joined(separator: ",")
            })
    }

    private func badge(for pane: Pane) -> Int {
        switch pane {
        case .tasks:
            return store.data.tasks.filter { !$0.isDone && ($0.isOverdue || $0.isDueToday) }.count
        case .habits:
            let today = Date()
            return store.habits(scheduledOn: today).filter { !$0.isDone(on: today) }.count
        case .mail:
            return mail.unreadCount ?? 0
        case .printer:
            return printer.queue.filter { $0.status == .waiting }.count
        case .whatsapp:
            return WhatsAppStore.shared.totalUnread
        case .morning:
            return MorningRoutine.shared.badgeCount
        case .gymQuest:
            return GymQuest.shared.questsReady
        case .reminders:
            // Due today or overdue, the same reminders the Today screen lists.
            return CalendarService.shared.reminders.count
        default:
            return 0
        }
    }

    private var detail: some View {
        PaneScreen(pane: current)
    }
}

// MARK: - Sidebar layout (28 Nov)

/// The sidebar's groups, and which screens Joey has hidden from it (UserDefaults sidebar.hidden,
/// comma-joined raw values) and which groups are folded (sidebar.collapsed, group titles).
/// Hiding only takes a screen out of the sidebar: ⌘K, Joey and links still open it.
enum SidebarLayout {
    static let hiddenKey = "sidebar.hidden"
    static let collapsedKey = "sidebar.collapsed"

    struct Group { let title: String; let panes: [Pane] }

    static let groups: [Group] = [
        Group(title: "", panes: [.home, .today, .morning, .joey, .aboutMe]),
        Group(title: "Build", panes: [.habits, .gymQuest, .goals, .tasks, .focus, .toolbox]),
        Group(title: "Reflect", panes: [.journal, .metrics, .review]),
        Group(title: "Connected", panes: [.mail, .music, .canva, .notes, .calendar, .reminders, .contacts,
                                          .messages, .flick, .wingman, .translate, .parcels, .finds, .weather,
                                          .shortcuts, .homeControl, .whatsapp, .findMy, .iPhone, .printer]),
        Group(title: "This Mac", panes: [.control, .handMouse, .securityCam, .projects, .designs, .apps,
                                         .browser, .sound, .cleaner, .deck, .tapIn]),
    ]

    /// Home and Settings always stay, so there's always a way back.
    static func canHide(_ pane: Pane) -> Bool { pane != .home && pane != .settings }

    static func names(in raw: String) -> Set<String> {
        Set(raw.split(separator: ",").map(String.init))
    }

    static func panes(in raw: String) -> Set<Pane> {
        Set(names(in: raw).compactMap(Pane.init(rawValue:)))
    }

    static func setHidden(_ pane: Pane, _ hide: Bool) {
        guard canHide(pane) || !hide else { return }
        var set = panes(in: UserDefaults.standard.string(forKey: hiddenKey) ?? "")
        if hide { set.insert(pane) } else { set.remove(pane) }
        UserDefaults.standard.set(set.map(\.rawValue).sorted().joined(separator: ","), forKey: hiddenKey)
    }
}

/// Settings, General, "Sidebar": a switch per screen, by group, plus Show all.
struct SidebarSettingsSection: View {
    @AppStorage(SidebarLayout.hiddenKey) private var hiddenRaw = ""

    var body: some View {
        Section {
            ForEach(SidebarLayout.groups, id: \.title) { group in
                DisclosureGroup {
                    ForEach(group.panes.filter(SidebarLayout.canHide)) { pane in
                        Toggle(isOn: Binding(
                            get: { !SidebarLayout.panes(in: hiddenRaw).contains(pane) },
                            set: { SidebarLayout.setHidden(pane, !$0) })) {
                            Label(pane.title, systemImage: pane.symbol)
                        }
                    }
                } label: {
                    let shown = group.panes.filter { !SidebarLayout.panes(in: hiddenRaw).contains($0) }.count
                    Text("\(group.title.isEmpty ? "Main" : group.title): \(shown) of \(group.panes.count) shown")
                }
            }
            if !hiddenRaw.isEmpty {
                Button("Show every screen again") { hiddenRaw = "" }
            }
        } header: {
            Text("Sidebar")
        } footer: {
            Text("Hidden screens still open from ⌘K, Joey and links. You can also right-click a screen in the sidebar to hide it.")
                .foregroundStyle(.secondary)
        }
    }
}

/// A running timer stays visible at the foot of the sidebar from any screen.
private struct SidebarTimer: View {
    @EnvironmentObject var timer: FocusTimer
    @EnvironmentObject var router: Router

    var body: some View {
        if timer.isActive {
            Button {
                router.pane = .focus
            } label: {
                HStack(spacing: 10) {
                    ProgressRing(progress: timer.progress,
                                 color: timer.phase == .focus ? Theme.accent : Theme.good,
                                 lineWidth: 3)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(timer.timeText)
                            .font(.stat(14))
                        Text(timer.status == .paused ? "Paused" : timer.phaseTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
                .glassBackground(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }
}

/// A soft wash of the app's colours behind the whole window (orange top left, blue lower down,
/// a little green): with Liquid Glass on (macOS 26, Settings, General) the sidebar's glass picks
/// it up and glows with it. Pages still draw their own backgrounds over it.
private struct SidebarGlassWash: View {
    @AppStorage(LiquidGlass.key) private var glass = true

    var body: some View {
        if LiquidGlass.isAvailable && glass {
            ZStack {
                Theme.window
                RadialGradient(colors: [Theme.ember.opacity(0.42), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
                RadialGradient(colors: [Theme.seriesA.opacity(0.38), .clear],
                               center: UnitPoint(x: 0.0, y: 0.78), startRadius: 0, endRadius: 560)
                RadialGradient(colors: [Theme.good.opacity(0.22), .clear],
                               center: UnitPoint(x: 0.12, y: 0.42), startRadius: 0, endRadius: 380)
            }
            .ignoresSafeArea()
        }
    }
}
