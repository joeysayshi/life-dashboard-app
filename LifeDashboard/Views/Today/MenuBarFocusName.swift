import SwiftUI

// MARK: - Name the next block from the menu bar

/// A small "Name the next block" field under the timer in the menu bar panel while nothing runs,
/// so a block can start named (and filed under the right area) without opening the window.
/// The area is guessed as you type, exactly like the Focus screen's timer and ⌘K's "focus essay 45"
/// (your own past blocks first, then the built-in words); the area menu beside the field shows the
/// guess and lets you change it. You can type a length or an area too, as in ⌘K: "essay 45",
/// "work emails 30", "reading for an hour". Return (or the panel's Start focus button) starts it.
/// What you type goes straight onto the timer's label, so the Focus screen shows the same name.
///
/// Switch: Settings, General, "Focus timer": "Name the next block in the menu bar panel"
/// (UserDefaults menuBar.focusName, on). Nothing new is saved or sent; the block logs like any other.
@MainActor
enum MenuBarFocusName {
    static let key = "menuBar.focusName"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// What Return would start: the name, the length, the area and a few words on where the area came from.
    struct Plan {
        var label: String
        var minutes: Int
        var area: LifeArea?
        var why: String
    }

    /// Reads what's typed the same way ⌘K does. An area typed by name wins; then an area you picked
    /// in the menu; then the guess from the words; then whatever the timer already has.
    static func plan(for typed: String) -> Plan {
        let timer = FocusTimer.shared
        let memory = FocusAreaMemory.shared
        let usual = AppStore.shared.data.settings.focusMinutes
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let request = FocusQuickStart.parse("focus " + text) else {
            return Plan(label: text, minutes: usual, area: timer.area, why: areaWhy(timer.area))
        }
        let minutes = request.minutes ?? usual
        if let area = request.area, request.why == "\(area.title), as you typed" {
            return Plan(label: request.label, minutes: minutes, area: area, why: request.why)
        }
        if memory.source == .chosen {
            return Plan(label: request.label, minutes: minutes, area: timer.area, why: areaWhy(timer.area))
        }
        return Plan(label: request.label, minutes: minutes, area: request.area, why: request.why)
    }

    private static func areaWhy(_ area: LifeArea?) -> String {
        guard let area else { return "No area" }
        if let why = FocusAreaMemory.shared.sourceText { return "\(area.title), \(why)" }
        return area.title
    }

    /// Starts the named block, keeping its area for the whole block (like ⌘K's row).
    static func start() {
        let timer = FocusTimer.shared
        guard !timer.isActive else { return }
        // "tonight" typed on a Sunday: save the longest run that ends tonight instead
        // (Views/Today/MenuBarTonightNames.swift).
        if let run = MenuBarTonightNames.returnTarget(for: timer.label) {
            MenuBarTonightNames.save(run)
            return
        }
        let plan = plan(for: timer.label)
        let memory = FocusAreaMemory.shared
        memory.choose(plan.area)
        memory.holdForBlock()
        timer.label = plan.label
        timer.start(minutes: plan.minutes)
    }

    static func lengthText(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

/// The field, area menu and one line saying what Return will start. Shown in the menu bar panel
/// under the timer while it's idle and the next phase is focus.
struct MenuBarFocusNameRow: View {
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var memory = FocusAreaMemory.shared
    @AppStorage(MenuBarFocusName.key) private var isOn = true

    var body: some View {
        if isOn && !timer.isActive && timer.phase == .focus {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TextField("Name the next block", text: $timer.label)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { MenuBarFocusName.start() }
                        .help("What you'll work on, like \u{201C}essay\u{201D} or \u{201C}emails 30\u{201D}. The area is guessed from the words; Return starts the block.")
                        .accessibilityLabel("Name of the next focus block")
                    // Same area menu as the welcome screen's focus row (TapIn/WelcomeFocusStreak.swift).
                    WelcomeFocusAreaMenu()
                }
                if !timer.label.trimmingCharacters(in: .whitespaces).isEmpty
                    && MenuBarTonightNames.returnTarget(for: timer.label) == nil {
                    let plan = MenuBarFocusName.plan(for: timer.label)
                    HStack(spacing: 5) {
                        Image(systemName: plan.area == nil ? "return" : "sparkles")
                            .foregroundStyle(plan.area?.color ?? Color.secondary)
                        Text("Return starts \(MenuBarFocusName.lengthText(plan.minutes)) · \(plan.why)")
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(plan.label.isEmpty
                          ? "Starts a \(MenuBarFocusName.lengthText(plan.minutes)) focus block"
                          : "Starts \u{201C}\(plan.label)\u{201D} for \(MenuBarFocusName.lengthText(plan.minutes)), filed under \(plan.area?.title ?? "no area"). Change the area with the menu beside the field.")
                }
            }
            .animation(.easeOut(duration: 0.15), value: timer.label.isEmpty)
        }
    }
}

/// The switch, in Settings, General, "Focus timer".
struct MenuBarFocusNameSettings: View {
    @AppStorage(MenuBarFocusName.key) private var isOn = true

    var body: some View {
        Toggle("Name the next block in the menu bar panel", isOn: $isOn)
            .help("While the timer is idle, the menu bar panel shows a field to name the next block, with its area guessed from the words (\u{201C}essay 45\u{201D} starts 45 min of Mind). Return starts it.")
    }
}
