import SwiftUI
import AppKit

// Wingman (like the Plug AI texting assistant): a screenshot or paste of a chat in, reply ideas out,
// in the tones you pick and in your own voice; openers and pick-up lines for the person, the moment
// and the mood; their bio worked in; your own profile bio; a read on how the chat's going; and a
// wingman to ask anything. For dates, friends, family or work. Uses Joey's AI (the same Claude
// connection as everything else); screenshots are sent only when you ask and never kept.

enum WingmanTone: String, CaseIterable, Codable, Identifiable {
    case flirty, funny, smooth, chill, sweet, bold, witty, deep, professional
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .flirty: return "heart"
        case .funny: return "face.smiling"
        case .smooth: return "wind"
        case .chill: return "leaf"
        case .sweet: return "sparkles"
        case .bold: return "bolt"
        case .witty: return "lightbulb"
        case .deep: return "moon.stars"
        case .professional: return "briefcase"
        }
    }
}

enum WingmanMode: String, CaseIterable, Codable, Identifiable {
    case dating, friends, family, work
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dating: return "Dating"
        case .friends: return "Friends"
        case .family: return "Family"
        case .work: return "Work"
        }
    }
    var brief: String {
        switch self {
        case .dating: return "a dating chat or someone they're interested in (Tinder, Hinge, Wizz, iMessage)"
        case .friends: return "a chat with friends"
        case .family: return "a chat with family"
        case .work: return "a work or networking message: keep it professional and clear"
        }
    }
}

struct WingmanLine: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var tone: String
    var text: String
    var why: String?

    enum CodingKeys: String, CodingKey { case tone, text, why }
    init(tone: String, text: String, why: String? = nil) { self.tone = tone; self.text = text; self.why = why }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tone = (try? c.decode(String.self, forKey: .tone)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        why = try? c.decode(String.self, forKey: .why)
    }
}

/// What came back for a chat: what's going on, how keen they seem, a tip, and the replies.
struct WingmanRead: Codable, Equatable {
    var read: String
    var interest: Int?
    var tip: String?
    var lines: [WingmanLine]
}

struct WingmanTurn: Identifiable, Equatable {
    let id = UUID()
    var fromMe: Bool
    var text: String
    var image: Data?
}

@MainActor
final class Wingman: ObservableObject {
    static let shared = Wingman()

    @Published var saved: [WingmanLine] = []
    @Published var chat: [WingmanTurn] = []
    @Published var chatBusy = false
    @Published var chatProblem: String?

    /// How you text, learned from your own messages and the replies you pick. Editable.
    @AppStorage("wingman.style") var style = ""
    @AppStorage("wingman.likeMe") var writeLikeMe = true
    @AppStorage("wingman.picks") private var picksRaw = ""

    private let savedKey = "wingman.saved"

    private init() {
        if let data = UserDefaults.standard.data(forKey: savedKey),
           let lines = try? JSONDecoder().decode([WingmanLine].self, from: data) {
            saved = lines
        }
    }

    // MARK: Asking Claude

    private var rules: String {
        """
        You are Wingman, a texting assistant inside Life Dashboard. Help the user write messages that are \
        natural, confident and kind, and that sound like a real person texting (short, lowercase is fine \
        if that's their style, no hashtags, emojis only if they fit). Rules you always keep: be respectful; \
        never manipulative, pushy, guilt-tripping, negging or deceptive; respect a "no" or a cooling chat; \
        nothing sexual or explicit; if anyone in the chat seems to be under 18, keep everything friendly and \
        platonic only. Never make up facts about the other person. Answer only in the JSON shape asked for.
        """
    }

    private var voice: String {
        var lines: [String] = []
        if writeLikeMe, !style.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("How the user texts (match it): \(style)")
        }
        let picks = picksRaw.split(separator: "\n").suffix(12)
        if writeLikeMe, !picks.isEmpty {
            lines.append("Replies they chose before (their taste): " + picks.joined(separator: " | "))
        }
        let name = AppStore.shared.data.settings.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { lines.append("Their name: \(name).") }
        return lines.joined(separator: "\n")
    }

    static func imageBlock(_ jpeg: Data) -> [String: Any] {
        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]
    }

    /// A screenshot made small enough to send (longest side 1600, JPEG).
    static func jpeg(_ data: Data) -> Data? {
        guard let image = NSImage(data: data), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let longest = CGFloat(max(cg.width, cg.height))
        let scale = min(1, 1600 / longest)
        let width = Int(CGFloat(cg.width) * scale), height = Int(CGFloat(cg.height) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    private func ask<T: Decodable>(_ instruction: String, images: [Data] = [], as type: T.Type, maxTokens: Int = 1400) async throws -> T {
        guard ClaudeAPI.hasKey else { throw ClaudeAPI.APIError(message: "Joey isn't set up yet. Sign in to Life Dashboard in Settings, under Joey.") }
        var content: [[String: Any]] = images.compactMap { Wingman.jpeg($0) }.map(Wingman.imageBlock)
        content.append(["type": "text", "text": instruction + (voice.isEmpty ? "" : "\n\n" + voice)])
        let response = try await ClaudeAPI.send(model: AppStore.shared.data.settings.assistantModel, system: rules,
                                                 messages: [["role": "user", "content": content]], tools: [], maxTokens: maxTokens)
        let text = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let end = text.lastIndex(where: { $0 == "}" || $0 == "]" }), start <= end,
              let data = String(text[start...end]).data(using: .utf8) else {
            throw ClaudeAPI.APIError(message: "Wingman's answer came back in an odd shape. Try again.")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ClaudeAPI.APIError(message: "Wingman's answer came back in an odd shape. Try again.")
        }
    }

    private func toneList(_ tones: [WingmanTone]) -> String {
        (tones.isEmpty ? [.smooth, .funny, .chill] : tones).map(\.rawValue).joined(separator: ", ")
    }

    /// Replies for a chat (a screenshot and/or pasted text), with a read on how it's going.
    func replies(screenshot: Data?, chat: String, bio: String, bioImage: Data?, tones: [WingmanTone],
                 mode: WingmanMode, note: String, perTone: Int = 2) async throws -> WingmanRead {
        var instruction = """
        This is \(mode.brief). \(screenshot != nil ? "The first image is a screenshot of the chat: the user's messages are usually on the right (often blue or coloured), the other person's on the left. " : "")\
        \(chat.isEmpty ? "" : "The chat, as pasted:\n\(chat)\n")\
        \(bio.isEmpty ? "" : "Their bio/profile: \(bio)\n")\
        \(bioImage != nil ? "The last image is their bio or profile: use what's in it. " : "")\
        \(note.isEmpty ? "" : "What the user wants: \(note)\n")
        Write \(perTone) reply options for each of these tones: \(toneList(tones)). Each reply answers the last message naturally \
        and keeps the chat going. Also give a one-sentence read of where the chat is at, how interested the other person \
        seems from 1 to 10 (null if you can't tell or it's not that kind of chat), and one short tip.
        JSON only: {"read": "...", "interest": 7, "tip": "...", "lines": [{"tone": "funny", "text": "...", "why": "a few words"}]}
        """
        if screenshot == nil && chat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && bioImage == nil {
            instruction += "\nThere's no chat yet: write openers instead."
        }
        let images = [screenshot, bioImage].compactMap { $0 }
        return try await ask(instruction, images: images, as: WingmanRead.self, maxTokens: 1800)
    }

    /// Openers and pick-up lines for the person, the moment and the mood.
    func openers(person: String, bio: String, bioImage: Data?, moment: String, mood: String, tones: [WingmanTone],
                 mode: WingmanMode, pickupLines: Bool) async throws -> [WingmanLine] {
        let instruction = """
        Write \(pickupLines ? "8 pick-up lines" : "8 opening messages") for \(mode.brief).
        \(person.isEmpty ? "" : "Who they are: \(person)\n")\(bio.isEmpty ? "" : "Their bio/profile: \(bio)\n")\
        \(bioImage != nil ? "The image is their bio or profile: pick up on something specific in it.\n" : "")\
        \(moment.isEmpty ? "" : "The moment: \(moment)\n")\(mood.isEmpty ? "" : "The mood: \(mood)\n")
        Spread them across these tones: \(toneList(tones)). \(pickupLines ? "Clever and charming, never crude or cheesy-creepy." : "Specific beats generic: reference their profile or the moment when you can, and end with something easy to answer.")
        JSON only: [{"tone": "witty", "text": "...", "why": "a few words"}]
        """
        return try await ask(instruction, images: [bioImage].compactMap { $0 }, as: [WingmanLine].self)
    }

    /// Profile bios for the user.
    func bios(about: String, platform: String, tones: [WingmanTone]) async throws -> [WingmanLine] {
        let instruction = """
        Write 5 short profile bios for the user's \(platform.isEmpty ? "dating profile" : platform) from this: \(about)
        Spread them across these tones: \(toneList(tones)). Each under 300 characters, specific, with a hook someone can reply to.
        JSON only: [{"tone": "funny", "text": "...", "why": "a few words"}]
        """
        return try await ask(instruction, as: [WingmanLine].self)
    }

    /// Rewrites a message the user drafted, in the tones picked.
    func polish(_ draft: String, tones: [WingmanTone], mode: WingmanMode) async throws -> [WingmanLine] {
        let instruction = """
        The user drafted this for \(mode.brief): "\(draft)"
        Rewrite it in each of these tones: \(toneList(tones)), keeping what they mean. 1 version per tone.
        JSON only: [{"tone": "chill", "text": "...", "why": "what changed, a few words"}]
        """
        return try await ask(instruction, as: [WingmanLine].self)
    }

    /// Learns how the user texts from messages they wrote.
    func learnStyle(from samples: String) async throws {
        struct Style: Decodable { var style: String }
        let instruction = """
        Here are messages the user wrote: \(samples)
        Describe how they text in 2 to 4 short sentences a writer could copy: length, capitals and punctuation, \
        emoji use, slang, humour, warmth. JSON only: {"style": "..."}
        """
        let learned = try await ask(instruction, as: Style.self, maxTokens: 400)
        style = learned.style
    }

    /// The more you use it, the more it sounds like you: picked replies shape the next ones.
    func picked(_ line: WingmanLine) {
        var picks = picksRaw.split(separator: "\n").map(String.init)
        picks.append(line.text.replacingOccurrences(of: "\n", with: " "))
        picksRaw = picks.suffix(30).joined(separator: "\n")
    }

    // MARK: Wingman chat

    func sendChat(_ text: String, image: Data?) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || image != nil, !chatBusy else { return }
        chat.append(WingmanTurn(fromMe: true, text: trimmed, image: image))
        chatBusy = true
        chatProblem = nil
        defer { chatBusy = false }
        let system = rules.replacingOccurrences(of: " Answer only in the JSON shape asked for.", with: "") + """
         Here you're chatting as a warm, honest wingman: dating and social advice, self-confidence, reading a \
        situation, what to say. Short answers in plain sentences, no markdown. When suggesting a message, put it in quotes.
        """ + (voice.isEmpty ? "" : "\n" + voice)
        var messages: [[String: Any]] = []
        // The conversation sent starts with something the user said.
        var recent = Array(chat.suffix(16))
        while let first = recent.first, !first.fromMe { recent.removeFirst() }
        for turn in recent {
            var content: [[String: Any]] = []
            if let image = turn.image, let jpeg = Wingman.jpeg(image) { content.append(Wingman.imageBlock(jpeg)) }
            content.append(["type": "text", "text": turn.text.isEmpty ? "(screenshot)" : turn.text])
            messages.append(["role": turn.fromMe ? "user" : "assistant", "content": content])
        }
        do {
            let response = try await ClaudeAPI.send(model: AppStore.shared.data.settings.assistantModel, system: system,
                                                     messages: messages, tools: [], maxTokens: 900)
            let answer = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
            chat.append(WingmanTurn(fromMe: false, text: answer.isEmpty ? "…" : answer))
        } catch {
            chatProblem = error.localizedDescription
        }
    }

    // MARK: Keeping lines

    func toggleSaved(_ line: WingmanLine) {
        if let index = saved.firstIndex(where: { $0.text == line.text }) { saved.remove(at: index) } else { saved.insert(line, at: 0) }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: savedKey) }
    }

    func isSaved(_ line: WingmanLine) -> Bool { saved.contains { $0.text == line.text } }

    func copy(_ line: WingmanLine) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line.text, forType: .string)
        picked(line)
        Haptic.tap()
    }

    /// Types it into the app you were in (needs "Let Joey see and control the screen").
    func typeIt(_ line: WingmanLine) async -> String? {
        guard QuickControl.allowed else { copy(line); return "Copied. (Typing it for you needs \u{201C}Let Joey see and control the screen\u{201D}.)" }
        picked(line)
        await QuickControl.focusBehindUs()
        do {
            try await QuickControl.type(line.text)
            return nil
        } catch {
            copy(line)
            return "Copied instead: \(error.localizedDescription)"
        }
    }

    // MARK: The iPhone

    func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        func text(_ key: String) -> String { params[key]?.string ?? "" }
        func image(_ key: String) -> Data? { params[key]?.string.flatMap { Data(base64Encoded: $0) } }
        let tones = (params["tones"]?.string ?? "").split(separator: ",").compactMap { WingmanTone(rawValue: String($0)) }
        let mode = WingmanMode(rawValue: text("mode")) ?? .dating
        do {
            switch method {
            case "wingman.reply":
                let read = try await replies(screenshot: image("image"), chat: text("chat"), bio: text("bio"), bioImage: image("bioImage"),
                                             tones: tones, mode: mode, note: text("note"))
                return try JSONValue.from(WingmanReadDTO(read: read.read, interest: read.interest, tip: read.tip,
                                                         lines: read.lines.map { WingmanLineDTO(tone: $0.tone, text: $0.text, why: $0.why) }))
            case "wingman.openers":
                let lines = try await openers(person: text("person"), bio: text("bio"), bioImage: image("bioImage"), moment: text("moment"),
                                              mood: text("mood"), tones: tones, mode: mode, pickupLines: text("kind") == "pickup")
                return try JSONValue.from(WingmanReadDTO(read: "", interest: nil, tip: nil,
                                                         lines: lines.map { WingmanLineDTO(tone: $0.tone, text: $0.text, why: $0.why) }))
            case "wingman.bio":
                let lines = try await bios(about: text("about"), platform: text("platform"), tones: tones)
                return try JSONValue.from(WingmanReadDTO(read: "", interest: nil, tip: nil,
                                                         lines: lines.map { WingmanLineDTO(tone: $0.tone, text: $0.text, why: $0.why) }))
            case "wingman.polish":
                let lines = try await polish(text("draft"), tones: tones, mode: mode)
                return try JSONValue.from(WingmanReadDTO(read: "", interest: nil, tip: nil,
                                                         lines: lines.map { WingmanLineDTO(tone: $0.tone, text: $0.text, why: $0.why) }))
            case "wingman.ask":
                await sendChat(text("message"), image: image("image"))
                if let problem = chatProblem { throw LinkError(problem) }
                return try JSONValue.from(NoteDTO(message: chat.last(where: { !$0.fromMe })?.text ?? ""))
            case "wingman.picked":
                picked(WingmanLine(tone: "", text: text("text")))
                return try JSONValue.from(NoteDTO(message: "ok"))
            default:
                throw LinkError("The Mac doesn't know that Wingman step. Update Life Dashboard on the Mac.")
            }
        } catch let error as LinkError {
            throw error
        } catch {
            throw LinkError(error.localizedDescription)
        }
    }
}
