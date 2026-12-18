import Foundation
import AppIntents
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

// What the app and the JoeyWidgets extension share: the snapshot the widgets draw (written by the
// app into the App Group whenever something on it changes), the Live Activity's shape, and the
// intents behind the widget buttons, the Control Center / Lock Screen control and the Action Button.

/// Everything the widgets show. Written by the app; widgets only read it (plus a live Mac check).
struct WidgetSnapshot: Codable, Equatable {
    struct HomeButton: Codable, Equatable, Identifiable, Hashable {
        var id: String
        var title: String
        var command: String
        var symbol: String
    }

    var updated = Date()
    /// The phone's Joey: "idle", "listening", "thinking" or "talking".
    var joey = "idle"
    var temperature: Double?
    var weatherSymbol: String?
    var weatherSummary: String?
    var high: Double?
    var low: Double?
    var city: String?
    var nextEvent: String?
    var nextEventStart: Date?
    var tasksLeft = 0
    var tasks: [String] = []
    var habitsLeft = 0
    var habitsTotal = 0
    var macName: String?
    /// "connected", "unreachable" or "notPaired".
    var mac = "notPaired"
    var macAway: Bool?
    var macJoey: String?
    var printer: String?
    var printerPercent: Int?
    var homeButtons: [HomeButton] = []

    private static var defaults: UserDefaults? { UserDefaults(suiteName: SharedPairing.group) }

    static func load() -> WidgetSnapshot {
        guard let raw = defaults?.data(forKey: "widget.snapshot"),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: raw) else { return WidgetSnapshot() }
        return snapshot
    }

    /// Saves and asks the widgets to redraw, only when something changed.
    static func update(_ change: (inout WidgetSnapshot) -> Void) {
        var snapshot = load()
        let before = snapshot
        change(&snapshot)
        guard snapshot != before else { return }
        snapshot.updated = Date()
        guard let raw = try? JSONEncoder().encode(snapshot) else { return }
        defaults?.set(raw, forKey: "widget.snapshot")
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

/// A request left by a widget, control or the Action Button for the app to pick up when it opens.
enum JoeyRequest {
    private static var defaults: UserDefaults? { UserDefaults(suiteName: SharedPairing.group) }

    /// "Talk to Joey": the app opens on Joey already listening.
    static func askToListen() { defaults?.set(Date().timeIntervalSince1970, forKey: "request.listen") }

    /// True once if a listen request came in the last 30 seconds.
    static func takeListen() -> Bool {
        guard let stamp = defaults?.double(forKey: "request.listen"), stamp > 0 else { return false }
        defaults?.removeObject(forKey: "request.listen")
        return Date().timeIntervalSince1970 - stamp < 30
    }

    static let talkURL = URL(string: "lifedashboard-phone://talk")!
}

#if canImport(ActivityKit)
/// The Live Activity (Lock Screen and Dynamic Island) while Joey is thinking or talking.
struct JoeyActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "thinking" or "talking".
        var mode: String
        /// What you asked, or the start of the answer.
        var line: String
    }
    var started: Date
}

/// A timer running on the Mac, counting down on the Lock Screen and in the Dynamic Island (18 Dec).
struct MacTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var ends: Date
        var paused: Bool
        /// Time left while paused.
        var left: Double
    }
    /// The timer's id on the Mac.
    var timerID: String
}
#endif

// MARK: - Intents

/// "Talk to Joey": opens the app on Joey, already listening. For the widget, the Control Center /
/// Lock Screen control and the Action Button (choose it in Settings, Action Button, Controls).
@available(iOS 18.0, *)
struct TalkToJoeyIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Joey"
    static let description = IntentDescription("Opens Life Dashboard on Joey, already listening.")
    static let openAppWhenRun = true
    /// Shortcuts gets ListenWithJoeyIntent instead (this one only works as a control).
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult & OpensIntent {
        JoeyRequest.askToListen()
        return .result(opensIntent: OpenURLIntent(JoeyRequest.talkURL))
    }
}

/// "Add a task": opens Today with the add box ready. For Control Center, the Lock Screen and the Action Button.
@available(iOS 18.0, *)
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a task"
    static let description = IntentDescription("Opens Life Dashboard on Today, ready to type a task.")
    static let openAppWhenRun = true
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "lifedashboard-phone://add")!))
    }
}

/// One Google Home button on the Weather and Home widget. Runs without opening the app.
struct GoogleHomeButtonIntent: AppIntent {
    static let title: LocalizedStringResource = "Google Home button"
    static let isDiscoverable = false

    @Parameter(title: "Command") var command: String

    init() {}
    init(command: String) { self.command = command }

    func perform() async throws -> some IntentResult {
        let answer = await GoogleCore.home(command)
        UserDefaults(suiteName: SharedPairing.group)?.set(answer, forKey: "widget.homeReply")
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        return .result()
    }
}
