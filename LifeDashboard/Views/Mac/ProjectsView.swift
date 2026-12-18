import SwiftUI

/// Everything you've built, in one list: found on disk, newest first, with older numbered
/// copies tucked away, plus the status of the servers some of them need.
struct ProjectsView: View {
    @EnvironmentObject var store: AppStore

    @State private var projects: [FoundProject] = []
    @State private var isScanning = false
    @State private var joeyServerUp: Bool? = nil
    @State private var localAIUp: Bool? = nil
    @State private var filter = ""
    /// Git status for each project folder that is a repository, by path.
    @State private var git: [String: GitStatus] = [:]
    /// Show each project's git status on its card. Mac-only setting.
    @AppStorage("projects.git") private var showGit = true
    /// Bumped after "Open in", so the Open button picks up the app just used.
    @State private var openedCount = 0
    private let pulse = Timer.publish(every: 20, on: .main, in: .common).autoconnect()
    private let gitPulse = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var root: URL {
        let saved = store.data.settings.projectsFolder
        return saved.isEmpty ? ProjectScanner.defaultFolder : URL(fileURLWithPath: saved)
    }

    private func isPinned(_ project: FoundProject) -> Bool {
        store.data.projects.contains { $0.path == project.path && $0.pinned }
    }

    private func note(for project: FoundProject) -> String {
        store.data.projects.first { $0.path == project.path }?.note ?? ""
    }

    private func update(_ project: FoundProject, _ change: (inout ProjectLink) -> Void) {
        if let index = store.data.projects.firstIndex(where: { $0.path == project.path }) {
            change(&store.data.projects[index])
        } else {
            var link = ProjectLink(name: project.name, path: project.path, kind: project.kind, note: "", pinned: false)
            change(&link)
            store.data.projects.append(link)
        }
    }

    private var shown: [FoundProject] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = needle.isEmpty ? projects : projects.filter { $0.name.lowercased().contains(needle) }
        return matching.sorted { a, b in
            let pinnedA = isPinned(a)
            let pinnedB = isPinned(b)
            if pinnedA != pinnedB { return pinnedA }
            return a.modified > b.modified
        }
    }

    /// "12 found in Downloads. 3 have changes not committed yet."
    private var subtitle: String {
        var text = "\(projects.count) found in \(root.lastPathComponent)."
        if showGit {
            let dirty = projects.filter { git[$0.path].map { !$0.isClean } ?? false }.count
            if dirty > 0 { text += " \(dirty) \(dirty == 1 ? "has" : "have") changes not committed yet." }
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Projects", subtitle: subtitle) {
                    HStack(spacing: 10) {
                        Toggle("Git status", isOn: $showGit)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("Show each project's branch, changes and last commit")
                        TextField("Filter", text: $filter)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                        Button("Choose folder…", action: chooseFolder)
                        Button {
                            scan()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Scan again")
                        .disabled(isScanning)
                    }
                }

                Panel("Servers") {
                    VStack(alignment: .leading, spacing: 10) {
                        serverRow("joey-server", detail: store.data.settings.joeyServerURL, up: joeyServerUp) {
                            let folder = store.data.settings.joeyFolder.isEmpty ? JoeyBridge.defaultFolder : URL(fileURLWithPath: store.data.settings.joeyFolder)
                            NSWorkspace.shared.open(folder.appendingPathComponent("Start.command"))
                        }
                        serverRow("LocalAI", detail: "http://127.0.0.1:8080", up: localAIUp) {
                            Task { await MacActions.openApp("LocalAI") }
                        }
                        Text("Joey in this app doesn't need joey-server. It's only used if you pick its voice.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if projects.isEmpty {
                    Surface {
                        if isScanning {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 80)
                        } else {
                            EmptyHint(symbol: "folder.badge.questionmark", title: "No projects found here",
                                      message: "Choose the folder your projects live in. macOS may ask whether Life Dashboard can read it.")
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: Theme.gap, alignment: .top)],
                          alignment: .leading, spacing: Theme.gap) {
                    ForEach(shown) { project in
                        card(project)
                    }
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .task {
            scan()
            await checkServers()
        }
        .onReceive(pulse) { _ in
            Task { await checkServers() }
        }
        .onReceive(gitPulse) { _ in
            refreshGit()
        }
        .onChange(of: showGit) { _, on in
            if on { refreshGit() }
        }
    }

    private func card(_ project: FoundProject) -> some View {
        let pinned = isPinned(project)
        return Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    SymbolBadge(symbol: project.symbol, color: Theme.accent, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text("\(project.kindTitle), changed \(Day.relativePhrase(project.modified))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button {
                        update(project) { $0.pinned.toggle() }
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin")
                            .foregroundStyle(pinned ? Theme.ember : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(pinned ? "Unpin" : "Pin to the top")
                }
                if showGit, let status = git[project.path] {
                    gitLines(status)
                }
                if !project.olderCopies.isEmpty {
                    Text("\(project.olderCopies.count) older \(project.olderCopies.count == 1 ? "copy" : "copies") alongside")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextField("Note", text: Binding(
                    get: { note(for: project) },
                    set: { value in update(project) { $0.note = value } }
                ), prompt: Text("Add a note"))
                .textFieldStyle(.plain)
                .font(.callout)
                HStack(spacing: 8) {
                    openButtons(project)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)])
                    }
                }
                .controlSize(.small)
            }
        }
    }

    /// The branch with a coloured dot (green when nothing is waiting to be committed), what's
    /// waiting, and the last commit.
    private func gitLines(_ status: GitStatus) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(status.isClean ? Theme.good : Theme.ember)
                    .frame(width: 7, height: 7)
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(.secondary)
                Text(status.branch)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(status.summary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !status.lastMessage.isEmpty {
                Text(lastCommitLine(status))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(status.lastMessage)
            }
        }
        .font(.caption)
        .help("Read from git on this Mac. Nothing is fetched or changed.")
    }

    private func lastCommitLine(_ status: GitStatus) -> String {
        guard let date = status.lastDate else { return "Last commit: \(status.lastMessage)" }
        let when = date.formatted(.relative(presentation: .named))
        return "Last commit \(when): \(status.lastMessage)"
    }

    /// "Open" (in the app this project was last opened in, or the usual way), and "Open in"
    /// with every editor on this Mac: Xcode, VS Code, GitHub Desktop, Codex and Terminal.
    @ViewBuilder
    private func openButtons(_ project: FoundProject) -> some View {
        let _ = openedCount
        let editors = ProjectEditor.available(for: project)
        if let last = ProjectEditor.remembered(for: project.path) {
            Button("Open in \(last.name == "Visual Studio Code" ? "VS Code" : last.name)") { open(project, in: last) }
        } else {
            Button("Open") { ProjectScanner.open(project) }
        }
        if !editors.isEmpty {
            Menu("Open in") {
                ForEach(editors) { editor in
                    Button {
                        open(project, in: editor)
                    } label: {
                        if let icon = editor.icon {
                            Label { Text(editor.name) } icon: { Image(nsImage: icon) }
                        } else {
                            Text(editor.name)
                        }
                    }
                }
            }
            .fixedSize()
            .help("Open this project in another app")
        }
    }

    private func open(_ project: FoundProject, in editor: ProjectEditor) {
        editor.open(project)
        openedCount += 1
    }

    private func refreshGit() {
        guard showGit else { return }
        let paths = projects.map(\.path)
        guard !paths.isEmpty else { return }
        Task {
            git = await GitReader.statuses(of: paths)
        }
    }

    private func serverRow(_ name: String, detail: String, up: Bool?, start: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(up == true ? Theme.good : (up == nil ? Color.secondary.opacity(0.4) : Theme.warn))
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(up == true ? "Running at \(detail)" : (up == nil ? "Checking" : "Not running"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if up == false {
                Button("Start", action: start)
                    .controlSize(.small)
            }
        }
    }

    private func scan() {
        guard !isScanning else { return }
        isScanning = true
        let folder = root
        Task {
            let found = await ProjectScanner.scan(folder)
            projects = found
            isScanning = false
            refreshGit()
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = root
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.data.settings.projectsFolder = url.path
        projects = []
        scan()
    }

    private func checkServers() async {
        joeyServerUp = await JoeyServer.isUp()
        localAIUp = await ProjectsView.ping("http://127.0.0.1:8080/readyz")
    }

    private static func ping(_ address: String) async -> Bool {
        guard let url = URL(string: address) else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return ((response as? HTTPURLResponse)?.statusCode ?? 500) < 500
    }
}
