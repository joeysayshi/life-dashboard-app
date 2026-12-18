import SwiftUI
import UniformTypeIdentifiers

/// How steps and sleep get from the iPhone's Health app to this Mac.
struct HealthSetupSheet: View {
    @EnvironmentObject var health: HealthBridge
    @Environment(\.dismiss) private var dismiss

    @State private var copied = false

    private let filePath = "LifeDashboard/health.csv"

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Apple Health")
                            .font(.display(26))
                        Text("Health data lives on your iPhone, and Apple doesn't let Mac apps read it directly. So your iPhone sends steps and sleep here through iCloud Drive. Steps appear in Metrics; sleep fills in your daily check-in.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    phone
                    daily
                    history
                }
                .padding(24)
            }
            Divider()
            HStack {
                if !health.lastSummary.isEmpty {
                    Text(health.lastSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 640, height: 720)
    }

    // MARK: The iPhone app

    private var phone: some View {
        Panel("With the iPhone app") {
            VStack(alignment: .leading, spacing: 10) {
                Text("The Life Dashboard iPhone app reads steps and sleep straight from Health and sends them here every time you open it. Pair it from the iPhone card on Home, then in the iPhone app go to More and switch on Apple Health.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: health.arrivesFromPhone ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(health.arrivesFromPhone ? Theme.good : Color.secondary)
                    Text(health.arrivesFromPhone ? "Receiving from your iPhone." : "Nothing has arrived from an iPhone yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Every day

    private var daily: some View {
        Panel("Without the iPhone app: a Shortcut") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Build this once in the Shortcuts app on your iPhone. It takes a few minutes.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                step(1, "Make a new shortcut and name it Life Dashboard Health.")
                step(2, "Add Find Health Samples. Set Type to Steps and Start Date to is today. Then add Calculate Statistics and choose Sum.")
                VStack(alignment: .leading, spacing: 6) {
                    step(3, "Add Text and write one line: the date, the word steps, and the sum, separated by commas. Use Current Date with the custom format yyyy-MM-dd. It should come out like this:")
                    example("2026-10-09,steps,8423")
                }
                VStack(alignment: .leading, spacing: 6) {
                    step(4, "Add Append to Text File. Choose the Shortcuts folder and use this file path:")
                    HStack(spacing: 8) {
                        example(filePath)
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(filePath, forType: .string)
                            copied = true
                        }
                        .controlSize(.small)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    step(5, "Do the same again for sleep. Set Type to Sleep and Start Date to is in the last 1 day, add Get Details of Health Samples set to Duration, then Calculate Statistics with Sum. The line should come out like this:")
                    example("2026-10-09,sleep,7:32:00")
                    Text("Hours, minutes or seconds all work. If the total looks doubled, add a filter so only Asleep samples are counted.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 30)
                        .fixedSize(horizontal: false, vertical: true)
                }
                step(6, "In the Automation tab, run the shortcut every morning and again late in the evening, with Run Immediately on. The latest line for a day replaces earlier ones.")

                Divider()

                HStack(spacing: 10) {
                    if health.isConnected {
                        Image(systemName: health.watchedFile == nil ? "clock" : "checkmark.circle.fill")
                            .foregroundStyle(health.watchedFile == nil ? Color.secondary : Theme.good)
                        Text(watchStatus)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Sync now") { health.syncNow() }
                        Button("Choose file…") { chooseFile() }
                        Button("Disconnect") { health.disconnect() }
                    } else {
                        Text("When the shortcut has run once, start watching and the numbers arrive on their own.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Choose file…") { chooseFile() }
                        Button("Start watching") { health.connect() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.small)
            }
        }
    }

    private var watchStatus: String {
        guard let file = health.watchedFile else {
            return "Watching for health.csv in iCloud Drive. It appears after the shortcut runs once."
        }
        if let last = health.lastSync {
            return "Reading \(file.lastPathComponent). Last read \(last.formatted(date: .omitted, time: .shortened))."
        }
        return "Reading \(file.lastPathComponent)."
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose the file your shortcut writes"
        panel.prompt = "Use This File"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            health.connect(file: url)
        }
    }

    // MARK: History

    private var history: some View {
        Panel("Your history, in one go") {
            VStack(alignment: .leading, spacing: 12) {
                step(1, "In the Health app on your iPhone, tap your picture, then Export All Health Data.")
                step(2, "AirDrop the export to this Mac. It arrives in Downloads as export.zip.")
                step(3, "Import it here. Only steps and sleep from the last two years are read, and the file is left untouched.")
                HStack(spacing: 10) {
                    if health.isImporting {
                        ProgressView()
                            .controlSize(.small)
                        Text(health.importProgress.isEmpty ? "Working" : health.importProgress)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Import a Health export…") { chooseExport() }
                        .disabled(health.isImporting)
                }
                .controlSize(.small)
            }
        }
    }

    private func chooseExport() {
        let panel = NSOpenPanel()
        panel.title = "Choose export.zip from the Health app"
        panel.prompt = "Import"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip, .xml]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let url = panel.url {
            health.importExport(from: url)
        }
    }

    // MARK: Pieces

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.stat(12))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.track))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func example(_ text: String) -> some View {
        Text(text)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.track)
            )
            .padding(.leading, 30)
    }
}
