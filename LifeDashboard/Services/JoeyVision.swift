import SwiftUI

// MARK: - Joey looks through the camera ("what am I holding?")

/// Vision search for Joey (12 Dec), the JARVIS feature where you hold something up to the
/// camera and ask about it: "Joey, what's this?", "what am I holding?", "look at this and find
/// where to buy it", "read this label". Joey takes one picture from the Mac's camera (the same
/// one the Security Camera uses, through SecurityCam.look(), so the two never fight over it),
/// looks at it, and can then use web_search to look the thing up.
///
/// It's Joey's look_through_camera tool (Services/AssistantTools.swift), given to him only while
/// this is switched on. The picture goes to Claude with that one request and nowhere else: it's
/// never saved to disk, never added to the Security Camera's events, and old ones are dropped
/// from the conversation like screenshots (Assistant.pruneScreenshots). Nothing while Tap In is
/// Away, so nobody at the locked Mac can use it to look around the room.
///
/// Off at first. Mac-only setting in UserDefaults joey.vision (Settings, Joey,
/// "Controlling the Mac").
@MainActor
enum JoeyVision {
    nonisolated static let key = "joey.vision"
    nonisolated static let toolName = "look_through_camera"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The tool Joey gets while this is switched on.
    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Take one picture with the Mac's camera to see what the user is showing you. Use it whenever they ask about something they're holding up or pointing at on the desk: \u{201C}what's this?\u{201D}, \u{201C}what am I holding?\u{201D}, \u{201C}look at this\u{201D}, \u{201C}read this label\u{201D}, \u{201C}where can I buy this?\u{201D}, \u{201C}how much is this worth?\u{201D}. After looking, use web_search when they want it looked up (product, price, where to buy, what a part is). Only take one picture per question unless they ask you to look again.", [
            "reason": ClaudeAPI.string("What you're looking for, in a few words")
        ])
    }

    /// The tool result: the picture plus a line of guidance, or a sentence saying why not.
    static func look() async -> Any {
        guard isOn else {
            return "Looking through the camera is switched off (Settings, Joey, \u{201C}Let Joey look through the camera\u{201D}). Say so in one short sentence."
        }
        // While Away nothing is looked at: whoever is at the Mac can't use Joey as a camera.
        guard TapIn.shared.state == .home else {
            return "Tap In is Away, so the camera isn't used for Joey. Say so in one short sentence."
        }
        // Desk gestures running with a camera over the desk (14 Dec): look through that one, with a
        // ring drawn on the pointing fingertip, so "what's this?" means what you're pointing at
        // (Views/Joey/JarvisDesk.swift). Same rules: one picture, memory only.
        let hands = DeskGestures.shared
        if hands.running, !hands.inAir, let shot = await hands.camera.snapshot() {
            JarvisDesk.shared.looked()
            let pointing = shot.pointing.map {
                "A cyan ring is drawn round the user's index fingertip, about \(Int($0.x * 100))% across and \(Int($0.y * 100))% down the picture. When they say this, that or it, they mean the thing at the ring or just beyond the fingertip, not the whole desk."
            } ?? "No fingertip is in view, so they mean what they're holding up or the main thing on the desk."
            let tags = Jarvis.shared.isOpen || JarvisProjector.shared.mode == .desk
                ? " Then tag what you identified with label_desk (x and y as fractions of this picture from its top-left), and for an electronics board, part, tool or component also draw a workbench screen with draw_screen: key specs as stats, its pins or ports in a table, and setup steps, only what you know for sure."
                : ""
            return [
                ["type": "image",
                 "source": ["type": "base64", "media_type": "image/jpeg",
                            "data": shot.jpeg.base64EncodedString()]],
                ["type": "text",
                 "text": "This is the desk camera, looking down at the user's desk right now. \(pointing) Identify it and answer their question briefly; search the web if they want it looked up.\(tags) If you can't make it out, ask them to point again or hold it closer."]
            ] as [[String: Any]]
        }
        do {
            let shot = try await SecurityCam.shared.look()
            return [
                ["type": "image",
                 "source": ["type": "base64", "media_type": "image/jpeg",
                            "data": shot.jpeg.base64EncodedString()]],
                ["type": "text",
                 "text": "This is what the Mac's camera sees right now. Describe or identify what the user is showing you, briefly, and answer their question; search the web if they want it looked up. If you can't make it out, ask them to hold it closer or steadier."]
            ] as [[String: Any]]
        } catch {
            return "Couldn't get a picture from the camera: \(error.localizedDescription). Say so in one short sentence."
        }
    }
}

// MARK: - Settings

/// The switch, in Settings, Joey, "Controlling the Mac".
struct JoeyVisionSettings: View {
    @AppStorage(JoeyVision.key) private var isOn = false

    var body: some View {
        Toggle("Let Joey look through the camera", isOn: $isOn)
        Text("Hold something up and ask \u{201C}Joey, what's this?\u{201D} or \u{201C}where can I buy this?\u{201D}. Joey takes one picture only when you ask, sends it to Claude with that question, and never saves it. Nothing while you're Away.")
            .font(.callout)
            .foregroundStyle(.secondary)
        // Watch while I work sits under it (Services/JoeyWatch.swift).
        JoeyWatchSettings()
    }
}
