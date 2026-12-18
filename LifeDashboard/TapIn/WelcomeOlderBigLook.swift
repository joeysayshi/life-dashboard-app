import SwiftUI

// MARK: - A bigger look at the older photos to check, from the welcome

/// "Bigger look" for the welcome's "older photos to check" too (daily feature, 6 Dec, eleventh;
/// the top idea on the list). The welcome's big look (TapIn/WelcomeBigLook.swift) goes through the
/// photos from this time away; with this on, the older photos still waiting for "Me" or "Not me"
/// (the ones the "2 older photos to check" link counts, TapIn/WelcomeOlderUnchecked.swift) come
/// after them. So Space, M and N, and ← → can clear everything waiting before the welcome goes,
/// without opening Visitor history. After the last photo from this time away is answered, the
/// newest older one opens in its place; "older photo 1 of 3 to check" shows which is which.
///
/// - The older photos are picked once when the welcome opens (the ones with no answer yet,
///   newest first, leaving out the ones already in the Seen row, at most 60), so an answered one
///   stays there to undo, and they're forgotten when the welcome closes or you leave.
/// - With no Seen row this time (or its big look off), Space opens the older ones by themselves,
///   and "Space · Look here" sits beside the link.
/// - Answers go through SeenPhotoAnswers, the same as everywhere else, so they only label the
///   photo; the link's count drops as you go.
///
/// The welcome only shows after you've tapped in, and the big look closes when you leave, so
/// nothing shows over the lock. The lock, the password, the face check, the tokens, the alerts and
/// the phone check are untouched; nothing new is stored and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.olderUnchecked.bigLook (the
/// checkbox on the Tap In screen, "Customise the welcome screen", under the "2 older photos to
/// check" link switch). Needs that link and the "Not me" labels switched on.
enum WelcomeOlderBigLook {
    static let key = "tapIn.welcome.olderUnchecked.bigLook"

    /// The most older photos the big look takes, so a long backlog stays quick.
    static let most = 60

    static var isOn: Bool {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: key) as? Bool ?? false)
            && (defaults.object(forKey: WelcomeOlderUnchecked.key) as? Bool ?? false)
            && VisitorNotMe.isOn
    }

    /// Called once when the welcome opens: hands the big look the older photos still waiting
    /// (none when this is off), leaving out the ones the Seen row shows.
    @MainActor
    static func prepare(leavingOut shown: [TapIn.Sighting]) {
        guard isOn, TapIn.shared.state == .home else {
            WelcomeBigLook.shared.showOlder([])
            return
        }
        let onScreen = Set(shown.map(\.url))
        let waiting = TapIn.shared.sightings
            .filter { !onScreen.contains($0.url) && SeenPhotoAnswers.shared.answer(for: $0) == .unanswered }
            .sorted { $0.date > $1.date }
        WelcomeBigLook.shared.showOlder(Array(waiting.prefix(most)))
    }
}

// MARK: - Beside the link

/// "Space · Look here" beside the "2 older photos to check" link, while this is on.
struct WelcomeOlderBigLookButton: View {
    @AppStorage(WelcomeOlderBigLook.key) private var isOn = false

    var body: some View {
        if isOn {
            Button {
                WelcomeBigLook.shared.openOlder()
            } label: {
                HStack(spacing: 5) {
                    Text("Space")
                        .font(.caption.monospaced().weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
                    Text("Look here")
                        .font(.callout.weight(.medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Opens the older photos large, one at a time, with \u{201C}It was me\u{201D} and \u{201C}Not me\u{201D}; M and N answer, \u{2190} \u{2192} step through. Space on the welcome does the same once this time away's photos are answered.")
        }
    }
}

// MARK: - Settings

/// The checkbox under the "2 older photos to check" link switch (TapIn/WelcomeOlderUnchecked.swift).
struct WelcomeOlderBigLookSettings: View {
    @AppStorage(WelcomeOlderBigLook.key) private var isOn = false

    var body: some View {
        Toggle("Space for a bigger look at these too, after this time away\u{2019}s photos", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("On the welcome, the big look (Space) goes on to the older photos still waiting once this time away's are done, so everything can be answered with M and N before the welcome goes.")
    }
}
