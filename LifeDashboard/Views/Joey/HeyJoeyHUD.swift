import SwiftUI
import AppKit

/// Hey Joey on screen. When you say "Hey Joey", Joey's orb drops in at the top of the screen,
/// over whatever app is in front (without taking the keyboard or the mouse), so you can see that
/// he's listening. It shows the words as you say them, then "thinking" while he works, then his
/// answer while he speaks it (so "Hey Joey, run through today's schedule" puts the day on screen
/// as well as reading it out), and fades a few seconds after he's done.
///
/// Never shown while Tap In is Away (Hey Joey does nothing then anyway). Clicks pass straight
/// through it. Switch: UserDefaults heyjoey.hud (default on), in Settings, Joey, Voice.
@MainActor
final class HeyJoeyHUD: ObservableObject {
    static let shared = HeyJoeyHUD()
    static let key = "heyjoey.hud"

    enum Stage: Equatable {
        case listening, working, done
    }

    @Published private(set) var stage: Stage = .done
    /// What you said after "Hey Joey", as it's heard.
    @Published private(set) var heard = ""
    /// Joey's answer to this request, once it arrives.
    @Published private(set) var reply = ""
    /// "Hey Joey, goodnight" (Views/Joey/HeyJoeyGoodnight.swift): tomorrow at a glance, while that card shows.
    @Published private(set) var goodnight: HeyJoeyGoodnight.Card?

    private var panel: NSPanel?
    private var showing = false
    private var watcher: Task<Void, Never>?
    private var hider: Task<Void, Never>?
    private var chatCountAtSend = 0
    /// "Photos to check" in the Hey Joey banner (TapIn/HeyJoeyPhotosChip.swift): only when you said
    /// "Hey Joey", not for Joey's own remarks or the goodnight card.
    private var chipWanted = false

    private init() {}

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    // MARK: Called by HeyJoey

    /// "Hey Joey" was heard: show the orb, listening.
    func wake() {
        // "Photos to check" in full-screen Joey (TapIn/JarvisPhotosChip.swift): the chip under the orb,
        // since this banner stays hidden while full-screen Joey is in front. It checks that itself.
        JarvisPhotosChip.shared.heard()
        // Full-screen Joey shows listening itself, but only when it's in front (same rule as the desktop buddy).
        guard HeyJoeyHUD.isOn, TapIn.shared.state != .away, !(Jarvis.shared.isOpen && NSApp.isActive) else { return }
        watcher?.cancel()
        hider?.cancel()
        heard = ""
        reply = ""
        goodnight = nil
        stage = .listening
        chipWanted = true
        show()
        // If the words never come (or the recogniser restarts), don't stay up forever.
        hide(after: 12)
    }

    /// The words so far.
    func hearing(_ text: String) {
        guard showing, stage == .listening else { return }
        heard = text
        hide(after: 12)
    }

    /// Joey speaking up by himself ("Joey notices", DeskBuddy): show what he said for a few seconds.
    func remark(_ text: String) {
        guard HeyJoeyHUD.isOn, TapIn.shared.state != .away, !Jarvis.shared.isOpen else { return }
        watcher?.cancel()
        hider?.cancel()
        heard = ""
        reply = text
        goodnight = nil
        stage = .done
        chipWanted = false
        show()
        hide(after: min(14, 5 + Double(text.count) / 50))
    }

    /// Heard "Hey Joey" and then nothing, or it was ignored.
    func nothingHeard() {
        guard stage == .listening else { return }
        hide(after: 0.3)
    }

    /// Joey was busy and the request was dropped.
    func dropped() {
        reply = "I'm still on the last thing. Try again in a moment."
        goodnight = nil
        stage = .done
        hide(after: 3)
    }

    /// The request has gone to Joey: follow it until he's finished talking.
    func sent(_ text: String) {
        guard showing else { return }
        hider?.cancel()
        heard = text
        goodnight = nil
        stage = .working
        chatCountAtSend = AppStore.shared.data.chat.count
        watcher?.cancel()
        watcher = Task { @MainActor [weak self] in
            let started = Date()
            var quietSince: Date? = nil
            while !Task.isCancelled, let self {
                // Tap In went Away: nothing of Joey's stays on screen.
                if TapIn.shared.state == .away {
                    self.reply = ""
                    self.stage = .done
                    self.hide(after: 0)
                    return
                }
                self.reply = self.latestReply()
                let busy = Assistant.shared.isBusy || VoiceOutput.shared.isSpeaking
                // Give Joey a moment to start before deciding he's done.
                if busy || Date().timeIntervalSince(started) < 1.5 {
                    quietSince = nil
                } else if quietSince == nil {
                    quietSince = Date()
                } else if let since = quietSince, Date().timeIntervalSince(since) > 0.6 {
                    break
                }
                // A safety net: nothing stays on screen for more than three minutes.
                if Date().timeIntervalSince(started) > 180 { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.stage = .done
            // Long answers stay a little longer, so there's time to read them.
            let linger = min(12, 4 + Double(self.reply.count) / 60)
            self.hide(after: linger)
        }
    }

    /// "Hey Joey, goodnight": tomorrow's first event and what's due, for a few seconds.
    func showGoodnight(_ card: HeyJoeyGoodnight.Card, for seconds: Double) {
        guard HeyJoeyHUD.isOn, TapIn.shared.state != .away else { return }
        watcher?.cancel()
        hider?.cancel()
        heard = ""
        reply = ""
        goodnight = card
        stage = .done
        chipWanted = false
        show()
        hide(after: seconds)
    }

    /// The same card again once Reminders has its latest (only while it's still up).
    func updateGoodnight(_ card: HeyJoeyGoodnight.Card) {
        guard goodnight != nil, showing else { return }
        goodnight = card
    }

    /// Fade the banner now (the "photos to check" chip was clicked and Visitor history is opening).
    func closeNow() {
        hide(after: 0)
    }

    // MARK: The window

    private func latestReply() -> String {
        let chat = AppStore.shared.data.chat
        guard chat.count > chatCountAtSend else { return "" }
        return chat[chatCountAtSend...].last(where: { $0.role == .joey })?.text ?? ""
    }

    static let width: CGFloat = 560
    static let height: CGFloat = 260

    private func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Top middle of the screen you're using, just under the menu bar.
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - HeyJoeyHUD.width / 2, y: area.maxY - HeyJoeyHUD.height))
        }
        if !showing {
            showing = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        }
        // "Photos to check" under the banner, when switched on and anything is waiting.
        if chipWanted && HeyJoeyPhotosChip.isOn {
            HeyJoeyPhotosChip.shared.show(under: panel.frame)
        } else {
            HeyJoeyPhotosChip.shared.hide()
        }
    }

    private func hide(after seconds: Double) {
        hider?.cancel()
        hider = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, let panel = self.panel, self.showing else { return }
            // Still working on it: wait for the answer instead.
            if self.stage == .working && seconds > 1 { return }
            self.watcher?.cancel()
            self.showing = false
            HeyJoeyPhotosChip.shared.hide()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.35
                panel.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    if !self.showing { panel.orderOut(nil) }
                }
            })
        }
    }

    private func makePanel() -> NSPanel {
        let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: HeyJoeyHUD.width, height: HeyJoeyHUD.height),
                           styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                           backing: .buffered, defer: true)
        made.isFloatingPanel = true
        made.level = .statusBar
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        made.backgroundColor = .clear
        made.isOpaque = false
        made.hasShadow = false
        made.hidesOnDeactivate = false
        made.ignoresMouseEvents = true
        made.contentView = NSHostingView(rootView: HeyJoeyHUDView().sharedObjects())
        return made
    }
}

/// The card itself: Joey's orb, what you said, and his answer.
private struct HeyJoeyHUDView: View {
    @ObservedObject private var hud = HeyJoeyHUD.shared
    @ObservedObject private var joey = Assistant.shared
    @ObservedObject private var voice = VoiceOutput.shared
    @ObservedObject private var kokoro = KokoroVoice.shared

    private var orbState: OrbState {
        switch hud.stage {
        case .listening:
            return .listening
        case .working, .done:
            if joey.phase == .failed { return .failed }
            if joey.isBusy { return .thinking }
            if voice.isSpeaking { return .speaking }
            return .idle
        }
    }

    private var title: String {
        switch orbState {
        case .listening: return "Joey is listening"
        case .thinking: return joey.activity.isEmpty ? "Joey is thinking" : joey.activity
        case .speaking: return "Joey"
        case .failed: return "Something went wrong"
        case .idle:
            if hud.goodnight != nil { return "Goodnight" }
            return hud.stage == .working ? "Joey is thinking" : "Joey"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Orb(state: orbState, size: 32)
                .frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                if !hud.heard.isEmpty {
                    // Your words, as you say them.
                    Text(hud.heard)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(hud.stage == .listening ? .primary : .secondary)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .animation(.easeOut(duration: 0.12), value: hud.heard)
                } else if hud.stage == .listening {
                    Text("Go ahead\u{2026}")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    // Recent focus blocks as things to say ("start essay again").
                    HeyJoeyRecentHintsRow()
                }
                if !hud.reply.isEmpty {
                    // The words appear as he says them (any voice); all of it once he's done.
                    Text(voice.liveText(for: hud.reply) ?? hud.reply)
                        .font(.callout)
                        .lineLimit(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                if let card = hud.goodnight {
                    // "Hey Joey, goodnight": tomorrow at a glance.
                    HeyJoeyGoodnightCardView(card: card)
                }
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: HeyJoeyHUD.width - 40, alignment: .leading)
        .cardBackground(cornerRadius: 22)
        // How tall the card is, so the "photos to check" chip can sit just under it.
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { HeyJoeyPhotosChip.shared.cardHeight = geo.size.height }
                .onChange(of: geo.size.height) { _, height in HeyJoeyPhotosChip.shared.cardHeight = height }
        })
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        .animation(.easeInOut(duration: 0.2), value: hud.reply)
        .animation(.easeInOut(duration: 0.2), value: hud.stage)
        .animation(.easeInOut(duration: 0.2), value: hud.goodnight)
        .padding(.top, 10)
        .frame(width: HeyJoeyHUD.width, height: HeyJoeyHUD.height, alignment: .top)
    }
}
