import SwiftUI
import AppKit

// MARK: - "Photos to check" in the Hey Joey banner

/// "Photos to check" in the Hey Joey banner (daily feature, 5 Dec, eighth; the top idea on the list).
/// When you say "Hey Joey" after tapping in, and some of the camera's photos still have no
/// "Me" or "Not me" answer, a small orange "3 photos to check" chip shows just under Joey's
/// banner at the top of the screen (Views/Joey/HeyJoeyHUD.swift). One click opens Life Dashboard
/// on the Tap In screen with Visitor history already on the "Not checked" filter, the same way as
/// the menu bar panel's line (TapIn/MenuBarUnchecked.swift). It comes and goes with the banner.
///
/// The banner itself lets clicks pass straight through it, so the chip lives in its own small
/// panel that sits under the banner and does take a click. Nothing else about the banner changes.
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs the
/// "Not me" labels in Visitor history (TapIn/VisitorNotMe.swift), and "Show Joey on screen" in
/// Settings, Joey, Voice. Only while you're home: never shown while Away, and a click while Away
/// does nothing, so it can never bring a window up over the lock. Read only as far as Tap In goes:
/// the lock, the password, the face check, the tokens, the alerts and the phone check are untouched.
/// Nothing is stored or sent anywhere new.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.heyJoey.photosChip (off).
@MainActor
final class HeyJoeyPhotosChip: ObservableObject {
    static let shared = HeyJoeyPhotosChip()

    nonisolated static let key = "tapIn.heyJoey.photosChip"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    static let width: CGFloat = 260
    static let height: CGFloat = 44

    /// How many photos still want a look: the chip's number. 0 (no chip) when the switch is off,
    /// the "Not me" labels are off, or you're not home.
    static var count: Int {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }

    /// How tall Joey's card is right now, so the chip can sit just under it (set by the banner).
    var cardHeight: CGFloat = 0 {
        didSet { if cardHeight != oldValue { place(animated: true) } }
    }

    private var panel: NSPanel?
    private var bannerFrame: NSRect?
    private var showing = false

    private init() {}

    // MARK: Called by the banner

    /// The banner has come up (or moved): show the chip under it, if there's anything to check.
    func show(under bannerFrame: NSRect) {
        self.bannerFrame = bannerFrame
        guard HeyJoeyPhotosChip.count > 0 else { hide(); return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        place(animated: false)
        if !showing {
            showing = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        }
    }

    /// The banner is fading: the chip goes with it.
    func hide() {
        guard showing, let panel else { return }
        showing = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.35
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                if !self.showing { panel.orderOut(nil) }
            }
        })
    }

    /// The chip was clicked: Visitor history on "Not checked".
    func open() {
        hide()
        // While Away it does nothing at all: never a window over the lock.
        guard TapIn.shared.state == .home, HeyJoeyPhotosChip.count > 0 else { return }
        HeyJoeyHUD.shared.closeNow()
        // The same route as the menu bar panel's line: a flag the Tap In screen picks up.
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
    }

    // MARK: The window

    private func place(animated: Bool) {
        guard let panel, let banner = bannerFrame else { return }
        // The card starts 10 points below the top of the banner's window; the chip goes 6 under it.
        let card = cardHeight > 0 ? cardHeight : 82
        let origin = NSPoint(x: banner.midX - HeyJoeyPhotosChip.width / 2,
                             y: banner.maxY - 10 - card - 6 - HeyJoeyPhotosChip.height)
        if animated && showing {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().setFrameOrigin(origin)
            }
        } else {
            panel.setFrameOrigin(origin)
        }
    }

    private func makePanel() -> NSPanel {
        let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: HeyJoeyPhotosChip.width, height: HeyJoeyPhotosChip.height),
                           styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                           backing: .buffered, defer: true)
        made.isFloatingPanel = true
        made.level = .statusBar
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        made.backgroundColor = .clear
        made.isOpaque = false
        made.hasShadow = false
        made.hidesOnDeactivate = false
        made.becomesKeyOnlyIfNeeded = true
        // Unlike the banner, this one takes a click.
        made.ignoresMouseEvents = false
        made.contentView = ChipHostView(rootView: AnyView(HeyJoeyPhotosChipView().sharedObjects()))
        return made
    }
}

/// Takes the first click, even though the panel never becomes the active window.
private final class ChipHostView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The chip itself: orange, like the other "photos to check" links.
private struct HeyJoeyPhotosChipView: View {
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(HeyJoeyPhotosChip.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = isOn && notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
        ZStack {
            if count > 0 {
                Button {
                    HeyJoeyPhotosChip.shared.open()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "questionmark.circle.fill")
                        Text(VisitorUnchecked.title(count))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.ember)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.ember.opacity(0.12), in: Capsule())
                    .cardBackground(cornerRadius: 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Opens Visitor history on the \u{201C}Not checked\u{201D} filter, so you can say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} for each one.")
                .transition(.opacity)
            }
        }
        .frame(width: HeyJoeyPhotosChip.width, height: HeyJoeyPhotosChip.height)
        .animation(.easeInOut(duration: 0.2), value: count)
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel (under the Hey Joey key's dot) and in
/// Settings, Joey, Voice (under "Show Joey on screen").
struct HeyJoeyPhotosChipSettings: View {
    @AppStorage(HeyJoeyPhotosChip.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(HeyJoeyHUD.key) private var banner = true
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Photos to check\u{201D} in the Hey Joey banner", isOn: $isOn)
                .toggleStyle(.switch)
                .help("When you say \u{201C}Hey Joey\u{201D} and photos from the camera are still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, a small orange chip shows under Joey's banner. Click it for Visitor history on \u{201C}Not checked\u{201D}.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    // Reading answers here keeps the count up to date as photos are answered.
                    let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                    Label(count > 0 ? "Next \u{201C}Hey Joey\u{201D} shows \u{00B7} \(VisitorUnchecked.title(count))" : "Nothing to check right now",
                          systemImage: count > 0 ? "questionmark.circle.fill" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(count > 0 ? Theme.ember : .secondary)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        var parts = ["The chip comes and goes with Joey's banner, and never shows while Away."]
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        if !banner {
            parts.append("Needs \u{201C}Show Joey on screen\u{201D} in Settings, Joey, Voice.")
        }
        return parts.joined(separator: " ")
    }
}
