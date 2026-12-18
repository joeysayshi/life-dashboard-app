import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Export your data as spreadsheets (overnight, 12–13 Dec)

/// Buttons in Settings, General, "Where your data lives" that save a CSV file (opens in Numbers or
/// Excel) wherever you choose:
/// - Tasks: title, notes, area, due, starred, added, done.
/// - Habits: one row per day each habit was done.
/// - Focus: every focus block, with its length, name and area.
/// - Days: mood, energy, sleep, water and coffee for each day logged.
/// Nothing is sent anywhere; the file goes only where you save it.
@MainActor
enum DataExport {
    enum Kind: String, CaseIterable, Identifiable {
        case tasks = "Tasks", habits = "Habits", focus = "Focus", days = "Days"
        var id: String { rawValue }
    }

    static func cell(_ text: String) -> String {
        let needsQuotes = text.contains(",") || text.contains("\"") || text.contains("\n")
        let escaped = text.replacingOccurrences(of: "\"", with: "\"\"")
        return needsQuotes ? "\"\(escaped)\"" : escaped
    }

    private static func line(_ cells: [String]) -> String { cells.map(cell).joined(separator: ",") }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func csv(_ kind: Kind) -> (text: String, rows: Int) {
        let data = AppStore.shared.data
        var lines: [String] = []
        switch kind {
        case .tasks:
            lines.append(line(["Title", "Notes", "Area", "Due", "Starred", "Added", "Done"]))
            for t in data.tasks.sorted(by: { $0.createdAt < $1.createdAt }) {
                lines.append(line([t.title, t.notes, t.area?.title ?? "", t.due.map { dateFormat.string(from: $0) } ?? "",
                                   t.isPriority ? "yes" : "", timeFormat.string(from: t.createdAt),
                                   t.completedAt.map { timeFormat.string(from: $0) } ?? ""]))
            }
        case .habits:
            lines.append(line(["Date", "Habit", "Area"]))
            var rows: [(String, String, String)] = []
            for h in data.habits {
                for key in h.completions { rows.append((key, h.name, h.area.title)) }
            }
            for r in rows.sorted(by: { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }) { lines.append(line([r.0, r.1, r.2])) }
        case .focus:
            lines.append(line(["Start", "Minutes", "Name", "Area"]))
            for s in data.focus.sorted(by: { $0.start < $1.start }) {
                lines.append(line([timeFormat.string(from: s.start), String(s.minutes), s.label, s.area?.title ?? ""]))
            }
        case .days:
            lines.append(line(["Date", "Mood (1-5)", "Energy (1-5)", "Sleep (h)", "Water", "Coffee"]))
            for key in data.days.keys.sorted() {
                guard let d = data.days[key], !d.isEmpty else { continue }
                lines.append(line([key, d.mood.map(String.init) ?? "", d.energy.map(String.init) ?? "",
                                   d.sleepHours.map { String(format: "%.1f", $0) } ?? "", d.water > 0 ? String(d.water) : "",
                                   d.coffee > 0 ? String(d.coffee) : ""]))
            }
        }
        return (lines.joined(separator: "\n") + "\n", lines.count - 1)
    }

    static func save(_ kind: Kind) {
        let made = csv(kind)
        guard made.rows > 0 else {
            LauncherHUD.show("No \(kind.rawValue.lowercased()) to export yet", symbol: "tablecells")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Life Dashboard \(kind.rawValue) \(dateFormat.string(from: Date())).csv"
        panel.message = "\(made.rows) row\(made.rows == 1 ? "" : "s"), for Numbers or Excel."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try made.text.write(to: url, atomically: true, encoding: .utf8)
            LauncherHUD.show("Saved \(made.rows) rows", symbol: "tablecells")
        } catch {
            LauncherHUD.show("Couldn't save the file", symbol: "exclamationmark.triangle")
        }
    }
}

/// The buttons, in Settings, General, "Where your data lives".
struct DataExportButtons: View {
    var body: some View {
        HStack {
            Text("Export as a spreadsheet")
            Spacer()
            ForEach(DataExport.Kind.allCases) { kind in
                Button(kind.rawValue) { DataExport.save(kind) }
            }
            Button("Journal") { JournalMore.exportAll() }
                .help("Every journal day as one Markdown file")
        }
    }
}
