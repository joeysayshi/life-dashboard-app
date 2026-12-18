import SwiftUI
import SQLite3
import AppKit

// MARK: - Reading and sending

/// WhatsApp, inside Life Dashboard. WhatsApp has no API for other apps, so:
/// - chats are read from WhatsApp's own database on this Mac (a copy, read-only), only after
///   you switch it on, and nothing leaves the Mac;
/// - sending opens the chat in WhatsApp with your message filled in and presses Send for you
///   (it needs the Accessibility permission Life Dashboard already uses), then comes back.
@MainActor
final class WhatsAppStore: ObservableObject {
    static let shared = WhatsAppStore()

    struct Chat: Identifiable, Hashable {
        let id: Int64
        let jid: String
        let name: String
        let lastText: String
        let lastDate: Date?
        let unread: Int
        let isGroup: Bool
        /// Digits only, for individual chats.
        var phone: String? {
            guard !isGroup, let user = jid.split(separator: "@").first else { return nil }
            let digits = user.filter(\.isNumber)
            return digits.count >= 8 ? String(digits) : nil
        }
    }

    struct Message: Identifiable, Hashable {
        let id: Int64
        let fromMe: Bool
        let text: String
        let date: Date?
        let sender: String?
        let isMedia: Bool
    }

    enum SendState: Equatable {
        case idle, sending, sent, unsure(String), failed(String)
    }

    @Published var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: "whatsapp.readChats"); if isOn { refresh() } } }
    /// Joey may read chats and send messages (asking first each time). Off by default.
    @Published var joeyMayUse: Bool { didSet { UserDefaults.standard.set(joeyMayUse, forKey: "whatsapp.joey") } }
    @Published private(set) var chats: [Chat] = []
    @Published private(set) var messages: [Message] = []
    @Published private(set) var openChatID: Int64?
    @Published private(set) var problem: String?
    @Published private(set) var sendState: SendState = .idle

    private var copiedAt: Date?
    private var timer: Timer?

    static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite")
    }

    private var copyFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LifeDashboard-WhatsApp", isDirectory: true)
    }

    private init() {
        isOn = UserDefaults.standard.bool(forKey: "whatsapp.readChats")
        joeyMayUse = UserDefaults.standard.bool(forKey: "whatsapp.joey")
    }

    var totalUnread: Int { chats.reduce(0) { $0 + $1.unread } }

    /// Reads again every 15 seconds while the WhatsApp screen is showing.
    func startWatching() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated { WhatsAppStore.shared.refresh() }
        }
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard isOn else { return }
        do {
            let db = try openCopy()
            defer { sqlite3_close(db) }
            chats = try readChats(db)
            if let id = openChatID { messages = try readMessages(db, chat: id) }
            problem = nil
        } catch let error as ReadError {
            problem = error.message
        } catch {
            problem = error.localizedDescription
        }
    }

    func open(_ chat: Chat) {
        openChatID = chat.id
        messages = []
        sendState = .idle
        refresh()
    }

    var openChat: Chat? { chats.first { $0.id == openChatID } }

    // MARK: Sending

    /// Sends a message to a chat (or any number). Returns how it went.
    @discardableResult
    func send(_ text: String, toPhone phone: String, chatID: Int64? = nil) async -> SendState {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .idle }
        guard MacControl.canControl else {
            sendState = .failed("Life Dashboard needs Accessibility (System Settings, Privacy & Security, Accessibility) to press Send in WhatsApp.")
            return sendState
        }
        let digits = AppShelf.digits(phone)
        var parts = URLComponents()
        parts.scheme = "whatsapp"
        parts.host = "send"
        parts.queryItems = [URLQueryItem(name: "phone", value: digits), URLQueryItem(name: "text", value: body)]
        guard let url = parts.url else { return .failed("That number doesn't work.") }
        sendState = .sending
        NSWorkspace.shared.open(url)

        // Wait for WhatsApp to come forward with the chat open.
        var whatsapp: NSRunningApplication?
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(150))
            if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == "net.whatsapp.WhatsApp" {
                whatsapp = front
                break
            }
        }
        guard let whatsapp else {
            sendState = .failed("WhatsApp didn't open. Is it installed and signed in?")
            return sendState
        }
        // Give it a moment to put the text in the box, then press Return.
        try? await Task.sleep(for: .milliseconds(1300))
        Self.pressReturn(in: whatsapp)
        try? await Task.sleep(for: .milliseconds(500))
        NSApp.activate(ignoringOtherApps: true)

        // Check WhatsApp recorded it.
        if isOn {
            for _ in 0..<6 {
                try? await Task.sleep(for: .seconds(1))
                refresh()
                if let last = messages.first, last.fromMe, last.text == body,
                   chatID == nil || chatID == openChatID {
                    sendState = .sent
                    return sendState
                }
                if chatID == nil, let chat = chats.first(where: { $0.phone == digits }), chat.lastText == body {
                    sendState = .sent
                    return sendState
                }
            }
            sendState = .unsure("Handed to WhatsApp. If it didn't go, it's waiting in the chat there.")
        } else {
            sendState = .unsure("Handed to WhatsApp and Send was pressed.")
        }
        return sendState
    }

    private static func pressReturn(in app: NSRunningApplication) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false)
        down?.postToPid(app.processIdentifier)
        up?.postToPid(app.processIdentifier)
    }

    /// For Joey: a chat or saved favourite whose name matches, or a phone number as typed.
    func findRecipient(_ query: String) -> (name: String, phone: String)? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        if let saved = AppShelf.shared.contacts.first(where: { $0.name.lowercased() == q })
            ?? AppShelf.shared.contacts.first(where: { $0.name.lowercased().contains(q) }) {
            return (saved.name, saved.phone)
        }
        if let chat = chats.first(where: { $0.name.lowercased() == q && $0.phone != nil })
            ?? chats.first(where: { $0.name.lowercased().contains(q) && $0.phone != nil }), let phone = chat.phone {
            return (chat.name, phone)
        }
        let digits = AppShelf.digits(query)
        return digits.count >= 8 ? (query, digits) : nil
    }

    // MARK: The database

    struct ReadError: Error { let message: String }

    /// WhatsApp keeps its database open, so a copy is read (refreshed when it changes).
    private func openCopy() throws -> OpaquePointer {
        let source = Self.databaseURL
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else {
            throw ReadError(message: "WhatsApp's chats weren't found on this Mac. Open WhatsApp and sign in first.")
        }
        try? fm.createDirectory(at: copyFolder, withIntermediateDirectories: true)
        let target = copyFolder.appendingPathComponent("ChatStorage.sqlite")
        let changed = [source, URL(fileURLWithPath: source.path + "-wal")]
            .compactMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
            .max()
        if copiedAt == nil || (changed ?? .distantFuture) > (copiedAt ?? .distantPast) {
            do {
                for suffix in ["", "-wal", "-shm"] {
                    let from = URL(fileURLWithPath: source.path + suffix)
                    let to = URL(fileURLWithPath: target.path + suffix)
                    try? fm.removeItem(at: to)
                    if fm.fileExists(atPath: from.path) { try fm.copyItem(at: from, to: to) }
                }
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                copiedAt = Date()
            } catch {
                throw ReadError(message: "macOS didn't let Life Dashboard read WhatsApp's chats. Allow it when asked, or in System Settings, Privacy & Security, Full Disk Access.")
            }
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(target.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw ReadError(message: "Couldn't open WhatsApp's chats.")
        }
        return db
    }

    private func columns(_ db: OpaquePointer, _ table: String) -> Set<String> {
        var names = Set<String>()
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK {
            while sqlite3_step(statement) == SQLITE_ROW {
                if let name = sqlite3_column_text(statement, 1) { names.insert(String(cString: name)) }
            }
        }
        sqlite3_finalize(statement)
        return names
    }

    private func readChats(_ db: OpaquePointer) throws -> [Chat] {
        let have = columns(db, "ZWACHATSESSION")
        guard have.contains("Z_PK"), have.contains("ZCONTACTJID") else {
            throw ReadError(message: "This version of WhatsApp stores chats differently. Life Dashboard needs an update to read them.")
        }
        func col(_ name: String, _ fallback: String = "NULL") -> String { have.contains(name) ? name : fallback }
        var filters = ["\(col("ZLASTMESSAGEDATE")) IS NOT NULL"]
        if have.contains("ZHIDDEN") { filters.append("(ZHIDDEN IS NULL OR ZHIDDEN = 0)") }
        if have.contains("ZREMOVED") { filters.append("(ZREMOVED IS NULL OR ZREMOVED = 0)") }
        let sql = """
        SELECT Z_PK, ZCONTACTJID, \(col("ZPARTNERNAME")), \(col("ZLASTMESSAGETEXT")), \(col("ZLASTMESSAGEDATE")), \(col("ZUNREADCOUNT", "0"))
        FROM ZWACHATSESSION WHERE \(filters.joined(separator: " AND "))
        ORDER BY \(col("ZLASTMESSAGEDATE")) DESC LIMIT 80
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ReadError(message: "Couldn't read the chat list.")
        }
        defer { sqlite3_finalize(statement) }
        var result: [Chat] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let jid = text(statement, 1) ?? ""
            guard !jid.contains("status@broadcast") else { continue }
            let isGroup = jid.hasSuffix("@g.us")
            let name = text(statement, 2) ?? jid.split(separator: "@").first.map(String.init) ?? "Chat"
            result.append(Chat(
                id: sqlite3_column_int64(statement, 0), jid: jid, name: name,
                lastText: text(statement, 3) ?? "",
                lastDate: date(statement, 4),
                unread: max(0, Int(sqlite3_column_int(statement, 5))),
                isGroup: isGroup
            ))
        }
        return result
    }

    private func readMessages(_ db: OpaquePointer, chat: Int64) throws -> [Message] {
        let have = columns(db, "ZWAMESSAGE")
        guard have.contains("ZCHATSESSION"), have.contains("ZISFROMME") else { return [] }
        let members = columns(db, "ZWAGROUPMEMBER")
        let senderJoin = have.contains("ZGROUPMEMBER") && members.contains("ZCONTACTNAME")
        let sql = """
        SELECT m.Z_PK, m.ZISFROMME, \(have.contains("ZTEXT") ? "m.ZTEXT" : "NULL"),
               \(have.contains("ZMESSAGEDATE") ? "m.ZMESSAGEDATE" : "NULL"),
               \(have.contains("ZMESSAGETYPE") ? "m.ZMESSAGETYPE" : "0"),
               \(senderJoin ? "g.ZCONTACTNAME" : "NULL")
        FROM ZWAMESSAGE m \(senderJoin ? "LEFT JOIN ZWAGROUPMEMBER g ON m.ZGROUPMEMBER = g.Z_PK" : "")
        WHERE m.ZCHATSESSION = ?
        ORDER BY \(have.contains("ZMESSAGEDATE") ? "m.ZMESSAGEDATE" : "m.Z_PK") DESC LIMIT 120
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, chat)
        var result: [Message] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let type = Int(sqlite3_column_int(statement, 4))
            // 6 and 10 are group notices ("X joined"), not messages.
            if type == 6 || type == 10 { continue }
            let body = text(statement, 2)
            result.append(Message(
                id: sqlite3_column_int64(statement, 0),
                fromMe: sqlite3_column_int(statement, 1) == 1,
                text: body?.isEmpty == false ? body! : Self.mediaLabel(type),
                date: date(statement, 3),
                sender: text(statement, 5),
                isMedia: body?.isEmpty != false
            ))
        }
        return result
    }

    static func mediaLabel(_ type: Int) -> String {
        switch type {
        case 1: return "📷 Photo"
        case 2: return "🎥 Video"
        case 3: return "🎤 Voice message"
        case 4: return "👤 Contact"
        case 5: return "📍 Location"
        case 8: return "📄 Document"
        case 11: return "GIF"
        case 15: return "Sticker"
        default: return "Message"
        }
    }

    private func text(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let raw = sqlite3_column_text(statement, index) else { return nil }
        let value = String(cString: raw)
        return value.isEmpty ? nil : value
    }

    /// WhatsApp counts seconds from 1 January 2001, as Apple does.
    private func date(_ statement: OpaquePointer?, _ index: Int32) -> Date? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        let seconds = sqlite3_column_double(statement, index)
        return seconds > 0 ? Date(timeIntervalSinceReferenceDate: seconds) : nil
    }

    // MARK: For Joey

    func summaryForJoey() -> String {
        guard isOn else { return "Reading WhatsApp chats is off. The user can switch it on on the WhatsApp screen." }
        refresh()
        if let problem { return problem }
        let lines = chats.prefix(12).map { chat in
            let when = chat.lastDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            return "- \(chat.name)\(chat.isGroup ? " (group)" : "")\(chat.unread > 0 ? ", \(chat.unread) unread" : ""), \(when): \(chat.lastText.prefix(120))"
        }
        return lines.isEmpty ? "No WhatsApp chats found." : "Recent WhatsApp chats:\n" + lines.joined(separator: "\n")
    }
}

// MARK: - The screen

struct WhatsAppView: View {
    @ObservedObject private var store = WhatsAppStore.shared
    @ObservedObject private var shelf = AppShelf.shared
    @State private var search = ""
    @State private var draft = ""
    @State private var newNumber = ""

    private static let green = Color(light: 0x1FA855, dark: 0x25D366)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader("WhatsApp", subtitle: subtitle) {
                Button {
                    Task { _ = await MacActions.openApp("WhatsApp") }
                } label: {
                    Label("Open WhatsApp", systemImage: "arrow.up.forward.app")
                }
            }
            if !store.isOn {
                intro
            } else {
                HStack(spacing: 0) {
                    chatList
                        .frame(width: 300)
                    Divider()
                    conversation
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                .cardBackground()
            }
        }
        .padding(Theme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pageBackground()
        .onAppear { store.startWatching() }
        .onDisappear { store.stopWatching() }
    }

    private var subtitle: String {
        guard store.isOn else { return "Your chats, and sending messages, without leaving Life Dashboard." }
        let unread = store.totalUnread
        return unread == 0 ? "All caught up." : "\(unread) unread."
    }

    // MARK: First time

    private var intro: some View {
        Surface(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: "message.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Self.green.gradient))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("WhatsApp in Life Dashboard")
                            .font(.display(22))
                        Text("See your chats and send messages from here.")
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    bullet("Your chats are read from WhatsApp on this Mac, and never leave it.")
                    bullet("Sending opens the chat in WhatsApp with your message, presses Send for you and comes back. It uses the Accessibility permission Life Dashboard already has.")
                    bullet("macOS asks once whether Life Dashboard may read WhatsApp's data. If it doesn't ask and nothing shows, add Life Dashboard under Full Disk Access.")
                }
                HStack {
                    Button("Show my WhatsApp chats here") { store.isOn = true }
                        .buttonStyle(.borderedProminent)
                        .tint(Self.green)
                    Text("You can switch it off again at the bottom of the chat list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                Text("Or just message a number:")
                    .font(.headline)
                quickSend(chatID: nil)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Self.green)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Chats

    private var filteredChats: [WhatsAppStore.Chat] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? store.chats : store.chats.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.lastText.localizedCaseInsensitiveContains(q) }
    }

    private var chatList: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search chats", text: $search).textFieldStyle(.plain)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
            .padding(12)

            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredChats) { chat in
                        ChatRow(chat: chat, selected: chat.id == store.openChatID, green: Self.green)
                            .onTapGesture { store.open(chat) }
                    }
                }
                .padding(.horizontal, 8)
            }

            Divider()
            HStack {
                Toggle("Let Joey read and send (asks first)", isOn: $store.joeyMayUse)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                Spacer()
                Button("Stop showing") { store.isOn = false }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            .padding(10)
        }
    }

    // MARK: Conversation

    @ViewBuilder
    private var conversation: some View {
        if let chat = store.openChat {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Avatar(name: chat.name, group: chat.isGroup, green: Self.green, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(chat.name).font(.headline)
                        Text(chat.isGroup ? "Group" : (chat.phone.map { "+\($0)" } ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(store.messages.reversed()) { message in
                                Bubble(message: message, group: chat.isGroup, green: Self.green)
                                    .id(message.id)
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: store.messages.first?.id) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
                    }
                    .onAppear {
                        if let id = store.messages.first?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
                .background(Self.green.opacity(0.04))
                Divider()
                if chat.isGroup {
                    HStack {
                        Text("Groups can't be messaged from outside WhatsApp.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open WhatsApp") { Task { _ = await MacActions.openApp("WhatsApp") } }
                    }
                    .padding(12)
                } else {
                    composer(chat)
                }
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Self.green.opacity(0.7))
                Text("Choose a chat").font(.headline)
                Text("Or message any number:").foregroundStyle(.secondary)
                quickSend(chatID: nil).frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    private func composer(_ chat: WhatsAppStore.Chat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Message", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Color.primary.opacity(0.06)))
                    .onSubmit { sendDraft(to: chat) }
                Button {
                    sendDraft(to: chat)
                } label: {
                    Image(systemName: store.sendState == .sending ? "hourglass" : "paperplane.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Self.green))
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.sendState == .sending || chat.phone == nil)
                .keyboardShortcut(.return, modifiers: .command)
            }
            sendStatus
        }
        .padding(12)
    }

    private func sendDraft(to chat: WhatsAppStore.Chat) {
        guard let phone = chat.phone else { return }
        let text = draft
        draft = ""
        Task { await store.send(text, toPhone: phone, chatID: chat.id) }
    }

    @ViewBuilder
    private var sendStatus: some View {
        switch store.sendState {
        case .idle: EmptyView()
        case .sending: Text("Sending through WhatsApp…").font(.caption).foregroundStyle(.secondary)
        case .sent: Label("Sent", systemImage: "checkmark").font(.caption).foregroundStyle(Self.green)
        case .unsure(let note): Text(note).font(.caption).foregroundStyle(.secondary)
        case .failed(let why): Text(why).font(.caption).foregroundStyle(Theme.warn)
        }
    }

    private func quickSend(chatID: Int64?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(shelf.contacts) { contact in
                        Button(contact.name) { newNumber = contact.phone }
                    }
                    if shelf.contacts.isEmpty { Text("Add favourites on the Apps screen") }
                } label: {
                    Image(systemName: "person.crop.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                TextField("Mobile, e.g. 0412 345 678", text: $newNumber)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                TextField("Message", text: $draft)
                    .textFieldStyle(.roundedBorder)
                Button("Send") {
                    let text = draft, number = newNumber
                    draft = ""
                    Task { await store.send(text, toPhone: number) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.green)
                .disabled(AppShelf.digits(newNumber).count < 8 || draft.trimmingCharacters(in: .whitespaces).isEmpty || store.sendState == .sending)
            }
            sendStatus
        }
    }
}

// MARK: - Pieces

private struct Avatar: View {
    let name: String
    let group: Bool
    let green: Color
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle().fill(green.opacity(0.18))
            if group {
                Image(systemName: "person.3.fill").font(.system(size: size * 0.32)).foregroundStyle(green)
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(green)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct ChatRow: View {
    let chat: WhatsAppStore.Chat
    let selected: Bool
    let green: Color

    var body: some View {
        HStack(spacing: 10) {
            Avatar(name: chat.name, group: chat.isGroup, green: green)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(chat.name)
                        .font(.body.weight(chat.unread > 0 ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let date = chat.lastDate {
                        Text(Self.when(date))
                            .font(.caption2)
                            .foregroundStyle(chat.unread > 0 ? green : .secondary)
                    }
                }
                HStack {
                    Text(chat.lastText.isEmpty ? " " : chat.lastText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if chat.unread > 0 {
                        Text("\(chat.unread)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(green))
                    }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? green.opacity(0.14) : Color.clear))
        .contentShape(Rectangle())
    }

    static func when(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

private struct Bubble: View {
    let message: WhatsAppStore.Message
    let group: Bool
    let green: Color

    var body: some View {
        HStack {
            if message.fromMe { Spacer(minLength: 60) }
            VStack(alignment: message.fromMe ? .trailing : .leading, spacing: 3) {
                if group, !message.fromMe, let sender = message.sender {
                    Text(sender).font(.caption2.weight(.semibold)).foregroundStyle(green)
                }
                Text(message.text)
                    .italic(message.isMedia)
                    .foregroundStyle(message.isMedia ? .secondary : .primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = message.date {
                    Text(date.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(message.fromMe ? green.opacity(0.22) : Color.primary.opacity(0.06))
            )
            if !message.fromMe { Spacer(minLength: 60) }
        }
    }
}
