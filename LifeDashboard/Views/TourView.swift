import SwiftUI

/// The first-run tour. It fills the whole screen (the window goes full screen while it runs)
/// and moves through every screen in turn, with the real screen faintly behind, a big demo of
/// what each one does and a list of every stop down the side. Skip ends it at any point. It
/// opens by itself the first time the dashboard appears after downloading and signing up, and
/// again from Go, Take the Tour.
@MainActor
final class Tour: ObservableObject {
    static let shared = Tour()

    @Published private(set) var isShowing = false
    @Published private(set) var index = 0

    private static let seenKey = "tour.seen"
    /// Whether the tour put the window into full screen, so it only takes it out of what it did.
    private var madeFullScreen = false

    private init() {}

    let steps = TourStep.all
    var step: TourStep { steps[index] }
    var isFirst: Bool { index == 0 }
    var isLast: Bool { index == steps.count - 1 }

    func startIfFirstTime() {
        guard !UserDefaults.standard.bool(forKey: Tour.seenKey), !isShowing else { return }
        // A moment for the window to settle before the card slides in.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            Tour.shared.start()
        }
    }

    func start() {
        index = 0
        withAnimation(.spring(duration: 0.45)) { isShowing = true }
        showPane()
        enterFullScreen()
    }

    func next() {
        guard !isLast else {
            finish()
            return
        }
        index += 1
        showPane()
    }

    func back() {
        guard !isFirst else { return }
        index -= 1
        showPane()
    }

    func go(to position: Int) {
        guard steps.indices.contains(position) else { return }
        index = position
        showPane()
    }

    /// Skip and Finish both end it for good; it can be opened again from the Go menu.
    func finish() {
        UserDefaults.standard.set(true, forKey: Tour.seenKey)
        withAnimation(.spring(duration: 0.35)) { isShowing = false }
        Router.shared.pane = .home
        leaveFullScreen()
    }

    // MARK: Full screen

    private var mainWindow: NSWindow? {
        NSApp.windows.first { window in
            !(window is KeyableWindow) && !(window is NSPanel) && window.canBecomeMain
                && (window.identifier?.rawValue.hasPrefix("main") == true || window.title == "Life Dashboard" || window.isMainWindow)
        }
    }

    private func enterFullScreen() {
        guard let window = mainWindow, !window.styleMask.contains(.fullScreen) else { return }
        madeFullScreen = true
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
    }

    private func leaveFullScreen() {
        guard madeFullScreen else { return }
        madeFullScreen = false
        guard let window = mainWindow, window.styleMask.contains(.fullScreen) else { return }
        // Let the tour fade first.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            window.toggleFullScreen(nil)
        }
    }

    private func showPane() {
        withAnimation(.snappy) { Router.shared.pane = step.pane }
    }
}

// MARK: - The steps

struct TourStep: Identifiable {
    enum Demo {
        /// Items appear one by one and get ticked off.
        case checklist([String])
        /// A ring fills up, with a label in the middle.
        case ring(String)
        /// A short back-and-forth, as chat bubbles.
        case chat([String])
        /// Cards fan in, one after another.
        case cards([(symbol: String, text: String)])
        /// A small bar chart grows.
        case bars([String])
    }

    let pane: Pane
    let title: String
    let text: String
    let tips: [String]
    let demo: Demo
    /// Something the card can do right now to show the feature for real.
    var tryIt: (label: String, action: @MainActor () -> Void)? = nil

    var id: String { pane.rawValue }

    static let all: [TourStep] = [
        TourStep(
            pane: .home,
            title: "Welcome to Life Dashboard",
            text: "Your day, your habits, your Mac and Joey, your assistant, all in one place. This tour shows each screen for a few seconds. Skip it any time.",
            tips: ["Use ⌘0 to come back Home from anywhere.", "The sidebar groups everything into Build, Reflect, Connected and This Mac."],
            demo: .cards([("sun.horizon.fill", "Today"), ("checklist", "Tasks"), ("circle.hexagongrid.circle.fill", "Joey"), ("switch.2", "Control")])
        ),
        TourStep(
            pane: .today,
            title: "Today",
            text: "Everything about today on one screen: your list, your calendar, the habits that are due and a quick check-in on how you feel.",
            tips: ["Events come from the Mac's Calendar app once you allow it.", "Tick things off right here."],
            demo: .checklist(["Morning walk", "Reply to Robyn", "Gym at 6pm"])
        ),
        TourStep(
            pane: .morning,
            title: "Morning",
            text: "Your morning routine. Press Start my morning and it walks you through one step at a time, with timers, Joey's brief read out if you like, and a streak to keep going. Joey suggests steps that suit you.",
            tips: ["⌘K, then \"Start my morning\", from anywhere.", "A reminder pops up when your morning starts, if you haven't begun."],
            demo: .checklist(["Drink a glass of water", "Move for 10 minutes", "Joey's morning brief"])
        ),
        TourStep(
            pane: .joey,
            title: "Joey",
            text: "Ask Joey anything by typing or holding the mic. Joey knows your tasks, habits and calendar, and can control the Mac when you let it.",
            tips: ["⇧⌘J opens Joey from anywhere.", "⌘. stops Joey mid-sentence."],
            demo: .chat(["What's on today?", "Two meetings and the gym at 6. Want a reminder at 5:30?", "Yes please"])
        ),
        TourStep(
            pane: .aboutMe,
            title: "About You",
            text: "Joey learns who you are by \(JoeyWords.himself): from your conversations and, if you switch them on, your calendar, Gmail and how you use your Mac. Confirm, fix or remove anything, and he writes himself lessons from his mistakes.",
            tips: ["Joey sometimes has a question for you at the top of the screen.", "Everything learned stays on this Mac."],
            demo: .cards([("person.text.rectangle.fill", "Learns"), ("checkmark.seal.fill", "You confirm"), ("lightbulb.fill", "Gets better")])
        ),
        TourStep(
            pane: .habits,
            title: "Habits",
            text: "Daily habits with streaks and a whole year of history, so you can see them build up.",
            tips: ["Pick which days each habit is due.", "Streaks count only the days a habit is due."],
            demo: .checklist(["Drink 8 glasses of water", "Read 20 minutes", "Stretch"])
        ),
        TourStep(
            pane: .gymQuest,
            title: "Gym Quest",
            text: "Training as a game. Log a workout and earn XP, level up your character (your class follows what you train most), and finish daily and weekly quests for bonus XP. Workout steps in Morning count too.",
            tips: ["Tell Joey \"I just did a 5k run\" and \(JoeyWords.he) logs it.", "Beat a best lift or distance for extra XP."],
            demo: .cards([("dumbbell.fill", "Log it"), ("star.fill", "Level up"), ("scroll.fill", "Quests")])
        ),
        TourStep(
            pane: .goals,
            title: "Goals",
            text: "Bigger aims broken into milestones, each tied to an area of your life.",
            tips: ["Tick milestones as you reach them and the progress bar fills."],
            demo: .ring("3 of 5")
        ),
        TourStep(
            pane: .tasks,
            title: "Tasks",
            text: "Everything on your list, sorted by when it's due. Overdue and today's tasks show up in the sidebar badge.",
            tips: ["Give a task a due date to see it on Today."],
            demo: .checklist(["Send invoice", "Book the car service", "Call the bank"])
        ),
        TourStep(
            pane: .focus,
            title: "Focus",
            text: "A timer for deep work with breaks in between, logged against the area of life it was for.",
            tips: ["⇧⌘T starts or pauses the timer from anywhere.", "A running timer stays at the foot of the sidebar."],
            demo: .ring("25:00")
        ),
        TourStep(
            pane: .journal,
            title: "Journal",
            text: "A note and one line of gratitude for each day. Short is fine.",
            tips: ["Look back through earlier days any time."],
            demo: .chat(["Shipped the new Tap In screen.", "Grateful for a quiet morning."])
        ),
        TourStep(
            pane: .metrics,
            title: "Metrics",
            text: "Numbers you want to track over time, like weight, sleep or savings, with charts.",
            tips: ["Add a metric, then log a value whenever you like."],
            demo: .bars(["M", "T", "W", "T", "F"])
        ),
        TourStep(
            pane: .review,
            title: "Review",
            text: "How the last few weeks went, in charts: focus time, habits, mood and more.",
            tips: ["Good for a Sunday look back."],
            demo: .bars(["W1", "W2", "W3", "W4"])
        ),
        TourStep(
            pane: .mail,
            title: "Mail",
            text: "Your Gmail inbox, searchable, without leaving the dashboard.",
            tips: ["Connect Google in Settings to see it here."],
            demo: .cards([("envelope.fill", "Invoice paid"), ("envelope.fill", "Flight on Friday"), ("envelope.open.fill", "Newsletter")])
        ),
        TourStep(
            pane: .music,
            title: "Music",
            text: "Spotify's now playing, the controls, and a history of what you've listened to.",
            tips: ["Modes on the Control screen can start or pause music for you."],
            demo: .cards([("play.fill", "Now playing"), ("forward.fill", "Next"), ("music.note.list", "History")])
        ),
        TourStep(
            pane: .control,
            title: "Control",
            text: "This Mac at arm's length: live stats, one-tap modes that open apps and set the volume, and system shortcuts.",
            tips: ["Make your own modes, like Work or Gaming."],
            demo: .cards([("hammer.fill", "Work"), ("book.fill", "Study"), ("gamecontroller.fill", "Gaming")])
        ),
        TourStep(
            pane: .handMouse,
            title: "Hand Mouse",
            text: "Move the pointer with your hand in front of the camera, and pinch to click.",
            tips: ["Run the calibration once so it fits your desk."],
            demo: .cards([("hand.point.up.left.fill", "Point"), ("hand.pinch.fill", "Pinch to click"), ("hand.raised.fill", "Open hand to pause")])
        ),
        TourStep(
            pane: .projects,
            title: "Projects",
            text: "Your code projects in one list, found in your folders, with a click to open each one.",
            tips: ["Pin the ones you're working on."],
            demo: .cards([("folder.fill", "Life Dashboard"), ("folder.fill", "Portfolio"), ("folder.fill", "Joey's Flights")])
        ),
        TourStep(
            pane: .designs,
            title: "Designs",
            text: "Your recent Figma, Canva and Affinity designs in one list, newest first, with a click to open each one.",
            tips: ["Pin the ones you're working on.", "Canva designs you open in the Canva tab show up here too."],
            demo: .cards([("pencil.and.outline", "Figma"), ("paintpalette.fill", "Canva"), ("triangle.fill", "Affinity")])
        ),
        TourStep(
            pane: .toolbox,
            title: "Toolbox",
            text: "Little tools in one place: interval timers, alarms, countdowns, a metronome, dice, converters, colour tools, background noise and more.",
            tips: ["Star the ones you use most.", "Timers, the metronome and noise can float above other windows."],
            demo: .cards([("figure.highintensity.intervaltraining", "Intervals"), ("metronome.fill", "Metronome"), ("waveform", "Noise")])
        ),
        TourStep(
            pane: .finds,
            title: "Finds",
            text: "Things you saved from TikTok, each with a link to the real app, product, place or recipe.",
            tips: ["Paste a TikTok link into Claude and say \"save this\".", "Or share a TikTok from your iPhone through Flick."],
            demo: .cards([("app.badge.fill", "Apps"), ("bag.fill", "Products"), ("mappin.and.ellipse", "Places")])
        ),
        TourStep(
            pane: .notes,
            title: "Notes",
            text: "Your Apple Notes inside the dashboard: search them, read them, and write a new one without switching apps.",
            tips: ["The first time, allow Life Dashboard to use Notes.", "⌘K, then \"New note\", from anywhere."],
            demo: .cards([("note.text", "Ideas"), ("note.text", "Shopping"), ("square.and.pencil", "New note")])
        ),
        TourStep(
            pane: .calendar,
            title: "Calendar",
            text: "Your week from Apple Calendar, every calendar in its own colour. Double-click an empty spot to add an event there, and click one to change or delete it. It all syncs to your iPhone.",
            tips: ["⌘K, then \"New event\", from anywhere.", "Ask Joey: \"put lunch with Sam on Friday at 1\"."],
            demo: .cards([("calendar", "This week"), ("calendar.badge.plus", "New event"), ("bell.fill", "Alerts")])
        ),
        TourStep(
            pane: .reminders,
            title: "Reminders",
            text: "Every list from Apple Reminders. Add a reminder in one line, tick them off, and change dates, priority and lists. It all syncs to your iPhone.",
            tips: ["⌘K, then \"New reminder\", from anywhere.", "Ask Joey: \"remind me to call the bank tomorrow at 10\"."],
            demo: .checklist(["Call the bank", "Buy filament", "Book a haircut"])
        ),
        TourStep(
            pane: .contacts,
            title: "Contacts",
            text: "Everyone in Apple Contacts. Search by name, company, email or number, then message, call, FaceTime, email or WhatsApp them in one click. Birthdays coming up are listed here and on the Today screen.",
            tips: ["⌘K and someone's name, from anywhere. ⌘K again on their row to message or call.", "Star people to keep them at the top."],
            demo: .cards([("person.crop.circle.fill", "People"), ("message.fill", "Message"), ("gift.fill", "Birthdays")])
        ),
        TourStep(
            pane: .messages,
            title: "Messages",
            text: "The people you message most, each with a Messages, WhatsApp and Telegram button that opens your chat in one click. Write a message here and it's sent for you.",
            tips: ["⌘K, then \"Message\" and a name, from any app.", "Bring in your starred contacts or WhatsApp favourites in one click."],
            demo: .cards([("message.fill", "Messages"), ("bubble.left.and.bubble.right.fill", "WhatsApp"), ("paperplane.fill", "Telegram")])
        ),
        TourStep(
            pane: .shortcuts,
            title: "Shortcuts",
            text: "Every shortcut you've made, one click away. Anything Shortcuts can do, like Home scenes or Find My, starts from here.",
            tips: ["Pin your favourites to the top.", "⌘K and a shortcut's name runs it from anywhere."],
            demo: .cards([("lightbulb.fill", "Lights on"), ("location.fill", "Find my phone"), ("moon.fill", "Bedtime")])
        ),
        TourStep(
            pane: .homeControl,
            title: "Home Control",
            text: "Your lights and scenes as big buttons, like the Home app. Put shortcuts in a \"Home\" folder in Shortcuts and they show up here; \"Desk Lamp On\" and \"Desk Lamp Off\" become one switch.",
            tips: ["Pick a scene to run when you tap in, and another for when you leave.", "⌘K, then \"Turn on\" and a light, from any app."],
            demo: .cards([("lightbulb.fill", "Desk Lamp"), ("film.fill", "Movie night"), ("moon.stars.fill", "Goodnight")])
        ),
        TourStep(
            pane: .whatsapp,
            title: "WhatsApp",
            text: "Your WhatsApp chats in Life Dashboard. Read them, and send a message without switching apps: it's typed into WhatsApp and sent for you.",
            tips: ["Switch it on once; your chats never leave this Mac.", "Joey can send WhatsApps too if you allow it, and asks every time."],
            demo: .chat(["Running 5 min late", "No worries!"])
        ),
        TourStep(
            pane: .apps,
            title: "Apps",
            text: "Your favourite apps in one place. Open or quit any of them, jump to any Chrome tab, control Spotify and start WhatsApp chats in one click.",
            tips: ["⌘K, then the app's name, opens it from anywhere.", "Right-click a tile to quit the app."],
            demo: .cards([("globe", "Chrome tabs"), ("music.note", "Spotify"), ("message.fill", "WhatsApp")])
        ),
        TourStep(
            pane: .findMy,
            title: "Find My",
            text: "Your iPhone and this Mac on a live map, with your phone's battery and when it was last seen. Ring your phone from here, or use Apple's iCloud Find My without leaving.",
            tips: ["⌘K, then \"Ring my iPhone\", rings it from anywhere.", "Switch sharing on in the iPhone app under More, Find My."],
            demo: .cards([("iphone", "At home"), ("speaker.wave.3.fill", "Ring"), ("icloud.fill", "iCloud")])
        ),
        TourStep(
            pane: .printer,
            title: "Printer",
            text: "Your Bambu Lab printer, live: progress, time left, temperatures, the filament loaded and its camera. Drop sliced files into the queue and print them from here.",
            tips: ["Nothing new starts until you press Plate is clear.", "Ask Joey how the print is going, or check the menu bar."],
            demo: .ring("64%")
        ),
        TourStep(
            pane: .browser,
            title: "Browser",
            text: "A real web browser inside Life Dashboard, with tabs, bookmarks, history and downloads. Your Chrome bookmarks are on the start page.",
            tips: ["⌘T opens a new tab and ⌘L jumps to the address bar.", "You stay signed in to sites between launches."],
            demo: .ring("3 tabs")
        ),
        TourStep(
            pane: .sound,
            title: "Sound",
            text: "Switch between speakers and headphones, set each one's volume and see which apps are playing.",
            tips: ["Each output remembers its own volume."],
            demo: .ring("75")
        ),
        TourStep(
            pane: .cleaner,
            title: "Cleaner",
            text: "Clear app caches, logs and old Xcode build files, and lock the keyboard while you wipe it.",
            tips: ["The mouse still works while the keys are locked, so Unlock is always one click away."],
            demo: .ring("4 GB")
        ),
        TourStep(
            pane: .deck,
            title: "Deck",
            text: "Fifteen buttons per page that open apps, press keys, type text, control music, run modes and Shortcuts.",
            tips: ["Float on top keeps a small deck over every app without taking focus."],
            demo: .ring("15")
        ),
        TourStep(
            pane: .canva,
            title: "Canva",
            text: "Canva's full editor inside Life Dashboard. Sign in once and your designs are here; exports save to Downloads.",
            tips: ["Sign-in windows open on top and close by themselves."],
            demo: .ring("Design")
        ),
        TourStep(
            pane: .tapIn,
            title: "Tap In",
            text: "Tap an NFC tag with your iPhone to come home or leave. Coming home shows a welcome with your apps; leaving locks the screen and watches the desk.",
            tips: ["Set up the iPhone Shortcut on this screen.", "No photos or alerts while your phone is nearby."],
            demo: .checklist(["Tap the tag", "Welcome home, Joey", "Back to work"]),
            tryIt: ("Show me the welcome", { WelcomeWindow.shared.show(awayFor: nil) })
        )
    ]
}

// MARK: - The stage

/// Fills the window while the tour is running.
struct TourOverlay: View {
    @ObservedObject private var tour = Tour.shared

    var body: some View {
        if tour.isShowing {
            TourStage(tour: tour)
                .transition(.opacity)
        }
    }
}

private struct TourStage: View {
    @ObservedObject var tour: Tour
    @State private var glow = false

    var body: some View {
        let step = tour.step
        GeometryReader { geo in
            ZStack {
                // The real screen shows faintly behind, so you can see where you are.
                Rectangle().fill(.ultraThinMaterial)
                Theme.window.opacity(0.55)
                Circle()
                    .fill(Theme.ember.opacity(0.22))
                    .frame(width: 620, height: 620)
                    .blur(radius: 120)
                    .offset(x: glow ? geo.size.width * 0.18 : -geo.size.width * 0.12, y: glow ? -geo.size.height * 0.2 : geo.size.height * 0.05)
                Circle()
                    .fill(Theme.accent.opacity(0.16))
                    .frame(width: 520, height: 520)
                    .blur(radius: 120)
                    .offset(x: glow ? -geo.size.width * 0.25 : geo.size.width * 0.2, y: glow ? geo.size.height * 0.28 : geo.size.height * 0.1)

                VStack(spacing: 0) {
                    topBar
                    HStack(spacing: 0) {
                        if geo.size.width >= 1150 {
                            stepList
                                .frame(width: 250)
                                .padding(.leading, 28)
                        }
                        Spacer(minLength: 32)
                        content(step, wide: geo.size.width >= 980)
                            .id(step.id)
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .move(edge: .leading).combined(with: .opacity)))
                        Spacer(minLength: 32)
                    }
                    .frame(maxHeight: .infinity)
                    bottomBar
                }
            }
        }
        .ignoresSafeArea()
        .animation(.spring(duration: 0.5), value: tour.index)
        .onAppear {
            withAnimation(.easeInOut(duration: 10).repeatForever(autoreverses: true)) { glow = true }
        }
    }

    // MARK: Pieces

    private var topBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Label("Life Dashboard tour", systemImage: "sparkles")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.ember)
                Spacer()
                Text("\(tour.index + 1) of \(tour.steps.count)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Skip tour") { tour.finish() }
                    .keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 4) {
                ForEach(tour.steps.indices, id: \.self) { position in
                    Capsule()
                        .fill(position <= tour.index ? Theme.ember : Color.primary.opacity(0.12))
                        .frame(height: 4)
                        .contentShape(Rectangle().inset(by: -6))
                        .onTapGesture { tour.go(to: position) }
                        .help(tour.steps[position].title)
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 40)
    }

    /// Every stop, down the side; click one to jump there.
    private var stepList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(tour.steps.enumerated()), id: \.element.id) { position, item in
                        let current = position == tour.index
                        Button {
                            tour.go(to: position)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: position < tour.index ? "checkmark.circle.fill" : item.pane.symbol)
                                    .foregroundStyle(current ? Color.white : (position < tour.index ? Theme.good : Color.secondary))
                                    .frame(width: 20)
                                Text(item.title)
                                    .lineLimit(1)
                                    .foregroundStyle(current ? Color.white : Color.primary)
                                Spacer(minLength: 0)
                            }
                            .font(.callout.weight(current ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(current ? Theme.ember : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                    }
                }
                .padding(.vertical, 20)
            }
            .scrollIndicators(.never)
            .onChange(of: tour.index) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(tour.step.id, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private func content(_ step: TourStep, wide: Bool) -> some View {
        if wide {
            HStack(alignment: .center, spacing: 56) {
                demoCard(step)
                words(step)
                    .frame(width: 440, alignment: .leading)
            }
        } else {
            VStack(spacing: 32) {
                demoCard(step)
                words(step)
                    .frame(maxWidth: 520, alignment: .leading)
            }
        }
    }

    private func demoCard(_ step: TourStep) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SymbolBadge(symbol: step.pane.symbol, color: Theme.ember, size: 34)
                Text(step.pane.title)
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            TourDemo(demo: step.demo, symbol: step.pane.symbol)
                .scaleEffect(1.55)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 440, height: 320)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.18), radius: 30, y: 14)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private func words(_ step: TourStep) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tour.isFirst ? "WELCOME" : "STEP \(tour.index + 1)")
                .font(.caption.weight(.bold))
                .tracking(1.5)
                .foregroundStyle(Theme.ember)
            Text(step.title)
                .font(.display(tour.isFirst ? 46 : 42, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
            Text(step.text)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(step.tips, id: \.self) { tip in
                    Label(tip, systemImage: "lightbulb.fill")
                        .font(.body)
                        .labelStyle(TipLabelStyle())
                }
            }
            .padding(.top, 4)
            if let tryIt = step.tryIt {
                Button {
                    tryIt.action()
                } label: {
                    Label(tryIt.label, systemImage: "play.circle.fill")
                }
                .controlSize(.large)
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 16) {
            Button {
                tour.back()
            } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .controlSize(.large)
            .disabled(tour.isFirst)
            .keyboardShortcut(.leftArrow, modifiers: [])
            Spacer()
            Text("← → to move  ·  esc to skip")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Button {
                tour.next()
            } label: {
                HStack(spacing: 6) {
                    Text(tour.isLast ? "Start using Life Dashboard" : (tour.isFirst ? "Show me around" : "Next"))
                    Image(systemName: tour.isLast ? "checkmark" : "chevron.right")
                }
                .padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.ember)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            // → moves on too.
            Button("") { tour.next() }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 32)
    }
}

private struct TipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon
                .foregroundStyle(Theme.ember)
                .font(.caption)
            configuration.title
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - The little demos

/// A short looping animation of what the screen does. It starts again each time the step
/// changes, because the card gives each step its own identity.
private struct TourDemo: View {
    let demo: TourStep.Demo
    let symbol: String

    @State private var phase = 0
    @State private var spin = false

    var body: some View {
        ZStack {
            switch demo {
            case .checklist(let items):
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { position, item in
                        HStack(spacing: 10) {
                            Image(systemName: phase > position ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(phase > position ? Theme.good : .secondary)
                                .contentTransition(.symbolEffect(.replace))
                            Text(item)
                                .strikethrough(phase > position, color: .secondary)
                                .foregroundStyle(phase > position ? .secondary : .primary)
                        }
                        .opacity(phase >= position ? 1 : 0.35)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)

            case .ring(let label):
                ZStack {
                    Circle()
                        .stroke(Theme.track, lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: min(1, Double(phase) / 4))
                        .stroke(Theme.ember, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(label)
                        .font(.stat(18))
                }
                .frame(width: 96, height: 96)

            case .chat(let lines):
                VStack(spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { position, line in
                        if phase > position {
                            Text(line)
                                .font(.callout)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(position % 2 == 0 ? Theme.ember.opacity(0.85) : Color.primary.opacity(0.1))
                                )
                                .foregroundStyle(position % 2 == 0 ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity, alignment: position % 2 == 0 ? .trailing : .leading)
                                .transition(.scale(scale: 0.8, anchor: position % 2 == 0 ? .trailing : .leading).combined(with: .opacity))
                        }
                    }
                }
                .lineLimit(2)
                .padding(.horizontal, 16)

            case .cards(let cards):
                HStack(spacing: 10) {
                    ForEach(Array(cards.enumerated()), id: \.offset) { position, card in
                        VStack(spacing: 6) {
                            Image(systemName: card.symbol)
                                .font(.title2)
                                .foregroundStyle(Theme.ember)
                            Text(card.text)
                                .font(.caption)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .frame(width: 78, height: 78)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel))
                        .scaleEffect(phase > position ? 1 : 0.6)
                        .opacity(phase > position ? 1 : 0)
                    }
                }

            case .bars(let labels):
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { position, label in
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Theme.seriesA)
                                .frame(width: 20, height: phase > position ? CGFloat(30 + (position * 37) % 60) : 4)
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(8)
        }
        .task {
            // Plays through, holds for a moment, then starts again.
            while !Task.isCancelled {
                for step in 0...5 {
                    withAnimation(.spring(duration: 0.45)) { phase = step }
                    try? await Task.sleep(for: .milliseconds(650))
                }
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.easeOut(duration: 0.3)) { phase = 0 }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}
