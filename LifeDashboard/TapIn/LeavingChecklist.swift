import SwiftUI
import Combine

/// Leaving checklist: when you tap out, a short "Before you go" list (keys, wallet, charger,
/// and an umbrella when rain is likely) shows on the lock screen for a few seconds.
/// The lock itself goes up straight away as always; the list is only drawn on top of it, and
/// ticking things off never unlocks anything. Joey can read it out too (off unless switched on).
/// Mac-only settings in UserDefaults (leaving.*). It only listens for Tap In's "away" and
/// reacts after the fact, like Arrival music and the Spoken greeting.
@MainActor
final class LeavingChecklist: ObservableObject {
    static let shared = LeavingChecklist()

    private enum K {
        static let on = "leaving.on"
        static let items = "leaving.items"
        static let seconds = "leaving.seconds"
        static let umbrella = "leaving.umbrella"
        static let speak = "leaving.speak"
    }

    static let starterItems = ["Keys", "Wallet", "Charger"]

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// The things to check, in order.
    @Published var items: [String] { didSet { defaults.set(items, forKey: K.items) } }
    /// How long the list stays on the lock screen.
    @Published var seconds: Int { didSet { defaults.set(seconds, forKey: K.seconds) } }
    /// Adds "Umbrella" when today's chance of rain is 50% or more.
    @Published var umbrella: Bool { didSet { defaults.set(umbrella, forKey: K.umbrella) } }
    /// Joey reads the list out as you go.
    @Published var speak: Bool { didSet { defaults.set(speak, forKey: K.speak) } }

    /// What's on the lock screen right now (empty when nothing is shown).
    @Published private(set) var shown: [String] = []
    @Published private(set) var shownUntil: Date? = nil
    @Published private(set) var shownFrom: Date? = nil
    /// Which lines of `shown` you've ticked.
    @Published private(set) var ticked: Set<Int> = []
    /// What happened last time, in a few words.
    @Published private(set) var lastResult: String? = nil

    var isShowing: Bool { !shown.isEmpty }

    private let defaults = UserDefaults.standard
    private var watching: AnyCancellable?
    private var hideTask: Task<Void, Never>?
    private var spoke = false

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: true, K.items: Self.starterItems, K.seconds: 10, K.umbrella: true, K.speak: false,
        ])
        isOn = d.bool(forKey: K.on)
        items = d.stringArray(forKey: K.items) ?? Self.starterItems
        seconds = max(3, min(30, d.integer(forKey: K.seconds)))
        umbrella = d.bool(forKey: K.umbrella)
        speak = d.bool(forKey: K.speak)
        // Read-only: reacts to Tap In's state, never changes it.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in self?.stateChanged(state) }
            }
    }

    /// How long Tap In should wait before sleeping the display on a fresh leave, so you can read
    /// the list (0 when there's nothing to show). Only the display's sleep waits; the lock doesn't.
    var holdSeconds: Double {
        guard isOn, !lines().isEmpty else { return 0 }
        // Away at bedtime: no list at night, so the display can sleep straight away.
        if BedtimeAway.shared.isBedtimeLeave { return 0 }
        return Double(seconds) + 1
    }

    // MARK: Coming and going

    private func stateChanged(_ state: TapIn.State) {
        guard state == .away else {
            // Back in: put the list away (and stop Joey reading it).
            hide()
            return
        }
        guard isOn, TapIn.shared.isOn else { return }
        // Only a fresh leave, not the lock coming back after the app restarted while you were out.
        guard let leftAt = TapIn.shared.leftAt, Date().timeIntervalSince(leftAt) < 10 else { return }
        // Away at bedtime locked the Mac for the night: keys and wallet aren't needed.
        if BedtimeAway.shared.isBedtimeLeave {
            lastResult = "Not shown at \(Date().formatted(date: .omitted, time: .shortened)): that was the bedtime lock."
            return
        }
        let list = lines()
        guard !list.isEmpty else {
            lastResult = "Nothing to show: the list is empty."
            return
        }
        show(list)
        lastResult = "Shown at \(Date().formatted(date: .omitted, time: .shortened)) when you left."
        if speak, !VoiceOutput.shared.isSpeaking, !VoiceInput.shared.isListening {
            spoke = true
            let words = Self.spoken(list)
            Task { @MainActor in await VoiceOutput.shared.speak(words) }
        }
    }

    /// Today's list: your items, plus an umbrella when rain is likely.
    func lines(now: Date = Date()) -> [String] {
        var list = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if umbrella, rainLikely, !list.contains(where: { $0.lowercased().contains("umbrella") }) {
            list.append("Umbrella")
        }
        return list
    }

    /// Today's chance of rain is 50% or more.
    var rainLikely: Bool {
        (WeatherService.shared.snapshot?.today?.rainChance ?? 0) >= 50
    }

    private func show(_ list: [String]) {
        hideTask?.cancel()
        ticked = []
        shown = list
        let now = Date()
        shownFrom = now
        shownUntil = now.addingTimeInterval(Double(seconds))
        let length = seconds
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Double(length)))
            guard !Task.isCancelled else { return }
            self.hide(stopVoice: false)
        }
    }

    func hide(stopVoice: Bool = true) {
        hideTask?.cancel()
        hideTask = nil
        if stopVoice, spoke, VoiceOutput.shared.isSpeaking {
            VoiceOutput.shared.stop()
        }
        spoke = false
        shown = []
        shownUntil = nil
        shownFrom = nil
        ticked = []
    }

    /// Tick or untick a line. With everything ticked, the list says "All set" and goes.
    func toggle(_ index: Int) {
        guard shown.indices.contains(index) else { return }
        if ticked.contains(index) { ticked.remove(index) } else { ticked.insert(index) }
        if ticked.count == shown.count {
            lastResult = "All ticked off at \(Date().formatted(date: .omitted, time: .shortened))."
            hideTask?.cancel()
            hideTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                guard !Task.isCancelled else { return }
                self.hide(stopVoice: false)
            }
        }
    }

    // MARK: Editing

    func add(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, items.count < 12 else { return }
        items.append(String(trimmed.prefix(40)))
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
    }

    func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard items.indices.contains(index), items.indices.contains(target) else { return }
        items.swapAt(index, target)
    }

    func restoreStarters() {
        items = Self.starterItems
    }

    // MARK: Words and symbols

    /// "Before you go: keys, wallet and charger."
    static func spoken(_ list: [String]) -> String {
        let words = list.map { $0.lowercased() }
        let joined: String
        if words.count <= 1 {
            joined = words.first ?? ""
        } else {
            joined = words.dropLast().joined(separator: ", ") + " and " + (words.last ?? "")
        }
        return "Before you go: \(joined)."
    }

    /// A symbol that fits the words, or a plain circle.
    static func symbol(for item: String) -> String {
        let text = item.lowercased()
        let table: [(String, String)] = [
            ("key", "key.fill"), ("wallet", "wallet.pass.fill"), ("card", "creditcard.fill"),
            ("charger", "powerplug.fill"), ("cable", "cable.connector"), ("battery", "battery.100"),
            ("phone", "iphone"), ("airpod", "airpodspro"), ("headphone", "headphones"),
            ("earbud", "airpodspro"), ("watch", "applewatch"), ("laptop", "laptopcomputer"),
            ("macbook", "laptopcomputer"), ("ipad", "ipad"), ("umbrella", "umbrella.fill"),
            ("glasses", "eyeglasses"), ("sunglasses", "sunglasses.fill"), ("bag", "bag.fill"),
            ("backpack", "backpack.fill"), ("water", "waterbottle.fill"), ("bottle", "waterbottle.fill"),
            ("lunch", "takeoutbag.and.cup.and.straw.fill"), ("jacket", "tshirt.fill"),
            ("coat", "tshirt.fill"), ("gym", "dumbbell.fill"), ("ticket", "ticket.fill"),
            ("pass", "person.text.rectangle.fill"),
            ("medic", "pills.fill"), ("pill", "pills.fill"), ("light", "lightbulb.fill"),
            ("stove", "flame.fill"), ("oven", "flame.fill"), ("window", "window.casement"),
            ("door", "door.left.hand.closed"), ("bin", "trash.fill"), ("dog", "pawprint.fill"),
            ("plant", "leaf.fill"), ("book", "book.fill"),
            ("mask", "facemask.fill"), ("car", "car.fill"), ("bike", "bicycle"),
        ]
        for (word, symbol) in table where text.contains(word) {
            return symbol
        }
        return "circle"
    }
}

/// The "Before you go" card. On the lock screen it sits under the clock; on the Tap In screen
/// it's the preview. Ticking never touches the lock.
struct LeavingChecklistCard: View {
    let lines: [String]
    let ticked: Set<Int>
    /// When it goes, for the draining bar (nil = no bar, as in the preview).
    let from: Date?
    let until: Date?
    var ink: Color = .white
    var light: Bool = false
    var highlight: Color = Theme.accent
    let onTick: (Int) -> Void

    private var allDone: Bool { !lines.isEmpty && ticked.count == lines.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: allDone ? "checkmark.seal.fill" : "figure.walk.departure")
                    .foregroundStyle(allDone ? Theme.good : highlight)
                Text(allDone ? "All set. See you soon." : "Before you go")
                    .font(.title3.weight(.semibold))
                Spacer(minLength: 12)
                Text("\(ticked.count) of \(lines.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(ink.opacity(0.55))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    let done = ticked.contains(index)
                    Button {
                        onTick(index)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: done ? "checkmark.circle.fill" : LeavingChecklist.symbol(for: line))
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(done ? Theme.good : highlight)
                                .frame(width: 24)
                            Text(line)
                                .font(.title3)
                                .strikethrough(done, color: ink.opacity(0.5))
                                .foregroundStyle(ink.opacity(done ? 0.5 : 1))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(ink.opacity(done ? 0.04 : (light ? 0.06 : 0.1))))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(done ? Theme.good.opacity(0.6) : ink.opacity(0.15)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(done ? "\(line), ticked" : line)
                }
            }
            if let from, let until, until > from {
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    let total = until.timeIntervalSince(from)
                    let left = max(0, until.timeIntervalSince(context.date))
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(ink.opacity(0.12))
                            Capsule().fill(highlight.opacity(0.8))
                                .frame(width: proxy.size.width * CGFloat(left / total))
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
        .foregroundStyle(ink)
        .padding(22)
        .frame(maxWidth: 640)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ink.opacity(light ? 0.04 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ink.opacity(0.12)))
        .animation(.easeOut(duration: 0.2), value: ticked)
    }
}

/// The Leaving checklist panel on the Tap In screen.
struct LeavingChecklistPanel: View {
    @ObservedObject private var checklist = LeavingChecklist.shared
    @State private var newItem = ""
    @State private var previewTicked: Set<Int> = []

    var body: some View {
        Panel("Leaving checklist") {
            Toggle("Show a checklist on the lock screen when I leave", isOn: $checklist.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("A short \u{201C}Before you go\u{201D} list on the lock screen when you tap out")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "checklist")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Before you go")
                            .font(.body.weight(.semibold))
                        Text("Shows on the lock screen for a few seconds after you tap out. The lock goes up straight away; click a line to tick it.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                HStack(alignment: .top, spacing: 24) {
                    editor
                        .frame(minWidth: 240, maxWidth: 320)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("How it looks")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LeavingChecklistCard(
                            lines: checklist.lines(),
                            ticked: previewTicked,
                            from: nil, until: nil,
                            ink: .white, light: false,
                            highlight: AppTheme.shared.accentOnLock ? Theme.accent : .white
                        ) { index in
                            if previewTicked.contains(index) { previewTicked.remove(index) } else { previewTicked.insert(index) }
                        }
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.08)))
                        .environment(\.colorScheme, .dark)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Stepper(value: $checklist.seconds, in: 3...30) {
                        Text("Show it for \(checklist.seconds) seconds")
                    }
                    Toggle(checklist.rainLikely ? "Add an umbrella when rain is likely (it is today)"
                           : "Add an umbrella when rain is likely", isOn: $checklist.umbrella)
                    Toggle("Joey reads it out as I go", isOn: $checklist.speak)
                }
                .disabled(!checklist.isOn)
                .opacity(checklist.isOn ? 1 : 0.55)
                Text(checklist.lastResult ?? "The display waits until the list has gone before it sleeps. Ticking things off never unlocks anything; everything stays on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
        }
        .onChange(of: checklist.items) { _, _ in previewTicked = [] }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Things to check")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(checklist.items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 8) {
                    Image(systemName: LeavingChecklist.symbol(for: item))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 20)
                    TextField("Item", text: Binding(
                        get: { checklist.items.indices.contains(index) ? checklist.items[index] : "" },
                        set: { value in
                            if checklist.items.indices.contains(index) { checklist.items[index] = String(value.prefix(40)) }
                        }))
                        .textFieldStyle(.roundedBorder)
                    Button { checklist.move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .help("Move up")
                    Button { checklist.move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless)
                        .disabled(index == checklist.items.count - 1)
                        .help("Move down")
                    Button { checklist.remove(at: index) } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove")
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                TextField("Add something, like Gym bag", text: $newItem)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addItem)
                Button("Add", action: addItem)
                    .disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty || checklist.items.count >= 12)
            }
            if checklist.items != LeavingChecklist.starterItems {
                Button("Back to keys, wallet and charger") { checklist.restoreStarters() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }
    }

    private func addItem() {
        checklist.add(newItem)
        newItem = ""
    }
}
