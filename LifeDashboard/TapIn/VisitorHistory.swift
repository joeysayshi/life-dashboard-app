import SwiftUI
import AppKit
import ImageIO

/// Visitor history: every photo Tap In's camera kept while you were away, sorted into days,
/// with a bigger view of each one and an "It was me" mark.
///
/// Read only on top of TapIn.shared.sightings (the photos in TapIn/Sightings). Marking a photo
/// as you only labels it here (UserDefaults tapIn.itWasMe, the photo's file name); it never
/// changes the face check, the alerts, the lock or anything else in Tap In. Nothing goes online.
@MainActor
final class VisitorHistory: ObservableObject {
    static let shared = VisitorHistory()
    static let mineKey = "tapIn.itWasMe"

    /// File names of photos you marked as yourself.
    @Published private(set) var mine: Set<String>

    private init() {
        mine = Set(UserDefaults.standard.stringArray(forKey: Self.mineKey) ?? [])
    }

    func isMine(_ sighting: TapIn.Sighting) -> Bool {
        mine.contains(sighting.url.lastPathComponent)
    }

    func toggleMine(_ sighting: TapIn.Sighting) {
        let name = sighting.url.lastPathComponent
        if mine.contains(name) { mine.remove(name) } else { mine.insert(name) }
        UserDefaults.standard.set(Array(mine).sorted(), forKey: Self.mineKey)
    }

    /// One day's photos, newest first.
    struct DayGroup: Identifiable {
        var day: Date
        var sightings: [TapIn.Sighting]
        var id: Date { day }
    }

    /// Photos grouped by the day they were taken, newest day first.
    static func days(_ sightings: [TapIn.Sighting]) -> [DayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: sightings) { calendar.startOfDay(for: $0.date) }
        return grouped
            .map { DayGroup(day: $0.key, sightings: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }

    /// "Today", "Yesterday", or "Wednesday 18 November".
    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(
            calendar.isDate(day, equalTo: Date(), toGranularity: .year) ? "EEEE d MMMM" : "EEEE d MMMM yyyy"
        )
        return formatter.string(from: day)
    }
}

// MARK: - The sheet

/// Opened from the Tap In screen ("Seen while you were away", Visitor history).
struct VisitorHistorySheet: View {
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var history = VisitorHistory.shared
    // "Not me" labels (TapIn/VisitorNotMe.swift).
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @Environment(\.dismiss) private var dismiss
    @State private var filter: Filter = .all
    @State private var selectedURL: URL? = nil
    // A bigger look with Space (TapIn/VisitorBigLook.swift).
    @ObservedObject private var bigLook = VisitorBigLook.shared
    @AppStorage(VisitorBigLook.key) private var bigLookOn = false
    // Keys for "Mark the older ones" (TapIn/VisitorMarkOlderKeys.swift).
    @AppStorage(VisitorMarkOlderKeys.key) private var markOlderKeysOn = false
    @AppStorage(VisitorMarkOlder.key) private var markOlderOn = false

    /// Opens on a chosen filter: "3 photos to check" on the Tap In screen opens it on
    /// "Not checked" (TapIn/VisitorUnchecked.swift).
    init(startFilter: Filter = .all) {
        _filter = State(initialValue: startFilter)
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Everyone"
        case others = "Not me"
        case mine = "Marked as me"
        // Only with "Not me" labels on (TapIn/VisitorNotMe.swift).
        case unchecked = "Not checked"
        case notMe = "Said not me"
        var id: String { rawValue }

        /// The filters in the picker, with or without "Not me" labels.
        static func shown(notMeOn: Bool) -> [Filter] {
            notMeOn ? [.all, .unchecked, .notMe, .mine] : [.all, .others, .mine]
        }

        func title(notMeOn: Bool) -> String {
            switch self {
            case .notMe: return "Not me"
            case .mine: return notMeOn ? "Me" : rawValue
            default: return rawValue
            }
        }
    }

    private var shown: [TapIn.Sighting] {
        switch filter {
        case .all: return tapIn.sightings
        case .others: return tapIn.sightings.filter { !history.isMine($0) }
        case .mine: return tapIn.sightings.filter { history.isMine($0) }
        case .unchecked: return tapIn.sightings.filter { answers.answer(for: $0) == .unanswered }
        case .notMe: return tapIn.sightings.filter { answers.answer(for: $0) == .notMe }
        }
    }

    private var selected: TapIn.Sighting? {
        guard let selectedURL else { return nil }
        return tapIn.sightings.first { $0.url == selectedURL }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 0) {
                list
                if let selected {
                    Divider()
                    VisitorDetail(sighting: selected, step: step)
                        .frame(width: 360)
                }
            }
        }
        .frame(width: 980, height: 720)
        .background(Theme.window)
        // A bigger look with Space, filling the sheet (TapIn/VisitorBigLook.swift).
        .overlay {
            if bigLookOn && notMeOn, let big = bigLook.current {
                VisitorBigLookView(sighting: big)
            }
        }
        .background {
            if bigLookOn && notMeOn { VisitorBigLookCatcher() }
        }
        // Shift-M, Shift-N and Z for the older photos' card (TapIn/VisitorMarkOlderKeys.swift).
        .background {
            if markOlderKeysOn && markOlderOn && notMeOn { VisitorMarkOlderKeysCatcher() }
        }
        .onChange(of: selectedURL, initial: true) { _, url in bigLook.selected = url }
        .onChange(of: bigLook.url) { _, url in
            // The list's selection follows the big photo, so closing it leaves you there.
            if let url { selectedURL = url }
        }
        .onAppear { tapIn.loadSightings() }
        // Undo for "Mark the older ones as Me" is forgotten when this closes.
        .onDisappear { VisitorMarkOlder.shared.forget() }
        .onChange(of: notMeOn) { _, on in
            // Keep the picker on a filter that's still there.
            if on, filter == .others { filter = .notMe }
            if !on, filter == .unchecked || filter == .notMe { filter = filter == .notMe ? .others : .all }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SymbolBadge(symbol: "eye", color: Theme.warn, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Visitor history")
                        .font(.display(24))
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close")
            }
            HStack(spacing: 12) {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.shown(notMeOn: notMeOn)) { Text($0.title(notMeOn: notMeOn)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: notMeOn ? 400 : 330)
                VisitorNotMeSettings()
                // "3 photos to check" on the Tap In screen (TapIn/VisitorUnchecked.swift).
                if notMeOn { VisitorUncheckedSettings() }
                // "3 photos to check" in the menu bar panel too (TapIn/MenuBarUnchecked.swift).
                if notMeOn { MenuBarUncheckedSettings().toggleStyle(.checkbox) }
                // "Me" and "Not me" right in the menu bar panel (TapIn/MenuBarAnswerStrip.swift).
                if notMeOn { MenuBarAnswerStripSettings(short: true) }
                Spacer(minLength: 8)
                Button("Show in Finder") {
                    NSWorkspace.shared.open(tapIn.sightingsFolder)
                }
                .buttonStyle(.link)
            }
        }
        .padding(22)
    }

    private var subtitle: String {
        let all = tapIn.sightings
        guard !all.isEmpty else { return "No one has been seen while you were away." }
        let days = VisitorHistory.days(all).count
        let marked = all.filter { history.isMine($0) }.count
        var parts = [
            all.count == 1 ? "1 photo" : "\(all.count) photos",
            days == 1 ? "on 1 day" : "over \(days) days",
        ]
        if marked > 0 { parts.append("\(marked) marked as you") }
        if notMeOn {
            let others = all.filter { answers.answer(for: $0) == .notMe }.count
            if others > 0 { parts.append(others == 1 ? "1 not you" : "\(others) not you") }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                // "Mark the older ones as Me" in one go (TapIn/VisitorMarkOlder.swift).
                VisitorMarkOlderCard()
                if shown.isEmpty {
                    Surface {
                        EmptyHint(symbol: "eye", title: emptyTitle, message: emptyMessage)
                    }
                } else {
                    ForEach(VisitorHistory.days(shown)) { group in
                        VisitorDaySection(group: group, selectedURL: $selectedURL)
                    }
                }
                // One switch for all three below (TapIn/VisitorMarkOlderAll.swift).
                VisitorMarkOlderAllSettings()
                // Its checkbox, while "Not me" labels are on (TapIn/VisitorMarkOlder.swift).
                VisitorMarkOlderSettings()
                // "None were me" beside it (TapIn/VisitorMarkOlderNotMe.swift).
                VisitorMarkOlderNotMeSettings()
                // Shift-M, Shift-N and Z for it (TapIn/VisitorMarkOlderKeys.swift).
                VisitorMarkOlderKeysSettings()
                Text(notMeOn
                     ? "\"It was me\" and \"Not me\" only label a photo here and on the welcome screen, so you can tell your own comings and goings from visitors. They don't change the face check, the alerts or the lock."
                     : "\"It was me\" only labels a photo here, so you can tell your own comings and goings from visitors. It doesn't change the face check, the alerts or the lock.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return "No one so far"
        case .others: return "Only you"
        case .mine: return "Nothing marked as you"
        case .unchecked: return "All checked"
        case .notMe: return "No \u{201C}Not me\u{201D} photos"
        }
    }

    private var emptyMessage: String {
        switch filter {
        case .all: return "Photos of anyone the camera sees while you're away show up here, by day."
        case .others: return "Every photo here is marked as you."
        case .mine: return "Click a photo and choose \"It was me\" to mark yourself."
        case .unchecked: return "Every photo is marked \"It was me\" or \"Not me\"."
        case .notMe: return "Click a photo and choose \"Not me\" for anyone who wasn't you."
        }
    }

    /// Moves the selection to the next or previous photo in what's shown (+1 = older).
    private func step(_ by: Int) {
        let list = shown
        guard let selectedURL, let index = list.firstIndex(where: { $0.url == selectedURL }) else {
            self.selectedURL = list.first?.url
            return
        }
        let next = index + by
        guard list.indices.contains(next) else { return }
        self.selectedURL = list[next].url
    }
}

// MARK: - One day

private struct VisitorDaySection: View {
    let group: VisitorHistory.DayGroup
    @Binding var selectedURL: URL?
    @ObservedObject private var history = VisitorHistory.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        Panel(VisitorHistory.dayTitle(group.day)) {
            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                VisitorHourStrip(sightings: group.sightings)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) {
                    ForEach(group.sightings) { sighting in
                        VisitorTile(
                            sighting: sighting,
                            isSelected: selectedURL == sighting.url,
                            isMine: history.isMine(sighting),
                            isNotMe: notMeOn && answers.answer(for: sighting) == .notMe,
                            notMeOn: notMeOn
                        ) {
                            selectedURL = selectedURL == sighting.url ? nil : sighting.url
                        }
                    }
                }
            }
        }
    }

    private var summary: String {
        let count = group.sightings.count
        let mine = group.sightings.filter { history.isMine($0) }.count
        var text = count == 1 ? "1 photo" : "\(count) photos"
        if let first = group.sightings.last?.date, let last = group.sightings.first?.date {
            let from = first.formatted(date: .omitted, time: .shortened)
            let to = last.formatted(date: .omitted, time: .shortened)
            text += from == to ? " at \(from)" : ", \(from) to \(to)"
        }
        if mine > 0 { text += " · \(mine) you" }
        if notMeOn {
            let others = group.sightings.filter { answers.answer(for: $0) == .notMe }.count
            if others > 0 { text += " · \(others) not you" }
        }
        return text
    }
}

/// 24 small bars, one per hour, showing when that day's photos were taken.
private struct VisitorHourStrip: View {
    let sightings: [TapIn.Sighting]
    @ObservedObject private var history = VisitorHistory.shared

    /// Photos per hour: not marked, and marked as you.
    private func counts() -> (others: [Int], mine: [Int]) {
        let calendar = Calendar.current
        var others = Array(repeating: 0, count: 24)
        var mine = Array(repeating: 0, count: 24)
        for sighting in sightings {
            let hour = calendar.component(.hour, from: sighting.date)
            if history.isMine(sighting) { mine[hour] += 1 } else { others[hour] += 1 }
        }
        return (others, mine)
    }

    var body: some View {
        let counted = counts()
        let others = counted.others
        let mine = counted.mine
        let most = max(1, zip(others, mine).map { $0 + $1 }.max() ?? 1)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { hour in
                    let total = others[hour] + mine[hour]
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        if total == 0 {
                            Capsule().fill(Theme.track).frame(height: 2)
                        } else {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(others[hour] > 0 ? Theme.warn : Color.secondary.opacity(0.5))
                                .frame(height: max(4, 22 * CGFloat(total) / CGFloat(most)))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .help(hourHelp(hour, others: others[hour], mine: mine[hour]))
                }
            }
            HStack {
                Text("12 am")
                Spacer()
                Text("6 am")
                Spacer()
                Text("12 pm")
                Spacer()
                Text("6 pm")
                Spacer()
                Text("12 am")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

    private func hourHelp(_ hour: Int, others: Int, mine: Int) -> String {
        let start = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        let label = start.formatted(.dateTime.hour())
        if others + mine == 0 { return "\(label): no one" }
        var parts: [String] = []
        if others > 0 { parts.append(others == 1 ? "1 photo" : "\(others) photos") }
        if mine > 0 { parts.append("\(mine) of you") }
        return "\(label): " + parts.joined(separator: ", ")
    }
}

// MARK: - A photo

private struct VisitorTile: View {
    let sighting: TapIn.Sighting
    let isSelected: Bool
    let isMine: Bool
    /// Said "Not me" (TapIn/VisitorNotMe.swift); only with "Not me" labels on.
    var isNotMe = false
    var notMeOn = false
    let select: () -> Void
    @State private var image: NSImage? = nil

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .opacity(isMine ? 0.55 : 1)
                    }
                }
                .frame(height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if isMine {
                        Label("You", systemImage: "person.fill.checkmark")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                            .padding(6)
                    } else if isNotMe {
                        VisitorNotMeBadge()
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 2.5)
                )
                Text(sighting.date.formatted(date: .omitted, time: .standard))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if notMeOn {
                // Through SeenPhotoAnswers so one answer takes the other off.
                Button(isMine ? "Take Off \u{201C}It Was Me\u{201D}" : "It Was Me") {
                    SeenPhotoAnswers.shared.set(isMine ? .unanswered : .me, for: sighting)
                }
                Button(isNotMe ? "Take Off \u{201C}Not Me\u{201D}" : "Not Me") {
                    SeenPhotoAnswers.shared.set(isNotMe ? .unanswered : .notMe, for: sighting)
                }
            } else {
                Button(isMine ? "Not Me" : "It Was Me") { VisitorHistory.shared.toggleMine(sighting) }
            }
            Divider()
            Button("Open in Preview") { NSWorkspace.shared.open(sighting.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([sighting.url]) }
        }
        .task(id: sighting.url) {
            image = await VisitorThumbnails.shared.image(for: sighting.url)
        }
    }
}

/// Small copies of the photos, made once and kept while the app runs.
@MainActor
final class VisitorThumbnails {
    static let shared = VisitorThumbnails()
    private let cache = NSCache<NSURL, NSImage>()

    func image(for url: URL) async -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 400,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

// MARK: - The big view

private struct VisitorDetail: View {
    let sighting: TapIn.Sighting
    let step: (Int) -> Void
    @ObservedObject private var history = VisitorHistory.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @State private var image: NSImage? = nil

    private var isMine: Bool { history.isMine(sighting) }
    private var isNotMe: Bool { notMeOn && answers.answer(for: sighting) == .notMe }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .onTapGesture(count: 2) { NSWorkspace.shared.open(sighting.url) }

            VStack(alignment: .leading, spacing: 3) {
                Text(sighting.date.formatted(date: .omitted, time: .standard))
                    .font(.display(22))
                    .monospacedDigit()
                Text("\(VisitorHistory.dayTitle(Calendar.current.startOfDay(for: sighting.date))) · \(sighting.date.formatted(.relative(presentation: .named)))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if notMeOn {
                // "It was me" and "Not me" side by side (TapIn/VisitorNotMe.swift).
                HStack(spacing: 8) {
                    Button {
                        answers.set(isMine ? .unanswered : .me, for: sighting)
                    } label: {
                        Label(isMine ? "Marked as you. Undo" : "It was me",
                              systemImage: isMine ? "person.fill.checkmark" : "person.crop.circle.badge.checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isMine ? Color.secondary : Theme.accent)
                    Button {
                        answers.set(isNotMe ? .unanswered : .notMe, for: sighting)
                    } label: {
                        Label(isNotMe ? "Not you. Undo" : "Not me", systemImage: "person.fill.questionmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isNotMe ? Color.secondary : Theme.ember)
                    .help("Labels this photo as someone else, like on the welcome screen. It's only a label; the lock and alerts are unchanged.")
                }
                .controlSize(.large)
            } else {
                Button {
                    history.toggleMine(sighting)
                } label: {
                    Label(isMine ? "Marked as you. Undo" : "It was me",
                          systemImage: isMine ? "person.fill.checkmark" : "person.crop.circle.badge.checkmark")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(isMine ? Color.secondary : Theme.accent)
            }

            HStack(spacing: 8) {
                Button {
                    step(-1)
                } label: {
                    Label("Newer", systemImage: "chevron.left")
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("Newer photo (←)")
                Button {
                    step(1)
                } label: {
                    Label("Older", systemImage: "chevron.right")
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("Older photo (→)")
                Spacer(minLength: 4)
                Button("Open") { NSWorkspace.shared.open(sighting.url) }
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([sighting.url])
                } label: {
                    Image(systemName: "folder")
                }
                .help("Show in Finder")
            }

            // Space for a bigger look (TapIn/VisitorBigLook.swift).
            VisitorBigLookSettings()

            Spacer(minLength: 0)
        }
        .padding(22)
        .task(id: sighting.url) {
            image = NSImage(contentsOf: sighting.url)
        }
    }
}
