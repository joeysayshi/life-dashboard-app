import SwiftUI

// MARK: - One switch for the older photos' answers in Visitor history

/// "Answer older photos here in one go" (daily feature, 7 Dec; the top idea on the list that this task can
/// reach). Answering every older photo in one go from Visitor history came in three separate checkboxes at
/// the bottom of its list: "Mark the older ones as Me" (TapIn/VisitorMarkOlder.swift), the ember "None were
/// me" button beside it (TapIn/VisitorMarkOlderNotMe.swift) and Shift-M / Shift-N / Z for them
/// (TapIn/VisitorMarkOlderKeys.swift). The last two only show once the first is ticked, so they were easy to
/// miss. This one checkbox ticks (or unticks) all three together, the same way "Answer older photos from the
/// menu bar" (TapIn/MenuBarMarkOlderAll.swift) does for the menu bar strip.
///
/// It keeps no setting of its own: it just reads and writes those three, so the separate checkboxes below it
/// still work for picking and choosing. When only some are on it shows the "–" (mixed) mark, and clicking it
/// then turns them all on. It only changes how photos can be labelled "Me" or "Not me": the lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and nothing is stored
/// or sent anywhere new.
///
/// Off at first (because all three are off at first). It sits right above "Mark the older ones as Me" at the
/// bottom of Visitor history's list and, like that one, only shows while "Not me" labels are on.
struct VisitorMarkOlderAllSettings: View {
    @AppStorage(VisitorMarkOlder.key) private var markOlderOn = false
    @AppStorage(VisitorMarkOlderNotMe.key) private var notMeButtonOn = false
    @AppStorage(VisitorMarkOlderKeys.key) private var keysOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if notMeOn {
            // Toggle(sources:) shows ticked when all three are on, "–" when some are, and sets them together.
            Toggle(sources: [$markOlderOn, $notMeButtonOn, $keysOn], isOn: \.self) {
                Label("Answer older photos here in one go (all three below at once)", systemImage: "keyboard.badge.ellipsis")
            }
            .toggleStyle(.checkbox)
            .help("Ticks \u{201C}Mark the older ones as Me\u{201D}, its \u{201C}None were me\u{201D} button and their Shift-M / Shift-N / Z keys together. Untick it to turn all three off. Only labels; the lock and alerts are unchanged.")
        }
    }
}
