import SwiftUI

// MARK: - Unread mail on the welcome screen

/// One person (or company) with unread mail in the inbox.
struct UnreadSender: Identifiable, Equatable {
    var id: String { address.lowercased() }
    var name: String
    var address: String
    /// How many of the unread messages looked at came from them.
    var count: Int
    /// When the newest one arrived.
    var latest: Date?
    /// The subject of the newest one.
    var subject: String
    /// True when Mail's AI sorting (if it's on) put one of them in Important.
    var important: Bool
}

/// What the welcome screen's "Unread mail" block shows: how many unread messages are in the
/// inbox and the three senders with the most of them. Uses the Gmail sign-in the Mail screen
/// already has (GmailService, read-only), reads only the sender, subject and date of the newest
/// unread messages, and keeps the result in memory. Nothing new goes online and nothing is saved.
@MainActor
final class WelcomeMail: ObservableObject {
    static let shared = WelcomeMail()

    private enum Key {
        static let subjects = "welcome.mailSubjects"
        static let skipPromotions = "welcome.mailSkipPromotions"
    }

    /// Show the newest subject under each sender. Turn off to show only names and counts.
    @Published var showSubjects: Bool {
        didSet { UserDefaults.standard.set(showSubjects, forKey: Key.subjects) }
    }
    /// Leave out senders whose mail Mail's AI sorting put in Promotions (only when sorting is on).
    @Published var skipPromotions: Bool {
        didSet {
            UserDefaults.standard.set(skipPromotions, forKey: Key.skipPromotions)
            senders = WelcomeMail.group(lastFound, skipPromotions: skipPromotions)
        }
    }

    @Published private(set) var unread: Int? = nil
    @Published private(set) var senders: [UnreadSender] = []
    @Published private(set) var loading = false
    @Published private(set) var problem: String? = nil
    @Published private(set) var checked: Date? = nil

    /// How many of the newest unread messages are looked at to find the top senders.
    static let lookAt = 40
    /// Don't ask Gmail again if it was asked this recently (the welcome can open often).
    private static let fresh: TimeInterval = 120

    private var lastFound: [MailMessage] = []

    private init() {
        let defaults = UserDefaults.standard
        showSubjects = defaults.object(forKey: Key.subjects) as? Bool ?? true
        skipPromotions = defaults.bool(forKey: Key.skipPromotions)
    }

    /// True when there's a Gmail sign-in that still works.
    var isReady: Bool {
        GmailService.shared.isConnected && !GmailService.shared.needsSignIn
    }

    /// Asks Gmail for the unread count and the newest unread messages, unless it did a moment ago.
    func refresh(force: Bool = false) async {
        let gmail = GmailService.shared
        guard isReady else {
            unread = nil
            senders = []
            lastFound = []
            return
        }
        if loading { return }
        if !force, let checked, Date().timeIntervalSince(checked) < WelcomeMail.fresh { return }
        loading = true
        defer { loading = false }
        do {
            let found = try await gmail.fetch(query: "is:unread in:inbox", limit: WelcomeMail.lookAt)
            // The inbox's own count covers every unread message, not just the ones looked at.
            await gmail.checkConnection()
            lastFound = found
            unread = gmail.unreadCount ?? found.count
            senders = WelcomeMail.group(found, skipPromotions: skipPromotions)
            problem = nil
            checked = Date()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Groups unread messages by sender: most messages first, then the most recent.
    static func group(_ messages: [MailMessage], skipPromotions: Bool) -> [UnreadSender] {
        let sorter = MailSorter.shared
        var byAddress: [String: UnreadSender] = [:]
        var order: [String] = []
        for message in messages.sorted(by: { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }) {
            let category = sorter.isOn ? sorter.category(message) : nil
            if skipPromotions, category == .promotions { continue }
            let key = message.fromAddress.lowercased()
            if var sender = byAddress[key] {
                sender.count += 1
                sender.important = sender.important || category == .important
                byAddress[key] = sender
            } else {
                order.append(key)
                byAddress[key] = UnreadSender(
                    name: cleanName(message.from, address: message.fromAddress),
                    address: message.fromAddress,
                    count: 1,
                    latest: message.date,
                    subject: message.subject,
                    important: category == .important
                )
            }
        }
        let all = order.compactMap { byAddress[$0] }
        return all.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return (a.latest ?? .distantPast) > (b.latest ?? .distantPast)
        }
    }

    /// "Jane Smith" stays as it is; a bare address becomes the part before the @.
    private static func cleanName(_ name: String, address: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == address {
            return address.split(separator: "@").first.map(String.init) ?? address
        }
        return trimmed
    }

    /// Gmail in the browser, showing this sender's unread mail.
    static func gmailURL(for sender: UnreadSender) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        let search = "from:\(sender.address) is:unread in:inbox"
            .addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: "https://mail.google.com/mail/u/0/#search/\(search)")
    }

    /// Gmail's unread inbox in the browser.
    static let gmailUnreadURL = URL(string: "https://mail.google.com/mail/u/0/#search/is%3Aunread+in%3Ainbox")
}

/// The "Unread mail" block on the welcome screen: the unread count and the top three senders,
/// each one click from their mail in Gmail, plus "Open Mail" for the Mail screen.
/// Shows nothing until Gmail is connected on the Mail screen. Switched on and off (and moved)
/// on the Tap In screen, "Customise the welcome screen".
struct WelcomeMailRow: View {
    @ObservedObject private var mail = WelcomeMail.shared
    @ObservedObject private var gmail = GmailService.shared
    /// Closes the welcome screen (used by the buttons that open something).
    let close: () -> Void

    var body: some View {
        if gmail.isConnected {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("Unread mail")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    if let unread = mail.unread {
                        Text(unread == 0 ? "Inbox zero" : "\(unread) unread")
                            .font(.callout.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(unread == 0 ? Theme.good : Color.secondary)
                            .contentTransition(.numericText())
                    }
                    if mail.loading {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer(minLength: 0)
                    if let url = WelcomeMail.gmailUnreadURL, (mail.unread ?? 0) > 0 {
                        Button {
                            NSWorkspace.shared.open(url)
                            close()
                        } label: {
                            Label("Gmail", systemImage: "safari")
                                .font(.callout)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Open your unread mail in Gmail in the browser")
                    }
                    Button {
                        Router.shared.pane = .mail
                        close()
                        TapIn.openMainWindow()
                    } label: {
                        Label("Open Mail", systemImage: Pane.mail.symbol)
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Read and search your inbox on the Mail screen")
                }

                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task { await mail.refresh() }
            .animation(.easeOut(duration: 0.2), value: mail.senders)
        }
    }

    @ViewBuilder
    private var content: some View {
        if gmail.needsSignIn {
            note("envelope.badge.shield.half.filled",
                 "Your Google sign-in has expired. Sign in again on the Mail screen.")
        } else if let problem = mail.problem, mail.senders.isEmpty {
            note("exclamationmark.triangle", "Couldn't check Gmail: \(problem)")
        } else if mail.unread == 0 {
            note("checkmark.circle", "Nothing unread. Nice.")
        } else if !mail.senders.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(mail.senders.prefix(3)) { sender in
                    WelcomeSenderChip(sender: sender, showSubject: mail.showSubjects) {
                        if let url = WelcomeMail.gmailURL(for: sender) { NSWorkspace.shared.open(url) }
                        close()
                    }
                }
            }
            if mail.senders.count > 3 {
                Text("And \(mail.senders.count - 3) more \(mail.senders.count - 3 == 1 ? "sender" : "senders") on the Mail screen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if mail.loading {
            note("envelope", "Checking Gmail…")
        }
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One sender as a chip: their initial, name, how many unread and the newest subject.
/// The whole chip is the button; it opens their unread mail in Gmail.
private struct WelcomeSenderChip: View {
    let sender: UnreadSender
    let showSubject: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.accent.opacity(0.16))
                    Text(String(sender.name.prefix(1)).uppercased())
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(sender.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if sender.important {
                            Image(systemName: MailSorter.Category.important.symbol)
                                .font(.caption)
                                .foregroundStyle(MailSorter.Category.important.color)
                                .help("Sorted as Important")
                        }
                    }
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(sender.count)")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.1 : 0.04))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help("Open \(sender.name)'s unread mail in Gmail")
        .accessibilityLabel("\(sender.name), \(sender.count) unread. Open in Gmail")
    }

    private var detail: String {
        let when = sender.latest.map { $0.formatted(.relative(presentation: .named)) } ?? ""
        if showSubject {
            return when.isEmpty ? sender.subject : "\(sender.subject) · \(when)"
        }
        return when.isEmpty ? sender.address : "\(sender.address) · \(when)"
    }
}

/// The unread mail switches, under "First tap of the day" on the Tap In screen's
/// "Customise the welcome screen" panel.
struct WelcomeMailSettings: View {
    @ObservedObject private var mail = WelcomeMail.shared
    @ObservedObject private var sorter = MailSorter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Unread mail")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle(isOn: $mail.showSubjects) {
                Label("Show the newest subject from each sender", systemImage: "text.alignleft")
            }
            Toggle(isOn: $mail.skipPromotions) {
                Label("Leave out promotions", systemImage: MailSorter.Category.promotions.symbol)
            }
            .disabled(!sorter.isOn)
            .help(sorter.isOn ? "Senders whose mail was sorted as Promotions don't count"
                              : "Needs \"Sort with AI\" on the Mail screen")
        }
    }
}
