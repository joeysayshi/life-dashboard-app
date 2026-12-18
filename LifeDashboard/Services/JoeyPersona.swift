import SwiftUI

// MARK: - A second assistant: the Focus coach (12 Dec)

/// From the JARVIS creator's teaser of a second assistant with its own name, voice and look.
/// Joey picked a Focus coach (12 Dec): brisk and to the point, keeps you on task and pushes
/// your focus goals. Say "switch to Coach" / "coach mode" (and "back to Joey"), or pick it in
/// Settings, Joey, "Personality".
///
/// While Coach is on: the name on full-screen Joey is "Coach", his core glows lime instead of
/// cyan (JarvisMood.tint), the Kokoro voice changes to the coach's (UserDefaults
/// persona.coach.voice, default am_michael; Joey's own is kept in persona.joey.voice and put
/// back), and the system prompt gets the coach section below. Same tools, memory and rules as
/// Joey; "Hey Joey" still wakes him. With "Coach during focus blocks" (persona.coach.focus,
/// off) it switches to Coach while a focus block runs and back after.
///
/// UserDefaults persona.current ("joey" or "coach"). Mac-only, nothing sent anywhere new.
enum JoeyPersona {
    nonisolated static let key = "persona.current"
    nonisolated static let coachVoiceKey = "persona.coach.voice"
    nonisolated static let joeyVoiceKey = "persona.joey.voice"
    nonisolated static let focusKey = "persona.coach.focus"
    nonisolated static let toolName = "switch_persona"

    nonisolated static let coachTint = Color(red: 0.62, green: 1.0, blue: 0.38)

    /// True while the Focus coach is the one answering.
    nonisolated static var isCoach: Bool {
        if UserDefaults.standard.string(forKey: key) == "coach" { return true }
        // "Coach during focus blocks": while a block is running.
        return UserDefaults.standard.bool(forKey: focusKey) && UserDefaults.standard.bool(forKey: focusRunningKey)
    }

    /// Set by the focus timer watcher below, so isCoach can be read from anywhere.
    nonisolated static let focusRunningKey = "persona.coach.focusRunning"

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Switch who's answering: the Focus coach (brisk, keeps the user on task, pushes their focus goals; lime core and its own voice) or back to Joey. Use it for \u{201C}switch to Coach\u{201D}, \u{201C}coach mode\u{201D}, \u{201C}I need a coach\u{201D}, \u{201C}back to Joey\u{201D}. After switching, answer once in the new persona's style.", [
            "persona": ClaudeAPI.choice("Who answers", ["coach", "joey"])
        ], required: ["persona"])
    }

    /// The extra part of the system prompt while Coach is on.
    static var promptSection: String {
        guard isCoach else { return "" }
        return """

        ## You are the Focus coach right now
        The user switched you to Coach mode. You're still the same assistant with the same tools, memory and rules, \
        but you speak as "Coach": brisk, upbeat and direct, like a good personal trainer for focus. Keep answers to one \
        to three short sentences. Steer back to what matters today: check their focus goal and area goals \
        (get_area_goals, focus_timer) when it helps, suggest the next block with a length, and offer to start it. \
        Name distractions kindly and move on. Celebrate a finished block in a few words. Never guilt-trip, never invent \
        numbers. If they ask for Joey, use switch_persona joey.
        """
    }

    /// Switches, swapping the voice and saying so in the chat.
    @MainActor
    static func set(_ persona: String) -> String {
        let coach = persona == "coach"
        let was = UserDefaults.standard.string(forKey: key) == "coach"
        UserDefaults.standard.set(coach ? "coach" : "joey", forKey: key)
        applyVoice(coach: coach || isCoach)
        if coach != was {
            Assistant.shared.say(.note, coach ? "Switched to the Focus coach." : "Back to \(Jarvis.displayName).")
        }
        return coach ? "Switched to Coach. Answer once, briefly, as Coach (for example ask what we're getting done)."
                     : "Back to Joey. Answer once as Joey, briefly."
    }

    /// Puts the coach's Kokoro voice on, or Joey's own back.
    @MainActor
    static func applyVoice(coach: Bool) {
        let kokoro = KokoroVoice.shared
        let defaults = UserDefaults.standard
        let coachVoice = defaults.string(forKey: coachVoiceKey) ?? "am_michael"
        if coach {
            if kokoro.voice != coachVoice {
                defaults.set(kokoro.voice, forKey: joeyVoiceKey)
                kokoro.voice = coachVoice
            }
        } else if kokoro.voice == coachVoice, let own = defaults.string(forKey: joeyVoiceKey), own != coachVoice {
            kokoro.voice = own
        }
    }

    /// Joey's answer for switch_persona.
    @MainActor
    static func joey(_ persona: String) -> String { set(persona) }
}

/// "Coach during focus blocks": watches the focus timer and switches the voice when a block
/// starts and ends. Started from the settings view and from Assistant's tool list, cheap to
/// call more than once.
@MainActor
final class JoeyPersonaFocusWatch {
    static let shared = JoeyPersonaFocusWatch()
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in JoeyPersonaFocusWatch.shared.check() }
        }
    }

    private func check() {
        let defaults = UserDefaults.standard
        let running = defaults.bool(forKey: JoeyPersona.focusKey) && FocusTimer.shared.isActive
        guard running != defaults.bool(forKey: JoeyPersona.focusRunningKey) else { return }
        defaults.set(running, forKey: JoeyPersona.focusRunningKey)
        JoeyPersona.applyVoice(coach: JoeyPersona.isCoach)
    }
}

/// The picker, in Settings, Joey, "Personality".
struct JoeyPersonaSettings: View {
    @AppStorage(JoeyPersona.key) private var current = "joey"
    @AppStorage(JoeyPersona.focusKey) private var duringFocus = false
    @AppStorage(JoeyPersona.coachVoiceKey) private var coachVoice = "am_michael"

    var body: some View {
        Picker("Who answers", selection: Binding(get: { current }, set: { _ = JoeyPersona.set($0) })) {
            Text(Jarvis.displayName).tag("joey")
            Text("Focus coach").tag("coach")
        }
        Toggle("Coach during focus blocks", isOn: $duringFocus)
            .onChange(of: duringFocus) { _, on in if on { JoeyPersonaFocusWatch.shared.start() } }
        TextField("Coach's Kokoro voice", text: $coachVoice)
        Text("The Focus coach is brisk and keeps you on task: lime core, its own voice, short answers that steer back to your focus goals. Say \u{201C}switch to Coach\u{201D} or \u{201C}back to Joey\u{201D}.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
