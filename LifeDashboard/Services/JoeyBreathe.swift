import SwiftUI
import AppKit

// MARK: - Joey starts a breathing break (12 Dec)

/// Ask Joey for a breather: "Joey, let's breathe", "Joey, two minutes of calm breathing",
/// "a 4-7-8 break before bed", "stop the breathing", "how many breathing breaks today?".
/// It opens the same guided Breathe window as the ⌘K box (Services/Launcher/BreatheMore.swift),
/// in your usual pattern and length unless you say otherwise, and it counts towards today's breaks.
/// With "More ways to breathe" switched off it's always the original one-minute box break.
/// Never while Tap In has you away. Nothing goes online beyond the normal chat with Joey.
/// Switch: Settings, Joey, "Controlling the Mac", "Joey can start a breathing break"
/// (UserDefaults joey.breathe, on).
@MainActor
enum JoeyBreathe {
    nonisolated static let key = "joey.breathe"
    nonisolated static let toolName = "breathe"
    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "A guided breathing break on the Mac's screen: a small window with a circle that grows and shrinks and says when to breathe in, hold and out. Use start for \u{201C}let's breathe\u{201D}, \u{201C}I need a breather\u{201D}, \u{201C}two minutes of calm breathing\u{201D}, \u{201C}a 4-7-8 break\u{201D}; stop to close it; count for \u{201C}how many breathing breaks today?\u{201D}. Patterns: box (in 4, hold 4, out 4, hold 4), relax (4-7-8, good before sleep), calm (in 5, out 5). Leave pattern and minutes out to use the user's usual ones. Once it's started, keep your reply to a few calm words; the window does the guiding.", [
            "action": ClaudeAPI.choice("What to do", ["start", "stop", "count"]),
            "pattern": ClaudeAPI.choice("For start: which pattern. Leave out for the usual one.", ["usual", "box", "relax", "calm"]),
            "minutes": ClaudeAPI.integer("For start: how long, 1 to 10 minutes. Leave out for the usual length.")
        ], required: ["action"])
    }

    /// Joey's breathe tool.
    static func joey(action: String, pattern: String, minutes: Int?) -> String {
        guard isOn else {
            return "Breathing breaks from Joey are switched off (Settings, Joey, \u{201C}Joey can start a breathing break\u{201D}). Say so in one short sentence."
        }
        switch action {
        case "stop":
            BreatheGuidePanel.close()
            BreathePanel.close()
            return "Closed the breathing window. Reply in a few words."
        case "count":
            let done = BreatheMore.doneToday
            return done == 0
                ? "No breathing breaks finished today yet (counted on this Mac)."
                : "\(done) breathing break\(done == 1 ? "" : "s") finished today (counted on this Mac)."
        default:
            // Nobody is at the desk to follow it while Tap In has the Mac locked.
            guard TapIn.shared.state == .home else {
                return "Tap In has the Mac in Away mode, so no breathing window was opened. Say so in one short sentence."
            }
            guard BreatheMore.isOn else {
                BreathePanel.show()
                return "Started a one-minute box breathing break (patterns and longer breaks are switched off in Settings, Search, \u{201C}More ways to breathe\u{201D}). Reply in a few calm words."
            }
            let chosen = BreathePattern(rawValue: pattern.lowercased()) ?? BreatheMore.usualPattern
            let length = minutes.map { min(10, max(1, $0)) } ?? BreatheMore.usualMinutes
            BreatheGuidePanel.show(chosen, minutes: length)
            return "Started a \(length)-minute \(chosen.name) breathing break (\(chosen.detail)) in a small window on screen. Reply in a few calm words; don't explain the steps."
        }
    }
}

/// Settings, Joey, "Controlling the Mac".
struct JoeyBreatheSettings: View {
    @AppStorage(JoeyBreathe.key) private var isOn = true

    var body: some View {
        Toggle("Joey can start a breathing break", isOn: $isOn)
            .help("\u{201C}Joey, let's breathe\u{201D}, \u{201C}two minutes of calm breathing\u{201D}, \u{201C}a 4-7-8 break\u{201D}. Opens the same Breathe window as the \u{2318}K box, in your usual pattern unless you say otherwise. Never while Tap In has you away.")
    }
}
