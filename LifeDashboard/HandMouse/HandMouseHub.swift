import SwiftUI
import os.log

/// One shared hand-tracking pipeline for the whole app, created the first time it's needed
/// so the camera is never touched until Hand Mouse is opened.
@MainActor
final class HandMouseHub {
    static let shared = HandMouseHub()

    let store = HandMouseStore()
    private(set) lazy var tracker = HandTrackingViewModel(settingsStore: store)
    private var wasCreated = false

    private init() {}

    var model: HandTrackingViewModel {
        wasCreated = true
        return tracker
    }

    /// Holds or releases the pointer if tracking is on. Does nothing if it was never started.
    func setPaused(_ paused: Bool) {
        guard wasCreated else { return }
        tracker.setPaused(paused)
    }
}

enum HandMouseLog {
    private static let log = OSLog(subsystem: "com.joey.LifeDashboard", category: "handmouse")

    static func note(_ message: String) {
        os_log("%{public}@", log: log, type: .debug, message)
    }
}
