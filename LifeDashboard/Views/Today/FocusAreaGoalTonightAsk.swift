import SwiftUI

// MARK: - Ask Joey "what ends tonight?"

/// Ask Joey "what ends tonight?" (23 Nov): Joey's own get_runs_ending_tonight tool, so "what ends
/// tonight?", "which runs am I about to lose?" or "can I still save my Mind run?" gets a real answer:
/// the area goal runs of weeks in a row that end at midnight (Sunday only, since a week runs Monday
/// to Sunday), how much is left for each, how long until midnight, and which one to save first (the
/// longest run). Joey then offers to start the block that saves it, just long enough to reach the
/// goal (what's left rounded up to 5 min, 15 min to 2 h, the same as the welcome screen's ▶), and
/// only starts it through focus_timer once you say yes. On other days he says nothing ends tonight
/// and which runs are going into Sunday. Which runs count comes straight from the Sunday reminder's
/// own check (FocusAreaGoalReminder.atRisk(minRun: 1)), so Joey, the Focus screen, the welcome
/// screen, the menu bar target and the notification always agree.
/// On Sunday evening (from the "Ends tonight" time on the Area goals panel, 6:00 pm by default)
/// while a run is at risk, the welcome screen's Ask Joey adds "What ends tonight?" as its first
/// starter question, in amber.
/// Mac-only settings in UserDefaults: focusAreaGoals.tonightJoey (Joey can answer, on; switch in the
/// Area goals panel's Settings) and welcome.askTonight (the starter chip, on; switch in "Customise
/// the welcome screen", Ask Joey). Both also follow "Joey can see area goals" on the "Your week"
/// card. Read only; nothing new is saved or sent.
@MainActor
enum FocusAreaGoalTonightAsk {
    static let joeyKey = "focusAreaGoals.tonightJoey"
    static let starterKey = "welcome.askTonight"
    static let question = "What ends tonight?"

    /// Joey can answer "what ends tonight?".
    static var joeyOn: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }
    /// The starter chip on the welcome screen.
    static var starterOn: Bool { UserDefaults.standard.object(forKey: starterKey) as? Bool ?? true }

    /// True on Sunday evening while at least one run would end tonight and Joey may say so.
    static func starterShows(now: Date = Date()) -> Bool {
        guard starterOn, joeyOn, WeeklyAreaGoals.joeyCanRead, WeeklyAreaGoals.hasGoals,
              FocusAreaGoalTonight.inWindow(now) else { return false }
        return !FocusAreaGoalReminder.shared.atRisk(minRun: 1).isEmpty
    }

    /// The starter chip's hover text: "Mind ends at midnight; Joey can start a block to save it".
    static func starterHelp() -> String {
        let names = FocusAreaGoalReminder.shared.atRisk(minRun: 1).map(\.area.title)
        let list = names.joined(separator: ", ")
        let verb = names.count == 1 ? "run ends" : "runs end"
        return "Your \(list) \(verb) at midnight. Joey says how much is left and offers to start a block just long enough to save it."
    }

    /// Joey's get_runs_ending_tonight answer, in plain words for him to turn into a reply.
    static func report(now: Date = Date()) -> String {
        guard joeyOn else {
            return "The user has switched off Joey answering \"what ends tonight?\" (Focus screen, \"Area goals\" panel, Settings). Say so; get_area_goals still works."
        }
        guard WeeklyAreaGoals.joeyCanRead else {
            return "The user has switched off Joey reading their area goals (Review screen, \"Your week\" card settings, \"Joey can see area goals\"). Say so."
        }
        let goals = FocusAreaGoals.shared
        guard goals.isOn else {
            return "The Focus screen's \"Area goals\" panel is switched off, so there are no runs that could end. The user can switch it on there and set a weekly target per life area."
        }
        guard !goals.areasWithGoals.isEmpty else {
            return "No area goals are set yet, so nothing can end tonight. The user can add one on the Focus screen, \"Area goals\" panel, \"Add a goal\" (for example 5 h of Mind). You can't set them yourself."
        }

        let timer = FocusTimer.shared
        let rings = goals.progress(store: AppStore.shared, timer: timer).rings
        let runs = FocusAreaGoalRuns.runs()
        let risky = FocusAreaGoalReminder.shared.atRisk(minRun: 1)
        let clock = now.formatted(date: .omitted, time: .shortened)
        var lines: [String] = []

        // Blocks run Monday to Sunday, so a run only ends at midnight on Sunday.
        guard Day.weekday(now) == 1 else {
            let day = now.formatted(.dateTime.weekday(.wide))
            lines.append("Today is \(day), \(clock). Area goal runs (weeks in a row a weekly area goal was reached) only end at midnight on Sunday, so nothing ends tonight.")
            if risky.isEmpty {
                lines.append("No run is at risk this week: every goal with a run going is already reached, or no run is going yet.")
            } else {
                let parts = risky.map { "\($0.area.title) (\(FocusAreaGoalRuns.weeksText($0.run, atLimit: $0.atLimit)) in a row, \(FocusAreaGoals.text($0.left)) still to go this week)" }
                lines.append("Runs that would end on Sunday night if not reached by then: \(parts.joined(separator: "; ")).")
            }
            lines.append(safeLine(rings: rings, runs: runs))
            lines.append("Answer briefly. Only offer to start a block if the user asks to.")
            return lines.joined(separator: "\n")
        }

        let midnight = Calendar.current.startOfDay(for: Day.adding(1, to: now))
        let minutesLeft = max(0, Int(midnight.timeIntervalSince(now) / 60))
        lines.append("Today is Sunday, \(clock): \(FocusAreaGoals.text(minutesLeft)) until midnight, when this week's area goals close.")

        if risky.isEmpty {
            lines.append("Nothing ends tonight: every area goal with a run of weeks in a row going is already reached this week (or no run is going).")
            lines.append(safeLine(rings: rings, runs: runs))
            lines.append("Say so in a sentence or two. No block is needed.")
            return lines.joined(separator: "\n")
        }

        let count = risky.count == 1 ? "1 run ends tonight" : "\(risky.count) runs end tonight"
        lines.append("\(count) unless its goal is reached before midnight (longest run first):")
        for item in risky {
            let run = FocusAreaGoalRuns.weeksText(item.run, atLimit: item.atLimit)
            let next = FocusAreaGoalRuns.weeksText(item.run + 1)
            var line = "- \(item.area.title): \(run) in a row so far; \(FocusAreaGoals.text(item.left)) still to go to make it \(next)."
            if timer.isActive, timer.area == item.area {
                line += " The focus block running now is on this area and already counts; \(timer.timeText) left on it."
            }
            if item.left > minutesLeft {
                line += " That's more than the time left before midnight, so it can't be saved tonight."
            }
            lines.append(line)
        }
        lines.append(safeLine(rings: rings, runs: runs))

        // The one to save first: the longest run that can still be reached before midnight.
        if let save = risky.first(where: { $0.left <= minutesLeft }) {
            let block = WelcomeAreaGoalRuns.blockMinutes(save.left)
            if timer.isActive {
                let state = timer.status == .paused ? "paused" : "running"
                lines.append("A focus block is \(state) now with \(timer.timeText) left, so don't start another. If it isn't on \(save.area.title), suggest switching to \(save.area.title) once it ends (about \(FocusAreaGoals.text(block)) on it saves the run).")
            } else {
                lines.append("To save the longest one, offer to start a \(block) min focus block on \(save.area.title) now (just long enough to reach the goal). Ask first in your reply; only when the user says yes, call focus_timer with action start, area \"\(save.area.rawValue)\" and minutes \(block). Don't start it without a yes.")
            }
        } else {
            lines.append("None of them can be reached before midnight any more. Say so kindly; the runs start again next week.")
        }
        lines.append("Keep the answer short: what ends tonight, how much is left, and the offer.")
        return lines.joined(separator: "\n")
    }

    /// "Safe this week: Work (reached, 3 weeks in a row)." and goals with no run going.
    private static func safeLine(rings: [FocusAreaGoals.Progress], runs: [String: FocusAreaGoalRuns.Run]) -> String {
        var safe: [String] = []
        var fresh: [String] = []
        for ring in rings {
            let run = runs[ring.area.rawValue]
            if ring.reached {
                let weeks = run.map { FocusAreaGoalRuns.weeksText($0.current, atLimit: $0.atLimit) + " in a row" } ?? "reached"
                safe.append("\(ring.area.title) (\(weeks))")
            } else if (run?.current ?? 0) == 0 {
                fresh.append("\(ring.area.title) (\(FocusAreaGoals.text(ring.left)) to go, no run going yet)")
            }
        }
        var parts: [String] = []
        if !safe.isEmpty { parts.append("Already reached this week, so safe: \(safe.joined(separator: ", ")).") }
        if !fresh.isEmpty { parts.append("Not reached, but nothing to lose: \(fresh.joined(separator: ", ")).") }
        return parts.isEmpty ? "No other area goals." : parts.joined(separator: " ")
    }
}

/// "Joey can answer “what ends tonight?”" in the Area goals panel's Settings.
struct FocusAreaGoalTonightAskSettings: View {
    @AppStorage(FocusAreaGoalTonightAsk.joeyKey) private var on = true

    var body: some View {
        Toggle("Joey can answer \u{201C}what ends tonight?\u{201D} and offer a block to save a run", isOn: $on)
            .help("Ask Joey \u{201C}what ends tonight?\u{201D} on a Sunday and he says which area goal runs end at midnight, how much is left, and offers to start a block just long enough to save the longest one (only after you say yes). Uses the same check as the \u{201C}Ends tonight\u{201D} tag.")
    }
}
