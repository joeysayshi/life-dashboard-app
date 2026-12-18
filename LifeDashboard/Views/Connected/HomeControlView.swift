import SwiftUI
import Combine

// MARK: - Home Control

/// One button on the Home Control screen: a scene (one shortcut, like "Movie night") or a switch
/// made from a pair of shortcuts ("Desk Lamp On" and "Desk Lamp Off").
struct HomeTile: Identifiable, Hashable {
    let title: String
    /// The shortcut that turns it on, or the scene itself.
    let on: String
    /// The shortcut that turns it off. Only switches have one.
    let off: String?
    var onVerb = "Turn on"
    var offVerb = "Turn off"
    var onLabel = "On"
    var offLabel = "Off"
    var onState = "On"
    var offState = "Off"

    var id: String { on }
    var isSwitch: Bool { off != nil }
    var shortcuts: [String] { off.map { [on, $0] } ?? [on] }
}

/// The last thing Home Control ran, shown under the header.
struct HomeRun {
    let shortcut: String
    let date: Date
    let ok: Bool
    let message: String
}

/// Home Control: your lights and scenes as buttons. HomeKit isn't open to Mac apps like this one,
/// so it works through Shortcuts: every shortcut in one Shortcuts folder (called "Home" to start)
/// becomes a button, and pairs like "Desk Lamp On" and "Desk Lamp Off" become one switch.
/// It can also run a scene when Tap In says you've come home or left (off until you pick one).
/// Settings are for this Mac only, in UserDefaults home.*.
@MainActor
final class HomeControl: ObservableObject {
    static let shared = HomeControl()

    @Published private(set) var folders: [String] = []
    @Published private(set) var folderShortcuts: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String? = nil
    @Published private(set) var folderMissing = false
    @Published private(set) var loadedAt: Date? = nil
    @Published private(set) var running: Set<String> = []
    @Published private(set) var lastRun: HomeRun? = nil

    /// The Shortcuts folder whose shortcuts become buttons.
    @Published var folder: String {
        didSet {
            guard folder != oldValue else { return }
            UserDefaults.standard.set(folder, forKey: "home.folder")
            Task { await refresh() }
        }
    }
    /// Shortcuts from outside the folder that were added by hand.
    @Published private(set) var extras: [String] {
        didSet { UserDefaults.standard.set(extras, forKey: "home.extra") }
    }
    /// Shortcuts in the folder that were hidden from the screen.
    @Published private(set) var hidden: [String] {
        didSet { UserDefaults.standard.set(hidden, forKey: "home.hidden") }
    }
    /// What each switch was last set to from here (Shortcuts can't tell us the real state).
    @Published private(set) var states: [String: Bool] {
        didSet { UserDefaults.standard.set(states, forKey: "home.states") }
    }
    /// The shortcut to run when Tap In says you've arrived home. Empty means nothing.
    @Published var onArrive: String {
        didSet { UserDefaults.standard.set(onArrive, forKey: "home.onArrive") }
    }
    /// The shortcut to run when Tap In says you've left. Empty means nothing.
    @Published var onLeave: String {
        didSet { UserDefaults.standard.set(onLeave, forKey: "home.onLeave") }
    }
    /// Switches show up in ⌘K as "Turn on ..." and "Turn off ...".
    @Published var showInSearch: Bool {
        didSet { UserDefaults.standard.set(showInSearch, forKey: "home.search") }
    }

    private var tapInWatch: AnyCancellable?
    private var generation = 0

    private init() {
        let saved = UserDefaults.standard
        folder = saved.string(forKey: "home.folder") ?? "Home"
        extras = saved.stringArray(forKey: "home.extra") ?? []
        hidden = saved.stringArray(forKey: "home.hidden") ?? []
        states = (saved.dictionary(forKey: "home.states") as? [String: Bool]) ?? [:]
        onArrive = saved.string(forKey: "home.onArrive") ?? ""
        onLeave = saved.string(forKey: "home.onLeave") ?? ""
        showInSearch = saved.object(forKey: "home.search") as? Bool ?? true
    }

    /// Loads the buttons and starts listening to Tap In for the arrive and leave scenes.
    func start() {
        guard tapInWatch == nil else { return }
        // Only real changes count: the state Tap In starts up in is skipped.
        tapInWatch = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { state in
                Task { @MainActor in HomeControl.shared.tapInChanged(to: state) }
            }
        Task { await refresh() }
    }

    private func tapInChanged(to state: TapIn.State) {
        let shortcut = state == .home ? onArrive : onLeave
        guard !shortcut.isEmpty else { return }
        run(shortcut)
    }

    // MARK: Loading

    func refresh() async {
        generation += 1
        let mine = generation
        isLoading = true
        defer { if mine == generation { isLoading = false } }
        let name = folder
        // The folder flag's name differs between macOS versions, so both are tried.
        var folderList = await Shell.run("/usr/bin/shortcuts", ["list", "--folders"], timeout: 30)
        if !folderList.ok {
            folderList = await Shell.run("/usr/bin/shortcuts", ["list", "--show-folders"], timeout: 30)
        }
        let result = await Shell.run("/usr/bin/shortcuts", ["list", "--folder-name", name], timeout: 30)
        // A newer refresh (say, after picking another folder) wins.
        guard mine == generation else { return }
        if folderList.ok {
            folders = HomeControl.lines(folderList.text)
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        loadedAt = Date()
        if result.ok {
            folderShortcuts = HomeControl.lines(result.text)
            folderMissing = false
            problem = nil
        } else {
            folderShortcuts = []
            let known = folders.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
            folderMissing = !known
            problem = (known || !folderList.ok)
                ? "Couldn't list the \(name) folder in Shortcuts. \(result.error.prefix(160))"
                : nil
        }
    }

    func refreshIfNeeded() {
        guard loadedAt == nil, !isLoading else { return }
        Task { await refresh() }
    }

    private static func lines(_ text: String) -> [String] {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: What's on the screen

    /// Every shortcut on the screen: the folder's (in the folder's own order), then any added by hand.
    var shownShortcuts: [String] {
        let everything = ShortcutsService.shared.names
        var seen = Set<String>()
        var result: [String] = []
        for name in folderShortcuts where !hidden.contains(name) {
            if seen.insert(name).inserted { result.append(name) }
        }
        // A hand-added shortcut that's since been deleted in Shortcuts drops off.
        for name in extras where everything.isEmpty || everything.contains(name) {
            if seen.insert(name).inserted { result.append(name) }
        }
        return result
    }

    var tiles: [HomeTile] { HomeControl.tiles(from: shownShortcuts) }
    var switches: [HomeTile] { tiles.filter(\.isSwitch) }
    var scenes: [HomeTile] { tiles.filter { !$0.isSwitch } }

    /// Folder shortcuts that were hidden, to bring back.
    var hiddenHere: [String] { hidden.filter { folderShortcuts.contains($0) } }

    /// Shortcuts that could be added by hand.
    var addable: [String] {
        let shown = Set(shownShortcuts)
        return ShortcutsService.shared.names.filter { !shown.contains($0) && !hidden.contains($0) }
    }

    func add(_ name: String) {
        hidden.removeAll { $0 == name }
        if !folderShortcuts.contains(name), !extras.contains(name) { extras.append(name) }
    }

    func unhide(_ name: String) {
        hidden.removeAll { $0 == name }
    }

    /// Hides a folder shortcut, or takes a hand-added one back off. Nothing in Shortcuts changes.
    func remove(_ tile: HomeTile) {
        for name in tile.shortcuts {
            if folderShortcuts.contains(name) {
                if !hidden.contains(name) { hidden.append(name) }
            } else {
                extras.removeAll { $0 == name }
            }
        }
        if tile.shortcuts.contains(onArrive) { onArrive = "" }
        if tile.shortcuts.contains(onLeave) { onLeave = "" }
    }

    // MARK: Running

    func run(_ shortcut: String) {
        guard !running.contains(shortcut) else { return }
        running.insert(shortcut)
        Task { @MainActor in
            let result = await Shell.run("/usr/bin/shortcuts", ["run", shortcut], timeout: 120)
            HomeControl.shared.finished(shortcut, ok: result.ok, error: result.error)
        }
    }

    private func finished(_ shortcut: String, ok: Bool, error: String) {
        running.remove(shortcut)
        if ok {
            for tile in tiles where tile.isSwitch {
                if tile.on == shortcut { states[tile.id] = true }
                if tile.off == shortcut { states[tile.id] = false }
            }
            lastRun = HomeRun(shortcut: shortcut, date: Date(), ok: true, message: "Ran \(shortcut).")
        } else {
            let why = error.isEmpty ? "It stopped before finishing." : String(error.prefix(200))
            lastRun = HomeRun(shortcut: shortcut, date: Date(), ok: false, message: "\(shortcut) didn't finish. \(why)")
        }
    }

    func isOn(_ tile: HomeTile) -> Bool? { states[tile.id] }

    func isRunning(_ tile: HomeTile) -> Bool {
        tile.shortcuts.contains { running.contains($0) }
    }

    func set(_ tile: HomeTile, on: Bool) {
        guard let off = tile.off else { run(tile.on); return }
        run(on ? tile.on : off)
    }

    /// A click on a tile: a scene runs, a switch flips (on first, when we don't know).
    func tap(_ tile: HomeTile) {
        guard tile.isSwitch else { run(tile.on); return }
        set(tile, on: !(isOn(tile) ?? false))
    }

    func lastRan(_ tile: HomeTile) -> Date? {
        guard let run = lastRun, run.ok, tile.shortcuts.contains(run.shortcut) else { return nil }
        return run.date
    }

    // MARK: Home tile and ⌘K

    var homeDetail: String {
        if let run = lastRun, run.ok {
            return "Last: \(run.shortcut), \(run.date.formatted(.relative(presentation: .named)))"
        }
        let count = tiles.count
        return count == 0 ? "Lights and scenes" : "\(count) button\(count == 1 ? "" : "s")"
    }

    /// "Turn on Desk Lamp" and "Turn off Desk Lamp" for every switch. Scenes are already in ⌘K
    /// under their own names, with the rest of the Shortcuts.
    func paletteCommands() -> [PaletteCommand] {
        guard showInSearch else { return [] }
        var list: [PaletteCommand] = []
        for tile in switches {
            guard let off = tile.off else { continue }
            let symbol = HomeControl.symbol(for: tile)
            let words = "home light switch \(tile.title) \(tile.onLabel) \(tile.offLabel)".lowercased()
            list.append(PaletteCommand(id: "home.on.\(tile.on)", title: "\(tile.onVerb) \(tile.title)",
                                       subtitle: "Home Control, runs \(tile.on)", symbol: symbol, group: "Home",
                                       keywords: words, verb: "Run") {
                HomeControl.shared.run(tile.on)
            })
            list.append(PaletteCommand(id: "home.off.\(off)", title: "\(tile.offVerb) \(tile.title)",
                                       subtitle: "Home Control, runs \(off)", symbol: symbol, group: "Home",
                                       keywords: words, verb: "Run") {
                HomeControl.shared.run(off)
            })
        }
        return list
    }

    // MARK: Making switches from names

    private struct SwitchWords {
        let on: String, off: String
        let onVerb: String, offVerb: String
        let onLabel: String, offLabel: String
        let onState: String, offState: String
    }

    private static let switchWords: [SwitchWords] = [
        SwitchWords(on: "on", off: "off", onVerb: "Turn on", offVerb: "Turn off",
                    onLabel: "On", offLabel: "Off", onState: "On", offState: "Off"),
        SwitchWords(on: "open", off: "close", onVerb: "Open", offVerb: "Close",
                    onLabel: "Open", offLabel: "Close", onState: "Open", offState: "Closed"),
        SwitchWords(on: "unlock", off: "lock", onVerb: "Unlock", offVerb: "Lock",
                    onLabel: "Unlock", offLabel: "Lock", onState: "Unlocked", offState: "Locked"),
        SwitchWords(on: "start", off: "stop", onVerb: "Start", offVerb: "Stop",
                    onLabel: "Start", offLabel: "Stop", onState: "Running", offState: "Stopped"),
    ]

    /// "Desk Lamp On" or "Turn on the desk lamp" → key "desk lamp", title "Desk Lamp", word "on".
    static func split(_ name: String) -> (key: String, title: String, word: String)? {
        var rest = name.split(separator: " ").map(String.init)
        guard rest.count >= 2 else { return nil }
        let known = Set(switchWords.flatMap { [$0.on, $0.off] })
        let word: String
        let last = rest[rest.count - 1].lowercased().trimmingCharacters(in: .punctuationCharacters)
        if known.contains(last) {
            word = last
            rest.removeLast()
        } else {
            if rest.count >= 3, ["turn", "switch"].contains(rest[0].lowercased()) { rest.removeFirst() }
            let first = rest[0].lowercased()
            guard known.contains(first), rest.count >= 2 else { return nil }
            word = first
            rest.removeFirst()
        }
        if rest.count >= 2, ["turn", "switch"].contains(rest[0].lowercased()) { rest.removeFirst() }
        if rest.count >= 2, rest[0].lowercased() == "the" { rest.removeFirst() }
        var title = rest.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -:–—"))
        guard !title.isEmpty else { return nil }
        title = title.prefix(1).uppercased() + title.dropFirst()
        return (title.lowercased(), title, word)
    }

    /// Pairs become switches; everything else is a scene. Keeps the order the names came in.
    static func tiles(from names: [String]) -> [HomeTile] {
        var groups: [String: [(name: String, title: String, word: String)]] = [:]
        for name in names {
            if let part = split(name) { groups[part.key, default: []].append((name, part.title, part.word)) }
        }
        var paired: [String: HomeTile] = [:]
        for group in groups.values {
            for words in switchWords {
                guard let on = group.first(where: { $0.word == words.on }),
                      let off = group.first(where: { $0.word == words.off }),
                      paired[on.name] == nil, paired[off.name] == nil else { continue }
                let tile = HomeTile(title: on.title, on: on.name, off: off.name,
                                    onVerb: words.onVerb, offVerb: words.offVerb,
                                    onLabel: words.onLabel, offLabel: words.offLabel,
                                    onState: words.onState, offState: words.offState)
                paired[on.name] = tile
                paired[off.name] = tile
            }
        }
        var result: [HomeTile] = []
        var added = Set<String>()
        for name in names {
            if let tile = paired[name] {
                if added.insert(tile.id).inserted { result.append(tile) }
            } else if added.insert(name).inserted {
                result.append(HomeTile(title: name, on: name, off: nil))
            }
        }
        return result
    }

    /// A picture for a tile, guessed from its name.
    static func symbol(for tile: HomeTile) -> String {
        let words = tile.title.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        let table: [(keys: [String], symbol: String)] = [
            (["lamp"], "lamp.desk.fill"),
            (["strip", "led"], "light.strip.2.fill"),
            (["light", "bulb"], "lightbulb.fill"),
            (["tv", "television"], "tv.fill"),
            (["fan"], "fan.fill"),
            (["heat", "heater"], "heater.vertical.fill"),
            (["ac", "air", "aircon", "cool"], "air.conditioner.horizontal.fill"),
            (["blind", "curtain", "shade", "shutter"], "blinds.horizontal.closed"),
            (["garage"], "door.garage.closed"),
            (["door", "lock", "front"], "lock.fill"),
            (["plug", "outlet", "socket", "power"], "poweroutlet.type.a.fill"),
            (["speaker", "music", "sonos", "homepod"], "hifispeaker.fill"),
            (["coffee", "kettle"], "cup.and.saucer.fill"),
            (["movie", "cinema", "film"], "film.fill"),
            (["night", "bed", "sleep", "goodnight"], "moon.stars.fill"),
            (["morning", "wake", "sunrise"], "sun.max.fill"),
            (["leave", "leaving", "away", "goodbye", "bye"], "figure.walk.departure"),
            (["arrive", "welcome", "home"], "house.fill"),
            (["relax", "chill", "sofa", "lounge"], "sofa.fill"),
            (["work", "focus", "desk", "study"], "desktopcomputer"),
            (["dinner", "cook", "kitchen"], "fork.knife"),
            (["camera"], "video.fill"),
            (["alarm", "security"], "shield.fill"),
        ]
        for row in table where words.contains(where: { word in row.keys.contains { word.hasPrefix($0) && ($0.count > 2 || word == $0) } }) {
            return row.symbol
        }
        return tile.isSwitch ? "power" : "sparkles"
    }

    /// Lights glow warm; everything else gets a steady colour from its name.
    static func color(for tile: HomeTile) -> Color {
        let symbol = symbol(for: tile)
        if symbol.hasPrefix("lamp") || symbol.hasPrefix("light") { return Theme.ember }
        let palette: [Color] = [Theme.seriesA, Theme.seriesB, Theme.good, .purple, .pink, .teal, .indigo]
        let sum = tile.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}

// MARK: - Screen

struct HomeControlView: View {
    @ObservedObject private var home = HomeControl.shared
    @ObservedObject private var shortcuts = ShortcutsService.shared

    private let columns = [GridItem(.adaptive(minimum: 180), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Home Control", subtitle: subtitle) {
                    Picker("Folder", selection: $home.folder) {
                        ForEach(folderChoices, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .frame(width: 200)
                    .help("The Shortcuts folder whose shortcuts become buttons here")
                    addMenu
                    Button {
                        Task { await home.refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(home.isLoading)
                    Button("Open Shortcuts") { shortcuts.openApp() }
                }

                if let problem = home.problem {
                    Surface {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warn)
                    }
                }
                if let run = home.lastRun {
                    Surface {
                        Label(run.message, systemImage: run.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(run.ok ? Color.secondary : Theme.warn)
                    }
                }

                let switches = home.switches
                let scenes = home.scenes
                if home.isLoading && switches.isEmpty && scenes.isEmpty {
                    Panel("Your home") {
                        ProgressView().frame(maxWidth: .infinity).padding(30)
                    }
                } else if switches.isEmpty && scenes.isEmpty {
                    setupPanel
                } else {
                    if !switches.isEmpty {
                        Panel("Lights and devices") {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(switches) { tile in
                                    HomeSwitchTile(tile: tile, isOn: home.isOn(tile), isRunning: home.isRunning(tile)) {
                                        home.tap(tile)
                                    } set: { on in
                                        home.set(tile, on: on)
                                    } remove: {
                                        home.remove(tile)
                                    }
                                }
                            }
                        }
                    }
                    if !scenes.isEmpty {
                        Panel("Scenes") {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(scenes) { tile in
                                    HomeSceneTile(tile: tile, isRunning: home.isRunning(tile), ranAt: home.lastRan(tile)) {
                                        home.run(tile.on)
                                    } remove: {
                                        home.remove(tile)
                                    }
                                }
                            }
                        }
                    }
                    comeAndGoPanel
                }

                Text("Tip: name a pair \"Desk Lamp On\" and \"Desk Lamp Off\" (or Open and Close, Lock and Unlock) and they become one switch. Right-click a button to hide it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .task {
            if home.loadedAt == nil { await home.refresh() }
            shortcuts.refreshIfNeeded()
        }
    }

    private var subtitle: String {
        if let first = home.running.first { return "Running \(first)…" }
        let switchCount = home.switches.count
        let sceneCount = home.scenes.count
        guard switchCount + sceneCount > 0 else { return "Your lights and scenes, as buttons, through Shortcuts." }
        var parts: [String] = []
        if switchCount > 0 { parts.append("\(switchCount) switch\(switchCount == 1 ? "" : "es")") }
        if sceneCount > 0 { parts.append("\(sceneCount) scene\(sceneCount == 1 ? "" : "s")") }
        return parts.joined(separator: " and ") + " from your \(home.folder) folder in Shortcuts"
    }

    private var folderChoices: [String] {
        home.folders.contains(home.folder) ? home.folders : [home.folder] + home.folders
    }

    private var addMenu: some View {
        Menu {
            let addable = home.addable
            if addable.isEmpty {
                Text(shortcuts.names.isEmpty ? "Loading your shortcuts…" : "Every shortcut is already here")
            } else {
                Section("Add a shortcut") {
                    ForEach(addable, id: \.self) { name in
                        Button(name) { home.add(name) }
                    }
                }
            }
            let hidden = home.hiddenHere
            if !hidden.isEmpty {
                Section("Hidden") {
                    ForEach(hidden, id: \.self) { name in
                        Button("Show \(name) again") { home.unhide(name) }
                    }
                }
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .fixedSize()
        .help("Add any shortcut as a button, or bring back a hidden one")
    }

    private var setupPanel: some View {
        Panel("Set up Home Control") {
            VStack(alignment: .leading, spacing: 12) {
                Text(home.folderMissing
                     ? "Mac apps can't reach HomeKit directly, so your lights and scenes come in through Shortcuts. It takes a minute:"
                     : "The \(home.folder) folder in Shortcuts has nothing in it yet. Put a shortcut or two in it:")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if home.folderMissing {
                    step(1, "In Shortcuts, choose File, New Folder, and call it \"\(home.folder)\".")
                }
                step(2, "Make a shortcut for each thing with the Home actions (search \"Home\" in the actions list): a scene, or a light set to on or off.")
                step(3, "Name pairs like \"Desk Lamp On\" and \"Desk Lamp Off\" and they become one switch here. Anything else becomes a scene button.")
                step(4, "Come back and press Refresh.")
                HStack(spacing: 10) {
                    Button("Open Shortcuts") { shortcuts.openApp() }
                        .buttonStyle(.borderedProminent)
                    Button("Refresh") { Task { await home.refresh() } }
                        .disabled(home.isLoading)
                }
                .padding(.top, 4)
                Text("Already have shortcuts somewhere else? Pick their folder at the top, or use Add to put any shortcut here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.ember))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var comeAndGoPanel: some View {
        Panel("When you come and go") {
            VStack(alignment: .leading, spacing: 12) {
                automationRow("When you tap in", symbol: "figure.walk.arrival", selection: $home.onArrive)
                automationRow("When you leave", symbol: "figure.walk.departure", selection: $home.onLeave)
                Text("Runs with Tap In, however you arrive or leave (tag, location, or the button). Choose Nothing to switch it off.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Toggle("Show switches in ⌘K search (\"Turn on Desk Lamp\")", isOn: $home.showInSearch)
            }
        }
    }

    private func automationRow(_ title: String, symbol: String, selection: Binding<String>) -> some View {
        HStack(spacing: 10) {
            SymbolBadge(symbol: symbol, color: Theme.seriesA, size: 28)
            Text(title)
            Spacer(minLength: 12)
            Picker(title, selection: selection) {
                Text("Nothing").tag("")
                ForEach(choices(including: selection.wrappedValue), id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 260)
        }
    }

    private func choices(including current: String) -> [String] {
        let shown = home.shownShortcuts
        return current.isEmpty || shown.contains(current) ? shown : shown + [current]
    }
}

/// A light or device: click to flip it, or use its two buttons. Glows in its colour when on.
private struct HomeSwitchTile: View {
    let tile: HomeTile
    let isOn: Bool?
    let isRunning: Bool
    let tap: () -> Void
    let set: (Bool) -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let lit = isOn == true
        let color = HomeControl.color(for: tile)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Circle()
                    .fill(lit ? color : Color.primary.opacity(0.08))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Image(systemName: HomeControl.symbol(for: tile))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(lit ? Color.white : Color.secondary)
                    )
                Spacer(minLength: 4)
                if isRunning {
                    ProgressView().controlSize(.small)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(lit ? color : .secondary)
            }
            HStack(spacing: 6) {
                Button(tile.onLabel) { set(true) }
                Button(tile.offLabel) { set(false) }
            }
            .controlSize(.small)
            .disabled(isRunning)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(lit ? color.opacity(0.16) : Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(lit ? color.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { if !isRunning { tap() } }
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
        .animation(.easeOut(duration: 0.18), value: isOn)
        .help(lit ? "Click to \(tile.offVerb.lowercased()) \(tile.title)" : "Click to \(tile.onVerb.lowercased()) \(tile.title)")
        .contextMenu {
            Button("\(tile.onVerb) \(tile.title)") { set(true) }
            Button("\(tile.offVerb) \(tile.title)") { set(false) }
            Divider()
            Button("Hide from Home Control", action: remove)
        }
    }

    private var status: String {
        if isRunning { return "Switching…" }
        guard let isOn else { return "Click to switch" }
        return isOn ? tile.onState : tile.offState
    }
}

/// A scene: one click runs it.
private struct HomeSceneTile: View {
    let tile: HomeTile
    let isRunning: Bool
    let ranAt: Date?
    let run: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let color = HomeControl.color(for: tile)
        HStack(spacing: 10) {
            SymbolBadge(symbol: HomeControl.symbol(for: tile), color: color, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                if isRunning {
                    Text("Running…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let ranAt {
                    Text("Ran \(ranAt, style: .relative) ago")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if isRunning {
                ProgressView().controlSize(.small)
            } else {
                Button(action: run) {
                    Image(systemName: "play.fill")
                        .foregroundStyle(color)
                }
                .buttonStyle(.borderless)
                .help("Run \(tile.on)")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .contentShape(Rectangle())
        .onTapGesture { if !isRunning { run() } }
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
        .contextMenu {
            Button("Run \(tile.title)", action: run)
            Divider()
            Button("Hide from Home Control", action: remove)
        }
    }
}
