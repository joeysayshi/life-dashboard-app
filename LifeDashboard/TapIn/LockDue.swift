import SwiftUI
import Combine

// MARK: - "Due today" on the lock screen

/// "Due today" on the lock screen (daily feature, 29 Nov, the same list as the welcome screen's,
/// the Today panel's and the menu bar's): while you're Away, a small line under the clock says how
/// many things are still due today and how many are overdue ("3 due today · 1 overdue"), so a glance
/// at the desk tells you before you tap back in.
///
/// Only the count shows by default, because anyone at the desk can see the lock screen. "Show the
/// first one's name" (off at first) adds the top line's title. Nothing can be ticked or changed from
/// the lock; it only reads. This is looks only: it never touches the lock, the password check or any
/// other part of Tap In.
///
/// It uses its own copy of the list (WelcomeDue.onLock in TapIn/WelcomeDue.swift), read again when the
/// lock goes up and every five minutes while it's up. Reminders are only read when Life Dashboard
/// already has Reminders access; the lock never asks. Nothing is sent anywhere.
/// Switches on the Tap In screen, "Due today on the lock screen", and in Settings, General, "Due today":
/// UserDefaults lock.due (on), lock.due.reminders (on), lock.due.tasks (on), lock.due.first (off),
/// lock.due.clear (on: "Nothing due today" when it's clear).
enum LockDue {
    static let key = "lock.due"
    static let remindersKey = "lock.due.reminders"
    static let tasksKey = "lock.due.tasks"
    static let firstKey = "lock.due.first"
    static let clearKey = "lock.due.clear"

    /// How often the line is read again while the lock is up.
    static let refreshEvery: TimeInterval = 5 * 60

    /// "3 due today · 1 overdue", "1 overdue", or nil when nothing is left.
    @MainActor
    static func summary(_ due: WelcomeDue) -> (text: String, overdue: Int)? {
        let left = due.leftCount
        guard left > 0 else { return nil }
        let overdue = due.items.filter { $0.overdue && due.changes[$0.id] == nil }.count
        let today = left - overdue
        var parts: [String] = []
        if today > 0 { parts.append("\(today) due today") }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        return (parts.joined(separator: " · "), overdue)
    }
}

/// The line under the lock screen's clock. Shows nothing when it's switched off.
struct LockDueLine: View {
    /// The lock's text colour (white on the dark lock, near-black on the light one).
    let ink: Color

    @ObservedObject private var due = WelcomeDue.onLock
    @AppStorage(LockDue.key) private var isOn = true
    @AppStorage(LockDue.firstKey) private var showFirst = false
    @AppStorage(LockDue.clearKey) private var showClear = true

    private let timer = Timer.publish(every: LockDue.refreshEvery, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if isOn {
                if let summary = LockDue.summary(due) {
                    VStack(spacing: 6) {
                        Label {
                            Text(summary.text)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        } icon: {
                            Image(systemName: summary.overdue > 0 ? "exclamationmark.circle.fill" : "checklist")
                                .foregroundStyle(summary.overdue > 0 ? Theme.warn : ink.opacity(0.7))
                        }
                        .font(.title3.weight(.medium))
                        if showFirst, let first = due.items.first(where: { due.changes[$0.id] == nil }) {
                            Text(first.overdue ? "First: \(first.title) (overdue)" : "First: \(first.title)")
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 520)
                                .foregroundStyle(ink.opacity(0.55))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(ink.opacity(0.08)))
                    .accessibilityElement(children: .combine)
                    .transition(.opacity)
                } else if showClear {
                    Label("Nothing due today", systemImage: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(ink.opacity(0.5))
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: due.total)
        .onAppear { if isOn { due.refresh() } }
        .onReceive(timer) { _ in if isOn { due.reload() } }
        .onChange(of: isOn) { _, on in if on { due.refresh() } }
    }
}

/// The switches, used on the Tap In screen's panel and in Settings, General, "Due today".
struct LockDueSettings: View {
    /// In Settings the main switch carries the full sentence; on the Tap In panel it's in the header.
    var inSettings = false

    @AppStorage(LockDue.key) private var isOn = true
    @AppStorage(LockDue.remindersKey) private var reminders = true
    @AppStorage(LockDue.tasksKey) private var tasks = true
    @AppStorage(LockDue.firstKey) private var first = false
    @AppStorage(LockDue.clearKey) private var clear = true

    var body: some View {
        Group {
            if inSettings {
                Toggle("Due today on the lock screen: how many are left, under the clock while you're away", isOn: $isOn)
                    .help("A count of what's due today and overdue under the lock screen's clock. Only reads; nothing can be changed from the lock.")
            }
            if isOn {
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); the lock never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                Toggle("Show the first one's name too", isOn: $first)
                    .help("Off at first, because anyone at your desk can see the lock screen.")
                Toggle("Say \u{201C}Nothing due today\u{201D} when it's clear", isOn: $clear)
            }
            Text("Only the count shows unless you turn on the name. Reads Tasks and Reminders on this Mac; nothing goes online, and the lock works exactly as before.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: reminders) { _, _ in WelcomeDue.onLock.refresh() }
        .onChange(of: tasks) { _, _ in WelcomeDue.onLock.refresh() }
    }
}

/// The panel on the Tap In screen, under "Leaving checklist", with a preview of the line.
struct LockDuePanel: View {
    @AppStorage(LockDue.key) private var isOn = true
    // "Tomorrow" on the lock screen in the evening (TapIn/LockTomorrow.swift), shown in this panel too.
    @AppStorage(LockTomorrow.key) private var tomorrowOn = false
    @ObservedObject private var theme = AppTheme.shared

    var body: some View {
        Panel("Due today on the lock screen") {
            Toggle("Show what's due today on the lock screen", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("A count of what's due today and overdue under the lock screen's clock")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "checklist")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("A glance before you tap back in")
                            .font(.body.weight(.semibold))
                        Text("While you're away, the lock screen shows how many things are due today and overdue, under the clock. The same list as the welcome screen's \u{201C}Due today\u{201D}.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                if isOn || tomorrowOn {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            if isOn {
                                LockDueSettings()
                                    .toggleStyle(.checkbox)
                                Divider().padding(.vertical, 4)
                            }
                            LockTomorrowSettings()
                                .toggleStyle(.checkbox)
                        }
                        .frame(minWidth: 240, maxWidth: 340, alignment: .leading)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("How it looks")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            VStack(spacing: 12) {
                                if isOn { LockDueLine(ink: previewLight ? Color(white: 0.08) : .white) }
                                LockTomorrowLine(ink: previewLight ? Color(white: 0.08) : .white, preview: true)
                            }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 22)
                                .padding(.horizontal, 16)
                                .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(previewLight ? Color(white: 0.94) : Color(white: 0.08)))
                                .environment(\.colorScheme, previewLight ? .light : .dark)
                        }
                    }
                } else {
                    LockTomorrowSettings()
                        .toggleStyle(.checkbox)
                }
            }
        }
    }

    private var previewLight: Bool { theme.lockIsLight }
}
