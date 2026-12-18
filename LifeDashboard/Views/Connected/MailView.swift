import SwiftUI

struct MailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var mail: GmailService
    @EnvironmentObject var joey: Assistant
    @EnvironmentObject var router: Router
    @EnvironmentObject var signIn: GoogleSignIn

    enum Box: String, CaseIterable, Identifiable {
        case inbox = "Inbox"
        case unread = "Unread"
        case starred = "Starred"
        case all = "All mail"

        var id: String { rawValue }

        var query: String {
            switch self {
            case .inbox: return "in:inbox"
            case .unread: return "is:unread in:inbox"
            case .starred: return "is:starred"
            case .all: return ""
            }
        }
    }

    @State private var box: Box = .inbox
    @State private var search = ""
    @State private var selection: String? = nil
    @State private var importReport: [String] = []
    @ObservedObject private var sorter = MailSorter.shared
    @State private var sortTab: MailSorter.Category? = nil

    /// The messages for the chosen category (all of them when sorting is off or All is picked).
    private var shown: [MailMessage] {
        guard sorter.isOn, let sortTab else { return mail.messages }
        return mail.messages.filter { sorter.category($0) == sortTab }
    }
    private let refresher = Timer.publish(every: 300, on: .main, in: .common).autoconnect()

    private var query: String {
        let typed = search.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty { return box.query }
        return box.query.isEmpty ? typed : "\(box.query) \(typed)"
    }

    private var selected: MailMessage? {
        mail.messages.first { $0.id == selection }
    }

    private var subtitle: String {
        guard mail.isConnected else { return "Your Gmail inbox, read here." }
        if let unread = mail.unreadCount {
            return unread == 0 ? "Inbox zero." : "\(unread) unread in the inbox."
        }
        return "Gmail"
    }

    var body: some View {
        // The reader takes whatever room it's given. Without this the window's minimum size
        // would depend on how the text wraps, which AppKit can't settle and the window goes blank.
        GeometryReader { _ in
            content
        }
        .pageBackground()
        .task { reload() }
        .onChange(of: box) { _, _ in reload() }
        .onReceive(refresher) { _ in reload() }
        .onChange(of: mail.messages) { _, messages in sorter.sort(messages) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader("Mail", subtitle: subtitle) {
                if mail.isConnected {
                    HStack(spacing: 10) {
                        Picker("Mailbox", selection: $box) {
                            ForEach(Box.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 300)
                        TextField("Search mail", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .onSubmit(reload)
                        Button(action: reload) {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Check for new mail")
                        .disabled(mail.status == .loading)
                    }
                }
            }

            if !mail.isConnected {
                Surface {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Connect Gmail")
                            .font(.headline)
                        if signIn.hasClient {
                            Text("Sign in with Google in your browser and your inbox appears here. It is read-only: you can read and search here, and reply in Gmail.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            GoogleSignInButton(prominent: true)
                        } else {
                            Text("Mail signs in through the Google client joey-server already has. Import it once, then sign in. It is read-only: you can read and search here, and reply in Gmail.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Import from joey-server…") {
                                importReport = JoeyImporter.chooseAndImport()
                                reload()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        signInProblem
                        ForEach(importReport, id: \.self) { line in
                            Text(line)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            } else {
                if mail.needsSignIn {
                    renewBanner
                } else if case .failed(let reason) = mail.status {
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: Theme.gap) {
                    VStack(alignment: .leading, spacing: 10) {
                        MailSortBar(messages: mail.messages, tab: $sortTab)
                        list
                    }
                    .frame(width: 400)
                    reader
                }
            }
        }
        .padding(Theme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Shown when Google has stopped accepting the saved sign-in.
    private var renewBanner: some View {
        Surface(padding: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.ember)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your Google sign-in has expired")
                        .font(.headline)
                    Text("Sign in again and your inbox comes straight back. Google ends sign-ins after 7 days while a Google Cloud project is in Testing.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    signInProblem
                }
                Spacer(minLength: 12)
                GoogleSignInButton(title: "Sign in again", prominent: true)
            }
        }
    }

    @ViewBuilder
    private var signInProblem: some View {
        if case .failed(let why) = signIn.phase {
            Text(why)
                .font(.callout)
                .foregroundStyle(Theme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reload() {
        guard mail.isConnected else { return }
        Task { await mail.refresh(query: query) }
    }

    private var list: some View {
        Surface(padding: 6) {
            if shown.isEmpty {
                Group {
                    if mail.status == .loading {
                        ProgressView()
                    } else {
                        Text("Nothing here.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown) { message in
                            MailRow(message: message, isSelected: message.id == selection)
                                .overlay(alignment: .bottomTrailing) {
                                    if sorter.isOn, let category = sorter.category(message) {
                                        Image(systemName: category.symbol)
                                            .font(.caption2)
                                            .foregroundStyle(category.color)
                                            .padding(6)
                                            .help(category.title)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { selection = message.id }
                                .contextMenu {
                                    if sorter.isOn {
                                        ForEach(MailSorter.Category.allCases) { category in
                                            Button("Move to \(category.title)") { sorter.set(message, to: category) }
                                        }
                                    }
                                }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var reader: some View {
        if let message = selected {
            MailReader(message: message)
                .id(message.id)
        } else {
            Surface {
                EmptyHint(symbol: "envelope.open", title: "No message selected",
                          message: "Pick a message on the left to read it here.")
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
        }
    }
}

private struct MailRow: View {
    var message: MailMessage
    var isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(message.isUnread ? Theme.accent : Color.clear)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.from)
                        .font(.body.weight(message.isUnread ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let date = message.date {
                        Text(Day.isSameDay(date, Date()) ? date.formatted(date: .omitted, time: .shortened) : Day.relativeLabel(date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(message.subject)
                    .font(.callout.weight(message.isUnread ? .medium : .regular))
                    .lineLimit(1)
                Text(message.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Theme.accent.opacity(0.16) : Color.clear)
        )
    }
}

private struct MailReader: View {
    @EnvironmentObject var mail: GmailService
    @EnvironmentObject var joey: Assistant
    @EnvironmentObject var router: Router
    var message: MailMessage

    @State private var bodyText: String? = nil
    @State private var problem: String? = nil

    var body: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Text(message.subject)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(message.from)
                        Text(message.fromAddress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    if let date = message.date {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Button("Ask Joey to summarise") {
                        router.pane = .joey
                        joey.send("Summarise the email with id \(message.id) (subject: \(message.subject)) and tell me whether it needs a reply from me.")
                    }
                    if let url = message.webURL {
                        Button("Open in Gmail") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Divider()
                if let bodyText {
                    ScrollView {
                        Text(bodyText)
                            .textSelection(.enabled)
                            .frame(maxWidth: 720, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if let problem {
                    Text(problem)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
        }
        .task {
            do {
                bodyText = try await mail.body(of: message.id)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
