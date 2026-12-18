import SwiftUI

// MARK: - Add time and stop, next to the running timer

/// Small "+15" and "Stop" buttons beside the running focus block, in the menu bar panel and on the
/// welcome screen's focus row, so you can stretch or end a block without opening the Focus screen
/// or typing in ⌘K. "+15" stretches the block itself (FocusTimer.extend, the same as "add 15
/// minutes" in ⌘K or to Joey), so it logs its full new length when it ends; never past four hours.
/// Right-click "+15" for +5, +10, +30 or +60 instead. "Stop" keeps the minutes done so far, like the
/// Focus screen's Stop button. The menu bar panel also shows when the block will end ("ends 3:45 pm").
///
/// Switches: Settings, General, "Focus timer": "+ time and Stop in the menu bar panel"
/// (UserDefaults menuBar.focusButtons, on), "+ time, pause and Stop on the welcome screen"
/// (UserDefaults welcome.focusButtons, on) and "Add" 5/10/15/30 min (UserDefaults focusButtons.extra, 15).
/// The welcome screen switch is also under "Customise the welcome screen", Today's habits.
/// Nothing new is saved or sent anywhere.
enum FocusQuickButtons {
    static let menuBarKey = "menuBar.focusButtons"
    static let welcomeKey = "welcome.focusButtons"
    static let extraKey = "focusButtons.extra"

    static let defaultExtra = 15
    static let extraChoices = [5, 10, 15, 30]
    /// What right-clicking "+15" offers.
    static let menuChoices = [5, 10, 15, 30, 60]

    /// True when the timer is in a focus block (running or paused) that can still be stretched.
    @MainActor static func canAdd(_ timer: FocusTimer) -> Bool {
        timer.isActive && timer.phase == .focus && FocusTimer.longestBlock - timer.total >= 60
    }

    /// "3:45 pm" style end time, or nil while paused or idle.
    @MainActor static func endText(_ timer: FocusTimer) -> String? {
        guard timer.phase == .focus, let end = timer.endsAt else { return nil }
        return end.formatted(date: .omitted, time: .shortened)
    }

    /// Hover text for "+15": the new end time, or how long will be left once resumed.
    @MainActor static func addHelp(_ timer: FocusTimer, minutes: Int) -> String {
        guard canAdd(timer) else { return "This block is already four hours, the longest a block can be" }
        if let end = timer.endsAt {
            let new = end.addingTimeInterval(Double(minutes) * 60)
            return "Add \(minutes) min to this block: ends at \(new.formatted(date: .omitted, time: .shortened)) instead of \(end.formatted(date: .omitted, time: .shortened)). Right-click for other lengths."
        }
        return "Add \(minutes) min to this paused block. Right-click for other lengths."
    }
}

/// The "+15" button. Right-click for other lengths.
struct FocusAddTimeButton: View {
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(FocusQuickButtons.extraKey) private var extra = FocusQuickButtons.defaultExtra
    /// Smaller text for the welcome screen's row.
    var font: Font = .body

    var body: some View {
        Button {
            timer.extend(minutes: extra)
        } label: {
            Text("+\(extra)")
                .font(font)
                .monospacedDigit()
        }
        .disabled(!FocusQuickButtons.canAdd(timer))
        .help(FocusQuickButtons.addHelp(timer, minutes: extra))
        .accessibilityLabel("Add \(extra) minutes to the focus block")
        .contextMenu {
            ForEach(FocusQuickButtons.menuChoices, id: \.self) { minutes in
                Button("Add \(minutes) min") {
                    timer.extend(minutes: minutes)
                }
            }
        }
    }
}

/// The buttons on the welcome screen's focus row while a block runs: pause or resume, "+15" and Stop.
struct WelcomeFocusButtons: View {
    @ObservedObject private var timer = FocusTimer.shared

    var body: some View {
        HStack(spacing: 6) {
            Button {
                timer.toggle()
            } label: {
                Image(systemName: timer.status == .running ? "pause.fill" : "play.fill")
                    .font(.callout)
            }
            .help(timer.status == .running ? "Pause the focus block" : "Carry on with the focus block")
            .accessibilityLabel(timer.status == .running ? "Pause focus" : "Resume focus")

            FocusAddTimeButton(font: .callout)

            Button {
                timer.finishEarly()
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.callout)
            }
            .help(timer.elapsedMinutes >= 1
                  ? "End the block now and keep the \(timer.elapsedMinutes) min done"
                  : "End the block now")
        }
        .buttonStyle(.bordered)
    }
}

/// The switches, in Settings, General, "Focus timer".
struct FocusQuickButtonsSettings: View {
    @AppStorage(FocusQuickButtons.menuBarKey) private var menuBar = true
    @AppStorage(FocusQuickButtons.welcomeKey) private var welcome = true
    @AppStorage(FocusQuickButtons.extraKey) private var extra = FocusQuickButtons.defaultExtra

    var body: some View {
        Toggle("+ time and Stop in the menu bar panel", isOn: $menuBar)
            .help("While a focus block runs, the menu bar panel shows a \"+\(extra)\" button next to Pause and Stop, and when the block will end.")
        Toggle("+ time, pause and Stop on the welcome screen", isOn: $welcome)
            .help("While a focus block runs, the welcome screen's focus row (under Today's habits) shows pause, \"+\(extra)\" and Stop buttons.")
        if menuBar || welcome {
            Picker("Add", selection: $extra) {
                ForEach(FocusQuickButtons.extraChoices, id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            }
            .help("How much the + button adds. Right-click it for other lengths.")
        }
    }
}
