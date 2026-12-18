import SwiftUI

// Mail, sorted by Joey's AI into Important, General, Updates and Promotions. Off until you press
// "Sort with AI" on the Mail screen, because sorting sends each message's sender, subject and
// first line (never the whole email) to Joey's AI. Each message is sorted once and remembered.

@MainActor
final class MailSorter: ObservableObject {
    static let shared = MailSorter()

    enum Category: String, CaseIterable, Identifiable {
        case important, general, updates, promotions
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .important: return "exclamationmark.circle.fill"
            case .general: return "tray.fill"
            case .updates: return "bell.fill"
            case .promotions: return "tag.fill"
            }
        }
        var color: Color {
            switch self {
            case .important: return Theme.warn
            case .general: return Theme.seriesA
            case .updates: return Theme.good
            case .promotions: return Theme.ember
            }
        }
    }

    @Published var isOn = UserDefaults.standard.bool(forKey: "mail.sort") {
        didSet { UserDefaults.standard.set(isOn, forKey: "mail.sort") }
    }
    @Published private(set) var sorted: [String: String]
    @Published private(set) var working = false
    @Published private(set) var problem: String?

    private init() {
        sorted = UserDefaults.standard.dictionary(forKey: "mail.sorted") as? [String: String] ?? [:]
    }

    func category(_ message: MailMessage) -> Category? {
        sorted[message.id].flatMap(Category.init(rawValue:))
    }

    func count(_ category: Category, in messages: [MailMessage]) -> Int {
        messages.filter { sorted[$0.id] == category.rawValue }.count
    }

    /// Sorts whatever in this list hasn't been sorted yet, 40 at a time.
    func sort(_ messages: [MailMessage]) {
        guard isOn, !working else { return }
        let fresh = messages.filter { sorted[$0.id] == nil }
        guard !fresh.isEmpty else { return }
        guard ClaudeAPI.hasKey else { problem = "Joey isn't set up yet (Settings, Joey)."; return }
        working = true
        problem = nil
        Task {
            defer { working = false }
            var rest = fresh
            while !rest.isEmpty {
                let batch = Array(rest.prefix(40))
                rest.removeFirst(batch.count)
                do {
                    try await sortBatch(batch)
                } catch {
                    problem = "Couldn't sort: \(error.localizedDescription)"
                    return
                }
            }
        }
    }

    private func sortBatch(_ batch: [MailMessage]) async throws {
        let lines = batch.enumerated().map { index, m in
            "\(index + 1). From: \(m.from) <\(m.fromAddress)> | Subject: \(m.subject) | \(m.snippet.prefix(140))"
        }.joined(separator: "\n")
        let instruction = """
        Sort each email into exactly one of: important, general, updates, promotions.
        important: from a real person writing to me personally, school, family, anything needing a reply or action soon, security alerts, bills due, appointments.
        updates: automatic notices I might want to see: receipts, orders and deliveries, account notices, app and service notifications, statements.
        promotions: marketing, sales, newsletters, offers.
        general: everything else.
        Answer with JSON only: {"1": "important", "2": "promotions", ...} for every number.

        \(lines)
        """
        let response = try await ClaudeAPI.send(model: "claude-haiku-5-5", system: "You sort emails into categories and answer in JSON only.",
                                                 messages: [["role": "user", "content": instruction]], tools: [], maxTokens: 900)
        let answer = ClaudeAPI.text(in: response["content"] as? [[String: Any]] ?? [])
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
              let data = String(answer[start...end]).data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw ClaudeAPI.APIError(message: "the answer couldn't be read")
        }
        for (index, message) in batch.enumerated() {
            let value = (map["\(index + 1)"] ?? "general").lowercased()
            sorted[message.id] = Category(rawValue: value) != nil ? value : "general"
        }
        // Keep the remembered list from growing forever.
        if sorted.count > 3000 { sorted = [:]; for message in batch { sorted[message.id] = map.isEmpty ? "general" : sorted[message.id] } }
        UserDefaults.standard.set(sorted, forKey: "mail.sorted")
    }

    /// Move a message yourself.
    func set(_ message: MailMessage, to category: Category) {
        sorted[message.id] = category.rawValue
        UserDefaults.standard.set(sorted, forKey: "mail.sorted")
    }
}

/// The bar above the message list: All, Important, General, Updates, Promotions (or the button that turns sorting on).
struct MailSortBar: View {
    @ObservedObject var sorter = MailSorter.shared
    var messages: [MailMessage]
    @Binding var tab: MailSorter.Category?

    var body: some View {
        if sorter.isOn {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    chip(nil, "All", "tray.2.fill", .secondary, messages.count)
                    ForEach(MailSorter.Category.allCases) { category in
                        chip(category, category.title, category.symbol, category.color, sorter.count(category, in: messages))
                    }
                }
                if sorter.working {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Sorting…").font(.caption).foregroundStyle(.secondary) }
                } else if let problem = sorter.problem {
                    Text(problem).font(.caption).foregroundStyle(Theme.warn)
                }
            }
        } else {
            HStack {
                Button {
                    sorter.isOn = true
                    sorter.sort(messages)
                } label: { Label("Sort with AI", systemImage: "sparkles") }
                Text("Important, General, Updates, Promotions. Sends each sender, subject and first line to Joey's AI.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private func chip(_ category: MailSorter.Category?, _ title: String, _ symbol: String, _ color: Color, _ count: Int) -> some View {
        let chosen = tab == category
        return Button {
            tab = category
        } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol).foregroundStyle(chosen ? .white : color)
                Text(title).font(.caption2.weight(.semibold))
                Text("\(count)").font(.caption2).opacity(0.7)
            }
            .foregroundStyle(chosen ? .white : .primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(chosen ? color : Theme.track.opacity(0.5)))
        }
        .buttonStyle(.plain)
    }
}
