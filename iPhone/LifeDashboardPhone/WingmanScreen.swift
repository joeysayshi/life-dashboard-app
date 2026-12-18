import SwiftUI
import PhotosUI

/// More, Wingman: pick a screenshot of a chat (or a profile) from Photos and get reply ideas,
/// openers and pick-up lines, polish a message, write your bio, or ask your wingman. The thinking
/// happens on the Mac (Joey's AI); the screenshot is sent over the sealed link and not kept.
struct WingmanScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case reply, openers, polish, bio, ask
        var id: String { rawValue }
        var title: String {
            switch self {
            case .reply: return "Reply"
            case .openers: return "Openers"
            case .polish: return "Polish"
            case .bio: return "Bio"
            case .ask: return "Ask"
            }
        }
    }

    static let tones = ["flirty", "funny", "smooth", "chill", "sweet", "bold", "witty", "deep", "professional"]

    @AppStorage("wingman.tab") private var tab: Tab = .reply
    @AppStorage("wingman.mode") private var mode = "dating"
    @AppStorage("wingman.tones") private var tonesRaw = "smooth,funny,flirty"

    @State private var shot: PhotosPickerItem?
    @State private var shotData: Data?
    @State private var profileShot: PhotosPickerItem?
    @State private var profileData: Data?
    @State private var chatText = ""
    @State private var bio = ""
    @State private var note = ""
    @State private var person = ""
    @State private var moment = ""
    @State private var mood = ""
    @State private var pickup = false
    @State private var draft = ""
    @State private var about = ""
    @State private var question = ""
    @State private var conversation: [(me: Bool, text: String)] = []

    @State private var result: WingmanReadDTO?
    @State private var busy = false
    @State private var problem: String?
    @State private var copied: String?

    private var toneSet: [String] { tonesRaw.split(separator: ",").map(String.init) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("For", selection: $mode) {
                    Text("Dating").tag("dating")
                    Text("Friends").tag("friends")
                    Text("Family").tag("family")
                    Text("Work").tag("work")
                }
                .pickerStyle(.segmented)

                Group {
                    switch tab {
                    case .reply: replyCard
                    case .openers: openersCard
                    case .polish: polishCard
                    case .bio: bioCard
                    case .ask: askCard
                    }
                }
                if tab != .ask {
                    if let problem { Text(problem).font(.subheadline).foregroundStyle(Palette.warn).multilineTextAlignment(.center) }
                    if let result { resultCards(result) }
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Wingman")
        .onChange(of: tab) { _, _ in result = nil; problem = nil }
        .onChange(of: shot) { _, item in Task { shotData = await load(item) } }
        .onChange(of: profileShot) { _, item in Task { profileData = await load(item) } }
        .overlay(alignment: .bottom) {
            if let copied {
                Text(copied)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassCard(22)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: Cards

    private var replyCard: some View {
        Card(title: "The chat") {
            VStack(alignment: .leading, spacing: 12) {
                PhotosPicker(selection: $shot, matching: .images) {
                    shotWell(shotData, prompt: "Pick a screenshot of the chat")
                }
                TextField("…or paste the messages", text: $chatText, axis: .vertical)
                    .lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)
                TextField("Their bio (optional)", text: $bio, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                PhotosPicker(selection: $profileShot, matching: .images) {
                    Label(profileData == nil ? "Add their profile screenshot (optional)" : "Profile screenshot added", systemImage: "person.crop.square")
                        .font(.subheadline)
                }
                TextField("Anything to add? (ask them out, keep it short…)", text: $note)
                    .textFieldStyle(.roundedBorder)
                tonePicker
                goButton("Get replies", disabled: shotData == nil && chatText.trimmingCharacters(in: .whitespaces).isEmpty) {
                    var params = base()
                    params["chat"] = .string(chatText)
                    params["bio"] = .string(bio)
                    params["note"] = .string(note)
                    if let shotData { params["image"] = .string(shotData.base64EncodedString()) }
                    if let profileData { params["bioImage"] = .string(profileData.base64EncodedString()) }
                    return try await LinkClient.shared.call("wingman.reply", params, as: WingmanReadDTO.self, timeout: 120)
                }
            }
        }
    }

    private var openersCard: some View {
        Card(title: pickup ? "Pick-up lines" : "Openers") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $pickup) {
                    Text("Opener").tag(false)
                    Text("Pick-up lines").tag(true)
                }
                .pickerStyle(.segmented)
                TextField("Who are they?", text: $person).textFieldStyle(.roundedBorder)
                TextField("Their bio", text: $bio, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                PhotosPicker(selection: $profileShot, matching: .images) {
                    Label(profileData == nil ? "Add their profile screenshot" : "Profile screenshot added", systemImage: "person.crop.square")
                        .font(.subheadline)
                }
                TextField("The moment (matched on Hinge…)", text: $moment).textFieldStyle(.roundedBorder)
                TextField("The mood (playful, confident…)", text: $mood).textFieldStyle(.roundedBorder)
                tonePicker
                goButton(pickup ? "Get pick-up lines" : "Get openers") {
                    var params = base()
                    params["person"] = .string(person)
                    params["bio"] = .string(bio)
                    params["moment"] = .string(moment)
                    params["mood"] = .string(mood)
                    params["kind"] = .string(pickup ? "pickup" : "opener")
                    if let profileData { params["bioImage"] = .string(profileData.base64EncodedString()) }
                    return try await LinkClient.shared.call("wingman.openers", params, as: WingmanReadDTO.self, timeout: 120)
                }
            }
        }
    }

    private var polishCard: some View {
        Card(title: "Polish your message") {
            VStack(alignment: .leading, spacing: 12) {
                TextField("What you want to say", text: $draft, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder)
                tonePicker
                goButton("Rewrite it", disabled: draft.trimmingCharacters(in: .whitespaces).isEmpty) {
                    var params = base()
                    params["draft"] = .string(draft)
                    return try await LinkClient.shared.call("wingman.polish", params, as: WingmanReadDTO.self, timeout: 120)
                }
            }
        }
    }

    private var bioCard: some View {
        Card(title: "Your profile bio") {
            VStack(alignment: .leading, spacing: 12) {
                TextField("About you", text: $about, axis: .vertical).lineLimit(3...6).textFieldStyle(.roundedBorder)
                tonePicker
                goButton("Write bios", disabled: about.trimmingCharacters(in: .whitespaces).isEmpty) {
                    var params = base()
                    params["about"] = .string(about)
                    params["platform"] = .string(mode == "work" ? "LinkedIn" : "dating profile")
                    return try await LinkClient.shared.call("wingman.bio", params, as: WingmanReadDTO.self, timeout: 120)
                }
            }
        }
    }

    private var askCard: some View {
        Card(title: "Ask your wingman") {
            VStack(alignment: .leading, spacing: 10) {
                if conversation.isEmpty {
                    Text("Dating and social advice, reading a situation, what to say. Add a screenshot if it helps.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(conversation.enumerated()), id: \.offset) { _, turn in
                    HStack {
                        if turn.me { Spacer(minLength: 40) }
                        Text(turn.text)
                            .textSelection(.enabled)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(turn.me ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06)))
                        if !turn.me { Spacer(minLength: 40) }
                    }
                }
                if busy { ProgressView() }
                if let problem { Text(problem).font(.footnote).foregroundStyle(Palette.warn) }
                PhotosPicker(selection: $shot, matching: .images) {
                    Label(shotData == nil ? "Add a screenshot" : "Screenshot added", systemImage: "photo")
                        .font(.subheadline)
                }
                HStack {
                    TextField("Ask anything…", text: $question, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                    Button("Send") { ask() }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || (question.trimmingCharacters(in: .whitespaces).isEmpty && shotData == nil))
                }
            }
        }
    }

    // MARK: Results

    @ViewBuilder private func resultCards(_ result: WingmanReadDTO) -> some View {
        if !result.read.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        Label(result.read, systemImage: "eye").font(.subheadline)
                        Spacer()
                        if let interest = result.interest {
                            VStack(spacing: 0) {
                                Text("\(interest)/10").font(.stat(20))
                                Text("interest").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let tip = result.tip, !tip.isEmpty {
                        Label(tip, systemImage: "lightbulb").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Card(title: "Ideas") {
            VStack(spacing: 10) {
                ForEach(Array(result.lines.enumerated()), id: \.offset) { _, line in
                    Button {
                        UIPasteboard.general.string = line.text
                        Haptics.success()
                        Task { _ = try? await LinkClient.shared.run("wingman.picked", ["text": .string(line.text)]) }
                        withAnimation { copied = "Copied. Paste it in your chat." }
                        Task {
                            try? await Task.sleep(nanoseconds: 1_600_000_000)
                            withAnimation { copied = nil }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(line.text).font(.body).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                            HStack(spacing: 6) {
                                Text(line.tone.capitalized).font(.caption.weight(.semibold))
                                if let why = line.why, !why.isEmpty { Text("· \(why)").font(.caption) }
                                Spacer()
                                Image(systemName: "doc.on.doc").font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
                Text("Tap one to copy it.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Pieces

    private var tonePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.tones, id: \.self) { tone in
                    let on = toneSet.contains(tone)
                    Button {
                        var set = toneSet
                        if on { set.removeAll { $0 == tone } } else { set.append(tone) }
                        tonesRaw = set.joined(separator: ",")
                        Haptics.select()
                    } label: {
                        Text(tone.capitalized)
                            .font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(on ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07)))
                            .foregroundStyle(on ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func shotWell(_ data: Data?, prompt: String) -> some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "photo.badge.plus").font(.system(size: 26))
                    Text(prompt).font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 110)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.track, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            }
        }
    }

    private func base() -> [String: JSONValue] {
        ["mode": .string(mode), "tones": .string(tonesRaw)]
    }

    private func goButton(_ title: String, disabled: Bool = false, _ work: @escaping () async throws -> WingmanReadDTO) -> some View {
        Button {
            Task {
                busy = true
                problem = nil
                Haptics.tap()
                do {
                    let fresh = try await work()
                    withAnimation { result = fresh }
                    Haptics.success()
                } catch {
                    problem = error.localizedDescription
                    Haptics.warning()
                }
                busy = false
            }
        } label: {
            HStack {
                if busy { ProgressView().tint(.white) }
                Label(busy ? "Thinking…" : title, systemImage: "sparkles")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(busy || disabled)
    }

    private func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let image = shotData
        conversation.append((true, text.isEmpty ? "(screenshot)" : text))
        question = ""
        shot = nil
        shotData = nil
        busy = true
        problem = nil
        Task {
            var params: [String: JSONValue] = ["message": .string(text)]
            if let image { params["image"] = .string(image.base64EncodedString()) }
            do {
                let answer = try await LinkClient.shared.run("wingman.ask", params, timeout: 120)
                conversation.append((false, answer))
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }

    /// A picked screenshot, made small enough to send (longest side 1600, JPEG).
    private func load(_ item: PhotosPickerItem?) async -> Data? {
        guard let item, let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return small.jpegData(compressionQuality: 0.8)
    }
}
