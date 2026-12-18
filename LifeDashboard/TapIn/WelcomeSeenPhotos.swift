import SwiftUI
import AppKit

// MARK: - Who was seen, first thing on the welcome screen

/// "Seen" photos on the welcome screen (daily feature, 1 Dec; Joey's idea for the Stream Deck's
/// Away key). When the Away key would be red, because the camera saw someone while you were out,
/// tapping back in shows those photos first thing, right under the greeting, so you see who it
/// was before anything else.
///
/// - Up to six of the newest photos from while you were out, with the time each was taken.
/// - Click one to see it bigger right there (the welcome floats above other windows, so it
///   doesn't open Preview behind it), and mark it "It was me" like in Visitor history.
/// - "All photos" closes the welcome and opens the Tap In screen with the rest.
///
/// Only shows after being Away for at least a minute and only when someone was actually seen;
/// a quiet time away shows nothing extra. It appears after you've tapped in, so the lock, the
/// password and the face check are untouched. Read only on top of TapIn.shared.sightings (the
/// photos already kept in TapIn/Sightings); "It was me" goes through VisitorHistory as before.
/// Nothing is stored or sent anywhere new.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos. The switch is on the
/// Tap In screen, both under "Customise the welcome screen" and under the Stream Deck's Away light.
@MainActor
enum WelcomeSeenPhotos {
    nonisolated static let key = "tapIn.welcome.seenPhotos"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How many photos the row shows before "+N more".
    static let most = 6

    /// The photos to show for this welcome: the ones from while you were out, newest first,
    /// or none when the switch is off or nobody was seen.
    static func photos(from summary: AwaySummary?) -> [TapIn.Sighting] {
        guard isOn, let summary else { return [] }
        return summary.sightings
    }
}

// MARK: - The row on the welcome screen

/// Shown just under the greeting when someone was seen while you were out.
struct WelcomeSeenPhotosRow: View {
    /// Newest first, already only the ones from while you were out.
    let sightings: [TapIn.Sighting]
    let close: () -> Void

    @ObservedObject private var history = VisitorHistory.shared
    /// "Me / Not me" under each photo (TapIn/SeenPhotoAnswers.swift).
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @AppStorage(SeenPhotoAnswers.key) private var ask = false
    @State private var selectedURL: URL? = nil
    /// "Done" after everything's answered puts the row away for this welcome.
    @State private var dismissed = false
    /// Return for "Done" (TapIn/WelcomeSeenDoneKey.swift), for the "↩" key cap.
    @AppStorage(WelcomeSeenDoneKey.key) private var doneKey = false

    private var shown: [TapIn.Sighting] { Array(sightings.prefix(WelcomeSeenPhotos.most)) }
    private var extra: Int { max(0, sightings.count - WelcomeSeenPhotos.most) }

    /// Every photo in the row has a "Me" or "Not me" answer.
    private var allAnswered: Bool {
        ask && !shown.isEmpty && shown.allSatisfy { answers.answer(for: $0) != .unanswered }
    }

    private var selected: TapIn.Sighting? {
        guard let selectedURL else { return nil }
        return sightings.first { $0.url == selectedURL }
    }

    var body: some View {
        if !dismissed {
            rowBody
                .transition(.opacity)
                // Space opens a photo large (TapIn/WelcomeBigLook.swift).
                .onAppear {
                    WelcomeBigLook.shared.show(sightings)
                    // Shift-M / Shift-N answer these (TapIn/WelcomeSeenMarkAllKeys.swift).
                    WelcomeSeenMarkAllKeys.shared.sightings = sightings
                    // Return for "Done" (TapIn/WelcomeSeenDoneKey.swift).
                    offerDoneKey()
                }
                .onChange(of: allAnswered) { _, _ in offerDoneKey() }
                .onChange(of: sightings) { _, new in
                    WelcomeBigLook.shared.show(new)
                    WelcomeSeenMarkAllKeys.shared.sightings = new
                }
                .onChange(of: selectedURL) { _, new in WelcomeBigLook.shared.selected = new }
                .onDisappear {
                    WelcomeBigLook.shared.reset()
                    // Lets go of "All me"'s Undo (TapIn/WelcomeSeenMarkAll.swift).
                    WelcomeSeenMarkAll.shared.forget()
                    // The keys let go of the photos too (TapIn/WelcomeSeenMarkAllKeys.swift).
                    WelcomeSeenMarkAllKeys.shared.sightings = []
                    // Return lets go of "Done" too (TapIn/WelcomeSeenDoneKey.swift).
                    WelcomeSeenDoneKey.shared.offer(nil)
                }
        } else {
            // "Photos put away · ↩ Close" for a few seconds after Return (TapIn/WelcomeSeenCloseKey.swift).
            WelcomeSeenCloseHint()
        }
    }

    private var rowBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: allAnswered ? "checkmark.circle.fill" : "eye.fill")
                        .foregroundStyle(allAnswered ? Theme.good : Theme.ember)
                }
                .font(.headline)
                .foregroundStyle(.secondary)
                Spacer()
                // "All me · None were me" for this time away (TapIn/WelcomeSeenMarkAll.swift).
                WelcomeSeenMarkAllRow(sightings: sightings)
                // "Space · Bigger look" (TapIn/WelcomeBigLook.swift).
                WelcomeBigLookButton()
                if allAnswered {
                    Button {
                        putAway()
                        // Clicking "Done" can arm the second Return too (TapIn/WelcomeSeenClickClose.swift).
                        WelcomeSeenClickClose.afterClick()
                    } label: {
                        HStack(spacing: 6) {
                            Label("Done", systemImage: "checkmark")
                                .font(.callout.weight(.medium))
                            // Return does the same (TapIn/WelcomeSeenDoneKey.swift).
                            if doneKey {
                                WelcomeSeenMarkAllKeyCap(key: "\u{21A9}")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.good)
                    .help("Put these photos away for now. They stay in Visitor history with your answers.")
                }
                Button {
                    openTapIn()
                } label: {
                    Label("All photos", systemImage: "arrow.up.right")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ember)
                .help("Close the welcome and open the Tap In screen, with every photo and Visitor history")
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(shown) { sighting in
                    VStack(alignment: .leading, spacing: 6) {
                        WelcomeSeenThumb(
                            sighting: sighting,
                            isMine: history.isMine(sighting),
                            isNotMe: ask && answers.answer(for: sighting) == .notMe,
                            isSelected: selectedURL == sighting.url
                        ) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                selectedURL = selectedURL == sighting.url ? nil : sighting.url
                            }
                        }
                        // One click says whether it was you (TapIn/SeenPhotoAnswers.swift).
                        if ask {
                            SeenPhotoAnswerButtons(answer: answers.answer(for: sighting)) { answer in
                                answers.set(answer, for: sighting)
                            }
                        }
                    }
                }
                if extra > 0 {
                    Button(action: openTapIn) {
                        Text("+\(extra) more")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 84, height: 96)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("See the rest on the Tap In screen")
                }
            }

            if let selected {
                WelcomeSeenLarge(
                    sighting: selected,
                    isMine: history.isMine(selected),
                    // Through SeenPhotoAnswers so "It was me" also takes off a "Not me" label.
                    toggleMine: { answers.set(history.isMine(selected) ? .unanswered : .me, for: selected) },
                    isNotMe: ask && answers.answer(for: selected) == .notMe,
                    toggleNotMe: notMeToggle(for: selected),
                    done: { withAnimation(.easeOut(duration: 0.2)) { selectedURL = nil } }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        if allAnswered {
            let summary = answers.summary(of: shown)
            let rest = extra > 0 ? " · \(extra) more in Visitor history" : ""
            return "All checked · \(summary)\(rest)"
        }
        let count = sightings.count
        let what = count == 1 ? "Someone was seen while you were out" : "Seen \(count) times while you were out"
        guard let latest = sightings.first else { return what }
        return "\(what) · last at \(latest.date.formatted(date: .omitted, time: .shortened))"
    }

    /// "Not me" in the bigger view, only when "Me / Not me" is switched on.
    private func notMeToggle(for sighting: TapIn.Sighting) -> (() -> Void)? {
        guard ask else { return nil }
        let answers = answers
        return {
            answers.set(answers.answer(for: sighting) == .notMe ? .unanswered : .notMe, for: sighting)
        }
    }

    /// What "Done" does: puts the row away for this welcome.
    private func putAway() {
        withAnimation(.easeOut(duration: 0.2)) { dismissed = true }
    }

    /// Tells Return whether "Done" is showing (TapIn/WelcomeSeenDoneKey.swift).
    private func offerDoneKey() {
        WelcomeSeenDoneKey.shared.offer(allAnswered ? { putAway() } : nil)
    }

    private func openTapIn() {
        Router.shared.pane = .tapIn
        close()
        TapIn.openMainWindow()
    }
}

/// One small photo with its time under it.
private struct WelcomeSeenThumb: View {
    let sighting: TapIn.Sighting
    let isMine: Bool
    /// Marked "Not me" from the welcome (TapIn/SeenPhotoAnswers.swift).
    var isNotMe = false
    let isSelected: Bool
    let action: () -> Void
    @State private var image: NSImage? = nil
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "person.crop.rectangle")
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 128, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? Theme.ember : Color.primary.opacity(hovering ? 0.25 : 0.1),
                                      lineWidth: isSelected ? 2 : 1)
                )
                .overlay(alignment: .topTrailing) {
                    // Marked "It was me" in Visitor history.
                    if isMine {
                        Label("You", systemImage: "person.fill.checkmark")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                            .padding(5)
                    } else if isNotMe {
                        Label("Not me", systemImage: "person.fill.questionmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.ember)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                            .padding(5)
                    }
                }
                Text(timeText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .help(isSelected ? "Click to make it small again" : "Click to see it bigger")
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .task(id: sighting.url) {
            image = NSImage(contentsOf: sighting.url)
        }
    }

    /// "2:14 pm", or "Yesterday 11:02 pm" for a longer time away.
    private var timeText: String {
        let time = sighting.date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(sighting.date) { return time }
        if Calendar.current.isDateInYesterday(sighting.date) { return "Yesterday \(time)" }
        return sighting.date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// The chosen photo, bigger, with "It was me" and a way to put it away.
private struct WelcomeSeenLarge: View {
    let sighting: TapIn.Sighting
    let isMine: Bool
    let toggleMine: () -> Void
    var isNotMe = false
    /// Shown only when "Me / Not me" is switched on (TapIn/SeenPhotoAnswers.swift).
    var toggleNotMe: (() -> Void)? = nil
    let done: () -> Void
    @State private var image: NSImage? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                }
            }
            .frame(width: 360, height: 240)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text(sighting.date.formatted(date: .complete, time: .shortened))
                    .font(.callout.weight(.medium))
                Button(action: toggleMine) {
                    Label(isMine ? "Marked as me" : "It was me",
                          systemImage: isMine ? "person.fill.checkmark" : "person.crop.circle.badge.checkmark")
                }
                .controlSize(.small)
                .help(isMine
                      ? "Click to take the \u{201C}It was me\u{201D} mark off. It's only a label, like in Visitor history."
                      : "Labels this photo as you, like in Visitor history. It doesn't change the face check, alerts or lock.")
                if let toggleNotMe {
                    Button(action: toggleNotMe) {
                        Label(isNotMe ? "Marked as not me" : "Not me",
                              systemImage: "person.fill.questionmark")
                    }
                    .controlSize(.small)
                    .help(isNotMe
                          ? "Click to take the \u{201C}Not me\u{201D} label off."
                          : "Labels this photo as someone else. It's only a label; the lock and alerts are unchanged.")
                }
                Button("Make it small", action: done)
                    .controlSize(.small)
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: 240)
        .task(id: sighting.url) {
            image = NSImage(contentsOf: sighting.url)
        }
    }
}

// MARK: - Settings

/// The switch for "Customise the welcome screen", under "While you were out".
struct WelcomeSeenPhotosSettings: View {
    @AppStorage(WelcomeSeenPhotos.key) private var isOn = false
    @AppStorage(SeenPhotoAnswers.key) private var ask = false
    /// The "All me / None were me" links, which the keys need (TapIn/WelcomeSeenMarkAllKeys.swift).
    @AppStorage(WelcomeSeenMarkAll.key) private var allLinks = false
    /// Return for "Done", which the second Return follows (TapIn/WelcomeSeenCloseKey.swift).
    @AppStorage(WelcomeSeenDoneKey.key) private var doneKey = false
    /// The second Return, which clicking "Done" can arm too (TapIn/WelcomeSeenClickClose.swift).
    @AppStorage(WelcomeSeenCloseKey.key) private var closeKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Photos of who was seen, first thing", systemImage: "person.crop.rectangle.stack")
            }
            .help("When the camera saw someone while you were out (the Stream Deck's Away key turns red), the welcome shows their photos right under the greeting. Click one to see it bigger.")
            // "Me / Not me" under each photo (TapIn/SeenPhotoAnswers.swift).
            if isOn {
                SeenPhotoAnswersSettings()
                    .padding(.leading, 28)
                // "All me / None were me" over the photos (TapIn/WelcomeSeenMarkAll.swift).
                if ask {
                    // One switch for the two answer bits below (TapIn/WelcomeSeenAnswerKeysAll.swift).
                    WelcomeSeenAnswerKeysAllSettings()
                        .padding(.leading, 48)
                    WelcomeSeenMarkAllSettings()
                        .padding(.leading, 48)
                    // Shift-M / Shift-N / Z for them (TapIn/WelcomeSeenMarkAllKeys.swift).
                    if allLinks {
                        WelcomeSeenMarkAllKeysSettings()
                            .padding(.leading, 68)
                    }
                    // One switch for all three Return bits below (TapIn/WelcomeSeenKeysAll.swift).
                    WelcomeSeenKeysAllSettings()
                        .padding(.leading, 48)
                    // Return for "Done" once everything's answered (TapIn/WelcomeSeenDoneKey.swift).
                    WelcomeSeenDoneKeySettings()
                        .padding(.leading, 48)
                    // Then Return again to close the welcome (TapIn/WelcomeSeenCloseKey.swift).
                    if doneKey {
                        WelcomeSeenCloseKeySettings()
                            .padding(.leading, 68)
                        // Clicking "Done" counts too (TapIn/WelcomeSeenClickClose.swift).
                        if closeKey {
                            WelcomeSeenClickCloseSettings()
                                .padding(.leading, 88)
                        }
                    }
                }
                // Space for a bigger look (TapIn/WelcomeBigLook.swift).
                WelcomeBigLookSettings()
                    .padding(.leading, 28)
            }
        }
    }
}
