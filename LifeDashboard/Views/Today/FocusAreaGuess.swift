import SwiftUI
import Combine

/// Focus area memory and guessing, for the area picker on the Focus screen's timer.
///
/// Remember: the area picked on the timer is kept on this Mac, so it's still there after
/// Life Dashboard restarts (it restarts after every self-update) and for the next block.
/// Guess: as you type what you're working on, it picks an area from your own past focus blocks
/// with the same words (blocks called "essay draft" you filed under Mind make "essay" mean Mind),
/// and falls back to a short built-in word list ("gym" → Health, "budget" → Money).
/// A guess never replaces an area you chose by hand; then it's only offered with "Use it".
/// Mac-only settings in UserDefaults (focusArea.*); nothing new is synced and nothing goes online.
@MainActor
final class FocusAreaMemory: ObservableObject {
    static let shared = FocusAreaMemory()

    private enum K {
        static let remember = "focusArea.remember"
        static let guess = "focusArea.guess"
        static let last = "focusArea.last"
    }

    /// Where the timer's area came from, so the hint under the picker can say so.
    enum Source {
        case none, remembered, guessed, chosen
    }

    /// The best area for what's typed, and the word that decided it.
    struct Guess: Equatable {
        var area: LifeArea
        var word: String
        /// True when it came from your own past blocks rather than the built-in words.
        var fromHistory: Bool
    }

    /// Keep the last area picked on the timer, across restarts.
    @Published var remember: Bool {
        didSet {
            defaults.set(remember, forKey: K.remember)
            if remember { save(timer.area) } else { defaults.removeObject(forKey: K.last) }
        }
    }
    /// Pick the area from what you type.
    @Published var guessOn: Bool {
        didSet {
            defaults.set(guessOn, forKey: K.guess)
            labelChanged(timer.label)
        }
    }
    @Published private(set) var source: Source = .none
    /// The best guess for the text on the timer right now (nil when nothing fits or guessing is off).
    @Published private(set) var guess: Guess?

    private let defaults = UserDefaults.standard
    private let timer = FocusTimer.shared
    private var cancellables = Set<AnyCancellable>()
    /// True while this class changes the timer's area itself, so that isn't taken as your choice.
    private var settingArea = false
    /// The area from before the last automatic guess, for Undo.
    private var beforeGuess: LifeArea?
    /// After Undo, no more automatic guesses until the text is cleared or a block ends.
    private var paused = false

    /// Past blocks as (words, whole label, area), rebuilt only when the number of blocks changes.
    private var history: [(words: Set<String>, label: String, area: LifeArea)] = []
    private var historyCount = -1

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.remember: true, K.guess: true])
        remember = d.bool(forKey: K.remember)
        guessOn = d.bool(forKey: K.guess)

        // Put the remembered area back on the timer at launch.
        if remember, timer.area == nil, let raw = d.string(forKey: K.last), let area = LifeArea(rawValue: raw) {
            setArea(area)
            source = .remembered
        } else if timer.area != nil {
            source = .remembered
        }

        // @Published sends before the value changes, so the new value is the one passed in.
        timer.$area
            .dropFirst()
            .sink { [weak self] area in
                MainActor.assumeIsolated { self?.areaChanged(area) }
            }
            .store(in: &cancellables)
        timer.$label
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] text in
                MainActor.assumeIsolated { self?.labelChanged(text) }
            }
            .store(in: &cancellables)
        // When a block ends, the next one can be guessed again.
        timer.$status
            .removeDuplicates()
            .sink { [weak self] status in
                MainActor.assumeIsolated { self?.statusChanged(status) }
            }
            .store(in: &cancellables)
    }

    // MARK: Actions from the hint

    /// "Use it": take the offered guess.
    func useGuess() {
        guard let guess else { return }
        setArea(guess.area)
        source = .chosen
    }

    /// "Undo": put back the area from before the guess and stop guessing for this text.
    func undoGuess() {
        setArea(beforeGuess)
        source = beforeGuess == nil ? .none : .remembered
        paused = true
    }

    /// Sets the timer's area from somewhere other than the Focus screen's picker (for example the
    /// welcome screen's area menu) and counts it as your choice, so guesses leave it alone.
    func choose(_ area: LifeArea?) {
        setArea(area)
        source = area == nil ? .none : .chosen
    }

    /// Called just before a block starts from the welcome screen: keeps the area that was shown
    /// there for the whole block, so a guess from the block's name can't swap it mid-block.
    func keepForBlock() {
        guard timer.area != nil else { return }
        source = .chosen
    }

    /// Keeps the timer's area as it is now (even No area) for the next block, so a guess from the
    /// block's name can't change it. Used by ⌘K's "focus essay 45" row, which picks the area itself.
    func holdForBlock() {
        source = .chosen
    }

    /// A few words on where the timer's area came from, for help text elsewhere.
    var sourceText: String? {
        switch source {
        case .remembered: return remember ? "same as last time" : nil
        case .guessed: return guess.map { "guessed from “\($0.word)”" } ?? "guessed"
        case .chosen: return "picked by you"
        case .none: return nil
        }
    }

    // MARK: Changes

    private func setArea(_ area: LifeArea?) {
        settingArea = true
        timer.area = area
        settingArea = false
        save(area)
    }

    private func save(_ area: LifeArea?) {
        guard remember else { return }
        if let area { defaults.set(area.rawValue, forKey: K.last) } else { defaults.removeObject(forKey: K.last) }
    }

    private func areaChanged(_ area: LifeArea?) {
        guard !settingArea else { return }
        // Picked by hand on the timer (or anywhere else): that wins over guesses.
        source = area == nil ? .none : .chosen
        save(area)
    }

    private func labelChanged(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { paused = false }
        guard guessOn, !trimmed.isEmpty else {
            guess = nil
            return
        }
        let found = bestGuess(for: trimmed)
        guess = found
        guard let found, !paused, source != .chosen, timer.area != found.area else { return }
        if source != .guessed { beforeGuess = timer.area }
        setArea(found.area)
        source = .guessed
    }

    private var lastStatus: FocusTimer.Status = .idle

    private func statusChanged(_ status: FocusTimer.Status) {
        defer { lastStatus = status }
        guard status == .idle, lastStatus != .idle else { return }
        // A block (or break) just ended: keep the area, but let the next label be guessed again.
        paused = false
        if source == .chosen || source == .guessed { source = timer.area == nil ? .none : .remembered }
    }

    // MARK: Guessing

    /// Scores each area by the words you typed: your own past blocks count most
    /// (the same whole label counts most of all), then the built-in words. Ties give no guess.
    func bestGuess(for text: String) -> Guess? {
        let typed = Self.words(in: text)
        guard !typed.isEmpty else { return nil }
        refreshHistory()
        let whole = Self.normalised(text)

        var score: [LifeArea: Double] = [:]
        var word: [LifeArea: String] = [:]
        var fromHistory: Set<LifeArea> = []

        for past in history {
            var gained = 0.0
            var hit: String?
            if past.label == whole { gained += 3; hit = text.trimmingCharacters(in: .whitespaces) }
            for w in typed {
                if past.words.contains(w) {
                    gained += 1; hit = hit ?? w
                } else if w.count >= 4, past.words.contains(where: { $0.hasPrefix(w) }) {
                    // Still typing: "phys" already matches "physics".
                    gained += 0.4; hit = hit ?? w
                }
            }
            guard gained > 0, let hit else { continue }
            score[past.area, default: 0] += gained
            if word[past.area] == nil { word[past.area] = hit }
            fromHistory.insert(past.area)
        }

        for w in typed {
            let key = Self.keywords[w] != nil ? w : (w.hasSuffix("s") ? String(w.dropLast()) : w)
            guard let area = Self.keywords[key] else { continue }
            score[area, default: 0] += 0.8
            if word[area] == nil { word[area] = w }
        }

        let ranked = score.sorted { $0.value > $1.value }
        guard let top = ranked.first, top.value > 0 else { return nil }
        if ranked.count > 1, ranked[1].value == top.value { return nil }
        return Guess(area: top.key, word: word[top.key] ?? "", fromHistory: fromHistory.contains(top.key))
    }

    private func refreshHistory() {
        let all = AppStore.shared.data.focus
        guard all.count != historyCount else { return }
        historyCount = all.count
        let cutoff = Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? .distantPast
        history = all
            .filter { $0.area != nil && !$0.label.isEmpty && $0.start >= cutoff }
            .sorted { $0.start > $1.start }
            .prefix(2000)
            .compactMap { session -> (words: Set<String>, label: String, area: LifeArea)? in
                guard let area = session.area else { return nil }
                return (Self.words(in: session.label), Self.normalised(session.label), area)
            }
    }

    private static func normalised(_ text: String) -> String {
        text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lower-case words of three letters or more, without filler words.
    static func words(in text: String) -> Set<String> {
        let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(parts.filter { $0.count >= 3 && !stopWords.contains($0) })
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "into", "some", "more", "about", "this", "that", "next",
        "then", "part", "finish", "start", "stuff", "thing", "things", "work", "doing", "get", "new",
    ]

    /// A short starting list for when your own blocks don't say yet.
    private static let keywords: [String: LifeArea] = {
        var map: [String: LifeArea] = [:]
        let lists: [(LifeArea, [String])] = [
            (.mind, ["essay", "study", "studying", "read", "reading", "book", "homework", "assignment", "exam",
                     "revision", "revise", "learn", "learning", "course", "lecture", "notes", "research", "writing",
                     "journal", "meditate", "meditation", "maths", "math", "physics", "chemistry", "biology",
                     "history", "english", "language", "spanish", "french", "japanese", "thesis", "school", "uni",
                     "tafe", "quiz", "flashcard", "duolingo", "podcast"]),
            (.work, ["email", "meeting", "client", "project", "code", "coding", "swift", "xcode", "app", "bug",
                     "deploy", "build", "design", "report", "deck", "slides", "admin", "website", "figma",
                     "portfolio", "shift", "job", "resume", "interview", "dashboard", "vercel", "supabase"]),
            (.health, ["gym", "workout", "run", "running", "walk", "yoga", "stretch", "stretching", "exercise",
                       "cook", "cooking", "meal", "prep", "sleep", "physio", "swim", "swimming", "bike", "training"]),
            (.money, ["budget", "budgeting", "tax", "invest", "investing", "bill", "finance", "finances", "bank",
                      "banking", "invoice", "saving", "savings", "money", "shares"]),
            (.people, ["call", "family", "friend", "mum", "dad", "birthday", "message", "letter", "date", "visit",
                       "catch", "gift"]),
            (.play, ["game", "gaming", "guitar", "piano", "music", "draw", "drawing", "paint", "painting", "photo",
                     "photography", "print", "printing", "lego", "film", "movie", "hobby", "bambu", "song"]),
        ]
        for (area, words) in lists { for w in words { map[w] = area } }
        return map
    }()
}

// MARK: - Hint under the timer's area picker

/// One small line under the area picker on the Focus screen: what the area was guessed from
/// (with Undo), "Sounds like … Use it" when you'd picked something else, or "Same area as last time",
/// and a settings menu for the two switches.
struct FocusAreaHint: View {
    @ObservedObject private var memory = FocusAreaMemory.shared
    @EnvironmentObject var timer: FocusTimer

    var body: some View {
        HStack(spacing: 6) {
            message
            settingsMenu
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(minHeight: 18)
        .animation(.easeOut(duration: 0.15), value: memory.guess)
    }

    @ViewBuilder
    private var message: some View {
        if memory.source == .guessed, let area = timer.area {
            Image(systemName: "sparkles")
                .foregroundStyle(area.color)
            Text(guessText(area))
                .lineLimit(1)
            Button("Undo") { memory.undoGuess() }
                .buttonStyle(.link)
                .accessibilityLabel("Undo the guessed area")
        } else if let guess = memory.guess, guess.area != timer.area {
            Text("Sounds like")
            AreaTag(area: guess.area)
            Button("Use it") { memory.useGuess() }
                .buttonStyle(.link)
                .help(guess.fromHistory ? "Your past blocks with “\(guess.word)” were mostly \(guess.area.title)" : "“\(guess.word)” is usually \(guess.area.title)")
                .accessibilityLabel("Use \(guess.area.title) as the area")
        } else if memory.source == .remembered, timer.area != nil, memory.remember, !timer.isActive {
            Image(systemName: "clock.arrow.circlepath")
            Text("Same area as last time")
        } else if memory.guessOn, timer.label.isEmpty, timer.area == nil {
            Text("The area follows what you type")
        }
    }

    private func guessText(_ area: LifeArea) -> String {
        guard let guess = memory.guess, guess.area == area, !guess.word.isEmpty else { return "\(area.title), guessed" }
        return guess.fromHistory
            ? "\(area.title), like your past “\(guess.word)” blocks"
            : "\(area.title), guessed from “\(guess.word)”"
    }

    private var settingsMenu: some View {
        Menu {
            Toggle("Remember the last area", isOn: $memory.remember)
            Toggle("Guess the area from what you type", isOn: $memory.guessOn)
            Divider()
            FocusRecentNamesMenuItems()
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Timer settings: remember the last area, guess it from what you type, recent names")
        .accessibilityLabel("Area settings")
    }
}
