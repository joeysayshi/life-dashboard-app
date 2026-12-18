import SwiftUI
import AppKit

// MARK: - "Tonight" in the welcome screen's quick capture

/// Type "tonight" (or "what ends tonight", "save my run") on its own in the welcome screen's
/// Quick capture box on a Sunday and the area goal runs that end at midnight show as amber chips
/// under the box, longest run first: "Mind · 40 min". One click starts a block on that area just
/// long enough to reach the goal (what's left rounded up to 5 min, 15 min to 2 h, the same as the
/// menu bar panel's chips, ⌘K's "tonight" rows and the welcome screen's ▶) and goes to your desktop,
/// like the "Again" chips. Return (or the "Save run" button) saves the first one that can still be
/// reached. The block starts unnamed, and nothing is added to Tasks or the Journal.
///
/// Only the whole box counts, so "call mum tonight" is still just a task: the words have to be
/// one of the short phrases below. On other days, or when every run is safe, a quiet line says
/// nothing ends tonight and Return adds what you typed as a task or note, as before.
/// Which runs count comes from MenuBarTonightNames.runs (the Sunday reminder's own check), so
/// the welcome screen, menu bar, ⌘K, Joey and the Focus screen always agree.
///
/// Switch: Tap In screen, "Customise the welcome screen", Quick capture: "Typing “tonight” shows
/// the runs that end tonight" (UserDefaults welcome.captureTonight, on). Needs area goals
/// (Focus screen, "Area goals"). Read only; nothing new is saved or sent.
@MainActor
enum WelcomeCaptureTonight {
    static let key = "welcome.captureTonight"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// The whole box has to be one of these, so a task that mentions tonight stays a task.
    private static let phrases: Set<String> = [
        "tonight", "ends tonight", "what ends tonight", "what's ending tonight", "whats ending tonight",
        "what ends", "save my run", "save my runs", "save a run", "save run", "runs at risk",
        "tonight's runs", "tonights runs", "runs ending tonight", "what runs end tonight"
    ]

    /// Whether the box asks for tonight's runs and the feature can answer right now.
    static func asks(_ typed: String) -> Bool {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while text.hasSuffix("?") { text.removeLast() }
        text = text.replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespaces)
        guard phrases.contains(text) else { return false }
        let timer = FocusTimer.shared
        return isOn && FocusAreaGoals.shared.isOn && WeeklyAreaGoals.hasGoals
            && !timer.isActive && timer.phase == .focus
    }

    /// The run Return saves: the longest one that can still be reached, if the box asks for tonight.
    static func returnTarget(for typed: String) -> MenuBarTonightNames.Run? {
        guard asks(typed) else { return nil }
        return MenuBarTonightNames.runs().first(where: \.canSave)
    }

    /// True when Return would save a run instead of adding a task or note.
    static func takesReturn(_ typed: String) -> Bool {
        returnTarget(for: typed) != nil
    }
}

/// Shown under the Quick capture box while "tonight" is typed.
struct WelcomeCaptureTonightRow: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(WelcomeCaptureTonight.key) private var isOn = true
    /// What's in the box.
    let text: String
    /// Starts the block and closes the welcome screen.
    let save: (MenuBarTonightNames.Run) -> Void

    var body: some View {
        if isOn && WelcomeCaptureTonight.asks(text) {
            let _ = (store.data.focus.count, timer.isActive)
            let runs = MenuBarTonightNames.runs()
            VStack(alignment: .leading, spacing: 8) {
                if runs.isEmpty {
                    Label(Day.weekday(Date()) == 1
                          ? "Nothing ends tonight · every run is safe this week. Return adds it as usual."
                          : "Nothing ends tonight · runs only end on Sunday at midnight. Return adds it as usual.",
                          systemImage: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label("Ends tonight", systemImage: "target")
                            .font(.callout)
                            .foregroundStyle(Theme.ember)
                            .help(runs.contains(where: \.canSave)
                                  ? "Area goal runs of weeks in a row that end at midnight. Click one to focus just long enough to save it; Return saves the first."
                                  : "These need more time than is left before midnight. They start again next week.")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(runs) { run in
                                chip(run)
                            }
                        }
                    }
                    .padding(.leading, 6)
                }
            }
            .transition(.opacity)
            .animation(.easeOut(duration: 0.15), value: runs.map(\.id))
        }
    }

    private func chip(_ run: MenuBarTonightNames.Run) -> some View {
        let color = run.area.color
        let weeks = FocusAreaGoalRuns.weeksText(run.weeks, atLimit: run.atLimit)
        return Button {
            save(run)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(run.area.title)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(run.canSave ? MenuBarFocusName.lengthText(run.block) : "Too late")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ember.opacity(run.canSave ? 0.12 : 0.05), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ember.opacity(run.canSave ? 0.35 : 0.15)))
            .contentShape(Capsule())
            .opacity(run.canSave ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!run.canSave)
        .help(run.canSave
              ? "Save your \(run.area.title) run (\(weeks) in a row): focus \(MenuBarFocusName.lengthText(run.block)) on \(run.area.title) and go to your desktop. \(FocusAreaGoals.text(run.left)) still to go this week."
              : "Your \(run.area.title) run (\(weeks) in a row) needs \(FocusAreaGoals.text(run.left)), more than is left before midnight. It starts again next week.")
        .accessibilityLabel(run.canSave
                            ? "Save \(run.area.title) run, \(run.block) minutes"
                            : "\(run.area.title) run, too late to save tonight")
    }
}

/// The switch, in "Customise the welcome screen", under its own "Quick capture" heading.
struct WelcomeCaptureTonightSettings: View {
    @AppStorage(WelcomeCaptureTonight.key) private var isOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quick capture")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle(isOn: $isOn) {
                Label("Typing \u{201C}tonight\u{201D} shows the runs that end tonight", systemImage: "target")
            }
            .help("On a Sunday, type \u{201C}tonight\u{201D} (or \u{201C}save my run\u{201D}) on its own in the capture box and the area goal runs that end at midnight show as chips. One click (or Return) starts a block just long enough to save one. A task that only mentions tonight is still added as a task.")
            // The Today / Tomorrow button beside the box (TapIn/WelcomeCaptureDay.swift).
            WelcomeCaptureDaySettings()
            // "For tomorrow: …" under the box (TapIn/WelcomeCaptureTomorrow.swift).
            WelcomeCaptureTomorrowSettings()
            // Saved timers as chips under the box (TapIn/WelcomeTimerChips.swift).
            WelcomeTimerChipsSettings()
        }
    }
}
