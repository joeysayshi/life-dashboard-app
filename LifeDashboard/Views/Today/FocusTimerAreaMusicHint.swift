import SwiftUI
import Combine

// MARK: - "Use your saved Mind songs?" under the Focus screen's timer

/// Area music hint (27 Nov): when a focus block runs on an area that has saved songs ("Songs that
/// kept you going", Services/FocusMusicSaved.swift) but no music of its own in "Different music for
/// each area", the Focus screen's timer shows a small line under the ring, in the area's colour:
/// "Use your saved Mind songs?". "Use them" sets that area to play its saved songs
/// (FocusMusicAreas.useSavedSongs, the same as picking it from Choose) and, if the block's music is
/// playing right now, switches to them straight away; otherwise they start with the next Mind block.
/// A "Done" line with Undo stays for a few seconds. × hides it for this block only; right-click for
/// "Not for Mind" (never offered for that area again, until "Offer them again").
/// Only shows while Music while focusing and "Different music for each area" are on, so it never
/// switches anything on by itself. Needs at least three saved songs, like the welcome screen's
/// "Music for Mind?" chip (TapIn/WelcomeAskAreaMusic.swift).
/// Mac-only settings in UserDefaults: focusMusic.areaHint (on; switch in the "Music while focusing"
/// panel) and focusMusic.areaHintSkipped (areas you said no to). Nothing new goes online.
@MainActor
enum FocusTimerAreaMusicHint {
    static let key = "focusMusic.areaHint"
    static let skippedKey = "focusMusic.areaHintSkipped"
    /// Fewest saved songs before an area is offered (the same as the welcome screen's chip).
    static var fewestSongs: Int { WelcomeAskAreaMusic.fewestSongs }

    /// Areas you've said "Not for …" to, from the stored "mind,work" text.
    static func skipped(in text: String) -> Set<String> {
        Set(text.split(separator: ",").map(String.init))
    }
}

/// Which area's line was closed with × in the running block. Forgotten when the block ends, so the
/// next block asks again. Kept here rather than in the view, because a closed line draws nothing.
@MainActor
final class FocusTimerAreaMusicHintMemory: ObservableObject {
    static let shared = FocusTimerAreaMusicHintMemory()
    @Published var closed: LifeArea?
    private var watching: AnyCancellable?

    private init() {
        // Follows the focus timer (only read).
        watching = FocusTimer.shared.$status
            .removeDuplicates()
            .sink { status in
                guard status == .idle else { return }
                Task { @MainActor in FocusTimerAreaMusicHintMemory.shared.closed = nil }
            }
    }
}

/// The line itself. Shows nothing when there's nothing to offer.
@MainActor
struct FocusTimerAreaMusicHintRow: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var areas = FocusMusicAreas.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(FocusTimerAreaMusicHint.key) private var isOn = true
    @AppStorage(FocusTimerAreaMusicHint.skippedKey) private var skippedText = ""
    /// The area whose line was closed with × during this block.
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
                card(doneRow(area))
            } else if let area = offered {
                card(offerRow(area))
            }
        }
        .animation(.easeOut(duration: 0.2), value: offered)
        .animation(.easeOut(duration: 0.2), value: done)
    }

    private func card(_ content: some View) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .frame(maxWidth: 380)
            .transition(.opacity)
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
                Text("\(count) songs that kept you going · no \(area.title) music chosen yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            Button("Use them") { use(area) }
                .buttonStyle(.bordered)
                .font(.callout)
                .help("Play your \(count) saved \(area.title) songs, one after another, in \(area.title) focus blocks. You can change it in \u{201C}Different music for each area\u{201D}.")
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
                Text(switchedNow ? "Switching to them now" : "They'll start with the next \(area.title) block")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Undo") { undo(area) }
                .buttonStyle(.bordered)
                .font(.callout)
                .help("Put \(area.title) back to the music above")
        }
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

/// The switch and "offer them again", inside the Focus screen's "Music while focusing" panel.
struct FocusTimerAreaMusicHintSettings: View {
    @AppStorage(FocusTimerAreaMusicHint.key) private var isOn = true
    @AppStorage(FocusTimerAreaMusicHint.skippedKey) private var skippedText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Offer an area's saved songs under the timer", isOn: $isOn)
                .help("When a block runs on an area with at least \(FocusTimerAreaMusicHint.fewestSongs) saved songs but no music of its own, the timer asks \u{201C}Use your saved Mind songs?\u{201D}. One click sets that area to play them.")
            let skipped = FocusTimerAreaMusicHint.skipped(in: skippedText)
            if !skipped.isEmpty {
                HStack(spacing: 8) {
                    let names = LifeArea.allCases.filter { skipped.contains($0.rawValue) }.map(\.title)
                    Text("Not offered for \(names.joined(separator: ", ")).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Offer them again") { skippedText = "" }
                        .buttonStyle(.borderless)
                        .font(.callout)
                }
                .padding(.leading, 20)
            }
        }
    }
}
