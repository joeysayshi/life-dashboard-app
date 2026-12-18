import SwiftUI
import AppKit

// MARK: - "Photos to check" from Shortcuts and Siri

/// "Photos to check" from Shortcuts and Siri (daily feature, 4 Dec, second; the top idea on the list).
/// Opening the link lifedashboard://photos-to-check opens Life Dashboard on the Tap In screen with
/// Visitor history already on the "Not checked" filter, the same way as the menu bar panel's line
/// (TapIn/MenuBarUnchecked.swift), the welcome screen's link (TapIn/WelcomeOlderUnchecked.swift)
/// and the ⌘K row (Services/Launcher/PhotosToCheckPalette.swift).
///
/// So a Shortcut with one "Open URLs" action can do it: run it from the Shortcuts menu, put the
/// shortcut in a Shortcuts widget on the desktop, or name it "Check my photos" so
/// "Hey Siri, check my photos" runs it. When every photo already has an answer, a small bubble
/// says so and no window comes up.
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs the
/// "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift). While Tap In is Away
/// the link does nothing at all, quietly, so it can never bring a window up over the lock. Read
/// only: it never changes the face check, the alerts, the lock, the tokens or the phone check.
///
/// Off at first; while it's off the link only shows a bubble saying where to switch it on.
/// Mac-only settings in UserDefaults: tapIn.shortcut.photosToCheck (off),
/// tapIn.shortcut.photosToCheck.last (when it last opened Visitor history).
/// Nothing is stored or sent anywhere else.
@MainActor
enum ShortcutPhotosToCheck {
    nonisolated static let key = "tapIn.shortcut.photosToCheck"
    nonisolated static let lastKey = "tapIn.shortcut.photosToCheck.last"

    /// The link to put in the Shortcut.
    static let link = "lifedashboard://photos-to-check"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// True for lifedashboard://photos-to-check (also "photostocheck" and "photos", in case it's
    /// typed by hand).
    nonisolated static func matches(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "lifedashboard" else { return false }
        let host = url.host?.lowercased() ?? ""
        return host == "photos-to-check" || host == "photostocheck" || host == "photos"
    }

    /// What opening the link does.
    static func open() {
        // While Away the link does nothing at all, quietly: never a window over the lock.
        guard TapIn.shared.state == .home else { return }
        guard isOn else {
            LauncherHUD.show("Photos to check from Shortcuts is off \u{00B7} Tap In screen, Status", symbol: "questionmark.circle")
            return
        }
        guard VisitorNotMe.isOn else {
            LauncherHUD.show("Needs \u{201C}Not me\u{201D} labels \u{00B7} Tap In screen, Visitor history", symbol: "questionmark.circle")
            return
        }
        let count = VisitorUnchecked.count(TapIn.shared.sightings)
        guard count > 0 else {
            LauncherHUD.show("No photos to check \u{00B7} every one has an answer", symbol: "checkmark.circle.fill")
            return
        }
        UserDefaults.standard.set(Date(), forKey: lastKey)
        // The same route as the menu bar panel's line: a flag the Tap In screen picks up.
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the Goodnight link's.
struct ShortcutPhotosToCheckSettings: View {
    @AppStorage(ShortcutPhotosToCheck.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Photos to check\u{201D} from Shortcuts and Siri", isOn: $isOn)
                .toggleStyle(.switch)
                .help("Opening \(ShortcutPhotosToCheck.link) opens Visitor history on \u{201C}Not checked\u{201D}, like the menu bar panel's \u{201C}3 photos to check\u{201D} line.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(ShortcutPhotosToCheck.link)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        Button(copied ? "Copied" : "Copy link") { copy() }
                            .controlSize(.small)
                        Button("Open Shortcuts") { openShortcuts() }
                            .controlSize(.small)
                            .help("Starts a new shortcut in the Shortcuts app")
                        Button("Try it") { ShortcutPhotosToCheck.open() }
                            .controlSize(.small)
                            .help("Does what the link does")
                    }
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(notMeOn ? Color.secondary : Theme.ember)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = UserDefaults.standard.object(forKey: ShortcutPhotosToCheck.lastKey) as? Date {
                        Text("Last used \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ShortcutPhotosToCheck.link, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }

    private func openShortcuts() {
        if let url = URL(string: "shortcuts://create-shortcut") {
            NSWorkspace.shared.open(url)
        }
    }

    private var note: String {
        guard notMeOn else {
            return "Needs \u{201C}Not me\u{201D} labels: tick it in Visitor history (\u{201C}Seen while you were away\u{201D} below)."
        }
        return "In Shortcuts, make a shortcut with one \u{201C}Open URLs\u{201D} action and paste the link. Add it to a Shortcuts widget, or name it \u{201C}Check my photos\u{201D} and \u{201C}Hey Siri, check my photos\u{201D} runs it. Opens Visitor history on \u{201C}Not checked\u{201D}; when every photo is answered it just says so. Does nothing while you're Away."
    }
}
