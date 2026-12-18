import SwiftUI
import AppKit

// MARK: - Breathe after focus (12 Dec)

/// When a focus block ends, a small card in the top corner of the screen offers a one-minute
/// breathing break: "Breathe" starts it, "Not now" (or Esc) puts it away, and it tidies itself
/// away after three minutes if nobody answers. The break uses your usual pattern from Settings,
/// Search, "Handy tools", "More ways to breathe" (Services/Launcher/BreatheMore.swift), always
/// for one minute, and counts towards today's finished breaks like any other.
/// It never shows while Tap In has you away, since nobody is at the desk to take it.
/// Switches: Settings, General, "Focus timer":
/// - "Offer a one-minute breathing break when a focus block ends" (breatheAfterFocus.on, off at first)
/// - "Start it straight away, without asking" (breatheAfterFocus.auto, off at first)
@MainActor
final class BreatheAfterFocus {
    static let shared = BreatheAfterFocus()
    nonisolated static let key = "breatheAfterFocus.on"
    nonisolated static let autoKey = "breatheAfterFocus.auto"

    private var observer: NSObjectProtocol?

    private init() {
        // FocusTimer posts this when a focus block runs to the end (not when it's stopped early).
        observer = NotificationCenter.default.addObserver(forName: .focusBlockFinished, object: nil, queue: .main) { note in
            let minutes = note.userInfo?["minutes"] as? Int ?? 0
            MainActor.assumeIsolated {
                BreatheAfterFocus.shared.blockFinished(minutes: minutes)
            }
        }
    }

    private func blockFinished(minutes: Int) {
        guard UserDefaults.standard.bool(forKey: Self.key) else { return }
        // Not while away: the card would only be waiting for nobody.
        guard TapIn.shared.state == .home else { return }
        if UserDefaults.standard.bool(forKey: Self.autoKey) {
            // A short pause so the block's "Glass" sound and its own notifications land first.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                BreatheAfterFocus.startBreak()
            }
        } else {
            BreatheOfferPanel.show(minutes: minutes)
        }
    }

    /// Starts the one-minute break in your usual pattern (or the original box break when
    /// "More ways to breathe" is off).
    static func startBreak() {
        BreatheOfferPanel.close()
        if BreatheMore.isOn {
            BreatheGuidePanel.show(BreatheMore.usualPattern, minutes: 1)
        } else {
            BreathePanel.show()
        }
    }
}

/// The small floating card that asks.
@MainActor
enum BreatheOfferPanel {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(minutes: Int) {
        close()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                        styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: BreatheOfferView(minutes: minutes))
        p.contentView = hosting
        p.setContentSize(hosting.fittingSize)
        // Top right of the screen, out of the way, like a notification.
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let size = p.frame.size
            p.setFrameOrigin(NSPoint(x: f.maxX - size.width - 20, y: f.maxY - size.height - 20))
        } else {
            p.center()
        }
        p.orderFrontRegardless()
        panel = p
        // Puts itself away if nobody answers.
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled else { return }
            BreatheOfferPanel.close()
        }
    }

    static func close() {
        hideTask?.cancel()
        hideTask = nil
        panel?.close()
        panel = nil
    }
}

private struct BreatheOfferView: View {
    let minutes: Int

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wind")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 30)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.headline)
                Text("Take a one-minute breather before the next thing?")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Breathe") { BreatheAfterFocus.startBreak() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("Not now") { BreatheOfferPanel.close() }
                    Spacer(minLength: 4)
                    Text(patternText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .controlSize(.small)
                .padding(.top, 6)
            }
        }
        .padding(16)
        .frame(width: 320)
        .background(.regularMaterial)
        .onExitCommand { BreatheOfferPanel.close() }
    }

    private var headline: String {
        switch minutes {
        case ..<1: return "Focus block done"
        case 1: return "A minute of focus done"
        default: return "\(minutes) minutes of focus done"
        }
    }

    /// "Box · 1 min", and today's finished breaks when there are some.
    private var patternText: String {
        let name = BreatheMore.isOn ? BreatheMore.usualPattern.name : "Box"
        let done = BreatheMore.doneToday
        return done > 0 ? "\(name) · 1 min · \(done) today" : "\(name) · 1 min"
    }
}

/// The switches, in Settings, General, "Focus timer".
struct BreatheAfterFocusSettings: View {
    @AppStorage(BreatheAfterFocus.key) private var isOn = false
    @AppStorage(BreatheAfterFocus.autoKey) private var auto = false

    var body: some View {
        Toggle("Offer a one-minute breathing break when a focus block ends", isOn: $isOn)
        if isOn {
            Toggle("Start it straight away, without asking", isOn: $auto)
                .padding(.leading, 20)
            HStack {
                Text("Uses your usual pattern from Settings, Search, \u{201C}Handy tools\u{201D}. Never while Tap In has you away.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Try It") {
                    BreatheOfferPanel.show(minutes: AppStore.shared.data.settings.focusMinutes)
                }
                .help("Show the card the way it appears when a block ends")
            }
            .padding(.leading, 20)
        }
    }
}
