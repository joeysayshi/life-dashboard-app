import SwiftUI
import AppKit

// MARK: - Ask Joey from the welcome screen

extension Notification.Name {
    /// Sent when "?" is pressed on the welcome screen, to put the cursor in the Ask Joey box.
    static let welcomeFocusAsk = Notification.Name("welcomeFocusAsk")
}

/// The "Ask Joey" block on the welcome screen: type a question, press Return, and Joey's answer
/// shows right there under the box, the same way the ⌘K box asks him. It goes through
/// Assistant.shared like everything else, so it's the same conversation as the Joey screen and he
/// has all his usual tools and checks (anything risky still asks first, with Allow / Don't allow here).
/// Nothing is sent until you press Return or pick a suggestion. The welcome stays up while Joey
/// works and you read. If Joey needs to take control of the Mac, the welcome steps aside.
/// Switched on and off (and moved) on the Tap In screen, "Customise the welcome screen".
/// Mac-only settings: UserDefaults welcome.askSpeak (read answers aloud, off) and
/// welcome.askSuggestions (show starter questions, on), welcome.askWeekly (the week question on
/// Sundays and Mondays, on), welcome.askMonthly (the last-month question on the 1st and 2nd, on),
/// welcome.askYearly (the year question on 31 Dec and 1 Jan, on), welcome.askTonight ("What ends
/// tonight?" on Sunday evening while an area goal run is at risk, on; Views/Today/FocusAreaGoalTonightAsk.swift),
/// welcome.askAreaMusic ("Music for Mind?" when an area has saved songs but no music of its own, on;
/// TapIn/WelcomeAskAreaMusic.swift), welcome.askSongOfYear ("Song of 2026?" from 20 Dec to 14 Jan, on;
/// TapIn/WelcomeAskSongOfYear.swift), welcome.askTimer ("Pasta timer?" when a saved timer is usually
/// started around now, off; TapIn/WelcomeAskTimer.swift).
struct WelcomeAskRow: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var joey = Assistant.shared
    /// Closes the welcome screen (used by "Open Joey", and when Joey takes over the Mac).
    let close: () -> Void

    @AppStorage("welcome.askSpeak") private var speak = false
    @AppStorage("welcome.askSuggestions") private var showSuggestions = true
    @AppStorage("welcome.askWeekly") private var weeklyStarter = true
    @ObservedObject private var weekly = WeeklyAsk.shared
    @AppStorage("welcome.askMonthly") private var monthlyStarter = true
    @ObservedObject private var monthly = MonthlyReview.shared
    @AppStorage("welcome.askYearly") private var yearlyStarter = true
    @ObservedObject private var yearly = YearlyReview.shared
    @ObservedObject private var yearlyAsk = YearlyAsk.shared
    // For "Music for Mind?" (TapIn/WelcomeAskAreaMusic.swift): watched so the chip comes and goes.
    @ObservedObject private var areaMusic = FocusMusicAreas.shared
    @ObservedObject private var savedSongs = FocusMusicSaved.shared
    @ObservedObject private var focusMusic = FocusMusic.shared
    @AppStorage(WelcomeAskAreaMusic.starterKey) private var areaMusicStarterOn = true
    @AppStorage(WelcomeAskAreaMusic.skippedKey) private var areaMusicSkipped = ""
    // For "Song of 2026?" (TapIn/WelcomeAskSongOfYear.swift): watched so the chip comes and goes.
    @ObservedObject private var playedSongs = FocusMusicPlayed.shared
    @AppStorage(WelcomeAskSongOfYear.starterKey) private var songOfYearStarterOn = true
    @AppStorage(WelcomeAskSongOfYear.closedKey) private var songOfYearClosed = ""
    @AppStorage(FocusMusicYearlyJoey.key) private var songOfYearJoeyOn = true
    // For "Pasta timer?" (TapIn/WelcomeAskTimer.swift): watched so the chip comes and goes.
    @ObservedObject private var timerPresets = JoeyTimerPresets.shared
    @ObservedObject private var runningTimers = JoeyTimers.shared
    @AppStorage(WelcomeAskTimer.starterKey) private var timerStarterOn = false
    @AppStorage(WelcomeAskTimer.skippedKey) private var timerSkipped = ""
    @AppStorage(WelcomeAskTimer.notTodayKey) private var timerNotToday = ""
    @AppStorage(JoeyTimerPresets.key) private var timerPresetsOn = false
    @State private var text = ""
    /// The first question asked from here this time, so only this little thread shows.
    @State private var threadStart: UUID?
    /// True when Joey was already busy with something else and the question wasn't sent.
    @State private var joeyWasBusy = false
    @FocusState private var focused: Bool

    /// A few questions to start from, so one click asks.
    static let suggestions: [(text: String, symbol: String)] = [
        ("What's on today?", "calendar"),
        ("What should I focus on first?", "scope"),
        ("Anything important in my email?", "envelope"),
        ("What did I get done yesterday?", "checkmark.circle"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Ask Joey")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    speak.toggle()
                    if !speak { VoiceOutput.shared.stop() }
                } label: {
                    Label(speak ? "Reading aloud" : "Read aloud", systemImage: speak ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(speak ? Theme.accent : Color.secondary)
                .help(speak ? "Joey reads his answers out loud. Click to stop." : "Joey's answers show here quietly. Click to have them read out loud too.")
                Button(action: openJoey) {
                    Label("Open Joey", systemImage: Pane.joey.symbol)
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Carry on the conversation on the Joey screen")
            }

            inputBox

            if thread.isEmpty && !joeyWasBusy {
                if showSuggestions {
                    HStack(spacing: 10) {
                        // On 31 Dec and 1 Jan the year question comes first, in the accent colour.
                        if let year = yearStarter {
                            WelcomeAskChip(text: year.text, symbol: "sparkles",
                                           help: year.help, highlighted: true) {
                                ask(year.text)
                            }
                        }
                        // From 20 Dec to 14 Jan, "Song of 2026?" in the colour of the area the song played in most.
                        if let song = songOfYearStarter {
                            WelcomeAskChip(text: song.text, symbol: "star.fill",
                                           help: song.help, highlighted: true, tint: song.color) {
                                ask(song.question)
                            }
                            .contextMenu {
                                Button("Ask Joey: \(song.question)") { ask(song.question) }
                                Button("Your year") { openReview() }
                                Divider()
                                Button("Not this year") { WelcomeAskSongOfYear.close(song.year) }
                            }
                        }
                        // On Sunday evening, while an area goal run would end at midnight, "What ends tonight?" comes first, in amber.
                        if tonightStarter {
                            WelcomeAskChip(text: FocusAreaGoalTonightAsk.question, symbol: "target",
                                           help: FocusAreaGoalTonightAsk.starterHelp(), highlighted: true,
                                           tint: Theme.ember) {
                                ask(FocusAreaGoalTonightAsk.question)
                            }
                        }
                        // On the 1st and 2nd the last-month question comes next, in the accent colour.
                        if let month = monthStarter {
                            WelcomeAskChip(text: month.text, symbol: "calendar.badge.checkmark",
                                           help: month.help, highlighted: true) {
                                ask(month.text)
                            }
                        }
                        // On Sundays and Mondays the week question comes next, in the accent colour.
                        if let week = weekStarter {
                            WelcomeAskChip(text: week.text, symbol: "calendar.badge.clock",
                                           help: week.help, highlighted: true) {
                                ask(week.text)
                            }
                        }
                        // When an area has saved songs but no music of its own, "Music for Mind?" in its colour.
                        if let area = areaMusicStarter {
                            WelcomeAskChip(text: WelcomeAskAreaMusic.chipText(area), symbol: "music.note",
                                           help: WelcomeAskAreaMusic.help(area), highlighted: true,
                                           tint: area.color) {
                                ask(WelcomeAskAreaMusic.question(area))
                            }
                            .contextMenu {
                                Button("Use my saved \(area.title) songs") { ask(WelcomeAskAreaMusic.question(area)) }
                                Button("Show the music choices") { openFocus() }
                                Divider()
                                Button("Not for \(area.title)") { WelcomeAskAreaMusic.skip(area) }
                            }
                        }
                        // When a saved timer is usually started around now, "Pasta timer?" in timer orange.
                        if let timer = timerStarter {
                            WelcomeAskChip(text: timer.chipText, symbol: "timer",
                                           help: timer.help, highlighted: true, tint: Theme.ember) {
                                ask(timer.question)
                            }
                            .contextMenu {
                                Button("Ask Joey: \(timer.question)") { ask(timer.question) }
                                Button("Start it now · \(JoeyTimers.lengthText(timer.preset.seconds))") {
                                    JoeyTimerChips.start(timer.preset)
                                    WelcomeWindow.shared.stayOpen()
                                }
                                Divider()
                                Button("Not today") { WelcomeAskTimer.notToday(timer.preset) }
                                Button("Never suggest \(timer.name)") { WelcomeAskTimer.skip(timer.preset) }
                            }
                        }
                        ForEach(starterIndices, id: \.self) { index in
                            let suggestion = WelcomeAskRow.suggestions[index]
                            WelcomeAskChip(text: suggestion.text, symbol: suggestion.symbol) {
                                ask(suggestion.text)
                            }
                        }
                    }
                }
                Text("Press ? to ask. Return sends; Esc leaves the box.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                answers
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: thread.count)
        .onReceive(NotificationCenter.default.publisher(for: .welcomeFocusAsk)) { _ in
            focused = true
        }
        // Keep the welcome up while Joey is working and answering.
        .onChange(of: store.data.chat.count) { _, _ in
            if threadStart != nil { WelcomeWindow.shared.stayOpen() }
        }
        .onChange(of: joey.isBusy) { _, _ in
            if threadStart != nil { WelcomeWindow.shared.stayOpen() }
        }
        // Joey can't use the mouse and keys with the welcome in the way.
        .onChange(of: joey.isControllingMac) { _, controlling in
            if controlling, threadStart != nil { close() }
        }
    }

    // MARK: Pieces

    private var inputBox: some View {
        HStack(spacing: 12) {
            Image(systemName: Pane.joey.symbol)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            TextField(thread.isEmpty ? "Ask Joey anything…" : "Ask a follow-up…", text: $text)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($focused)
                .onSubmit { ask(text) }
                .onChange(of: text) { _, _ in WelcomeWindow.shared.stayOpen() }
                .accessibilityLabel("Ask Joey")
            if waitingForJoey || (joey.isBusy && threadStart != nil) {
                Button {
                    joey.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .help("Stop Joey")
            } else if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Ask") { ask(text) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .help("Or press Return")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(focused ? 0.1 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(focused ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .onTapGesture { focused = true }
    }

    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if joeyWasBusy {
                            Label("Joey is busy with something else. Press Return to try again in a moment.",
                                  systemImage: "hourglass")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(thread) { line in
                            WelcomeAskLine(line: line)
                        }
                        if waitingForJoey {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(joey.activity.isEmpty ? "Thinking" : joey.activity)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 38)
                        }
                        if let approval = joey.approval, !joey.isControllingMac {
                            HStack(spacing: 10) {
                                Image(systemName: "hand.raised.fill")
                                    .foregroundStyle(Theme.ember)
                                Text(approval.message)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Don't allow") { joey.resolveApproval(false) }
                                Button("Allow") { joey.resolveApproval(true) }
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.ember.opacity(0.12)))
                        }
                        Color.clear.frame(height: 1).id("welcome.ask.end")
                    }
                    .padding(16)
                }
                .frame(maxHeight: 280)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .onChange(of: store.data.chat.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("welcome.ask.end", anchor: .bottom) }
                }
                .onChange(of: waitingForJoey) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("welcome.ask.end", anchor: .bottom) }
                }
            }

            HStack(spacing: 14) {
                if let answer = thread.last(where: { $0.role == .joey }) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(answer.text, forType: .string)
                    } label: {
                        Label("Copy answer", systemImage: "doc.on.doc")
                    }
                    // Just the list, when the answer has one (Views/Joey/ChatCopy.swift).
                    ChatCopyButtons(text: answer.text, listOnly: true)
                    if !speak {
                        Button {
                            Task { await VoiceOutput.shared.speak(answer.text) }
                        } label: {
                            Label("Read it to me", systemImage: "speaker.wave.2")
                        }
                    }
                }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        threadStart = nil
                        joeyWasBusy = false
                    }
                    focused = true
                } label: {
                    Label("New question", systemImage: "plus.bubble")
                }
                .disabled(waitingForJoey)
                .help("Clears this box only; the conversation is still on the Joey screen")
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: The week question

    /// "How did my week go?" on a Sunday (the week is wrapping up) or "How did last week go?" on a
    /// Monday (the same week the Review card opens on), so one click gets Joey's weekly recap from
    /// the "Your week" numbers (Views/WeeklyAsk.swift). Only on those two days, only when Joey can
    /// read your week, and it can be switched off in "Customise the welcome screen".
    private var weekStarter: (text: String, help: String)? {
        guard weeklyStarter, weekly.isOn else { return nil }
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard weekday == 1 || weekday == 2 else { return nil }   // Sunday is 1, Monday is 2
        let back = weekly.defaultWeeksBack
        let start = Calendar.current.date(byAdding: .day, value: -7 * back, to: WeeklyReview.weekStart())
            ?? WeeklyReview.weekStart()
        let help = "Joey sums up \(WeeklyReview.rangeText(start)) from the \u{201C}Your week\u{201D} card on Review: focus, habits, tasks and how it compares with the week before"
        return (WeeklyAsk.question(weeksBack: back, start: start), help)
    }

    // MARK: The "ends tonight" question

    /// "What ends tonight?" on Sunday evening while an area goal run would end at midnight, so one
    /// click gets Joey's answer and his offer to start the block that saves the longest run
    /// (Views/Today/FocusAreaGoalTonightAsk.swift, the get_runs_ending_tonight tool). Switched off in
    /// "Customise the welcome screen" or with Joey's switch on the Focus screen's Area goals panel.
    private var tonightStarter: Bool {
        FocusAreaGoalTonightAsk.starterShows()
    }

    // MARK: The month question

    /// "How did last month go?" on the 1st and 2nd of the month, so one click gets Joey's look back
    /// at the month just finished from the "Your month" numbers (Views/MonthlyReview.swift, the
    /// get_month tool). Only on those two days, only when the "Your month" card is on and Joey can
    /// read your months, and it can be switched off in "Customise the welcome screen".
    private var monthStarter: (text: String, help: String)? {
        guard monthlyStarter, monthly.isOn, monthly.joeyCanRead else { return nil }
        let day = Calendar.current.component(.day, from: Date())
        guard day == 1 || day == 2 else { return nil }
        let start = MonthlyReview.monthStart(monthsBack: 1)
        let help = "Joey sums up \(MonthlyReview.name(start)) from the \u{201C}Your month\u{201D} card on Review: focus, habits, tasks, mood and how it compares with the month before"
        return (MonthlyReview.question(monthsBack: 1, start: start, compare: false), help)
    }

    // MARK: The year question

    /// "How did my year go?" on 31 December (the year is wrapping up, the same day as the yearly
    /// review notification) or "How did last year (2026) go?" on 1 January (the same year the
    /// Review card opens on in January), so one click gets Joey's look back at the year from the
    /// "Your year" numbers (Views/YearlyAsk.swift, the get_year tool). Only on those two days, only
    /// when the "Your year" card is on and Joey can read your years, and it can be switched off in
    /// "Customise the welcome screen".
    private var yearStarter: (text: String, help: String)? {
        guard yearlyStarter, yearly.isOn, yearlyAsk.joeyCanRead else { return nil }
        let parts = Calendar.current.dateComponents([.month, .day], from: Date())
        let back: Int
        switch (parts.month, parts.day) {
        case (12?, 31?): back = 0
        case (1?, 1?): back = 1
        default: return nil
        }
        let start = YearlyReview.yearStart(yearsBack: back)
        let help = "Joey sums up \(YearlyReview.name(start)) from the \u{201C}Your year\u{201D} card on Review: focus, habits, tasks, mood, month by month and how it compares with the year before"
        return (YearlyAsk.question(yearsBack: back, start: start, compare: false), help)
    }

    // MARK: The area music offer

    /// The area offered by "Music for Mind?", or nil (TapIn/WelcomeAskAreaMusic.swift). Reads the
    /// watched switches above so SwiftUI redraws when they change.
    private var areaMusicStarter: LifeArea? {
        _ = (areaMusicSkipped, areaMusic.choices.count, savedSongs.songs.count, focusMusic.isOn)
        guard showSuggestions, areaMusicStarterOn else { return nil }
        return WelcomeAskAreaMusic.area()
    }

    // MARK: The song of the year

    /// "Song of 2026?" around New Year, or nil (TapIn/WelcomeAskSongOfYear.swift). Reads the
    /// watched switches above so SwiftUI redraws when they change.
    private var songOfYearStarter: WelcomeAskSongOfYear.Starter? {
        _ = (playedSongs.blocks.count, playedSongs.isOn, songOfYearStarterOn, songOfYearClosed, songOfYearJoeyOn)
        guard showSuggestions else { return nil }
        return WelcomeAskSongOfYear.starter()
    }

    // MARK: The usual timer

    /// The saved timer usually started around now, or nil (TapIn/WelcomeAskTimer.swift). Reads the
    /// watched lists and switches above so SwiftUI redraws when they change.
    private var timerStarter: WelcomeAskTimer.Starter? {
        _ = (timerPresets.presets.count, runningTimers.items.count, timerStarterOn, timerSkipped, timerNotToday, timerPresetsOn)
        guard showSuggestions else { return nil }
        return WelcomeAskTimer.starter()
    }

    /// The usual starters to show. Each highlighted question (the year's, the month's, the week's)
    /// makes the last usual one step aside, so the row stays four chips on one line.
    private var starterIndices: [Int] {
        let all = Array(WelcomeAskRow.suggestions.indices)
        let extra = (yearStarter == nil ? 0 : 1) + (monthStarter == nil ? 0 : 1) + (weekStarter == nil ? 0 : 1)
            + (tonightStarter ? 1 : 0) + (areaMusicStarter == nil ? 0 : 1) + (songOfYearStarter == nil ? 0 : 1)
            + (timerStarter == nil ? 0 : 1)
        return Array(all.dropLast(extra))
    }

    // MARK: Asking

    /// Everything said since the first question asked from here.
    private var thread: [ChatLine] {
        guard let threadStart, let index = store.data.chat.firstIndex(where: { $0.id == threadStart }) else { return [] }
        return Array(store.data.chat[index...])
    }

    /// Whether the latest question from here still has no answer.
    private var waitingForJoey: Bool {
        joey.isBusy && thread.last?.role == .user
    }

    /// Sends the question to Joey. If he's already working on something else, nothing is sent
    /// and the box says so (the text stays so Return can try again).
    private func ask(_ raw: String) {
        let asked = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return }
        let before = store.data.chat.last?.id
        joey.send(asked, speak: speak)
        let after = store.data.chat.last?.id
        joeyWasBusy = (after == before)
        if !joeyWasBusy {
            if threadStart == nil { threadStart = after }
            text = ""
        } else {
            text = asked
        }
        focused = true
        WelcomeWindow.shared.stayOpen()
    }

    /// Opens the Review screen, where the "Your year" card has the year's songs.
    private func openReview() {
        Router.shared.pane = .review
        close()
        TapIn.openMainWindow()
    }

    /// Opens the Focus screen, where "Music while focusing" has the area choices.
    private func openFocus() {
        Router.shared.pane = .focus
        close()
        TapIn.openMainWindow()
    }

    private func openJoey() {
        Router.shared.pane = .joey
        close()
        TapIn.openMainWindow()
    }
}

/// One starter question. The whole chip is the button.
private struct WelcomeAskChip: View {
    let text: String
    let symbol: String
    /// Hover text; nil says "Ask Joey: …".
    var help: String? = nil
    /// Tinted with the accent colour (the week question on Sundays and Mondays).
    var highlighted = false
    /// The highlight colour; the accent unless given (amber for "What ends tonight?").
    var tint: Color? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let color = tint ?? Theme.accent
        return Button(action: action) {
            Label(text, systemImage: symbol)
                .font(.callout)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(highlighted ? color : Color.primary)
                .background(Capsule().fill(highlighted
                                           ? color.opacity(hovering ? 0.24 : 0.14)
                                           : Color.primary.opacity(hovering ? 0.12 : 0.06)))
                .overlay(Capsule().strokeBorder(highlighted ? color.opacity(0.4) : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help ?? "Ask Joey: \(text)")
    }
}

/// One line of the little conversation under the box.
private struct WelcomeAskLine: View {
    let line: ChatLine

    var body: some View {
        switch line.role {
        case .user:
            Text(line.text)
                .font(.body.weight(.semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        case .joey:
            HStack(alignment: .top, spacing: 10) {
                SymbolBadge(symbol: Pane.joey.symbol, color: Theme.accent, size: 28)
                VStack(alignment: .leading, spacing: 6) {
                    PaletteView.rich(line.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !line.tools.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(line.tools, id: \.self) { tool in
                                Text(Assistant.label(for: tool))
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.track))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        case .note:
            Text(line.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 38)
        }
    }
}

/// The Ask Joey switches inside "Customise the welcome screen" on the Tap In screen.
struct WelcomeAskSettings: View {
    @AppStorage("welcome.askSuggestions") private var showSuggestions = true
    @AppStorage("welcome.askSpeak") private var speak = false
    @AppStorage("welcome.askWeekly") private var weeklyStarter = true
    @AppStorage("welcome.askMonthly") private var monthlyStarter = true
    @AppStorage("welcome.askYearly") private var yearlyStarter = true
    @AppStorage(FocusAreaGoalTonightAsk.starterKey) private var tonightStarter = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Ask Joey")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle(isOn: $showSuggestions) {
                Label("Show starter questions", systemImage: "text.bubble")
            }
            Toggle(isOn: $weeklyStarter) {
                Label("\u{201C}How did my week go?\u{201D} on Sundays and Mondays", systemImage: "calendar.badge.clock")
            }
            .disabled(!showSuggestions)
            .help("Adds the week question first among the starters on Sundays and Mondays. Needs \u{201C}Joey can read your week\u{201D} on the Review screen's \u{201C}Your week\u{201D} card.")
            Toggle(isOn: $monthlyStarter) {
                Label("\u{201C}How did last month go?\u{201D} on the 1st and 2nd", systemImage: "calendar.badge.checkmark")
            }
            .disabled(!showSuggestions)
            .help("Adds the last-month question first among the starters on the 1st and 2nd of each month. Needs the \u{201C}Your month\u{201D} card and \u{201C}Joey can read your months\u{201D} on the Review screen.")
            Toggle(isOn: $yearlyStarter) {
                Label("\u{201C}How did my year go?\u{201D} on 31 Dec and 1 Jan", systemImage: "sparkles")
            }
            .disabled(!showSuggestions)
            .help("Adds the year question first among the starters on 31 December (this year) and 1 January (the year just finished). Needs the \u{201C}Your year\u{201D} card and \u{201C}Joey can read your years\u{201D} on the Review screen.")
            Toggle(isOn: $tonightStarter) {
                Label("\u{201C}What ends tonight?\u{201D} on Sunday evening", systemImage: "target")
            }
            .disabled(!showSuggestions)
            .help("Adds the question first among the starters, in amber, on Sunday evening while an area goal run would end at midnight. Joey says how much is left and offers a block to save it. Needs \u{201C}Joey can answer \u{201C}what ends tonight?\u{201D}\u{201D} on the Focus screen's Area goals panel.")
            WelcomeAskAreaMusicSettings(enabled: showSuggestions)
            WelcomeAskSongOfYearSettings(enabled: showSuggestions)
            WelcomeAskTimerSettings(enabled: showSuggestions)
            Toggle(isOn: $speak) {
                Label("Read Joey's answers aloud", systemImage: "speaker.wave.2")
            }
        }
    }
}
