import SwiftUI
import EventKit

/// About You: everything Joey has learned about you, how sure he is, where it came from,
/// and the switches for what he learns from. Confirm, fix or remove anything.
struct AboutMeView: View {
    @ObservedObject private var brain = AboutMe.shared
    @ObservedObject private var secrets = Secrets.shared
    @State private var newFact = ""
    @State private var newCategory: AboutCategory = .identity
    @State private var answer = ""
    @State private var fixing: FixRequest? = nil
    @State private var confirmForget = false
    @State private var search = ""

    struct FixRequest: Identifiable {
        var fact: AboutFact
        var editing: Bool
        var id: UUID { fact.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("About You", subtitle: subtitle) {
                    statusLabel
                    Button {
                        brain.learnNow()
                    } label: {
                        Label("Learn now", systemImage: "sparkles")
                    }
                    .disabled(!brain.isOn || brain.isLearning)
                }

                if !brain.isOn {
                    offCard
                } else {
                    if let question = brain.state.question {
                        questionCard(question)
                    }
                    statsRow
                    HStack(alignment: .top, spacing: Theme.gap) {
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            addRow
                            factsList
                        }
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            sourcesPanel
                            lessonsPanel
                            historyPanel
                        }
                        .frame(width: 340)
                    }
                }
                Text("Everything here is kept only on this Mac (about-me.json in Life Dashboard's folder). To learn, the new conversation and anything from the sources you switch on is sent to Claude, the same way Joey's own requests are.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $fixing) { request in
            FixFactSheet(request: request) { correction in
                brain.reject(request.fact, correction: correction)
                fixing = nil
            } cancel: {
                fixing = nil
            }
        }
        .confirmationDialog("Forget everything Joey has learned about you?", isPresented: $confirmForget) {
            Button("Forget everything", role: .destructive) { brain.forgetEverything() }
        } message: {
            Text("Every fact, correction and lesson, and the Mac use history, are deleted. Joey's own memory (things you asked \(JoeyWords.him) to remember) isn't touched.")
        }
    }

    private var subtitle: String {
        let count = brain.state.facts.count
        if !brain.isOn { return "Joey can learn who you are by \(JoeyWords.himself), and get better at it." }
        if count == 0 { return "Joey is getting to know you. Talk to \(JoeyWords.him), or switch on more to learn from." }
        let sure = brain.state.facts.filter { $0.confirmed }.count
        return "\(count) thing\(count == 1 ? "" : "s") Joey has learned about you, \(sure) confirmed."
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch brain.status {
        case .idle:
            if let last = brain.state.runs.last {
                Text("Learned \(last.date.formatted(.relative(presentation: .named)))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .learning(let what):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(what).font(.callout).foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Theme.warn)
                .lineLimit(2)
                .frame(maxWidth: 360, alignment: .trailing)
        }
    }

    // MARK: Off

    private var offCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "person.crop.circle.badge.questionmark.fill", color: Theme.ember, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Let Joey get to know you")
                        .font(.headline)
                    Text("Joey learns about you from your conversations (and, if you let \(JoeyWords.him), your calendar, Gmail and how you use your Mac), keeps what \(JoeyWords.hes) sure of, and gets better every time you correct him.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Switch on") { brain.isOn = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    // MARK: Question

    private func questionCard(_ question: String) -> some View {
        Surface(padding: 18) {
            HStack(alignment: .top, spacing: 14) {
                SymbolBadge(symbol: "questionmark.bubble.fill", color: Theme.seriesA, size: 38)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Joey would like to know")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(question)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        TextField("Your answer", text: $answer)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(sendAnswer)
                        Button("Answer", action: sendAnswer)
                            .buttonStyle(.borderedProminent)
                            .disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Skip") { brain.skipQuestion() }
                    }
                }
            }
        }
    }

    private func sendAnswer() {
        brain.answer(answer)
        answer = ""
    }

    // MARK: Numbers

    private var statsRow: some View {
        let facts = brain.state.facts
        let confirmed = facts.filter { $0.confirmed }.count
        let sure = facts.filter { !$0.confirmed && $0.confidence >= 0.55 }.count
        return HStack(spacing: Theme.gap) {
            StatTile(value: "\(facts.count)", label: "Things learned", detail: "\(confirmed) confirmed")
            StatTile(value: "\(sure)", label: "Good guesses", detail: "Joey uses these too")
            StatTile(value: "\(brain.state.lessons.count)", label: "Lessons it taught itself",
                     detail: "From \(brain.state.rejected.count) correction\(brain.state.rejected.count == 1 ? "" : "s")")
            StatTile(value: "\(brain.state.runs.count)", label: "Times it learned",
                     detail: brain.state.runs.last.map { $0.date.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet")
        }
    }

    // MARK: Facts

    private var addRow: some View {
        Surface(padding: 12) {
            HStack(spacing: 8) {
                Picker("", selection: $newCategory) {
                    ForEach(AboutCategory.allCases) { category in
                        Label(category.title, systemImage: category.symbol).tag(category)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
                TextField("Tell Joey something about you, e.g. \"I train at 6am on weekdays\"", text: $newFact)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addFact)
                Button("Add", action: addFact)
                    .disabled(newFact.trimmingCharacters(in: .whitespaces).isEmpty)
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
            }
        }
    }

    private func addFact() {
        brain.add(newFact, category: newCategory)
        newFact = ""
    }

    @ViewBuilder
    private var factsList: some View {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let facts = brain.state.facts.filter { query.isEmpty || $0.text.lowercased().contains(query) }
        if facts.isEmpty {
            Surface {
                EmptyHint(symbol: "sparkles",
                          title: query.isEmpty ? "Nothing learned yet" : "No matches",
                          message: query.isEmpty ? "Chat with Joey for a bit, or switch on Calendar, Gmail or Mac use on the right, then press Learn now." : "Try another word.")
            }
        } else {
            ForEach(AboutCategory.allCases) { category in
                let inCategory = facts.filter { $0.category == category }
                    .sorted { a, b in
                        if a.confirmed != b.confirmed { return a.confirmed }
                        return a.confidence > b.confidence
                    }
                if !inCategory.isEmpty {
                    Panel(category.title, trailing: {
                        Text("\(inCategory.count)").font(.callout).foregroundStyle(.secondary)
                    }) {
                        VStack(spacing: 0) {
                            ForEach(inCategory) { fact in
                                factRow(fact)
                                if fact.id != inCategory.last?.id { Divider() }
                            }
                        }
                    }
                }
            }
        }
    }

    private func factRow(_ fact: AboutFact) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(fact.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if fact.confirmed {
                        Label("Confirmed", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.good)
                    } else {
                        ProgressBar(progress: fact.confidence, color: confidenceColor(fact.confidence), height: 4)
                            .frame(width: 60)
                        Text(confidenceWord(fact.confidence))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(fact.sources.sorted { $0.rawValue < $1.rawValue }) { source in
                        Image(systemName: source.symbol)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Learned from \(source.title)")
                    }
                    if fact.evidence > 1 {
                        Text("seen \(fact.evidence)×")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer(minLength: 8)
            if !fact.confirmed {
                Button {
                    brain.confirm(fact)
                } label: {
                    Image(systemName: "checkmark")
                }
                .help("That's right")
            }
            Button {
                fixing = FixRequest(fact: fact, editing: true)
            } label: {
                Image(systemName: "pencil")
            }
            .help("Fix it")
            Button {
                fixing = FixRequest(fact: fact, editing: false)
            } label: {
                Image(systemName: "xmark")
            }
            .help("That's wrong: remove it, and Joey won't learn it again")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 8)
        .contextMenu {
            if !fact.confirmed { Button("That's right") { brain.confirm(fact) } }
            Button("Fix it…") { fixing = FixRequest(fact: fact, editing: true) }
            Button("That's wrong…") { fixing = FixRequest(fact: fact, editing: false) }
        }
    }

    private func confidenceWord(_ value: Double) -> String {
        switch value {
        case 0.8...: return "Very likely"
        case 0.55..<0.8: return "Fairly sure"
        default: return "A hunch"
        }
    }

    private func confidenceColor(_ value: Double) -> Color {
        value >= 0.8 ? Theme.good : (value >= 0.55 ? Theme.accent : Theme.ember)
    }

    // MARK: Sources and settings

    private var sourcesPanel: some View {
        Panel("Learns from") {
            VStack(alignment: .leading, spacing: 12) {
                sourceToggle(.chat, isOn: $brain.fromChat, note: "A minute and a half after Joey answers.")
                sourceToggle(.calendar, isOn: $brain.fromCalendar, note: calendarNote)
                sourceToggle(.gmail, isOn: $brain.fromGmail, note: gmailNote)
                sourceToggle(.usage, isOn: $brain.fromUsage, note: "Which app is in front, once a minute while you're using the Mac, and which screens you open here. App names and times only.")
                Divider()
                Toggle("Joey uses what's learned", isOn: $brain.tellJoey)
                    .toggleStyle(.switch)
                Picker("Learns with", selection: $brain.model) {
                    ForEach(ClaudeAPI.models) { model in
                        Text(model.name).tag(model.id)
                    }
                }
                Toggle("About You is on", isOn: $brain.isOn)
                    .toggleStyle(.switch)
            }
        }
    }

    private func sourceToggle(_ source: AboutSource, isOn: Binding<Bool>, note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: isOn) {
                Label(source.title, systemImage: source.symbol)
            }
            .toggleStyle(.switch)
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var calendarNote: String {
        if EKEventStoreAccess.granted {
            return "The last two weeks and the next week, about once a day."
        }
        return "Needs Calendar access: allow it on the Calendar or Today screen first."
    }

    private var gmailNote: String {
        if GmailService.shared.isConnected {
            return "Senders, subjects and previews of new mail (never whole emails), every six hours."
        }
        return "Connect Gmail on the Mail screen first."
    }

    private var lessonsPanel: some View {
        Panel("Lessons it taught itself") {
            if brain.state.lessons.isEmpty {
                Text("When you fix or remove a few things, Joey works out why \(JoeyWords.he) got them wrong and writes rules for next time. They'll show here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(brain.state.lessons) { lesson in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "lightbulb.fill")
                                .foregroundStyle(Theme.ember)
                                .font(.caption)
                                .padding(.top, 2)
                            Text(lesson.text)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button {
                                brain.removeLesson(lesson)
                            } label: {
                                Image(systemName: "xmark").font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Drop this lesson")
                        }
                    }
                }
            }
        }
    }

    private var historyPanel: some View {
        Panel("Recently") {
            VStack(alignment: .leading, spacing: 8) {
                if brain.state.runs.isEmpty {
                    Text("Nothing yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(brain.state.runs.suffix(6).reversed()) { run in
                    HStack(alignment: .top, spacing: 8) {
                        HStack(spacing: 3) {
                            ForEach(run.sources) { source in
                                Image(systemName: source.symbol).font(.caption)
                            }
                        }
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(runSummary(run)).font(.callout)
                            Text(run.date.formatted(.relative(presentation: .named)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                Button("Forget everything…", role: .destructive) { confirmForget = true }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.warn)
            }
        }
    }

    private func runSummary(_ run: AboutRun) -> String {
        var parts: [String] = []
        if run.added > 0 { parts.append("\(run.added) new") }
        if run.reinforced > 0 { parts.append("\(run.reinforced) backed up") }
        if run.revised > 0 { parts.append("\(run.revised) updated") }
        if run.weakened > 0 { parts.append("\(run.weakened) less sure") }
        return parts.isEmpty ? "Nothing new" : parts.joined(separator: ", ")
    }
}

/// Whether Calendar access has been given.
private enum EKEventStoreAccess {
    static var granted: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
}

/// Fix a fact (rewrite it) or remove it as wrong (optionally saying what's right).
private struct FixFactSheet: View {
    let request: AboutMeView.FixRequest
    let done: (String?) -> Void
    let cancel: () -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.editing ? "Fix this" : "That's wrong")
                .font(.title2.weight(.semibold))
            Text(request.fact.text)
                .foregroundStyle(.secondary)
                .strikethrough(!request.editing)
                .fixedSize(horizontal: false, vertical: true)
            TextField(request.editing ? "What it should say" : "What's right, if you like (optional)", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
            Text("Joey won't learn the old version again, and uses mistakes like this to learn better.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(request.editing ? "Save" : "Remove") {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    done(trimmed.isEmpty ? nil : trimmed)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(request.editing && (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                              || text.trimmingCharacters(in: .whitespacesAndNewlines) == request.fact.text))
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear { if request.editing { text = request.fact.text } }
    }
}
