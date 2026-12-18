import SwiftUI

// MARK: - "Use your saved Mind songs?" on the welcome screen

/// Area music hint on the welcome screen (27 Nov): the same offer as the Focus screen's timer
/// (Views/Today/FocusTimerAreaMusicHint.swift) and the menu bar panel
/// (Views/Today/MenuBarAreaMusicHint.swift), in the welcome screen's focus row under "Today's
/// habits", so it can be taken straight after tapping in. While a focus block runs on an area that
/// has at least three saved songs ("Songs that kept you going") but no music of its own in
/// "Different music for each area", a small line in the area's colour asks "Use your saved Mind
/// songs?". "Use them" sets that area to play its saved songs and, if the block's music is playing,
/// switches to them now; a "Done" line with Undo stays for a few seconds.
/// It shares its answers with the other two lines: × closes all of them for this block, and
/// right-click "Not for Mind" stops them all offering that area (focusMusic.areaHintSkipped), with
/// "Offer them again" on the Focus screen's "Music while focusing" panel.
/// When the focus row itself isn't showing (the daily focus goal is off), the line shows on its
/// own card under the habits instead, like "Playing for this block".
/// Only shows while Music while focusing and "Different music for each area" are on, so it never
/// switches anything on by itself.
/// Switch: Tap In screen, "Customise the welcome screen", Today's habits:
/// "Offer an area's saved songs while a block runs" (UserDefaults welcome.areaMusicHint, on).
/// Nothing new goes online.
@MainActor
enum WelcomeAreaMusicHint {
    static let key = "welcome.areaMusicHint"

    /// The running block's area, when it should be offered its saved songs.
    static func offered() -> LifeArea? {
        let isOn = UserDefaults.standard.object(forKey: key) as? Bool ?? true
        let skippedText = UserDefaults.standard.string(forKey: FocusTimerAreaMusicHint.skippedKey) ?? ""
        let music = FocusMusic.shared
        let areas = FocusMusicAreas.shared
        let timer = FocusTimer.shared
        guard isOn, music.isOn, areas.isOn, timer.isActive, timer.phase == .focus,
              let area = timer.area, area != FocusTimerAreaMusicHintMemory.shared.closed,
              areas.choices[area] == nil,
              !FocusTimerAreaMusicHint.skipped(in: skippedText).contains(area.rawValue),
              FocusMusicSaved.shared.list(for: area).count >= FocusTimerAreaMusicHint.fewestSongs
        else { return nil }
        return area
    }

    /// True while there's an offer or a "Done" line to show (used for the card on its own).
    static func shows() -> Bool {
        offered() != nil || WelcomeAreaMusicHintDone.shared.area != nil
    }
}

/// The "Done" line's state. Kept outside the view, so the line on its own card doesn't vanish the
/// moment the offer is taken (taking it is what stops the offer showing).
@MainActor
final class WelcomeAreaMusicHintDone: ObservableObject {
    static let shared = WelcomeAreaMusicHintDone()
    /// The area just set, while the "Done" line with Undo shows.
    @Published var area: LifeArea?
    /// True when the block's music switched to the saved songs straight away.
    @Published var switchedNow = false
    private var clearing: Task<Void, Never>?

    private init() {}

    func show(_ area: LifeArea, switchedNow: Bool) {
        self.switchedNow = switchedNow
        self.area = area
        clearing?.cancel()
        clearing = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, self?.area == area else { return }
            self?.area = nil
        }
    }

    func clear() {
        clearing?.cancel()
        area = nil
    }
}

/// The line itself. Shows nothing when there's nothing to offer. `onOwnCard` gives it the welcome
/// screen's soft card, for when the focus row isn't there to hold it.
@MainActor
struct WelcomeAreaMusicHintRow: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var areas = FocusMusicAreas.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var timer = FocusTimer.shared
    /// Shared with the Focus screen's and menu bar's lines: × in any of them closes all three.
    @ObservedObject private var memory = FocusTimerAreaMusicHintMemory.shared
    @ObservedObject private var done = WelcomeAreaMusicHintDone.shared
    @AppStorage(WelcomeAreaMusicHint.key) private var isOn = true
    /// Shared with the other lines, so "Not for Mind" anywhere counts everywhere.
    @AppStorage(FocusTimerAreaMusicHint.skippedKey) private var skippedText = ""
    var onOwnCard = false

    var body: some View {
        // Reads the observed values so the line follows them.
        let _ = (music.isOn, areas.isOn, areas.choices.count, saved.songs.count, timer.isActive,
                 timer.phase, timer.area, memory.closed, isOn, skippedText)
        let offered = WelcomeAreaMusicHint.offered()
        Group {
            if let area = done.area {
                wrapped(doneRow(area))
            } else if let area = offered {
                wrapped(offerRow(area))
            }
        }
        .animation(.easeOut(duration: 0.2), value: offered)
        .animation(.easeOut(duration: 0.2), value: done.area)
    }

    @ViewBuilder
    private func wrapped<Content: View>(_ content: Content) -> some View {
        if onOwnCard {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Lined up under the streak's text (ring 34 + gap 14), like "Playing for this block".
            content.padding(.leading, 48)
        }
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(color))
    }

    private func offerRow(_ area: LifeArea) -> some View {
        let count = saved.list(for: area).count
        return HStack(spacing: 10) {
            badge(area.symbol, area.color)
            VStack(alignment: .leading, spacing: 2) {
                Text("Use your saved \(area.title) songs?")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(count) songs that kept you going · no \(area.title) music yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            Button("Use them") { use(area) }
                .buttonStyle(.bordered)
                .font(.callout)
                .help("Play your \(count) saved \(area.title) songs, one after another, in \(area.title) focus blocks. You can change it on the Focus screen, \u{201C}Different music for each area\u{201D}.")
            Button {
                memory.closed = area
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Not now (asked again in the next \(area.title) block). Right-click for \u{201C}Not for \(area.title)\u{201D}.")
        }
        .transition(.opacity)
        .contextMenu {
            Button("Use my saved \(area.title) songs") { use(area) }
            Button("Not for \(area.title)") { skip(area) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Use your saved \(area.title) songs for \(area.title) focus blocks?")
    }

    private func doneRow(_ area: LifeArea) -> some View {
        HStack(spacing: 10) {
            badge("checkmark", Theme.good)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(area.title) blocks now play your saved songs")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(done.switchedNow ? "Switching to them now" : "They'll start with the next \(area.title) block")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Undo") { undo(area) }
                .buttonStyle(.bordered)
                .font(.callout)
                .help("Put \(area.title) back to the usual focus music")
        }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    private func use(_ area: LifeArea) {
        // Switches now only when this block's own music is playing (not paused, not something you put on).
        let now = music.startedByUs && !music.pausedByUs && !music.heldByHand
        areas.useSavedSongs(for: area)
        music.useBlockAreaMusicNow()
        done.show(area, switchedNow: now)
    }

    private func undo(_ area: LifeArea) {
        areas.clear(area)
        music.useBlockAreaMusicNow()
        // Don't ask again straight away in this block.
        memory.closed = area
        done.clear()
    }

    private func skip(_ area: LifeArea) {
        var list = FocusTimerAreaMusicHint.skipped(in: skippedText)
        list.insert(area.rawValue)
        skippedText = list.sorted().joined(separator: ",")
    }
}

/// The switch, inside "Customise the welcome screen", Today's habits.
struct WelcomeAreaMusicHintSettings: View {
    @AppStorage(WelcomeAreaMusicHint.key) private var isOn = true

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Offer an area's saved songs while a block runs", systemImage: "heart.text.square")
        }
        .help("When a block runs on an area with at least \(FocusTimerAreaMusicHint.fewestSongs) saved songs but no music of its own, the focus row asks \u{201C}Use your saved Mind songs?\u{201D}. One click sets that area to play them. \u{201C}Not for…\u{201D} answers are shared with the Focus screen and the menu bar panel.")
    }
}
