import SwiftUI
import AppKit
import Combine

// MARK: - A bigger look at the welcome's "Seen" photos

/// "Bigger look" on the welcome screen's Seen photos (daily feature, 6 Dec, tenth; the top idea on
/// the list). When the welcome shows who the camera saw while you were out
/// (TapIn/WelcomeSeenPhotos.swift), Space opens a photo large, over the whole welcome, with its time
/// and "It was me" and "Not me" under it. While it's open, ← and → step through the rest of the
/// photos from this time away (newer and older), M and N answer the open photo, and after answering
/// one that was still waiting the next waiting one opens in its place, so a night's photos can be gone
/// through one big photo at a time. Space, Escape, the × or a click on the dark edge makes it small
/// again (Escape then closes the welcome as before). With a photo clicked in the row, Space opens that
/// one; otherwise the newest one still waiting, or the newest.
///
/// The keys only count while the welcome is the window in front, the Seen row is showing and the
/// switch is on; with ⌘, ⌥ or ⌃ held, or while typing in the Quick capture or Ask Joey box, they're
/// left alone, and with the big look closed every welcome key (1 to 8, "n", "/", "?", Escape) does what
/// it always did. Using it keeps the welcome up for another two minutes. Answers go through
/// SeenPhotoAnswers, the same as the "Me" and "Not me" under each photo, so they only label the photo.
/// The welcome only shows after you've tapped in, and the big look closes when you leave, so nothing
/// shows over the lock. The bigger picture (about 1600 pixels) is made in memory with ImageIO
/// (VisitorBigLook.bigImage) and let go when it closes; the original is never moved or changed. The
/// lock, the password, the face check, the tokens, the alerts and the phone check are untouched, and
/// nothing is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos.bigLook (the checkbox on
/// the Tap In screen, "Customise the welcome screen", under "Ask “Me / Not me” under each photo").
/// Needs "Photos of who was seen, first thing" and "Me / Not me" switched on.
@MainActor
final class WelcomeBigLook: ObservableObject {
    static let shared = WelcomeBigLook()

    nonisolated static let key = "tapIn.welcome.seenPhotos.bigLook"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && WelcomeSeenPhotos.isOn
            && SeenPhotoAnswers.isOn
    }

    /// Every photo the big look can step through: this time away's first, then (with
    /// TapIn/WelcomeOlderBigLook.swift switched on) the older ones still waiting, each newest first.
    private(set) var photos: [TapIn.Sighting] = []

    /// The photos from this time away, newest first, set by the welcome's Seen row while it shows.
    private var away: [TapIn.Sighting] = []

    /// Older photos still waiting for an answer when the welcome opened, newest first
    /// (TapIn/WelcomeOlderBigLook.swift). Kept for the whole welcome, so an answered one can be undone.
    private var older: [TapIn.Sighting] = []

    /// How many of `photos` are from this time away (they come first).
    private var awayShown = 0

    /// The photo open big, if any. In memory only.
    @Published private(set) var url: URL? = nil

    /// Bigger pictures already made, in memory only; let go when the big look closes.
    @Published private(set) var bigs: [URL: NSImage] = [:]

    /// True once the last waiting photo from this time away has been answered here.
    @Published private(set) var allChecked = false

    /// The photo clicked in the row, kept up to date by the row, so Space knows which to open.
    var selected: URL? = nil

    private var watching: AnyCancellable?

    private init() {
        // Read-only: closes the big look when you leave, never changes Tap In's state.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .sink { state in
                guard state != .home else { return }
                Task { @MainActor in WelcomeBigLook.shared.resetAll() }
            }
    }

    // MARK: The row

    /// The Seen row appeared (or its photos changed).
    func show(_ sightings: [TapIn.Sighting]) {
        away = sightings.sorted { $0.date > $1.date }
        rebuild()
    }

    /// The welcome opened: the older photos still waiting, to go after this time away's
    /// (TapIn/WelcomeOlderBigLook.swift). Empty when that switch is off.
    func showOlder(_ sightings: [TapIn.Sighting]) {
        older = sightings.sorted { $0.date > $1.date }
        rebuild()
    }

    /// The Seen row went away (the welcome closed, or "Done"): forget this time away's photos.
    /// The older ones stay until the welcome itself goes.
    func reset() {
        away = []
        selected = nil
        rebuild()
    }

    /// The welcome closed, or you left: forget everything.
    func resetAll() {
        away = []
        older = []
        selected = nil
        photos = []
        awayShown = 0
        close()
    }

    /// This time away's photos (when the Seen row's big look is on), then the older ones.
    private func rebuild() {
        let mine = Self.isOn ? away : []
        let onScreen = Set(mine.map(\.url))
        photos = mine + older.filter { !onScreen.contains($0.url) }
        awayShown = mine.count
        // The open photo went with the list: make it small, so no key is held by a hidden look.
        if let url, !photos.contains(where: { $0.url == url }) { close() }
    }

    /// True when the open photo is one of the older ones rather than from this time away.
    var isOlder: Bool {
        guard let url else { return false }
        return older.contains { $0.url == url } && !(Self.isOn && away.contains { $0.url == url })
    }

    /// Where the open older photo sits among the older ones, for "older photo 1 of 3".
    var olderPosition: (index: Int, count: Int)? {
        guard isOlder, let url, let index = older.firstIndex(where: { $0.url == url }) else { return nil }
        return (index + 1, older.count)
    }

    /// "Space · Look here" by the older photos link: the newest older photo still waiting.
    func openOlder() {
        let waitingOlder = older.filter { SeenPhotoAnswers.shared.answer(for: $0) == .unanswered }
        if let first = waitingOlder.first ?? older.first { open(first.url) }
    }

    // MARK: Photos

    /// Photos still waiting for "Me" or "Not me": this time away's first, then the older ones.
    func waiting() -> [TapIn.Sighting] {
        photos.filter { SeenPhotoAnswers.shared.answer(for: $0) == .unanswered }
    }

    /// The open photo, if it's still there.
    var current: TapIn.Sighting? {
        guard let url else { return nil }
        return photos.first { $0.url == url }
    }

    /// Where the open photo sits, for "2 of 5".
    var position: (index: Int, count: Int)? {
        guard let url, let index = photos.firstIndex(where: { $0.url == url }), index < awayShown else { return nil }
        return (index + 1, awayShown)
    }

    /// The photo newer (-1) or older (+1) than the open one, among this time away's photos.
    func neighbour(_ by: Int) -> TapIn.Sighting? {
        guard let url, let index = photos.firstIndex(where: { $0.url == url }) else { return nil }
        let next = index + by
        return photos.indices.contains(next) ? photos[next] : nil
    }

    /// The nearest photo still waiting, older (+1) or newer (-1) than the open one.
    private func waitingNeighbour(_ by: Int) -> TapIn.Sighting? {
        guard let url, let index = photos.firstIndex(where: { $0.url == url }) else { return nil }
        var i = index + by
        while photos.indices.contains(i) {
            if SeenPhotoAnswers.shared.answer(for: photos[i]) == .unanswered { return photos[i] }
            i += by
        }
        return nil
    }

    // MARK: Opening and closing

    var isOpen: Bool { url != nil }

    func open(_ url: URL) {
        guard Self.isOn || WelcomeOlderBigLook.isOn, TapIn.shared.state == .home,
              photos.contains(where: { $0.url == url }) else { return }
        allChecked = false
        withAnimation(.easeOut(duration: 0.18)) { self.url = url }
        WelcomeWindow.shared.stayOpen()
    }

    func close() {
        if url != nil { withAnimation(.easeOut(duration: 0.18)) { url = nil } }
        bigs = [:]
        allChecked = false
    }

    /// Space: opens the clicked photo (or the newest one waiting, or the newest); Space again closes.
    func toggle() {
        if url != nil { close(); return }
        if let selected, photos.contains(where: { $0.url == selected }) {
            open(selected)
        } else if let first = waiting().first ?? photos.first {
            open(first.url)
        }
    }

    /// ← and →: the photo newer (-1) or older (+1).
    func step(_ by: Int) {
        guard let next = neighbour(by) else { return }
        allChecked = false
        withAnimation(.easeOut(duration: 0.12)) { url = next.url }
        WelcomeWindow.shared.stayOpen()
    }

    /// "Me" or "Not me" for the open photo. Choosing the answer it already has takes it off, like
    /// under the photo. After answering a waiting photo, the next one waiting opens (older first).
    func answer(_ answer: SeenPhotoAnswers.Answer) {
        guard TapIn.shared.state == .home, let sighting = current else { return }
        WelcomeWindow.shared.stayOpen()
        let before = SeenPhotoAnswers.shared.answer(for: sighting)
        SeenPhotoAnswers.shared.set(before == answer ? .unanswered : answer, for: sighting)
        guard before == .unanswered else { return }
        if let next = waitingNeighbour(1) ?? waitingNeighbour(-1) {
            withAnimation(.easeOut(duration: 0.12)) { url = next.url }
        } else {
            allChecked = true
        }
    }

    /// Makes the bigger picture of one photo, once.
    func loadBig(_ url: URL) async {
        guard bigs[url] == nil else { return }
        let image = await Task.detached(priority: .userInitiated) { VisitorBigLook.bigImage(url) }.value
        // Only keep it if the big look is still open.
        if let image, self.url != nil { bigs[url] = NSImage(cgImage: image, size: .zero) }
    }

    // MARK: Keys

    /// Called first by the welcome window's own key handler (TapIn/TapInWindows.swift). Returns true
    /// when the key was used here; otherwise the welcome handles it as before.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn || WelcomeOlderBigLook.isOn, !photos.isEmpty, TapIn.shared.state == .home else { return false }
        // Only plain keys (Shift and Caps Lock are fine).
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        guard held.isEmpty else { return false }

        switch event.keyCode {
        case 49: // Space
            if !event.isARepeat { toggle() }
            return true
        case 53: // Escape: closes the big look; with it closed, the welcome closes as before.
            guard isOpen else { return false }
            close()
            return true
        case 123, 124: // ← newer, → older
            guard isOpen else { return false }
            step(event.keyCode == 123 ? -1 : 1)
            return true
        default:
            guard isOpen, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
            switch key {
            case "m":
                if !event.isARepeat { answer(.me) }
                return true
            case "n":
                if !event.isARepeat { answer(.notMe) }
                return true
            default:
                // While it's open, other keys (1 to 8, "/", "?") wait until it's small again.
                return true
            }
        }
    }
}

// MARK: - Over the welcome

/// Sits on top of the whole welcome; shows nothing unless a photo is open big.
struct WelcomeBigLookOverlay: View {
    @ObservedObject private var look = WelcomeBigLook.shared

    var body: some View {
        if let sighting = look.current {
            WelcomeBigLookView(sighting: sighting)
        }
    }
}

/// The open photo, large, with "It was me" and "Not me" under it.
private struct WelcomeBigLookView: View {
    let sighting: TapIn.Sighting
    @ObservedObject private var look = WelcomeBigLook.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @State private var small: NSImage? = nil

    var body: some View {
        let answer = answers.answer(for: sighting)
        ZStack {
            // The dark edge: a click on it makes the photo small again.
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { look.close() }

            VStack(alignment: .leading, spacing: 14) {
                header(answer)
                photo
                buttons(answer)
                hint
            }
            .padding(24)
            .frame(maxWidth: 1100, maxHeight: 800)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner + 4, style: .continuous)
                    .fill(Theme.window)
                    .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
            )
            .contentShape(Rectangle())
            .onTapGesture {}
            .padding(48)
        }
        .task(id: sighting.url) {
            small = await VisitorThumbnails.shared.image(for: sighting.url)
            await look.loadBig(sighting.url)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }

    private func header(_ answer: SeenPhotoAnswers.Answer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(sighting.date.formatted(date: .omitted, time: .standard))
                    .font(.display(22))
                    .monospacedDigit()
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            status(answer)
            Button {
                look.close()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Make it small again (Space or Escape)")
        }
    }

    /// "Today · 2 of 5 from while you were out", or "Tuesday · older photo 1 of 3 to check".
    private var subtitle: String {
        let day = VisitorHistory.dayTitle(Calendar.current.startOfDay(for: sighting.date))
        if let older = look.olderPosition {
            return "\(day) · older photo \(older.index) of \(older.count) to check"
        }
        guard let position = look.position else { return day }
        return "\(day) · \(position.index) of \(position.count) from while you were out"
    }

    /// "3 to check", "All checked", or the answer it already has.
    @ViewBuilder
    private func status(_ answer: SeenPhotoAnswers.Answer) -> some View {
        let waiting = look.waiting()
        if look.allChecked && waiting.isEmpty {
            Label("All checked", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.good)
        } else if answer == .me {
            Label("Marked as you", systemImage: "person.fill.checkmark")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if answer == .notMe {
            Label("Not me", systemImage: "person.fill.questionmark")
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.ember)
        } else if !waiting.isEmpty {
            Text(waiting.count == 1 ? "1 to check" : "\(waiting.count) to check")
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.ember)
                .monospacedDigit()
        }
    }

    private var photo: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(0.06))
            // The small picture stands in until the bigger one is ready.
            if let image = look.bigs[sighting.url] ?? small {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }

    private func buttons(_ answer: SeenPhotoAnswers.Answer) -> some View {
        let isMine = answer == .me
        let isNotMe = answer == .notMe
        return HStack(spacing: 10) {
            Button {
                look.step(-1)
            } label: {
                Label("Newer", systemImage: "chevron.left")
            }
            .disabled(look.neighbour(-1) == nil)
            .help("The next newer photo from while you were out (\u{2190})")

            Spacer(minLength: 8)
            Button {
                look.answer(.me)
            } label: {
                Label(isMine ? "Marked as you. Undo" : "It was me",
                      systemImage: isMine ? "person.fill.checkmark" : "person.crop.circle.badge.checkmark")
                    .frame(minWidth: 150)
            }
            .buttonStyle(.borderedProminent)
            .tint(isMine ? Color.secondary : Theme.accent)
            .help("It was me (M): the same mark as under the photo.")
            Button {
                look.answer(.notMe)
            } label: {
                Label(isNotMe ? "Not you. Undo" : "Not me", systemImage: "person.fill.questionmark")
                    .frame(minWidth: 150)
            }
            .buttonStyle(.borderedProminent)
            .tint(isNotMe ? Color.secondary : Theme.ember)
            .help("Not me (N): only a label; the lock and alerts are unchanged.")
            Spacer(minLength: 8)

            Button {
                look.step(1)
            } label: {
                Label("Older", systemImage: "chevron.right")
                    .labelStyle(WelcomeBigLookTrailingIcon())
            }
            .disabled(look.neighbour(1) == nil)
            .help("The next older photo from while you were out (\u{2192})")
        }
        .controlSize(.large)
    }

    private var hint: some View {
        HStack(spacing: 10) {
            pair("M", "It was me")
            pair("N", "Not me")
            pair("\u{2190} \u{2192}", "Newer, older")
            pair("Space", "Small again")
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func pair(_ key: String, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(title)
        }
    }
}

/// "Older ›" with the chevron after the words.
private struct WelcomeBigLookTrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

// MARK: - In the Seen row

/// "Space · Bigger look" in the Seen row's header, while the switch is on.
struct WelcomeBigLookButton: View {
    @AppStorage(WelcomeBigLook.key) private var isOn = false
    @AppStorage(SeenPhotoAnswers.key) private var ask = false

    var body: some View {
        if isOn && ask {
            Button {
                WelcomeBigLook.shared.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text("Space")
                        .font(.caption.monospaced().weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
                    Text("Bigger look")
                        .font(.callout.weight(.medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Opens a photo large with \u{201C}It was me\u{201D} and \u{201C}Not me\u{201D}; \u{2190} \u{2192} go through the rest from this time away, M and N answer.")
        }
    }
}

// MARK: - Settings

/// The checkbox under "Ask “Me / Not me” under each photo" (TapIn/WelcomeSeenPhotos.swift).
struct WelcomeBigLookSettings: View {
    @AppStorage(WelcomeBigLook.key) private var isOn = false
    @AppStorage(SeenPhotoAnswers.key) private var ask = false

    var body: some View {
        if ask {
            Toggle("Space for a bigger look, \u{2190} \u{2192} through the photos from this time away", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("On the welcome, Space opens a Seen photo large with \u{201C}It was me\u{201D} and \u{201C}Not me\u{201D}. While it's open, \u{2190} and \u{2192} go through the rest from while you were out, M and N answer, and Space or Escape makes it small again.")
        }
    }
}
