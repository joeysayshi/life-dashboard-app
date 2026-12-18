import SwiftUI
import Charts

/// The Jarvis desktop shell, folded in: live telemetry, one-tap modes, an app launcher
/// and the system commands, with a confirmation in front of anything drastic.
struct ControlView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var stats: SystemStats

    @State private var editingMode: WorkMode? = nil
    @State private var editingApps = false
    @State private var message = ""
    @State private var pendingDanger: Danger? = nil
    @State private var volume: Double = 50
    @State private var ipAddress = ""
    @State private var runningTick = 0
    private let refresher = Timer.publish(every: 4, on: .main, in: .common).autoconnect()

    enum Danger: String, Identifiable {
        case emptyTrash = "Empty the Trash?"
        case sleep = "Put the Mac to sleep?"
        case restart = "Restart the Mac?"
        case shutDown = "Shut the Mac down?"

        var id: String { rawValue }

        var detail: String {
            switch self {
            case .emptyTrash: return "Everything in the Trash is deleted for good."
            case .sleep: return "Anything running keeps its place and resumes when you wake it."
            case .restart: return "Apps will be asked to quit. Save your work first."
            case .shutDown: return "Apps will be asked to quit. Save your work first."
            }
        }

        var confirm: String {
            switch self {
            case .emptyTrash: return "Empty Trash"
            case .sleep: return "Sleep"
            case .restart: return "Restart"
            case .shutDown: return "Shut Down"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Control", subtitle: message.isEmpty ? "This Mac, at arm's length." : message)

                telemetry
                modes
                apps
                commands
                // Studio Display brightness by time of day (Services/BrightnessSchedule.swift).
                BrightnessSchedulePanel()
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onAppear {
            stats.attach()
            Task {
                if let level = await MacActions.volume() { volume = Double(level) }
                ipAddress = await MacActions.ipAddress()
            }
        }
        .onDisappear { stats.detach() }
        .onReceive(refresher) { _ in runningTick += 1 }
        .sheet(item: $editingMode) { mode in
            ModeEditor(mode: mode, isNew: !store.data.modes.contains { $0.id == mode.id })
        }
        .sheet(isPresented: $editingApps) {
            AppListEditor()
        }
        .confirmationDialog(pendingDanger?.rawValue ?? "", isPresented: dangerShown, presenting: pendingDanger) { danger in
            Button(danger.confirm, role: .destructive) {
                run(danger)
            }
            Button("Cancel", role: .cancel) {}
        } message: { danger in
            Text(danger.detail)
        }
    }

    private var dangerShown: Binding<Bool> {
        Binding(get: { pendingDanger != nil }, set: { if !$0 { pendingDanger = nil } })
    }

    private func run(_ danger: Danger) {
        Task {
            switch danger {
            case .emptyTrash: message = await MacActions.emptyTrash()
            case .sleep: message = await MacActions.power("sleep")
            case .restart: message = await MacActions.power("restart")
            case .shutDown: message = await MacActions.power("shut down")
            }
        }
    }

    private func act(_ work: @escaping () async -> String) {
        Task { message = await work() }
    }

    // MARK: Telemetry

    private var telemetry: some View {
        HStack(alignment: .top, spacing: Theme.gap) {
            StatGauge(title: "CPU", value: stats.cpu, detail: "Up \(stats.uptimeText)", color: Theme.seriesA)
            StatGauge(title: "Memory", value: stats.memory,
                  detail: "\(String(format: "%.1f", stats.memoryUsedGB)) of \(String(format: "%.0f", stats.memoryTotalGB)) GB",
                  color: LifeArea.mind.color)
            StatGauge(title: "Disk", value: stats.disk,
                  detail: "\(String(format: "%.0f", stats.diskFreeGB)) GB free", color: LifeArea.money.color)
            Panel("CPU, last two minutes") {
                Text("\(Int((stats.cpu * 100).rounded()))%")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } content: {
                Chart(Array(stats.cpuHistory.enumerated()), id: \.offset) { sample in
                    AreaMark(x: .value("Sample", sample.offset), y: .value("CPU", sample.element * 100))
                        .foregroundStyle(Theme.seriesA.opacity(0.10))
                    LineMark(x: .value("Sample", sample.offset), y: .value("CPU", sample.element * 100))
                        .foregroundStyle(Theme.seriesA)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .chartYScale(domain: 0.0...100.0)
                .chartXScale(domain: 0...59)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0.0, 50.0, 100.0])
                }
                .frame(height: 84)
                .accessibilityLabel("CPU use over the last two minutes")
            }
        }
    }

    // MARK: Modes

    private var modes: some View {
        Panel("Modes") {
            Button {
                editingMode = WorkMode(name: "", symbol: "sparkles", launch: [], close: [], volume: nil, music: "", startFocus: false)
            } label: {
                Label("New mode", systemImage: "plus")
            }
            .controlSize(.small)
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(store.data.modes) { mode in
                    HStack(alignment: .top, spacing: 12) {
                        SymbolBadge(symbol: mode.symbol, color: Theme.accent, size: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mode.name)
                                .font(.headline)
                            Text(describe(mode))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Start") {
                                act { await MacActions.run(mode) }
                            }
                            .controlSize(.small)
                            .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.track.opacity(0.5)))
                    .contextMenu {
                        Button("Edit…") { editingMode = mode }
                        Button("Delete", role: .destructive) {
                            store.data.modes.removeAll { $0.id == mode.id }
                        }
                    }
                }
            }
        }
    }

    private func describe(_ mode: WorkMode) -> String {
        var parts: [String] = []
        if !mode.launch.isEmpty { parts.append("Opens " + mode.launch.joined(separator: ", ")) }
        if !mode.close.isEmpty { parts.append("closes " + mode.close.joined(separator: ", ")) }
        if let volume = mode.volume { parts.append("volume \(volume)") }
        if mode.music == "play" { parts.append("plays Spotify") }
        if mode.music == "pause" { parts.append("pauses Spotify") }
        if mode.startFocus { parts.append("starts a focus block") }
        let text = parts.joined(separator: ", ")
        return text.isEmpty ? "Does nothing yet." : text.prefix(1).uppercased() + String(text.dropFirst()) + "."
    }

    // MARK: Apps

    private var apps: some View {
        Panel("Apps") {
            Button("Edit list") { editingApps = true }
                .controlSize(.small)
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8, alignment: .top)], alignment: .leading, spacing: 10) {
                ForEach(store.data.settings.quickApps, id: \.self) { name in
                    AppTile(name: name, tick: runningTick) { result in
                        message = result
                    }
                }
            }
        }
    }

    // MARK: Commands

    private var commands: some View {
        Panel("System") {
            if !ipAddress.isEmpty {
                Text("IP \(ipAddress)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                        .foregroundStyle(.secondary)
                    Slider(value: $volume, in: 0...100) { editing in
                        if !editing {
                            act { await MacActions.setVolume(Int(volume)) }
                        }
                    }
                    .frame(maxWidth: 320)
                    .accessibilityLabel("Mac volume")
                    Image(systemName: "speaker.wave.3.fill")
                        .foregroundStyle(.secondary)
                    Button("Mute") { act { await MacActions.setMuted(true) } }
                    Button("Unmute") { act { await MacActions.setMuted(false) } }
                }
                // The Studio Display's brightness (Services/DisplayBrightness.swift).
                BrightnessSlider(compact: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], alignment: .leading, spacing: 8) {
                    command("Lock screen", "lock.fill") { act { await MacActions.lockScreen() } }
                    command("Sleep display", "moon.fill") { act { await MacActions.sleepDisplay() } }
                    command("Light / dark", "circle.lefthalf.filled") { act { await MacActions.toggleDarkMode() } }
                    command("Screenshot", "camera.viewfinder") { act { await MacActions.saveScreenshot() } }
                    command("Downloads", "arrow.down.circle") { MacActions.openFolder("Downloads") }
                    command("Desktop", "menubar.dock.rectangle") { MacActions.openFolder("Desktop") }
                    command("Documents", "doc") { MacActions.openFolder("Documents") }
                    command("Copy IP address", "network") {
                        MacActions.copyToClipboard(ipAddress)
                        message = "Copied \(ipAddress)."
                    }
                    command("Empty Trash…", "trash") { pendingDanger = .emptyTrash }
                    command("Sleep…", "powersleep") { pendingDanger = .sleep }
                    command("Restart…", "restart") { pendingDanger = .restart }
                    command("Shut Down…", "power") { pendingDanger = .shutDown }
                }
            }
        }
    }

    private func command(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
    }
}

private struct StatGauge: View {
    var title: String
    var value: Double
    var detail: String
    var color: Color

    var body: some View {
        Surface(padding: 14) {
            VStack(spacing: 8) {
                ZStack {
                    ProgressRing(progress: value, color: color, lineWidth: 8)
                    Text("\(Int((value * 100).rounded()))%")
                        .font(.stat(19))
                }
                .frame(width: 92, height: 92)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(width: 170)
    }
}

private struct AppTile: View {
    var name: String
    /// Changes every few seconds so the running dot stays current.
    var tick: Int
    var report: (String) -> Void

    var body: some View {
        let running = MacActions.isRunning(name)
        Button {
            Task { report(await MacActions.openApp(name)) }
        } label: {
            VStack(spacing: 5) {
                Group {
                    if let icon = MacActions.icon(forApp: name) {
                        Image(nsImage: icon)
                            .resizable()
                    } else {
                        Image(systemName: "app.dashed")
                            .resizable()
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                }
                .frame(width: 44, height: 44)
                Text(name)
                    .font(.caption)
                    .lineLimit(1)
                Circle()
                    .fill(running ? Theme.good : Color.clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(running ? "\(name) is running. Click to bring it forward." : "Open \(name)")
        .contextMenu {
            Button("Open") { Task { report(await MacActions.openApp(name)) } }
            Button("Quit") { Task { report(await MacActions.quitApp(name)) } }
        }
    }
}

private struct AppListEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apps in the launcher")
                .font(.title3.weight(.semibold))
            Text("One app name per line, exactly as it appears in Applications.")
                .foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline))
            HStack {
                Button("Reset to defaults") {
                    text = AppSettings.defaultApps.joined(separator: "\n")
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save changes") {
                    let names = text.split(whereSeparator: { $0.isNewline })
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    var seen = Set<String>()
                    store.data.settings.quickApps = names.filter { seen.insert($0).inserted }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { text = store.data.settings.quickApps.joined(separator: "\n") }
    }
}

private struct ModeEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkMode
    @State private var launchText: String
    @State private var closeText: String
    @State private var setsVolume: Bool
    @State private var volume: Double
    var isNew: Bool

    init(mode: WorkMode, isNew: Bool) {
        _draft = State(initialValue: mode)
        _launchText = State(initialValue: mode.launch.joined(separator: ", "))
        _closeText = State(initialValue: mode.close.joined(separator: ", "))
        _setsVolume = State(initialValue: mode.volume != nil)
        _volume = State(initialValue: Double(mode.volume ?? 40))
        self.isNew = isNew
    }

    private func names(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "New mode" : "Mode") {
                    TextField("Name", text: $draft.name, prompt: Text("Deep work"))
                    TextField("Open these apps", text: $launchText, prompt: Text("Xcode, Spotify"))
                    TextField("Close these apps", text: $closeText, prompt: Text("Messages, Telegram"))
                }
                Section {
                    Toggle("Set the volume", isOn: $setsVolume)
                    if setsVolume {
                        Slider(value: $volume, in: 0...100) {
                            Text("Volume")
                        }
                    }
                    Picker("Spotify", selection: $draft.music) {
                        Text("Leave alone").tag("")
                        Text("Play").tag("play")
                        Text("Pause").tag("pause")
                    }
                    Toggle("Start a focus block", isOn: $draft.startFocus)
                }
                Section("Icon") {
                    SymbolPicker(selection: $draft.symbol, color: Theme.accent)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add mode" : "Save changes") {
                    var result = draft
                    result.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.launch = names(launchText)
                    result.close = names(closeText)
                    result.volume = setsVolume ? Int(volume) : nil
                    if let index = store.data.modes.firstIndex(where: { $0.id == result.id }) {
                        store.data.modes[index] = result
                    } else {
                        store.data.modes.append(result)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 500, height: 560)
    }
}
