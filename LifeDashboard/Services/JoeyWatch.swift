import SwiftUI
import ImageIO

// MARK: - "Joey, watch this": watch while I work (12 Dec)

/// Watch mode, from the JARVIS video where the assistant keeps an eye on what you're doing
/// and talks you through it. Say "Joey, watch this" (or "watch me solder this", "keep an eye
/// on this") and every 10 seconds Joey checks the camera. When the picture has changed since
/// his last look he looks properly (one picture to Claude, through look_through_camera) and
/// speaks only when there's something worth saying: a mistake, the next step, the answer to
/// what you were asking. Otherwise he stays quiet and nothing shows in the chat.
///
/// Stops on "stop watching", after 10 minutes, when Tap In goes Away, or when the camera look
/// is switched off. While it's on, full-screen Joey shows a red WATCHING light with the time
/// left (JoeyWatchBadge), and the chat gets a line when it starts and stops.
///
/// Needs "Let Joey look through the camera" (JoeyVision, joey.vision) and its own switch,
/// UserDefaults joey.watch (off; Settings, Joey, "Controlling the Mac"). Joey's watch_mode
/// tool starts and stops it. The change check happens on the Mac from a tiny grey copy of the
/// picture; pictures are never saved, and only the looks that go to Joey leave the Mac.
@MainActor
final class JoeyWatch: ObservableObject {
    static let shared = JoeyWatch()

    nonisolated static let key = "joey.watch"
    nonisolated static let toolName = "watch_mode"
    nonisolated static var isAllowed: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && JoeyVision.isOn
    }

    static let every: TimeInterval = 10
    static let longest: TimeInterval = 10 * 60

    @Published private(set) var isOn = false
    @Published private(set) var until: Date?
    /// What the user said they're doing, passed on with each look.
    private var task = ""
    private var loop: Task<Void, Never>?
    private var lastSeen: [UInt8] = []

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Watch mode: keep looking through the camera every 10 seconds while the user works, and speak up only when something is worth saying. Use start for \u{201C}watch this\u{201D}, \u{201C}watch me do this\u{201D}, \u{201C}keep an eye on this\u{201D}, \u{201C}tell me if I get it wrong\u{201D}; stop for \u{201C}stop watching\u{201D}, \u{201C}that's it\u{201D}. It stops by itself after 10 minutes.", [
            "action": ClaudeAPI.choice("start or stop", ["start", "stop"]),
            "task": ClaudeAPI.string("For start: what the user is doing and wants help with, in a few words")
        ], required: ["action"])
    }

    /// Joey's answer for watch_mode.
    func joey(action: String, task: String) -> String {
        if action == "stop" {
            guard isOn else { return "Watch mode wasn't on. Say so briefly." }
            stop(reason: "Stopped watching.")
            return "Stopped watching. Confirm in a few words."
        }
        guard UserDefaults.standard.object(forKey: Self.key) as? Bool ?? false else {
            return "Watch mode is switched off (Settings, Joey, \u{201C}Joey can watch while I work\u{201D}). Say so in one short sentence."
        }
        guard JoeyVision.isOn else {
            return "Watch mode needs \u{201C}Let Joey look through the camera\u{201D} on (Settings, Joey). Say so in one short sentence."
        }
        guard TapIn.shared.state == .home else {
            return "Tap In is Away, so watch mode can't start. Say so in one short sentence."
        }
        start(task: task)
        return "Watch mode is on for up to 10 minutes: you'll be asked to look every 10 seconds when the picture changes. Say in one short sentence that you're watching and they can say \u{201C}stop watching\u{201D}."
    }

    func start(task: String) {
        self.task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        lastSeen = []
        until = Date().addingTimeInterval(Self.longest)
        if !isOn { Assistant.shared.say(.note, "Watching through the camera. Say \u{201C}stop watching\u{201D} to stop.") }
        isOn = true
        loop?.cancel()
        loop = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.every * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self.tick()
            }
        }
    }

    func stop(reason: String) {
        guard isOn else { return }
        loop?.cancel()
        loop = nil
        isOn = false
        until = nil
        lastSeen = []
        Assistant.shared.say(.note, reason)
    }

    private func tick() async {
        guard isOn else { return }
        // Away, switched off, or out of time: stop.
        if TapIn.shared.state != .home { stop(reason: "Stopped watching: Tap In went Away."); return }
        if !Self.isAllowed { stop(reason: "Stopped watching: the camera look was switched off."); return }
        if let until, Date() > until { stop(reason: "Stopped watching after 10 minutes. Say \u{201C}watch this\u{201D} to start again."); return }
        // Don't talk over Joey or interrupt something he's doing.
        let assistant = Assistant.shared
        guard !assistant.isBusy, !VoiceOutput.shared.isSpeaking else { return }
        // Only bother Joey when the picture has changed since his last look.
        guard let shot = try? await SecurityCam.shared.look(), let small = Self.thumbnail(shot.jpeg) else { return }
        if !lastSeen.isEmpty, Self.difference(small, lastSeen) < 7 { return }
        lastSeen = small
        let about = task.isEmpty ? "what they're working on" : task
        let prompt = "[Watch mode, an automatic look; the user didn't type this.] The user is working on: \(about). Call look_through_camera and compare it with what you saw before. If there's something useful to say (a mistake or risk, the next step, a part you can name, the answer to what they asked), say it in one or two short spoken sentences. If not, reply with exactly NOTHING."
        _ = assistant.watchLook(prompt)
    }

    /// A 16 × 12 grey copy of the picture, for telling whether anything moved.
    nonisolated static func thumbnail(_ jpeg: Data) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = 16, height = 12
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Average brightness change per spot, 0–255.
    nonisolated static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        let total = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(a.count)
    }
}

// MARK: - On screen

/// A red WATCHING light with the minutes left, shown at the top of full-screen Joey.
struct JoeyWatchBadge: View {
    @ObservedObject private var watch = JoeyWatch.shared

    var body: some View {
        if watch.isOn, let until = watch.until {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = max(0, Int(until.timeIntervalSince(context.date)))
                HStack(spacing: 8) {
                    Circle().fill(JarvisStyle.red).frame(width: 8, height: 8)
                        .opacity(Int(context.date.timeIntervalSinceReferenceDate) % 2 == 0 ? 1 : 0.35)
                    Text("WATCHING  \(left / 60):\(String(format: "%02d", left % 60))")
                        .font(JarvisStyle.label(10)).tracking(3).foregroundStyle(JarvisStyle.text)
                    Button("Stop") { JoeyWatch.shared.stop(reason: "Stopped watching.") }
                        .buttonStyle(.plain)
                        .font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.red)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .overlay(Capsule().stroke(JarvisStyle.red.opacity(0.6)))
            }
        }
    }
}

/// The switch, in Settings, Joey, "Controlling the Mac", under the camera one.
struct JoeyWatchSettings: View {
    @AppStorage(JoeyWatch.key) private var isOn = false
    @AppStorage(JoeyVision.key) private var visionOn = false

    var body: some View {
        Toggle("Joey can watch while I work (\u{201C}Joey, watch this\u{201D})", isOn: $isOn)
            .disabled(!visionOn)
        Text(visionOn
             ? "Joey checks the camera every 10 seconds for up to 10 minutes and speaks only when it helps. A picture goes to Claude only when something changed. Say \u{201C}stop watching\u{201D} to stop."
             : "Needs \u{201C}Let Joey look through the camera\u{201D} on first.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
