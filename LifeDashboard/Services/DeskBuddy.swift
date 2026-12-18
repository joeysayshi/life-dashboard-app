import AppKit
import SwiftUI

/// "Joey notices" (Joey, 28 Nov 2026): while you're at the desk, every so often Joey looks at your
/// screen and, if there's something worth saying, says one short line you can relate to, out loud
/// and on screen, then listens a few seconds in case you answer (no "Hey Joey" needed).
///
/// Opt-in (Settings, Joey, Voice): the picture of the screen goes to Claude to decide what to say.
/// It's never saved. Life Dashboard's own windows are left out of it. It only runs while:
/// Tap In is home, you've touched the mouse or keyboard in the last minute, Joey isn't busy or
/// talking, it isn't quiet hours, and the app in front isn't a password manager, banking or
/// settings app. At most one remark every few minutes (Every), and Claude can choose to say nothing.
@MainActor
final class DeskBuddy: ObservableObject {
    static let shared = DeskBuddy()

    // On by default: Joey asked for it (28 Nov 2026). Switch in Settings, Joey, Voice.
    @Published var isOn = UserDefaults.standard.object(forKey: "deskBuddy.on") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "deskBuddy.on"); isOn ? start() : stop() }
    }
    /// Minutes between looks.
    @Published var every = UserDefaults.standard.object(forKey: "deskBuddy.every") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(every, forKey: "deskBuddy.every") }
    }
    @Published var speakOut = UserDefaults.standard.object(forKey: "deskBuddy.speak") as? Bool ?? true {
        didSet { UserDefaults.standard.set(speakOut, forKey: "deskBuddy.speak") }
    }
    @Published private(set) var lastRemark = ""
    @Published private(set) var lastLook: Date?

    private var loop: Task<Void, Never>?
    private var lastApp = ""
    private var recent: [String] = []

    /// Apps whose screens are never looked at.
    private static let privateApps = ["1password", "bitwarden", "keychain access", "passwords", "lastpass", "dashlane",
                                      "system settings", "commbank", "westpac", "anz", "nab", "paypal", "wallet"]

    func start() {
        guard isOn, loop == nil else { return }
        loop = Task { @MainActor [weak self] in
            // A first look a minute after you sit down, then every few minutes.
            try? await Task.sleep(for: .seconds(60))
            while !Task.isCancelled, let self, self.isOn {
                await self.lookOnce()
                try? await Task.sleep(for: .seconds(Double(max(3, self.every)) * 60))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private var atDesk: Bool {
        guard TapIn.shared.state != .away else { return false }
        let anyInput = CGEventType(rawValue: ~0) ?? .null
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) < 60
    }

    private var quietNow: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 23 || hour < 7
    }

    /// One look (also "Try it now" in Settings, which skips the at-desk and quiet-hours checks).
    func lookOnce(force: Bool = false) async {
        guard ClaudeAPI.hasKey, TapIn.shared.state != .away else { return }
        if !force {
            guard atDesk, !quietNow else { return }
        }
        guard !Assistant.shared.isBusy, !VoiceOutput.shared.isSpeaking, !HeyJoey.shared.listeningNow else { return }
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        if DeskBuddy.privateApps.contains(where: { front.lowercased().contains($0) }) { return }
        guard let jpeg = try? await MacControl.shared.snapshotForDesk() else { return }
        lastLook = Date()

        let name = AppStore.shared.data.settings.name.isEmpty ? "the user" : AppStore.shared.data.settings.name
        var system = "You are Joey, a friendly, sharp assistant sitting beside \(name) at his desk in Australia. "
        system += "You'll see a picture of his screen. If there's something genuinely worth saying, say ONE short spoken line "
        system += "(under 25 words) he can relate to: a friendly reaction, a useful tip about what he's doing, a heads-up, or a bit of fun. "
        system += "Talk to him directly, casually, like a mate. Don't describe the screen back to him. "
        system += "Never read out private messages, emails, passwords, codes or money amounts, and never comment on people's looks. "
        system += "If nothing's worth saying, or he's watching something, in a call, or reading quietly, reply with exactly SKIP. "
        system += "Use Australian spelling and say units as words."
        if !recent.isEmpty {
            system += " Things you've already said recently (don't repeat them or their topic): " + recent.joined(separator: " | ")
        }
        if front == lastApp { system += " He's been in \(front) since your last look; only speak if something new is going on." }
        lastApp = front

        let message: [String: Any] = [
            "role": "user",
            "content": [
                ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
                ["type": "text", "text": "App in front: \(front). Anything to say?"],
            ],
        ]
        guard let response = try? await ClaudeAPI.send(model: "claude-sonnet-5-5", system: system,
                                                        messages: [message], tools: [], maxTokens: 120),
              let content = response["content"] as? [[String: Any]] else { return }
        let line = ClaudeAPI.text(in: content).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \n"))
        guard !line.isEmpty, line.uppercased() != "SKIP", !line.uppercased().hasPrefix("SKIP"),
              TapIn.shared.state != .away, !Assistant.shared.isBusy, !VoiceOutput.shared.isSpeaking else { return }

        lastRemark = line
        recent.append(line)
        if recent.count > 6 { recent.removeFirst() }
        // It's part of the conversation, so if you answer, Joey knows what he said.
        AppStore.shared.data.chat.append(ChatLine(role: .joey, text: line))
        HeyJoeyHUD.shared.remark(line)
        if speakOut {
            await VoiceOutput.shared.speak(line)
            HeyJoey.shared.openReplyWindow(seconds: 8)
        }
    }
}

/// Settings, Joey, Voice.
struct DeskBuddySetting: View {
    @ObservedObject private var buddy = DeskBuddy.shared
    @State private var trying = false

    var body: some View {
        Toggle("Joey notices what you're doing at the desk and says something", isOn: $buddy.isOn)
        if buddy.isOn {
            Picker("Every", selection: $buddy.every) {
                Text("5 minutes").tag(5)
                Text("10 minutes").tag(10)
                Text("20 minutes").tag(20)
                Text("30 minutes").tag(30)
            }
            Toggle("Say it out loud (otherwise just on screen)", isOn: $buddy.speakOut)
            HStack {
                Button(trying ? "Looking…" : "Try it now") {
                    trying = true
                    Task { await buddy.lookOnce(force: true); trying = false }
                }
                .disabled(trying)
                if !buddy.lastRemark.isEmpty {
                    Text("Last: \u{201C}\(buddy.lastRemark)\u{201D}").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Text("Only while you're at the desk (Tap In home, using the Mac), not from 11 pm to 7 am, and never in password, banking or settings apps. A picture of the screen goes to Claude to decide what to say; it isn't saved, and Life Dashboard's own windows are left out. Joey may decide there's nothing to say.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
