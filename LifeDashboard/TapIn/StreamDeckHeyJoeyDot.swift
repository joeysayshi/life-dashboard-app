import SwiftUI
import AppKit

// MARK: - Orange dot on the Hey Joey key

/// Orange dot on the Hey Joey key too (daily feature, 5 Dec, seventh; the top idea on the list).
/// When photos from the camera are still waiting for a "Me" or "Not me" answer after you tap in,
/// the main Hey Joey key on the Stream Deck (plugin 1.8.0, Tools/HeyJoeyStreamDeck) shows the same
/// small orange dot in its top corner as the Greeting key. Unlike the Greeting key, which goes grey
/// 30 minutes after Joey says hello, the Hey Joey key is always there, so the dot keeps showing
/// until every photo is answered (on the welcome screen, in Visitor history or anywhere else).
/// The key still does exactly what it did: a press talks to Joey, or stops him.
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs the
/// "Not me" labels in Visitor history (TapIn/VisitorNotMe.swift). Only while you're home: no dot
/// while Away, so the key never hints at anything on the lock side.
///
/// The key already asks GET 127.0.0.1:47831/heyjoey once a second (Services/HeyJoeyStatus.swift);
/// the answer now also has "check": a number only, never the photos. A web page asking gets 0,
/// so it can't tell whether there's anything to check. Read only as far as Tap In goes: the lock,
/// the password, the face check, the tokens, the alerts and the phone check are untouched.
/// Nothing is stored or sent anywhere new.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.streamDeck.heyJoey.check (off).
@MainActor
enum StreamDeckHeyJoeyDot {
    nonisolated static let key = "tapIn.streamDeck.heyJoey.check"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How many photos still want a look: the dot's number. 0 (no dot) when the switch is off,
    /// the "Not me" labels are off, or you're not home.
    static var count: Int {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the Stream Deck's greeting key.
struct StreamDeckHeyJoeyDotSettings: View {
    @AppStorage(StreamDeckHeyJoeyDot.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Orange dot on the Hey Joey key while photos are waiting", isOn: $isOn)
                .toggleStyle(.switch)
                .help("After you tap in, the Stream Deck's Hey Joey key shows a small orange dot until every photo from the camera has a \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}. Pressing the key still talks to Joey.")
            if isOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Button("Show the plugin in Finder") { showPlugin() }
                            .controlSize(.small)
                            .disabled(StreamDeckGoodnight.pluginURL == nil)
                            .help("Double-click HeyJoey.streamDeckPlugin to install version 1.8, which has the dot on the Hey Joey key")
                        // Reading answers here keeps the count up to date as photos are answered.
                        let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                        Label(count > 0 ? "Dot showing \u{00B7} \(VisitorUnchecked.title(count))" : "No dot right now",
                              systemImage: count > 0 ? "circle.fill" : "circle")
                            .font(.caption)
                            .foregroundStyle(count > 0 ? Theme.ember : .secondary)
                    }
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
        var parts = ["Install the Hey Joey plugin again (version 1.8); the Hey Joey key already on the Stream Deck picks it up. The dot stays until every photo is answered, and never shows while Away."]
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        return parts.joined(separator: " ")
    }

    private func showPlugin() {
        if let url = StreamDeckGoodnight.pluginURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
