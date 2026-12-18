import SwiftUI

// Protocols, like the ones Tony Stark calls out: a name and a list of things Joey does, one after
// another, when you say "Hey Joey, initiate House Party Protocol" (or type it, or say it from the
// iPhone). Each step is a plain sentence Joey already understands instantly ("play music",
// "volume 70", "open Netflix", "lock the Mac"). Make and change them in Settings, Joey, Protocols.
// A protocol can lock the Mac but, like everything else, never unlock it.

struct JoeyProtocol: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var steps: [String]
}

@MainActor
final class Protocols: ObservableObject {
    static let shared = Protocols()

    @Published var list: [JoeyProtocol] {
        didSet { if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: "joey.protocols") } }
    }
    private var running = false

    static let starters: [JoeyProtocol] = [
        JoeyProtocol(name: "House Party", steps: ["play music", "volume 70", "light mode"]),
        JoeyProtocol(name: "Clean Slate", steps: ["pause music", "hide everything", "mute"]),
        JoeyProtocol(name: "Barn Door", steps: ["pause music", "hide everything", "lock the mac"]),
        JoeyProtocol(name: "Movie Night", steps: ["dark mode", "volume 40", "open netflix"]),
        JoeyProtocol(name: "Lights Out", steps: ["pause music", "dark mode", "sleep the display"]),
        JoeyProtocol(name: "Study", steps: ["pause music", "hide everything", "volume 20"]),
    ]

    private init() {
        if let data = UserDefaults.standard.data(forKey: "joey.protocols"), let saved = try? JSONDecoder().decode([JoeyProtocol].self, from: data) {
            list = saved
        } else {
            list = Protocols.starters
        }
    }

    private static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The name asked for, when the sentence is about protocols ("initiate house party protocol",
    /// "run protocol clean slate", "barn door protocol"). "" means "which protocols do I have?".
    static func asked(_ raw: String) -> String? {
        var text = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        guard text.range(of: #"\bprotocols?\b"#, options: .regularExpression) != nil else { return nil }
        for lead in ["hey joey ", "joey ", "please "] where text.hasPrefix(lead) { text = String(text.dropFirst(lead.count)) }
        if text.range(of: #"^(?:list|show|what|which|tell me)\b.*\bprotocols\b"#, options: .regularExpression) != nil || text == "protocols" { return "" }
        text = text.replacingOccurrences(of: #"^(?:initiate|activate|run|start|engage|execute|begin|commence|launch|do|enable|go to|trigger)\s+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^(?:the|my)\s+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\bprotocols?\b"#, with: " ", options: .regularExpression)
        let name = text.trimmingCharacters(in: .whitespaces)
        return name.count <= 40 ? name : nil
    }

    /// Carries out the protocol and says how it went.
    func run(named asked: String) async -> String {
        if asked.isEmpty {
            return list.isEmpty ? "You have no protocols yet. Make one in Settings, under Joey." : "Your protocols: " + list.map(\.name).joined(separator: ", ") + "."
        }
        let wanted = Protocols.key(asked)
        guard let found = list.first(where: { Protocols.key($0.name) == wanted })
                ?? list.first(where: { Protocols.key($0.name).contains(wanted) || wanted.contains(Protocols.key($0.name)) }) else {
            return "There's no \(asked) protocol. You have: " + list.map(\.name).joined(separator: ", ") + "."
        }
        guard !running else { return "A protocol is already running." }
        guard TapIn.shared.state != .away else { return "The Mac is locked in Away mode." }
        running = true
        defer { running = false }
        var missed: [String] = []
        for step in found.steps.map({ $0.trimmingCharacters(in: .whitespaces) }) where !step.isEmpty {
            // A step can't start another protocol (no loops).
            if Protocols.asked(step) != nil { missed.append(step); continue }
            if await JoeyFast.handle(step) == nil { missed.append(step) }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        if missed.isEmpty { return "\(found.name) Protocol complete." }
        return "\(found.name) Protocol done, except: " + missed.joined(separator: "; ") + ". Use simple commands for steps, like \u{201C}open Safari\u{201D} or \u{201C}volume 30\u{201D}."
    }
}

/// Settings, Joey: your protocols.
struct ProtocolsSetting: View {
    @ObservedObject private var protocols = Protocols.shared
    @State private var report: String?

    var body: some View {
        Section {
            ForEach($protocols.list) { $item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Name", text: $item.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 220)
                        Text("Protocol").foregroundStyle(.secondary)
                        Spacer()
                        Button("Run") {
                            let name = item.name
                            Task { report = await protocols.run(named: name) }
                        }
                        Button(role: .destructive) {
                            let id = item.id
                            protocols.list.removeAll { $0.id == id }
                        } label: { Image(systemName: "trash") }
                    }
                    TextField("Steps, one per line", text: Binding(
                        get: { item.steps.joined(separator: "\n") },
                        set: { item.steps = $0.components(separatedBy: "\n") }), axis: .vertical)
                        .lineLimit(2...8)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                }
                .padding(.vertical, 4)
            }
            HStack {
                Button { protocols.list.append(JoeyProtocol(name: "New", steps: ["open Safari"])) } label: { Label("Add a protocol", systemImage: "plus") }
                Button("Put the starter ones back") {
                    for starter in Protocols.starters where !protocols.list.contains(where: { $0.name == starter.name }) { protocols.list.append(starter) }
                }
            }
            if let report { Text(report).font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Protocols")
        } footer: {
            Text("Say \u{201C}Hey Joey, initiate House Party Protocol\u{201D}, or type it. Each step is a simple command Joey knows: open an app or site, volume, play or pause music, dark mode, hide everything, split screen, lock the Mac, press a key. \u{201C}Hey Joey, list protocols\u{201D} reads them out.")
        }
    }
}
