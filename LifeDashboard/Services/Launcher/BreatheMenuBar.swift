import SwiftUI

// MARK: - Breathe in the menu bar panel (12 Dec)

/// A small "Breathe" row in the menu bar panel, under the stopwatch, so a break is one click away
/// without opening the ⌘K box. It starts your usual break (pattern and length from Settings, Search,
/// "Handy tools", "More ways to breathe"; Services/Launcher/BreatheMore.swift) and says how many breaks
/// you finished today. Right-click it, or use the small arrow, for the other patterns.
/// Switch: Settings, General, "Menu bar panel" (menubar.breathe, off at first).
enum BreatheMenuBar {
    nonisolated static let key = "menubar.breathe"
}

struct BreatheMenuBarRow: View {
    @AppStorage(BreatheMenuBar.key) private var isOn = false
    // Watched only so the row updates when the usual break changes or a break is finished.
    @AppStorage(BreatheMore.key) private var moreWays = true
    @AppStorage(BreatheMore.patternKey) private var pattern = BreathePattern.box.rawValue
    @AppStorage(BreatheMore.minutesKey) private var minutes = 1
    @AppStorage("breathe.doneCount") private var doneCount = 0

    var body: some View {
        if isOn {
            HStack(spacing: 8) {
                Image(systemName: "wind")
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Breathe")
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if moreWays {
                    Menu {
                        ForEach(BreathePattern.allCases) { p in
                            Button("\(p.name) · \(p.detail)") {
                                BreatheGuidePanel.show(p, minutes: BreatheMore.usualMinutes)
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Pick another way to breathe")
                }
                Button("Breathe") { BreatheMore.startUsual() }
                    .help("Start your usual break")
            }
            .controlSize(.small)
            .contentShape(Rectangle())
            .contextMenu {
                if moreWays {
                    ForEach(BreathePattern.allCases) { p in
                        Button("Breathe: \(p.name)") {
                            BreatheGuidePanel.show(p, minutes: BreatheMore.usualMinutes)
                        }
                    }
                }
            }
        }
    }

    /// "Box · 1 min · 2 today"
    private var detail: String {
        guard moreWays else { return "One minute of box breathing" }
        var text = "\(BreatheMore.usualPattern.name) · \(BreatheMore.usualMinutes) min"
        let done = BreatheMore.doneToday
        text += done > 0 ? " · \(done) today" : " · none yet today"
        return text
    }
}

/// The switch, in Settings, General, "Menu bar panel".
struct BreatheMenuBarSettings: View {
    @AppStorage(BreatheMenuBar.key) private var isOn = false

    var body: some View {
        Toggle("A \u{201C}Breathe\u{201D} button that starts your usual break, with today's count", isOn: $isOn)
    }
}
