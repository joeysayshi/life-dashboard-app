import SwiftUI

/// ⌘K: one box to jump to any screen, run a mode, start the timer, leave with Tap In, or find
/// a task, habit or goal. Type a few letters of anything; ↑ ↓ to choose, Return to run, Esc to close.
@MainActor
final class CommandPalette: ObservableObject {
    static let shared = CommandPalette()

    @Published var isShowing = false
    /// True while it's open in the floating box over another app (Settings, General, Search from anywhere).
    @Published var isFloating = false

    private init() {}

    /// Bumped by ⌘K while the box is open: show the actions for the selected result, the way
    /// Raycast does. (Esc closes the box.)
    @Published var actionsRequest = 0
    private var lastActionsRequest: Date = .distantPast

    func toggle() {
        if isShowing {
            requestActions()
            return
        }
        withAnimation(.spring(duration: 0.25)) { isShowing = true }
    }

    /// The menu's ⌘K and the box's own key handling can both see the same press; count it once.
    func requestActions() {
        guard Date().timeIntervalSince(lastActionsRequest) > 0.25 else { return }
        lastActionsRequest = Date()
        actionsRequest += 1
    }

    func close() {
        withAnimation(.spring(duration: 0.2)) { isShowing = false }
    }
}

struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    var group: String
    var keywords: String = ""
    /// A picture instead of the symbol: an app's or a file's own icon.
    var icon: NSImage? = nil
    /// An emoji instead of the symbol.
    var glyph: String? = nil
    /// Shown on the right: "Application", "Command", a quicklink's keyword, a shortcut.
    var accessory: String = ""
    /// What Return does, for the bar along the bottom ("Open Application", "Paste").
    var verb: String = "Open"
    /// More things to do with it: ⌘↩ runs the first, ⌘K lists them all.
    var actions: [PaletteAction] = []
    /// Opens a list in the box instead of running (Clipboard History, Search Files…).
    var opens: PaletteList? = nil
    /// Puts this in the search box instead of running (a quicklink waiting for words), or
    /// starts the list it opens with it.
    var fillsQuery: String? = nil
    /// The calculator's big card instead of a row.
    var card: PaletteCard? = nil
    /// Nudges it up the results (applications).
    var boost: Int = 0
    /// Runs without closing the box (and reloads the list it's in).
    var keepsOpen: Bool = false
    /// Counted for Recent and ranking. Off for one-offs like a sum.
    var remember: Bool = true
    let action: @MainActor () -> Void

    func inGroup(_ name: String) -> PaletteCommand {
        var copy = self
        copy.group = name
        return copy
    }

    /// Every word typed must appear somewhere in the title, subtitle, group or keywords.
    func matches(_ words: [String]) -> Bool {
        let haystack = (title + " " + subtitle + " " + group + " " + keywords).lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }
}

/// Sits over the top of the main window while the palette is open.
struct CommandPaletteOverlay: View {
    @ObservedObject private var palette = CommandPalette.shared

    var body: some View {
        if palette.isShowing && !palette.isFloating {
            ZStack(alignment: .top) {
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
                    .onTapGesture { palette.close() }
                CommandPaletteView()
                    .padding(.top, 70)
                    .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
    }
}

struct CommandPaletteView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var timer: FocusTimer
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var palette = CommandPalette.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var shortcuts = ShortcutsService.shared
    @ObservedObject private var joey = Assistant.shared
    @ObservedObject private var launcher = Launcher.shared
    @ObservedObject private var apps = AppIndex.shared

    @State private var query = ""
    /// Lists opened from the main results (Clipboard History, Search Files, Actions…), newest last.
    @State private var stack: [PaletteList] = []
    @State private var listRows: [PaletteCommand] = []
    @State private var listLoading = false
    /// Bumped to reload the open list after something in it changed.
    @State private var listVersion = 0
    /// Set once you ask Joey: the box shows his answers instead of results until Esc.
    @State private var askingJoey = false
    /// The first question of this conversation in the box, so only its lines show.
    @State private var threadStart: UUID? = nil
    /// Joey was busy with something else, so the question wasn't sent.
    @State private var joeyWasBusy = false
    @State private var selected = 0
    @FocusState private var focused: Bool

    var body: some View {
        let results = stack.isEmpty ? filtered : listRows
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let list = stack.last, !askingJoey {
                    Button(action: goBack) {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                            Image(systemName: list.symbol)
                            Text(list.title)
                                .lineLimit(1)
                        }
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help("Back (Esc)")
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                TextField(placeholder, text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit {
                        if askingJoey { askJoey(query) } else { run(results) }
                    }
                    .onKeyPress(.tab) {
                        // Tab sends whatever you typed straight to Joey.
                        guard stack.isEmpty, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return .ignored }
                        askJoey(query)
                        return .handled
                    }
                    .onKeyPress(.return, phases: .down) { press in
                        // ⌘↩ runs the selected result's first extra action.
                        guard press.modifiers.contains(.command), !askingJoey else { return .ignored }
                        run(results, secondary: true)
                        return .handled
                    }
                    .onKeyPress(keys: ["k"], phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        palette.requestActions()
                        return .handled
                    }
                    .onKeyPress(keys: ["f", "F"], phases: .down) { press in
                        guard press.modifiers.contains(.command), press.modifiers.contains(.shift) else { return .ignored }
                        toggleFavourite(results)
                        return .handled
                    }
                    .onKeyPress(.delete) {
                        // ⌫ in an empty box goes back, like Raycast.
                        guard query.isEmpty, !stack.isEmpty, !askingJoey else { return .ignored }
                        goBack()
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        selected = min(selected + 1, max(0, results.count - 1))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        selected = max(selected - 1, 0)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        if askingJoey {
                            // Back to searching; Joey keeps the conversation on his screen.
                            leaveJoey()
                        } else if !stack.isEmpty {
                            goBack()
                        } else if !query.isEmpty {
                            query = ""
                        } else {
                            palette.close()
                        }
                        return .handled
                    }
                if !askingJoey && stack.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("⇥ Ask Joey")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.hairline))
                }
                Text("esc")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.hairline))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            if askingJoey {
                joeyAnswer
            } else if results.isEmpty {
                Group {
                    if listLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(query.isEmpty ? "Nothing here yet" : "Nothing matches \"\(query)\"")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { position, command in
                                if let header = header(results, at: position) {
                                    Text(header.uppercased())
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 12)
                                        .padding(.top, position == 0 ? 4 : 10)
                                        .padding(.bottom, 2)
                                }
                                row(command, isSelected: position == selected)
                                    .id(command.id)
                                    .onTapGesture {
                                        selected = position
                                        run(results)
                                    }
                                    .onHover { inside in if inside { selected = position } }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 400)
                    .onChange(of: selected) { _, new in
                        guard results.indices.contains(new) else { return }
                        withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(results[new].id) }
                    }
                }
            }

            if !askingJoey {
                Divider()
                footer(results)
            }
        }
        .frame(width: 680)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.3), radius: 30, y: 14)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .onAppear {
            query = ""
            selected = 0
            askingJoey = false
            threadStart = nil
            stack = []
            listRows = []
            focused = true
            ShortcutsService.shared.refreshIfNeeded()
            HomeControl.shared.refreshIfNeeded()
            AppIndex.shared.refreshIfStale()
            OwnApps.shared.refreshIfStale()
            // Settings, Search, “Try it”: open with “Today” typed, only right after it was clicked (KeysCardsTryIt.swift).
            if let fill = KeysCardsTryIt.takePending() { query = fill }
            // The second “Try it”: open over the welcome with “welcome” typed (KeysCardsWelcomeTryIt.swift).
            else if let fill = KeysCardsWelcomeTryIt.takePending() { query = fill }
        }
        .task(id: listKey) {
            await loadList()
        }
        .onChange(of: palette.actionsRequest) { _, _ in
            toggleActions(results)
        }
        .task {
            // Once more after a moment, for when it opens in the floating box over another app.
            try? await Task.sleep(nanoseconds: 150_000_000)
            focused = true
        }
        .onChange(of: query) { _, _ in selected = 0 }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ command: PaletteCommand, isSelected: Bool) -> some View {
        if case .calculation(let question, let answer, let note)? = command.card {
            calculatorCard(question: question, answer: answer, note: note, isSelected: isSelected)
        } else {
            plainRow(command, isSelected: isSelected)
        }
    }

    private func plainRow(_ command: PaletteCommand, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            leadingIcon(command, isSelected: isSelected)
            VStack(alignment: .leading, spacing: 1) {
                Text(command.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if !command.subtitle.isEmpty {
                    Text(command.subtitle)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if launcher.isFavourite(command.id) {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Theme.ember)
            }
            if !command.accessory.isEmpty {
                Text(command.accessory)
                    .font(.caption)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                    .lineLimit(1)
            }
            if isSelected {
                Image(systemName: "return")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.8))
            }
        }
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Theme.accent : Color.clear)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func leadingIcon(_ command: PaletteCommand, isSelected: Bool) -> some View {
        if let icon = command.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
        } else if let glyph = command.glyph {
            Text(glyph)
                .font(.system(size: 21))
                .frame(width: 28, height: 28)
        } else {
            SymbolBadge(symbol: command.symbol, color: isSelected ? .white : Theme.accent, size: 28)
                .opacity(isSelected ? 0.95 : 1)
        }
    }

    /// Raycast's calculator: the sum on the left, the answer on the right.
    private func calculatorCard(question: String, answer: String, note: String, isSelected: Bool) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(question)
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("Question")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            Image(systemName: "arrow.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 4) {
                Text(answer)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent : Theme.hairline, lineWidth: isSelected ? 2 : 1)
        )
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// Group titles above rows. While searching the results are one list, apart from the
    /// "Use … with" rows at the end.
    private func header(_ results: [PaletteCommand], at position: Int) -> String? {
        let command = results[position]
        let searching = stack.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty
        if searching {
            guard command.group.hasPrefix("Use ") else { return nil }
            return position == 0 || !results[position - 1].group.hasPrefix("Use ") ? command.group : nil
        }
        if position == 0 || results[position - 1].group != command.group { return command.group }
        return nil
    }

    private var placeholder: String {
        if askingJoey { return "Ask Joey a follow-up…" }
        if let list = stack.last { return list.placeholder }
        return "Search apps, commands, files and more, or ask Joey…"
    }

    // MARK: The bar along the bottom

    private func footer(_ results: [PaletteCommand]) -> some View {
        let current: PaletteCommand? = results.indices.contains(selected) ? results[selected] : nil
        return HStack(spacing: 12) {
            if let list = stack.last {
                Label(list.title, systemImage: list.symbol)
            } else {
                Label("Life Dashboard", systemImage: "sparkle.magnifyingglass")
            }
            Spacer(minLength: 8)
            if let current, !current.verb.isEmpty {
                keyHint(current.opens != nil ? "Open" : current.verb, "↩")
            }
            if let first = current?.actions.first {
                Divider().frame(height: 12)
                keyHint(first.title, "⌘↩")
            }
            if current != nil {
                Divider().frame(height: 12)
                keyHint("Actions", "⌘K")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func keyHint(_ title: String, _ key: String) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Text(key)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
        }
    }

    // MARK: Running things

    private func run(_ results: [PaletteCommand], secondary: Bool = false) {
        guard results.indices.contains(selected) else { return }
        let command = results[selected]
        if command.id == PaletteView.askID {
            askJoey(query)
            return
        }
        if secondary {
            guard let first = command.actions.first else { return }
            perform(first)
            return
        }
        if let list = command.opens {
            if command.remember { launcher.record(command.id) }
            open(list, query: command.fillsQuery ?? "")
            return
        }
        if let fill = command.fillsQuery {
            if stack.last?.id == PaletteView.actionsID { stack.removeLast() }
            query = fill
            return
        }
        if command.remember { launcher.record(command.id) }
        if command.keepsOpen {
            command.action()
            if stack.last?.id == PaletteView.actionsID { stack.removeLast() }
            listVersion += 1
            return
        }
        launcher.cameFromOtherApp = palette.isFloating
        palette.close()
        command.action()
    }

    private func perform(_ action: PaletteAction) {
        if action.closes {
            launcher.cameFromOtherApp = palette.isFloating
            palette.close()
            action.run()
        } else {
            action.run()
            if stack.last?.id == PaletteView.actionsID { stack.removeLast() }
            listVersion += 1
        }
    }

    private func open(_ list: PaletteList, query initial: String) {
        if stack.last?.id == PaletteView.actionsID { stack.removeLast() }
        stack.append(list)
        listRows = []
        query = initial
        selected = 0
    }

    private func goBack() {
        guard !stack.isEmpty else { return }
        stack.removeLast()
        listRows = []
        query = ""
        selected = 0
    }

    /// What decides when the open list loads again.
    private var listKey: String {
        stack.map { $0.id }.joined(separator: "/") + "|" + query + "|\(listVersion)"
    }

    private func loadList() async {
        guard let list = stack.last else { return }
        if list.debounce && !query.isEmpty {
            try? await Task.sleep(nanoseconds: 180_000_000)
            if Task.isCancelled { return }
        }
        listLoading = true
        let rows = await list.rows(query)
        if Task.isCancelled { return }
        listRows = rows
        listLoading = false
        if selected >= rows.count { selected = 0 }
    }

    /// ⌘K: everything you can do with the selected result, as its own little list.
    private func toggleActions(_ results: [PaletteCommand]) {
        if askingJoey {
            palette.close()
            return
        }
        if stack.last?.id == PaletteView.actionsID {
            goBack()
            return
        }
        guard results.indices.contains(selected) else { return }
        let command = results[selected]
        guard command.id != PaletteView.askID else {
            askJoey(query)
            return
        }
        open(actionsList(for: command, canFavourite: stack.isEmpty && command.remember), query: "")
    }

    private func actionsList(for command: PaletteCommand, canFavourite: Bool) -> PaletteList {
        PaletteList(id: PaletteView.actionsID, title: command.title, symbol: "bolt.fill", placeholder: "Search actions…") { query in
            var rows: [PaletteCommand] = []
            let group = "Actions"
            if !command.verb.isEmpty || command.opens != nil {
                rows.append(PaletteCommand(id: command.id, title: command.opens != nil ? "Open" : command.verb, subtitle: "",
                                           symbol: "return", group: group, accessory: "↩",
                                           opens: command.opens, fillsQuery: command.fillsQuery,
                                           keepsOpen: command.keepsOpen, remember: command.remember, action: command.action))
            }
            for (index, action) in command.actions.enumerated() {
                rows.append(PaletteCommand(id: "action.\(index)", title: action.title, subtitle: "",
                                           symbol: action.symbol, group: group, accessory: index == 0 ? "⌘↩" : "",
                                           keepsOpen: !action.closes, remember: false, action: action.run))
            }
            if canFavourite {
                let isFavourite = Launcher.shared.isFavourite(command.id)
                rows.append(PaletteCommand(id: "action.favourite", title: isFavourite ? "Remove from Favourites" : "Add to Favourites",
                                           subtitle: "Favourites sit at the top when the box opens",
                                           symbol: isFavourite ? "star.slash" : "star.fill", group: "Life Dashboard", accessory: "⌘⇧F",
                                           keepsOpen: true, remember: false) {
                    Launcher.shared.toggleFavourite(command.id)
                })
            }
            rows.append(PaletteCommand(id: "action.copyName", title: "Copy Name", subtitle: "",
                                       symbol: "doc.on.doc", group: "Life Dashboard", remember: false) {
                Paste.copy(command.title)
            })
            let words = PaletteView.words(query)
            return rows.filter { words.isEmpty || $0.matches(words) }
        }
    }

    private func toggleFavourite(_ results: [PaletteCommand]) {
        guard stack.isEmpty, results.indices.contains(selected) else { return }
        let command = results[selected]
        guard command.remember, command.id != PaletteView.askID else { return }
        launcher.toggleFavourite(command.id)
    }

    // MARK: Joey, in the box

    /// Sends what you typed to Joey and shows his answer here. Nothing goes to Joey until you
    /// choose "Ask Joey" (or press Tab).
    private func askJoey(_ text: String) {
        let asked = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return }
        let before = store.data.chat.last?.id
        joey.send(asked, speak: false)
        let after = store.data.chat.last?.id
        joeyWasBusy = (after == before)
        if !joeyWasBusy, threadStart == nil || !askingJoey {
            threadStart = after
        }
        withAnimation(.easeOut(duration: 0.15)) { askingJoey = true }
        if !joeyWasBusy { query = "" }
    }

    private func leaveJoey() {
        withAnimation(.easeOut(duration: 0.15)) { askingJoey = false }
        threadStart = nil
        joeyWasBusy = false
        query = ""
        selected = 0
    }

    /// Everything said since the first question in the box.
    private var thread: [ChatLine] {
        guard let threadStart, let index = store.data.chat.firstIndex(where: { $0.id == threadStart }) else { return [] }
        return Array(store.data.chat[index...])
    }

    /// Whether the latest question still has no answer.
    private var waitingForJoey: Bool {
        joey.isBusy && thread.last?.role == .user
    }

    private var joeyAnswer: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if joeyWasBusy {
                            Label("Joey is busy with something else. Press Return to try again in a moment, or Stop \(JoeyWords.him) below.",
                                  systemImage: "hourglass")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(thread) { line in
                            joeyLine(line)
                        }
                        if waitingForJoey {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(joey.activity.isEmpty ? "Thinking" : joey.activity)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 38)
                        }
                        if let approval = joey.approval, !joey.isControllingMac {
                            HStack(spacing: 10) {
                                Image(systemName: "hand.raised.fill")
                                    .foregroundStyle(Theme.ember)
                                Text(approval.message)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Don't allow") { joey.resolveApproval(false) }
                                Button("Allow") { joey.resolveApproval(true) }
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.ember.opacity(0.12)))
                        }
                        Color.clear.frame(height: 1).id("joey.end")
                    }
                    .padding(16)
                }
                .frame(maxHeight: 380)
                .onChange(of: store.data.chat.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("joey.end", anchor: .bottom) }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    palette.close()
                    Router.shared.pane = .joey
                } label: {
                    Label("Open in Joey", systemImage: Pane.joey.symbol)
                }
                if let answer = thread.last(where: { $0.role == .joey }) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(answer.text, forType: .string)
                    } label: {
                        Label("Copy answer", systemImage: "doc.on.doc")
                    }
                }
                if joey.isBusy {
                    Button {
                        joey.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                }
                Spacer()
                Text("↩ follow-up  ·  esc back to search")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func joeyLine(_ line: ChatLine) -> some View {
        switch line.role {
        case .user:
            Text(line.text)
                .font(.body.weight(.semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        case .joey:
            HStack(alignment: .top, spacing: 10) {
                SymbolBadge(symbol: Pane.joey.symbol, color: Theme.accent, size: 28)
                VStack(alignment: .leading, spacing: 6) {
                    PaletteView.rich(line.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !line.tools.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(line.tools, id: \.self) { tool in
                                Text(Assistant.label(for: tool))
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.track))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        case .note:
            Text(line.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 38)
        }
    }

    // MARK: Everything you can do

    private var filtered: [PaletteCommand] {
        let words = PaletteView.words(query)
        let all = commands + LauncherSources.commands()
        guard !words.isEmpty else { return home(all) }

        var scored: [(command: PaletteCommand, score: Double)] = []
        for command in all {
            if let score = PaletteView.score(command, query: query, words: words) {
                scored.append((command, score))
            }
        }
        scored.sort { $0.score > $1.score }
        var seen = Set<String>()
        var found: [PaletteCommand] = []
        for item in scored where !seen.contains(item.command.id) {
            seen.insert(item.command.id)
            found.append(item.command)
            if found.count >= 40 { break }
        }

        // The calculator, a quicklink with words, a definition: right at the top.
        let instant = LauncherSources.instant(query)
        // Joey is always one choice away: first when it reads like a question or nothing
        // else matches, last otherwise.
        let ask = PaletteCommand(id: PaletteView.askID, title: "Ask Joey: \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}",
                                 subtitle: "\(JoeyWords.He) answers right here, and can use your calendar, tasks, mail and Mac",
                                 symbol: Pane.joey.symbol, group: "Joey", accessory: "⇥", verb: "Ask Joey", remember: false) {}
        if (found.isEmpty && instant.isEmpty) || PaletteView.looksLikeQuestion(query) {
            found.insert(ask, at: 0)
        } else {
            found.append(ask)
        }
        // "focus" on its own: your recent block names, right under the top result
        // (Services/Launcher/FocusRecentPalette.swift; switch in Settings, Search).
        found = FocusRecentPalette.place(FocusRecentPalette.rows(query), into: found, askID: PaletteView.askID)
        // "tonight" on a Sunday: the area goal runs that end at midnight, first
        // (Services/Launcher/FocusTonightPalette.swift; switch in Settings, Search).
        found = FocusTonightPalette.place(FocusTonightPalette.rows(query), into: found)
        // "songs" after a focus block with music: the songs that played twice or more, first
        // (Services/Launcher/FocusSongsPalette.swift; switch in Settings, Search).
        // "song of the year": the year's most replayed focus song and the runner-up, first
        // (Services/Launcher/SongOfYearPalette.swift; switch in Settings, Search). When it answers,
        // the "songs" rows stay out so "songs of the year" doesn't show both.
        let songOfYear = SongOfYearPalette.rows(query)
        if songOfYear.isEmpty {
            found = FocusSongsPalette.place(FocusSongsPalette.rows(query), into: found)
        } else {
            found = SongOfYearPalette.place(songOfYear, into: found)
        }
        return instant + found + LauncherSources.fallbacks(query)
    }

    /// With nothing typed: Favourites, then what you use most, then the usual commands.
    private func home(_ all: [PaletteCommand]) -> [PaletteCommand] {
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [PaletteCommand] = []
        var seen = Set<String>()
        func add(_ command: PaletteCommand, _ group: String) {
            guard !seen.contains(command.id) else { return }
            seen.insert(command.id)
            result.append(command.inGroup(group))
        }
        for id in launcher.favourites {
            if let command = byID[id] { add(command, "Favourites") }
        }
        for id in launcher.recent(limit: 6) {
            if let command = byID[id] { add(command, "Recent") }
        }
        // The top saved timers ("Start Pasta · 12 min"), so one starts with no typing
        // (Services/JoeyTimerPresets.swift; switch in Settings, Joey; off at first).
        for command in JoeyTimerPresets.shared.homeRows() { add(command, "Saved Timers") }
        let quiet: Set<String> = ["Tasks", "Habits", "Goals", "People", "Shortcuts", "Home", "Applications", "Window Management",
                                  "System", "Quicklinks", "Snippets"]
        for command in all where !quiet.contains(command.group) {
            add(command, command.group)
        }
        return result
    }

    /// Everyone in Contacts (once it's connected): Return shows them on the Contacts screen, and
    /// ⌘K on the row has Message, Call, Email and Copy.
    private func personCommands() -> [PaletteCommand] {
        let contacts = ContactsStore.shared
        guard contacts.access == .granted else { return [] }
        return contacts.people.map { person in
            var actions: [PaletteAction] = []
            if let handle = person.phones.first?.value ?? person.emails.first?.value {
                actions.append(PaletteAction(title: "Message", symbol: "message.fill") { ContactsStore.shared.message(handle) })
            }
            if let phone = person.phones.first?.value {
                actions.append(PaletteAction(title: "Call", symbol: "phone.fill") { ContactsStore.shared.call(phone) })
                actions.append(PaletteAction(title: "WhatsApp", symbol: "bubble.left.and.bubble.right.fill") { ContactsStore.shared.whatsApp(phone) })
            }
            if let email = person.emails.first?.value {
                actions.append(PaletteAction(title: "Email", symbol: "envelope.fill") { ContactsStore.shared.email(email) })
            }
            if let phone = person.phones.first?.value {
                actions.append(PaletteAction(title: "Copy number", symbol: "doc.on.doc") { ContactsStore.shared.copy(phone) })
            }
            let id = person.id
            return PaletteCommand(id: "person.\(id)", title: person.name, subtitle: person.subtitle.isEmpty ? "Contact" : person.subtitle,
                                  symbol: "person.crop.circle.fill", group: "People",
                                  keywords: "contact person \(person.nickname) \(person.organization) \(person.emails.map { $0.value }.joined(separator: " "))",
                                  accessory: "Contact", verb: "Show Contact", actions: actions) {
                ContactsStore.shared.show(id)
            }
        }
    }

    private var commands: [PaletteCommand] {
        var list: [PaletteCommand] = []

        for pane in Pane.allCases {
            list.append(PaletteCommand(
                id: "pane.\(pane.rawValue)", title: pane.title, subtitle: pane.blurb,
                symbol: pane.symbol, group: "Go to", keywords: "open show screen page",
                // ⌘↩ "Show Its Keys Card" on Today, when it's on (Services/Launcher/KeysCardsScreenAction.swift).
                actions: KeysCardsScreenAction.actions(for: pane)
            ) {
                Router.shared.pane = pane
            })
        }

        list.append(PaletteCommand(id: "joey.ask", title: "Ask Joey", subtitle: "Type or talk to your assistant",
                                   symbol: "circle.hexagongrid.circle.fill", group: "Actions", keywords: "assistant chat question") {
            Router.shared.pane = .joey
        })
        list.append(PaletteCommand(id: "morning.start", title: "Start my morning", subtitle: "Your morning routine, one step at a time",
                                   symbol: "sunrise.fill", group: "Actions", keywords: "routine morning brief wake") {
            Router.shared.pane = .morning
            MorningRoutine.shared.startGuide()
        })
        list.append(PaletteCommand(id: "gym.log", title: "Log a workout", subtitle: "Gym Quest: earn XP and level up",
                                   symbol: "figure.strengthtraining.traditional", group: "Actions", keywords: "gym exercise training run xp quest") {
            Router.shared.pane = .gymQuest
        })
        list.append(PaletteCommand(
            id: "focus.toggle",
            title: timer.isActive ? "Pause or resume the focus timer" : "Start a focus session",
            subtitle: timer.isActive ? timer.timeText : "\(store.data.settings.focusMinutes) minutes of deep work",
            symbol: "timer", group: "Actions", keywords: "pomodoro work timer"
        ) {
            if FocusTimer.shared.isActive { FocusTimer.shared.toggle() } else { FocusTimer.shared.start() }
        })
        if tapIn.isOn && tapIn.state == .home {
            list.append(PaletteCommand(id: "tapin.leave", title: "Leave now", subtitle: "Lock the Mac and watch the desk",
                                       symbol: "lock.fill", group: "Actions", keywords: "tap in away lock leave") {
                TapIn.shared.leave()
            })
        }
        list.append(PaletteCommand(id: "tapin.welcome", title: "Show the welcome screen", subtitle: "Your launchpad and quick actions",
                                   symbol: "sparkles", group: "Actions", keywords: "tap in launchpad home",
                                   // ⌘↩ shows it with its Keys card open, when it's on (KeysCardsScreenAction.swift).
                                   actions: KeysCardsScreenAction.welcomeActions()) {
            WelcomeWindow.shared.show(awayFor: nil)
        })
        for mode in store.data.modes {
            list.append(PaletteCommand(id: "mode.\(mode.id)", title: "\(mode.name) mode", subtitle: modeSummary(mode),
                                       symbol: mode.symbol, group: "Modes", keywords: "mode setup run") {
                Task { await MacActions.run(mode) }
            })
        }
        list.append(PaletteCommand(id: "mac.mute", title: "Mute or unmute", subtitle: "The Mac's sound",
                                   symbol: "speaker.slash.fill", group: "This Mac", keywords: "volume sound quiet") {
            Task {
                let result = await Shell.appleScript("output muted of (get volume settings)")
                await MacActions.setMuted(result.text != "true")
            }
        })
        list.append(PaletteCommand(id: "mac.dark", title: "Switch light or dark", subtitle: "The Mac's appearance",
                                   symbol: "circle.lefthalf.filled", group: "This Mac", keywords: "dark mode appearance theme") {
            Task { await MacActions.toggleDarkMode() }
        })
        list.append(PaletteCommand(id: "mac.screenshot", title: "Take a screenshot", subtitle: "Saved to the Desktop",
                                   symbol: "camera.viewfinder", group: "This Mac", keywords: "capture screen") {
            Task { await MacActions.saveScreenshot() }
        })
        list.append(PaletteCommand(id: "app.settings", title: "Settings", subtitle: "Life Dashboard's settings",
                                   symbol: "gearshape.fill", group: "Life Dashboard", keywords: "preferences options") {
            Router.shared.pane = .settings
        })
        list.append(PaletteCommand(id: "app.tour", title: "Take the tour", subtitle: "A quick look at every screen",
                                   symbol: "sparkles.rectangle.stack.fill", group: "Life Dashboard", keywords: "help guide intro") {
            Router.shared.pane = .home
            Tour.shared.start()
        })

        for name in shortcuts.names {
            list.append(PaletteCommand(id: "shortcut.\(name)", title: name, subtitle: "Run this shortcut",
                                       symbol: "square.stack.3d.up.fill", group: "Shortcuts", keywords: "shortcut run") {
                ShortcutsService.shared.run(name)
            })
        }
        list.append(PaletteCommand(id: "notes.new", title: "New note", subtitle: "Write a note in Apple Notes",
                                   symbol: "square.and.pencil", group: "Actions", keywords: "notes write jot") {
            Router.shared.pane = .notes
        })
        list.append(PaletteCommand(id: "calendar.new", title: "New event", subtitle: "Add to Apple Calendar",
                                   symbol: "calendar.badge.plus", group: "Actions", keywords: "calendar event meeting appointment add schedule") {
            CalendarStore.shared.askForNewEvent()
        })
        list.append(PaletteCommand(id: "reminders.new", title: "New reminder", subtitle: "Add to Apple Reminders",
                                   symbol: "checklist.checked", group: "Actions", keywords: "reminders remind todo to-do add list") {
            RemindersStore.shared.askForQuickAdd()
        })
        list.append(PaletteCommand(id: "contacts.find", title: "Find a person", subtitle: "Search Apple Contacts",
                                   symbol: "person.crop.circle.fill", group: "Actions", keywords: "contacts people phone number email address birthday") {
            ContactsStore.shared.askForSearch()
        })
        list.append(contentsOf: personCommands())
        list.append(contentsOf: MessagesStore.shared.paletteCommands())
        list.append(contentsOf: HomeControl.shared.paletteCommands())
        list.append(contentsOf: OwnApps.shared.paletteCommands())
        list.append(PaletteCommand(id: "findmy.ring", title: "Ring my iPhone", subtitle: "A loud alert on your phone, to find it",
                                   symbol: "speaker.wave.3.fill", group: "Actions", keywords: "find my phone lost where locate") {
            FindMyStore.shared.ringPhone()
            Router.shared.pane = .findMy
        })
        list.append(PaletteCommand(id: "cleaner.lockKeys", title: "Lock keyboard to clean it", subtitle: "Every key stops working until you click Unlock",
                                   symbol: "keyboard", group: "Actions", keywords: "clean keyboard wipe lock keys cleanmykeyboard") {
            KeyboardLock.shared.lock()
        })
        list.append(PaletteCommand(id: "cleaner.open", title: "Free up space", subtitle: "Caches, logs and old build files",
                                   symbol: "sparkles", group: "Actions", keywords: "clean purge cache storage disk space") {
            Router.shared.pane = .cleaner
        })
        list.append(PaletteCommand(id: "browser.newTab", title: "New browser tab", subtitle: "Life Dashboard's own browser",
                                   symbol: "globe", group: "Actions", keywords: "web chrome safari internet tab") {
            BrowserStore.shared.newTab()
            Router.shared.pane = .browser
        })
        list.append(PaletteCommand(id: "deck.float", title: "Float the deck", subtitle: "Your buttons, always on top",
                                   symbol: "square.grid.3x3.fill", group: "Actions", keywords: "stream deck buttons float panel") {
            DeckStore.shared.toggleFloating()
        })
        // Your apps come from the full list of installed apps (LauncherSources.apps), with their icons.
        // Someone also on the Messages screen already has a "Message" row from there.
        for contact in AppShelf.shared.contacts where !MessagesStore.shared.coversInSearch(whatsApp: contact.phone) {
            list.append(PaletteCommand(id: "whatsapp.\(contact.id)", title: "Message \(contact.name)", subtitle: "Open a WhatsApp chat",
                                       symbol: "message.fill", group: "Apps", keywords: "whatsapp chat text") {
                AppShelf.shared.message(contact)
            })
        }
        let printer = BambuPrinter.shared
        if printer.isSetUp && printer.link == .online {
            let s = printer.status
            if s.state == .printing || s.state == .preparing {
                list.append(PaletteCommand(id: "printer.pause", title: "Pause the print", subtitle: "\(s.jobName ?? printer.name), \(s.percent)%",
                                           symbol: "pause.fill", group: "Printer", keywords: "3d printer bambu p2s") {
                    BambuPrinter.shared.pause()
                })
            }
            if s.state == .paused {
                list.append(PaletteCommand(id: "printer.resume", title: "Resume the print", subtitle: s.jobName ?? printer.name,
                                           symbol: "play.fill", group: "Printer", keywords: "3d printer bambu p2s carry on") {
                    BambuPrinter.shared.resume()
                })
            }
            if printer.plateNeedsClearing {
                list.append(PaletteCommand(id: "printer.plate", title: "The plate is clear", subtitle: "Lets the next print start",
                                           symbol: "checkmark.circle.fill", group: "Printer", keywords: "3d printer bambu p2s bed empty") {
                    BambuPrinter.shared.confirmPlateClear()
                })
            } else if let next = printer.nextJob, printer.whyNotReady == nil {
                list.append(PaletteCommand(id: "printer.next", title: "Print \(next.name)", subtitle: "Next in the printer queue",
                                           symbol: "cube.fill", group: "Printer", keywords: "3d printer bambu p2s start queue") {
                    BambuPrinter.shared.startNext()
                })
            }
            if let light = s.chamberLightOn {
                list.append(PaletteCommand(id: "printer.light", title: light ? "Printer light off" : "Printer light on", subtitle: printer.name,
                                           symbol: light ? "lightbulb.slash" : "lightbulb.fill", group: "Printer", keywords: "3d printer bambu lamp") {
                    BambuPrinter.shared.setLight(!light)
                })
            }
        }

        for task in store.data.tasks where !task.isDone {
            // ⌘K on a task: Mark Done, Due Today, Due Tomorrow, Star (Services/Launcher/LauncherLife.swift).
            list.append(PaletteCommand(id: "task.\(task.id)", title: task.title, subtitle: "Task",
                                       symbol: "checklist", group: "Tasks", actions: LauncherLife.taskActions(task)) {
                Router.shared.pane = .tasks
            })
        }
        for habit in store.data.habits {
            // ⌘K on a habit: Tick for Today (Services/Launcher/LauncherLife.swift).
            list.append(PaletteCommand(id: "habit.\(habit.id)", title: habit.name, subtitle: LauncherLife.habitSubtitle(habit),
                                       symbol: "repeat", group: "Habits", actions: LauncherLife.habitActions(habit)) {
                Router.shared.pane = .habits
            })
        }
        for goal in store.data.goals {
            list.append(PaletteCommand(id: "goal.\(goal.id)", title: goal.title, subtitle: "Goal",
                                       symbol: "flag.fill", group: "Goals") {
                Router.shared.pane = .goals
            })
        }
        return list
    }

    private func modeSummary(_ mode: WorkMode) -> String {
        var parts: [String] = []
        if !mode.launch.isEmpty { parts.append("opens " + mode.launch.prefix(2).joined(separator: ", ")) }
        if let volume = mode.volume { parts.append("volume \(volume)") }
        return parts.isEmpty ? "Run this mode" : parts.joined(separator: " · ")
    }
}

// MARK: - The sidebar's header

/// Your name, a greeting for the time of day, and whether Tap In has you home or away.
struct SidebarProfile: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Theme.ember, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(initials)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(greeting)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if tapIn.isOn {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(tapIn.state == .home ? Theme.good : Theme.ember)
                            .frame(width: 6, height: 6)
                        Text(tapIn.state == .home ? "Home" : "Away")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(Date(), format: .dateTime.weekday(.wide).day().month())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassBackground(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var name: String {
        let set = store.data.settings.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return set.isEmpty ? (NSFullUserName().split(separator: " ").first.map(String.init) ?? "") : set
    }

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return letters.isEmpty ? "LD" : String(letters).uppercased()
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 5 ? "Good night" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? part : "\(part), \(first)"
    }
}

/// Helpers for the box's "Ask Joey" choice.
enum PaletteView {
    static let askID = "joey.ask"
    static let actionsID = "actions"

    /// What was typed, as lower-case words.
    static func words(_ query: String) -> [String] {
        query.lowercased().split(separator: " ").map(String.init)
    }

    /// How well a result fits what was typed, or nil if it doesn't. Titles that start with it
    /// beat ones that only contain it; initials work too ("vsc" for Visual Studio Code); then
    /// what you pick often, and Favourites, move up.
    @MainActor
    static func score(_ command: PaletteCommand, query: String, words: [String]) -> Double? {
        let title = command.title.lowercased()
        let typed = query.lowercased().trimmingCharacters(in: .whitespaces)
        let base: Double
        if title == typed {
            base = 120
        } else if title.hasPrefix(typed) {
            base = 100
        } else if wordsStart(title, words) {
            base = 80
        } else if words.count == 1, typed.count >= 2, initials(title).hasPrefix(typed) {
            base = 70
        } else if title.contains(typed) {
            base = 60
        } else if command.matches(words) {
            base = 20
        } else {
            return nil
        }
        let groupBoost: Double
        switch command.group {
        case "Commands": groupBoost = 8
        case "Go to": groupBoost = 6
        case "Actions": groupBoost = 4
        case "Tasks", "Habits", "Goals": groupBoost = -4
        default: groupBoost = 0
        }
        let launcher = Launcher.shared
        return base + Double(command.boost) + groupBoost + launcher.boost(for: command.id)
            + (launcher.isFavourite(command.id) ? 15 : 0)
    }

    /// Every typed word starts one of the title's words.
    static func wordsStart(_ title: String, _ words: [String]) -> Bool {
        let parts = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.allSatisfy { word in parts.contains { $0.hasPrefix(word) } }
    }

    static func initials(_ title: String) -> String {
        title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .compactMap { $0.first.map(String.init) }
            .joined()
            .lowercased()
    }

    /// Questions and requests go to Joey first; short words are more likely a screen or command.
    static func looksLikeQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.hasSuffix("?") { return true }
        let words = trimmed.split(separator: " ").map(String.init)
        let starters: Set<String> = [
            "what", "what's", "whats", "when", "where", "who", "why", "how", "which", "is", "are", "am",
            "can", "could", "should", "would", "will", "do", "does", "did", "have", "has", "any",
            "tell", "remind", "summarise", "summarize", "write", "draft", "explain", "help", "please",
            "joey", "hey", "give", "plan", "suggest", "translate", "compare", "calculate"
        ]
        if let first = words.first, starters.contains(first) { return true }
        return words.count >= 5
    }

    /// Joey's answer with **bold**, *italics*, `code` and links shown properly.
    static func rich(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: text, options: options) {
            return Text(attributed)
        }
        return Text(text)
    }
}
