import SwiftUI
import AppKit
import Combine
import ImageIO

// MARK: - A bigger look in Visitor history

/// "Bigger look" in Visitor history (daily feature, 6 Dec, ninth; the top idea on the list). In the
/// Visitor history sheet (TapIn/VisitorHistory.swift), Space opens the selected photo large, filling
/// the sheet, with "Me" and "Not me" under it. While it's open, ← and → step through the photos still
/// waiting for an answer (the same ones as the "Not checked" filter, whatever filter is showing), M and
/// N answer the open photo, and after an answer the next waiting photo opens in its place, so a whole
/// night's photos can be gone through one big photo at a time. Space, Escape, the × or a click on the
/// dark edge makes it small again. With nothing selected, Space opens the newest photo waiting.
///
/// The keys only count while the Visitor history sheet is the window in front and the big look is on;
/// with ⌘, ⌥ or ⌃ held, or while typing in a box, they're left alone, and with the big look closed
/// ←, → and Escape do what they always did there. Answers go through SeenPhotoAnswers, the same as
/// under each photo, so they only label the photo. It only works while you're home and closes when you
/// leave, so nothing shows over the lock. The bigger picture (about 1600 pixels) is made in memory with
/// ImageIO from the photo already in the Sightings folder and let go when it closes; the original is
/// never moved or changed. The lock, the password, the face check, the tokens, the alerts and the phone
/// check are untouched, and nothing is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.visitor.bigLook (the checkbox under a
/// selected photo in Visitor history). Needs "Not me" labels (TapIn/VisitorNotMe.swift).
@MainActor
final class VisitorBigLook: ObservableObject {
    static let shared = VisitorBigLook()

    nonisolated static let key = "tapIn.visitor.bigLook"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && UserDefaults.standard.bool(forKey: VisitorNotMe.key)
    }

    /// The photo open big, if any. In memory only.
    @Published private(set) var url: URL? = nil

    /// Bigger pictures already made, in memory only; let go when the big look closes.
    @Published private(set) var bigs: [URL: NSImage] = [:]

    /// True once the last waiting photo has been answered here, for a short "All checked" line.
    @Published private(set) var allChecked = false

    /// The photo selected in the list, kept up to date by the sheet, so Space knows which to open.
    var selected: URL? = nil

    /// The Visitor history sheet's window while it's showing. Weak, so a closed sheet is let go.
    private weak var window: NSWindow?
    private var monitor: Any?
    private var watching: AnyCancellable?

    private init() {
        // Read-only: closes the big look when you leave, never changes Tap In's state.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .sink { [weak self] state in
                guard state != .home else { return }
                Task { @MainActor in self?.close() }
            }
    }

    // MARK: Photos

    /// Every photo, newest first.
    private var all: [TapIn.Sighting] {
        TapIn.shared.sightings.sorted { $0.date > $1.date }
    }

    /// Photos still waiting for "Me" or "Not me", newest first (the "Not checked" filter).
    func waiting() -> [TapIn.Sighting] {
        all.filter { SeenPhotoAnswers.shared.answer(for: $0) == .unanswered }
    }

    /// The open photo, if it's still there.
    var current: TapIn.Sighting? {
        guard let url else { return nil }
        return TapIn.shared.sightings.first { $0.url == url }
    }

    /// The nearest waiting photo newer (-1) or older (+1) than the open one.
    func neighbour(_ by: Int) -> TapIn.Sighting? {
        guard let url else { return nil }
        let list = all
        guard let index = list.firstIndex(where: { $0.url == url }) else { return nil }
        var i = index + by
        while list.indices.contains(i) {
            if SeenPhotoAnswers.shared.answer(for: list[i]) == .unanswered { return list[i] }
            i += by
        }
        return nil
    }

    // MARK: Opening and closing

    func open(_ url: URL) {
        guard Self.isOn, TapIn.shared.state == .home else { return }
        allChecked = false
        withAnimation(.easeOut(duration: 0.18)) { self.url = url }
    }

    func close() {
        if url != nil { withAnimation(.easeOut(duration: 0.18)) { url = nil } }
        bigs = [:]
        allChecked = false
    }

    /// Space: opens the selected photo (or the newest one waiting); Space again makes it small.
    func toggle() {
        if url != nil { close(); return }
        if let selected, TapIn.shared.sightings.contains(where: { $0.url == selected }) {
            open(selected)
        } else if let first = waiting().first {
            open(first.url)
        }
    }

    /// ← and →: the next waiting photo newer (-1) or older (+1).
    func step(_ by: Int) {
        guard let next = neighbour(by) else { return }
        allChecked = false
        withAnimation(.easeOut(duration: 0.12)) { url = next.url }
    }

    /// "Me" or "Not me" for the open photo. Choosing the answer it already has takes it off, like
    /// everywhere else. After answering a waiting photo, the next one waiting opens (older first).
    func answer(_ answer: SeenPhotoAnswers.Answer) {
        guard TapIn.shared.state == .home, let sighting = current else { return }
        let before = SeenPhotoAnswers.shared.answer(for: sighting)
        SeenPhotoAnswers.shared.set(before == answer ? .unanswered : answer, for: sighting)
        guard before == .unanswered else { return }
        if let next = neighbour(1) ?? neighbour(-1) {
            withAnimation(.easeOut(duration: 0.12)) { url = next.url }
        } else {
            allChecked = true
        }
    }

    /// Makes the bigger picture of one photo, once.
    func loadBig(_ url: URL) async {
        guard bigs[url] == nil else { return }
        let image = await Task.detached(priority: .userInitiated) { Self.bigImage(url) }.value
        // Only keep it if the big look is still open.
        if let image, self.url != nil { bigs[url] = NSImage(cgImage: image, size: .zero) }
    }

    /// About 1600 pixels on the long side, read with ImageIO.
    nonisolated static func bigImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: Keys

    /// The sheet appeared in a window: listen for Space, Escape, ←, →, M and N there.
    func attach(_ window: NSWindow) {
        self.window = window
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { VisitorBigLook.shared.handle(event) }
            // A key used here stops here; everything else carries on as normal.
            return handled ? nil : event
        }
    }

    /// The sheet went away (or the big look was switched off): stop listening and close.
    func detach() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window = nil
        close()
    }

    /// Returns true when the key was used here.
    private func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, let window, event.window === window, window.isKeyWindow else { return false }
        // Only plain keys (Shift and Caps Lock are fine), and never while typing in a box.
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        guard held.isEmpty else { return false }
        if window.firstResponder is NSText { return false }
        let isOpen = url != nil

        switch event.keyCode {
        case 49: // Space
            guard TapIn.shared.state == .home else { return false }
            if !event.isARepeat { toggle() }
            return true
        case 53: // Escape: closes the big look; with it closed, the sheet closes as before.
            guard isOpen else { return false }
            close()
            return true
        case 123, 124: // ← newer, → older, among the waiting photos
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
                return false
            }
        }
    }
}

/// An invisible view in the Visitor history sheet that tells VisitorBigLook which window it's in.
struct VisitorBigLookCatcher: NSViewRepresentable {
    final class Catcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            MainActor.assumeIsolated {
                if let window { VisitorBigLook.shared.attach(window) } else { VisitorBigLook.shared.detach() }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher(frame: .zero) }
    func updateNSView(_ nsView: Catcher, context: Context) {}
    static func dismantleNSView(_ nsView: Catcher, coordinator: ()) {
        MainActor.assumeIsolated { VisitorBigLook.shared.detach() }
    }
}

// MARK: - The big photo

/// The open photo, filling the Visitor history sheet, with "Me" and "Not me" under it.
struct VisitorBigLookView: View {
    let sighting: TapIn.Sighting
    @ObservedObject private var look = VisitorBigLook.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @State private var small: NSImage? = nil

    var body: some View {
        let answer = answers.answer(for: sighting)
        ZStack {
            // The dark edge: a click on it makes the photo small again.
            Color.black.opacity(0.5)
                .contentShape(Rectangle())
                .onTapGesture { look.close() }

            VStack(alignment: .leading, spacing: 14) {
                header(answer)
                photo
                buttons(answer)
                hint
            }
            .padding(22)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner + 4, style: .continuous)
                    .fill(Theme.window)
                    .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
            )
            .padding(28)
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
                Text("\(VisitorHistory.dayTitle(Calendar.current.startOfDay(for: sighting.date))) · \(sighting.date.formatted(.relative(presentation: .named)))")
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

    /// "2 of 5 to check", "All checked", or the answer it already has.
    @ViewBuilder
    private func status(_ answer: SeenPhotoAnswers.Answer) -> some View {
        let waiting = look.waiting()
        if look.allChecked && waiting.isEmpty {
            Label("All checked", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.good)
        } else if answer == .unanswered, let index = waiting.firstIndex(where: { $0.url == sighting.url }) {
            Text("\(index + 1) of \(waiting.count) to check")
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.ember)
                .monospacedDigit()
        } else if answer == .me {
            Label("Marked as you", systemImage: "person.fill.checkmark")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if answer == .notMe {
            VisitorNotMeBadge()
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
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(sighting.url) }
        .help("Double-click to open it in Preview.")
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
            .help("The next newer photo still to check (←)")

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
                    .labelStyle(TrailingIconLabel())
            }
            .disabled(look.neighbour(1) == nil)
            .help("The next older photo still to check (→)")
        }
        .controlSize(.large)
    }

    private var hint: some View {
        HStack(spacing: 10) {
            pair("M", "It was me")
            pair("N", "Not me")
            pair("← →", "Photos to check")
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
private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

// MARK: - Settings

/// The checkbox under a selected photo in Visitor history. Needs "Not me" labels.
struct VisitorBigLookSettings: View {
    @AppStorage(VisitorBigLook.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if notMeOn {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Space for a bigger look, \u{2190} \u{2192} through the ones to check", isOn: $isOn)
                    .toggleStyle(.checkbox)
                    .help("Space opens the selected photo large with \u{201C}Me\u{201D} and \u{201C}Not me\u{201D}. While it's open, \u{2190} and \u{2192} step through the photos not checked yet, M and N answer, and Space or Escape makes it small again.")
                if isOn {
                    Button {
                        VisitorBigLook.shared.toggle()
                    } label: {
                        Label("Bigger look", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Opens this photo large (Space)")
                }
            }
        }
    }
}
