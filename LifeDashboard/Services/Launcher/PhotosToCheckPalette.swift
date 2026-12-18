import SwiftUI

// MARK: - "Photos to check" in the ⌘K box

/// "Photos to check" in the ⌘K box (daily feature, 4 Dec; the top idea on the list).
/// Type "photos", "check", "seen" or "visitor" in the search box and, while some of the
/// camera's photos still have no "Me" or "Not me" answer, a "3 photos to check" row comes up.
/// Return opens the Tap In screen with Visitor history already on the "Not checked" filter,
/// the same way as the menu bar panel's line (TapIn/MenuBarUnchecked.swift) and the welcome
/// screen's link (TapIn/WelcomeOlderUnchecked.swift).
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs
/// the "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift). It isn't offered
/// while Tap In is Away, and the row goes away once every photo is answered. Read only: it never
/// changes the face check, the alerts, the lock, the tokens or the phone check, and nothing is
/// stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: palette.photosToCheck (Settings, Search,
/// "Tap In from the search box").
@MainActor
enum PhotosToCheckPalette {
    nonisolated static let key = "palette.photosToCheck"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The row, when it's switched on, "Not me" labels are on, Tap In is home and some
    /// photos still need an answer.
    static func paletteCommands() -> [PaletteCommand] {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return [] }
        let count = VisitorUnchecked.count(TapIn.shared.sightings)
        guard count > 0 else { return [] }
        return [
            PaletteCommand(id: "tapin.photosToCheck", title: VisitorUnchecked.title(count),
                           subtitle: "Visitor history on \u{201C}Not checked\u{201D}, to say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}",
                           symbol: "questionmark.circle.fill", group: "Actions",
                           keywords: "photos photo check checked unchecked seen visitor visitors history camera who not me tap in",
                           accessory: "Tap In", verb: "Open Visitor History") {
                // Let the box close first, then the same route as the menu bar panel's line.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard TapIn.shared.state == .home else { return }
                    MenuBarUnchecked.shared.openRequested = true
                    Router.shared.pane = .tapIn
                    TapIn.openMainWindow()
                }
            }
        ]
    }
}

// MARK: - Settings

/// The switch, in Settings, Search, "Tap In from the search box".
struct PhotosToCheckPaletteSettings: View {
    @AppStorage(PhotosToCheckPalette.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Type \u{201C}photos\u{201D} or \u{201C}check\u{201D} for photos to check", isOn: $isOn)
                .help("A \u{201C}3 photos to check\u{201D} row while some of the camera's photos have no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer. Return opens Visitor history on \u{201C}Not checked\u{201D}.")
            if isOn {
                Text(notMeOn
                     ? "Shows only while some photos aren't answered yet, and never while Away."
                     : "Needs \u{201C}Not me\u{201D} labels, in Visitor history on the Tap In screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}
