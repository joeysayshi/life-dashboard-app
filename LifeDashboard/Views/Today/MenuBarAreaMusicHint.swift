import SwiftUI

// MARK: - "Use your saved Mind songs?" in the menu bar panel

/// Area music hint in the menu bar panel (27 Nov): the same offer as the Focus screen's timer
/// (Views/Today/FocusTimerAreaMusicHint.swift), under the running block in the menu bar panel, so it
/// can be taken without opening the main window. While a focus block runs on an area that has at
/// least three saved songs ("Songs that kept you going") but no music of its own in "Different
/// music for each area", a small line in the area's colour asks "Use your saved Mind songs?".
/// "Use them" sets that area to play its saved songs and, if the block's music is playing, switches
/// to them now; a "Done" line with Undo stays for a few seconds.
/// It shares its answers with the Focus screen's line: × closes both for this block, and
/// right-click "Not for Mind" stops both offering that area (focusMusic.areaHintSkipped), with
/// "Offer them again" on the Focus screen's "Music while focusing" panel.
/// Only shows while Music while focusing and "Different music for each area" are on, so it never
/// switches anything on by itself.
/// Switch: Settings, General, "Focus timer": "Offer an area's saved songs in the menu bar panel"
/// (UserDefaults menuBar.areaMusicHint, on). Nothing new goes online.
@MainActor
enum MenuBarAreaMusicHint {
    static let key = "menuBar.areaMusicHint"
}

/// The line itself. Shows nothing when there's nothing to offer.
@MainActor
struct MenuBarAreaMusicHintRow: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var areas = FocusMusicAreas.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(MenuBarAreaMusicHint.key) private var isOn = true
    /// Shared with the Focus screen's line, so "Not for Mind" in either place counts for both.
    @AppStorage(FocusTimerAreaMusicHint.skippedKey) private var skippedText = ""
    /// Shared with the Focus screen's line: × in either place closes both for this block.
    @ObservedObject private var memory = FocusTimerAreaMusicHintMemory.shared
    /// The area just set, while the "Done" line with Undo shows.
    @State private var done: LifeArea?
    /// True when the block's music switched to the saved songs straight away.
    @State private var switchedNow = false
    @State private var doneTimer: Task<Void, Never>?

    /// The running block's area, when it should be offered its saved songs.
    private var offered: LifeArea? {
        guard isOn, music.isOn, areas.isOn, timer.isActive, timer.phase == .focus,
              let area = timer.area, area != memory.closed, areas.choices[area] == nil,
              !FocusTimerAreaMusicHint.skipped(in: skippedText).contains(area.rawValue),
              saved.list(for: area).count >= FocusTimerAreaMusicHint.fewestSongs else { return nil }
        return area
    }

    var body: some View {
        Group {
            if let area = done {
                doneRow(area)
            } else if let area = offered {
                offerRow(area)
            }
        }
        .animation(.easeOut(duration: 0.2), value: offered)
        .animation(.easeOut(duration: 0.2), value: done)
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(color))
    }

    private func offerRow(_ area: LifeArea) -> some View {
        let count = saved.list(for: area).count
        return HStack(spacing: 10) {
            badge(area.symbol, area.color)
            VStack(alignment: .leading, spacing: 1) {
                Text("Use your saved \(area.title) songs?")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(count) songs that kept you going · no \(area.title) music yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button("Use them") { use(area) }
                .controlSize(.small)
                .help("Play your \(count) saved \(area.title) songs, one after another, in \(area.title) focus blocks. You can change it on the Focus screen, \u{201C}Different music for each area\u{201D}.")
            Button {
                memory.closed = area
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 18, height: 18)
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
            VStack(alignment: .leading, spacing: 1) {
                Text("\(area.title) blocks now play your saved songs")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(switchedNow ? "Switching to them now" : "They'll start with the next \(area.title) block")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Undo") { undo(area) }
                .controlSize(.small)
                .help("Put \(area.title) back to the usual focus music")
        }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    private func use(_ area: LifeArea) {
        // Switches now only when this block's own music is playing (not paused, not something you put on).
        switchedNow = music.startedByUs && !music.pausedByUs && !music.heldByHand
        areas.useSavedSongs(for: area)
        music.useBlockAreaMusicNow()
        done = area
        doneTimer?.cancel()
        doneTimer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, done == area else { return }
            done = nil
        }
    }

    private func undo(_ area: LifeArea) {
        doneTimer?.cancel()
        areas.clear(area)
        music.useBlockAreaMusicNow()
        // Don't ask again straight away in this block.
        memory.closed = area
        done = nil
    }

    private func skip(_ area: LifeArea) {
        var list = FocusTimerAreaMusicHint.skipped(in: skippedText)
        list.insert(area.rawValue)
        skippedText = list.sorted().joined(separator: ",")
    }
}

/// The switch, in Settings, General, "Focus timer".
struct MenuBarAreaMusicHintSettings: View {
    @AppStorage(MenuBarAreaMusicHint.key) private var isOn = true

    var body: some View {
        Toggle("Offer an area's saved songs in the menu bar panel", isOn: $isOn)
            .help("When a block runs on an area with at least \(FocusTimerAreaMusicHint.fewestSongs) saved songs but no music of its own, the menu bar panel asks \u{201C}Use your saved Mind songs?\u{201D} under the timer. One click sets that area to play them. \u{201C}Not for…\u{201D} answers are shared with the Focus screen.")
    }
}
