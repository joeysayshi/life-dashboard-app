import SwiftUI

// MARK: - What the welcome screen shows

/// One piece of the welcome screen you see when you tap in. Each one can be hidden and moved.
/// The date, weather and next event share the line under the greeting; the rest are the blocks below it.
enum WelcomeSection: String, CaseIterable, Identifiable {
    case date, weather, calendar, apps, habits, capture, mail, ask, actions, volume, brightness, music, hint

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return "Date and time"
        case .weather: return "Weather"
        case .calendar: return "Next event"
        case .apps: return "Apps (Jump back in)"
        case .habits: return "Today's habits"
        case .capture: return "Quick capture (tasks and notes)"
        case .mail: return "Unread mail (Gmail)"
        case .ask: return "Ask Joey"
        case .actions: return "Quick actions"
        case .volume: return "Volume"
        case .brightness: return "Display brightness"
        case .music: return "Now playing (Spotify)"
        case .hint: return "Keyboard hint"
        }
    }

    var symbol: String {
        switch self {
        case .date: return "clock"
        case .weather: return "cloud.sun"
        case .calendar: return "calendar"
        case .apps: return "square.grid.2x2"
        case .habits: return "checkmark.circle"
        case .capture: return "square.and.pencil"
        case .mail: return "envelope.badge"
        case .ask: return "questionmark.bubble"
        case .actions: return "bolt"
        case .volume: return "speaker.wave.2"
        case .brightness: return "sun.max"
        case .music: return "music.note"
        case .hint: return "keyboard"
        }
    }

    /// True for the small pieces that sit side by side on the line under the greeting.
    var isUnderGreeting: Bool {
        self == .date || self == .weather || self == .calendar
    }
}

/// When one of your own greetings may be used.
enum GreetingTime: String, CaseIterable, Identifiable, Codable {
    case any, morning, afternoon, evening, night

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "Any time"
        case .morning: return "Morning"
        case .afternoon: return "Afternoon"
        case .evening: return "Evening"
        case .night: return "Night"
        }
    }

    /// The hours each part of the day covers, for the menu.
    var hours: String {
        switch self {
        case .any: return ""
        case .morning: return "5am to noon"
        case .afternoon: return "noon to 5pm"
        case .evening: return "5pm to 10pm"
        case .night: return "10pm to 5am"
        }
    }

    /// The part of the day a moment falls in (never .any).
    static func of(_ date: Date) -> GreetingTime {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<12: return .morning
        case 12..<17: return .afternoon
        case 17..<22: return .evening
        default: return .night
        }
    }
}

/// A greeting Joey wrote himself. {name} becomes his first name.
struct WelcomeGreeting: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var time: GreetingTime = .any
}

// MARK: - The saved layout

/// Which welcome screen sections show, in what order, and Joey's own greetings.
/// Mac-only settings, kept in UserDefaults (welcome.order, welcome.hidden, welcome.awayTime,
/// welcome.ownGreetings, welcome.greetings). With nothing saved it looks exactly as it always has.
@MainActor
final class WelcomeLayout: ObservableObject {
    static let shared = WelcomeLayout()

    private enum Key {
        static let order = "welcome.order"
        static let hidden = "welcome.hidden"
        static let awayTime = "welcome.awayTime"
        static let awaySummary = "welcome.awaySummary"
        static let ownGreetings = "welcome.ownGreetings"
        static let greetings = "welcome.greetings"
    }

    @Published var order: [WelcomeSection] {
        didSet { UserDefaults.standard.set(order.map(\.rawValue), forKey: Key.order) }
    }
    @Published var hidden: Set<WelcomeSection> {
        didSet { UserDefaults.standard.set(hidden.map(\.rawValue).sorted(), forKey: Key.hidden) }
    }
    /// The small "You were out for 2 hours" line under the greeting.
    @Published var showAwayTime: Bool {
        didSet { UserDefaults.standard.set(showAwayTime, forKey: Key.awayTime) }
    }
    /// The "while you were out" chips: people the camera saw and events you missed.
    @Published var showAwaySummary: Bool {
        didSet { UserDefaults.standard.set(showAwaySummary, forKey: Key.awaySummary) }
    }
    /// Use Joey's own greetings instead of "Welcome home, Joey".
    @Published var ownGreetings: Bool {
        didSet { UserDefaults.standard.set(ownGreetings, forKey: Key.ownGreetings) }
    }
    @Published var greetings: [WelcomeGreeting] {
        didSet {
            if let data = try? JSONEncoder().encode(greetings) {
                UserDefaults.standard.set(data, forKey: Key.greetings)
            }
        }
    }

    /// A few to start from, so the list isn't empty the first time.
    static let starters: [WelcomeGreeting] = [
        WelcomeGreeting(text: "Morning, {name}. Let's make it a good one.", time: .morning),
        WelcomeGreeting(text: "Good afternoon, {name}", time: .afternoon),
        WelcomeGreeting(text: "Evening, {name}", time: .evening),
        WelcomeGreeting(text: "Still up, {name}?", time: .night),
        WelcomeGreeting(text: "Back at it, {name}", time: .any),
    ]

    private init() {
        let defaults = UserDefaults.standard
        // The saved order, without repeats, then anything added to the app since it was saved.
        var order: [WelcomeSection] = []
        for raw in defaults.stringArray(forKey: Key.order) ?? [] {
            if let section = WelcomeSection(rawValue: raw), !order.contains(section) { order.append(section) }
        }
        for section in WelcomeSection.allCases where !order.contains(section) {
            // Today's habits came later: it goes under the apps in a layout saved before it existed.
            if section == .habits, let apps = order.firstIndex(of: .apps) {
                order.insert(section, at: apps + 1)
            } else if section == .capture,
                      let after = order.firstIndex(of: .habits) ?? order.firstIndex(of: .apps) {
                // Quick capture came later: it goes under Today's habits.
                order.insert(section, at: after + 1)
            } else if section == .mail,
                      let after = order.firstIndex(of: .capture) ?? order.firstIndex(of: .habits) ?? order.firstIndex(of: .apps) {
                // Unread mail came later: it goes under Quick capture.
                order.insert(section, at: after + 1)
            } else if section == .ask,
                      let after = order.firstIndex(of: .mail) ?? order.firstIndex(of: .capture) ?? order.firstIndex(of: .apps) {
                // Ask Joey came later: it goes under Unread mail.
                order.insert(section, at: after + 1)
            } else if section == .brightness, let volume = order.firstIndex(of: .volume) {
                // Display brightness came later too: it goes under the volume.
                order.insert(section, at: volume + 1)
            } else if section == .music,
                      let after = order.firstIndex(of: .brightness) ?? order.firstIndex(of: .volume) {
                // Now playing came later: it goes under the volume and brightness.
                order.insert(section, at: after + 1)
            } else {
                order.append(section)
            }
        }
        self.order = order
        hidden = Set((defaults.stringArray(forKey: Key.hidden) ?? []).compactMap(WelcomeSection.init(rawValue:)))
        showAwayTime = defaults.object(forKey: Key.awayTime) as? Bool ?? true
        showAwaySummary = defaults.object(forKey: Key.awaySummary) as? Bool ?? true
        ownGreetings = defaults.bool(forKey: Key.ownGreetings)
        if let data = defaults.data(forKey: Key.greetings),
           let saved = try? JSONDecoder().decode([WelcomeGreeting].self, from: data) {
            greetings = saved
        } else {
            greetings = WelcomeLayout.starters
        }
    }

    // MARK: Sections

    func shows(_ section: WelcomeSection) -> Bool { !hidden.contains(section) }

    func setShown(_ section: WelcomeSection, _ shown: Bool) {
        if shown { hidden.remove(section) } else { hidden.insert(section) }
    }

    /// The line under the greeting, in Joey's order, shown ones only.
    var underGreeting: [WelcomeSection] { order.filter { $0.isUnderGreeting && shows($0) } }

    /// The blocks below the greeting, in Joey's order, shown ones only.
    var blocks: [WelcomeSection] { order.filter { !$0.isUnderGreeting && shows($0) } }

    /// Everything in one group (the greeting line or the blocks), shown or not, in order.
    func group(of section: WelcomeSection) -> [WelcomeSection] {
        order.filter { $0.isUnderGreeting == section.isUnderGreeting }
    }

    /// Moves a section up (-1) or down (+1) within its own group.
    func move(_ section: WelcomeSection, by offset: Int) {
        var list = group(of: section)
        guard let index = list.firstIndex(of: section) else { return }
        let target = index + offset
        guard list.indices.contains(target) else { return }
        list.swapAt(index, target)
        let line = section.isUnderGreeting ? list : order.filter(\.isUnderGreeting)
        let rest = section.isUnderGreeting ? order.filter { !$0.isUnderGreeting } : list
        order = line + rest
    }

    /// Back to the usual layout. Greetings are kept.
    func resetSections() {
        order = WelcomeSection.allCases
        hidden = []
        showAwayTime = true
        showAwaySummary = true
    }

    // MARK: Greetings

    func addGreeting() {
        greetings.append(WelcomeGreeting(text: "", time: .any))
    }

    func removeGreeting(_ id: UUID) {
        greetings.removeAll { $0.id == id }
    }

    /// Greetings that may be used at a moment: those for that part of the day plus the "any time" ones.
    func choices(at date: Date = Date()) -> [WelcomeGreeting] {
        let now = GreetingTime.of(date)
        return greetings.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ($0.time == .any || $0.time == now)
        }
    }

    /// The greeting for the welcome screen: one of Joey's own for now (picked at random), or Tap In's usual one.
    func greeting(name: String, fallback: String, at date: Date = Date()) -> String {
        guard ownGreetings, let pick = choices(at: date).randomElement() else { return fallback }
        let text = WelcomeLayout.fill(pick.text, name: name)
        return text.isEmpty ? fallback : text
    }

    static func fill(_ text: String, name: String) -> String {
        text.replacingOccurrences(of: "{name}", with: name, options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Settings panel (on the Tap In screen)

/// Choose, hide and reorder the welcome screen's sections, and write your own greetings.
struct WelcomeLayoutPanel: View {
    @ObservedObject private var layout = WelcomeLayout.shared
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        Panel("Customise the welcome screen") {
            Button("Preview") { WelcomeWindow.shared.show(awayFor: nil) }
                .help("Show the welcome screen now")
            Button("Reset layout") {
                withAnimation(.easeOut(duration: 0.2)) { layout.resetSections() }
            }
            .help("Show every section in the usual order. Your greetings are kept.")
        } content: {
            HStack(alignment: .top, spacing: 28) {
                sections
                    .frame(maxWidth: 380, alignment: .leading)
                greetings
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Sections

    private var sections: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Under the greeting")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(layout.order.filter(\.isUnderGreeting)) { section in
                    row(section)
                }
                Toggle(isOn: $layout.showAwayTime) {
                    Label("How long you were out", systemImage: "clock.arrow.circlepath")
                }
                .padding(.top, 2)
                Toggle(isOn: $layout.showAwaySummary) {
                    Label("While you were out: people seen and missed events", systemImage: "eye")
                }
                // New features added while you were out, with "What's new" (TapIn/WelcomeNewFeatures.swift).
                WelcomeNewFeaturesSettings()
                // "Turn It On" beside features in its "What's new" list (Services/Launcher/WhatsNewListTurnOn.swift).
                WhatsNewListTurnOnSettings(parentKey: WelcomeNewFeatures.key, withIcon: true)
                // One switch for every keyboard setting on the welcome (TapIn/WelcomeKeyboardAll.swift).
                WelcomeKeyboardAllSettings()
                // Press ? for a card of the keys that work right now (TapIn/WelcomeKeysCard.swift).
                WelcomeKeysCardSettings()
                // A "?" in the welcome's corner to open that card with a click (TapIn/WelcomeKeysCardButton.swift).
                WelcomeKeysCardButtonSettings()
                // Lines on that card for the search box's ways to open it (TapIn/WelcomeKeysCardPaletteLine.swift).
                WelcomeKeysCardPaletteLineSettings()
                // Photos of who was seen, first thing (TapIn/WelcomeSeenPhotos.swift).
                WelcomeSeenPhotosSettings()
                // "2 older photos to check" link (TapIn/WelcomeOlderUnchecked.swift).
                WelcomeOlderUncheckedSettings()
                // One switch for Return to close a quiet welcome and both its hints (TapIn/WelcomeQuietReturnAll.swift).
                WelcomeQuietReturnAllSettings()
                // Return closes the welcome when there are no photos to check (TapIn/WelcomeQuietReturn.swift).
                WelcomeQuietReturnSettings()
                // Joey's spoken "photos to check" kept on screen (TapIn/WelcomeSpokenPhotos.swift).
                WelcomeSpokenPhotosSettings()
                // "Hear the greeting again" button (TapIn/WelcomeGreetingReplay.swift).
                WelcomeGreetingReplaySettings()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Below")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(layout.order.filter { !$0.isUnderGreeting }) { section in
                    row(section)
                }
            }
            MorningBriefSettings()
            WelcomeHabitsSettings()
            // "tonight" in the capture box (TapIn/WelcomeCaptureTonight.swift).
            WelcomeCaptureTonightSettings()
            WelcomeMailSettings()
            WelcomeAskSettings()
            // The evening "Goodnight" button (TapIn/WelcomeGoodnight.swift).
            WelcomeGoodnightSettings()
            Text("Tick what shows, and use the arrows to change the order. Hidden apps also turn off the 1 to 8 keys.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ section: WelcomeSection) -> some View {
        let list = layout.group(of: section)
        let index = list.firstIndex(of: section) ?? 0
        return HStack(spacing: 6) {
            Toggle(isOn: Binding(
                get: { layout.shows(section) },
                set: { layout.setShown(section, $0) }
            )) {
                Label(section.title, systemImage: section.symbol)
                    .foregroundStyle(layout.shows(section) ? Color.primary : Color.secondary)
            }
            Spacer(minLength: 8)
            Button {
                withAnimation(.easeOut(duration: 0.2)) { layout.move(section, by: -1) }
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .help("Move up")
            .accessibilityLabel("Move \(section.title) up")
            Button {
                withAnimation(.easeOut(duration: 0.2)) { layout.move(section, by: 1) }
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index >= list.count - 1)
            .help("Move down")
            .accessibilityLabel("Move \(section.title) down")
        }
    }

    // MARK: Greetings

    private var greetings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Use my own greetings", isOn: $layout.ownGreetings)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(layout.greetings) { greeting in
                    GreetingRow(greeting: binding(for: greeting.id)) {
                        withAnimation(.easeOut(duration: 0.2)) { layout.removeGreeting(greeting.id) }
                    }
                }
                Button {
                    layout.addGreeting()
                } label: {
                    Label("Add a greeting", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
            .disabled(!layout.ownGreetings)
            .opacity(layout.ownGreetings ? 1 : 0.55)
            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var summary: String {
        guard layout.ownGreetings else {
            return "Off: it says \"\(tapIn.greeting)\". Turn this on to write your own; {name} becomes \(tapIn.firstName)."
        }
        let now = GreetingTime.of(Date())
        let count = layout.choices().count
        if count == 0 {
            return "None fit the \(now.title.lowercased()) yet, so it says \"\(tapIn.greeting)\". {name} becomes \(tapIn.firstName)."
        }
        let one = count == 1 ? "this greeting" : "one of these \(count) at random"
        return "Right now (\(now.title.lowercased())) it picks \(one). {name} becomes \(tapIn.firstName)."
    }

    /// A binding to one greeting by its id, so deleting a row never points at the wrong one.
    private func binding(for id: UUID) -> Binding<WelcomeGreeting> {
        Binding(
            get: { layout.greetings.first { $0.id == id } ?? WelcomeGreeting(text: "") },
            set: { updated in
                if let index = layout.greetings.firstIndex(where: { $0.id == id }) {
                    layout.greetings[index] = updated
                }
            }
        )
    }
}

private struct GreetingRow: View {
    @Binding var greeting: WelcomeGreeting
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("Welcome back, {name}", text: $greeting.text)
                .textFieldStyle(.roundedBorder)
            Picker("When", selection: $greeting.time) {
                ForEach(GreetingTime.allCases) { time in
                    Text(time.hours.isEmpty ? time.title : "\(time.title) (\(time.hours))").tag(time)
                }
            }
            .labelsHidden()
            .frame(width: 190)
            Button(action: remove) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this greeting")
            .accessibilityLabel("Delete greeting")
        }
    }
}
