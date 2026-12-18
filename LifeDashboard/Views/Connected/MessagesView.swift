import SwiftUI

// MARK: - Model

/// The three ways to message someone from the Messages screen.
enum ChatApp: String, Codable, CaseIterable, Identifiable {
    case messages, whatsapp, telegram

    var id: String { rawValue }

    var title: String {
        switch self {
        case .messages: return "Messages"
        case .whatsapp: return "WhatsApp"
        case .telegram: return "Telegram"
        }
    }

    var symbol: String {
        switch self {
        case .messages: return "message.fill"
        case .whatsapp: return "bubble.left.and.bubble.right.fill"
        case .telegram: return "paperplane.fill"
        }
    }

    /// Each app's own colour, so the buttons are easy to tell apart at a glance.
    var color: Color {
        switch self {
        case .messages: return Theme.seriesA
        case .whatsapp: return Color(light: 0x1DA851, dark: 0x25D366)
        case .telegram: return Color(light: 0x1E96CF, dark: 0x2AABEE)
        }
    }

    /// What the field for this app holds, for the edit sheet.
    var fieldHint: String {
        switch self {
        case .messages: return "Phone number or email"
        case .whatsapp: return "Number, like +61 412 345 678"
        case .telegram: return "Username (like @sam) or number"
        }
    }
}

/// One of your favourite people on the Messages screen, with how to reach them in each app.
struct ChatFriend: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// The Apple Contacts card they came from, for their photo. Nil when typed in by hand.
    var contactID: String? = nil
    /// A phone number or email address for Messages (iMessage, or a text through the iPhone).
    var messages: String = ""
    /// Their number for WhatsApp, as typed (tidied into international digits when used).
    var whatsapp: String = ""
    /// A Telegram username (with or without the @) or phone number.
    var telegram: String = ""
    /// What a click on their card, or Return in ⌘K, uses.
    var preferred: ChatApp = .messages

    func handle(for app: ChatApp) -> String {
        let raw: String
        switch app {
        case .messages: raw = messages
        case .whatsapp: raw = whatsapp
        case .telegram: raw = telegram
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func has(_ app: ChatApp) -> Bool { !handle(for: app).isEmpty }

    /// The apps there's a number or name for.
    var apps: [ChatApp] { ChatApp.allCases.filter { has($0) } }

    /// Their usual app when it's filled in, otherwise the first one that is.
    var firstChoice: ChatApp? { has(preferred) ? preferred : apps.first }

    /// "SM" for Sam Moore.
    var initials: String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first }.map(String.init).joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    /// The same colour every time for the same person.
    var tint: Color {
        let colours: [Color] = [Theme.seriesA, Theme.seriesB, Theme.good, Theme.ember, .purple, .pink, .teal, .indigo]
        var hash: UInt = 0
        for scalar in id.uuidString.unicodeScalars { hash = hash &* 31 &+ UInt(scalar.value) }
        return colours[Int(hash % UInt(colours.count))]
    }
}

/// Who you messaged from here, in which app and when. Never what you wrote.
struct RecentChat: Codable, Identifiable, Hashable {
    var id = UUID()
    var friendID: UUID
    var app: ChatApp
    var date: Date
}

// MARK: - Store

/// Your favourite people for messaging, kept on this Mac (UserDefaults messages.*). Opening a
/// chat uses each app's own link; sending from the box uses Messages through AppleScript,
/// WhatsApp the same way the WhatsApp screen does, and Telegram opens the chat with the text in.
@MainActor
final class MessagesStore: ObservableObject {
    static let shared = MessagesStore()

    enum SendState: Equatable {
        case idle, sending, sent(String), unsure(String), failed(String)
    }

    @Published var friends: [ChatFriend] {
        didSet { save(friends, key: "messages.friends") }
    }
    @Published private(set) var recent: [RecentChat] {
        didSet { save(recent, key: "messages.recent") }
    }
    /// Show "Message <name>" for each favourite in ⌘K.
    @Published var showInSearch: Bool {
        didSet { UserDefaults.standard.set(showInSearch, forKey: "messages.search") }
    }

    /// Who the send box is writing to, and in which app.
    @Published var selectedID: UUID? = nil
    @Published var app: ChatApp = .messages
    @Published var draft = ""
    @Published var sendState: SendState = .idle
    /// Set by ⌘K "Send a message" so the screen puts the cursor in the message box.
    @Published var wantsCompose = false

    private init() {
        friends = Self.load([ChatFriend].self, key: "messages.friends") ?? []
        recent = Self.load([RecentChat].self, key: "messages.recent") ?? []
        showInSearch = UserDefaults.standard.object(forKey: "messages.search") as? Bool ?? true
        selectedID = friends.first?.id
        if let first = friends.first, let app = first.firstChoice { self.app = app }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    // MARK: Your people

    func friend(_ id: UUID?) -> ChatFriend? {
        guard let id else { return nil }
        return friends.first { $0.id == id }
    }

    var selected: ChatFriend? { friend(selectedID) }

    func contains(contactID: String) -> Bool {
        friends.contains { $0.contactID == contactID }
    }

    func add(_ friend: ChatFriend) {
        friends.append(friend)
        select(friend)
    }

    func update(_ friend: ChatFriend) {
        guard let index = friends.firstIndex(where: { $0.id == friend.id }) else { return }
        friends[index] = friend
        if selectedID == friend.id, !friend.has(app), let app = friend.firstChoice { self.app = app }
    }

    func remove(_ friend: ChatFriend) {
        friends.removeAll { $0.id == friend.id }
        recent.removeAll { $0.friendID == friend.id }
        if selectedID == friend.id {
            selectedID = friends.first?.id
            if let app = friends.first?.firstChoice { self.app = app }
        }
    }

    /// Moves someone one place earlier (-1) or later (+1) in the grid.
    func move(_ friend: ChatFriend, by offset: Int) {
        guard let index = friends.firstIndex(where: { $0.id == friend.id }) else { return }
        let target = index + offset
        guard friends.indices.contains(target) else { return }
        friends.swapAt(index, target)
    }

    /// Picks who the send box writes to, and the app (theirs unless one is asked for).
    func select(_ friend: ChatFriend, app wanted: ChatApp? = nil) {
        selectedID = friend.id
        if let wanted, friend.has(wanted) {
            app = wanted
        } else if !friend.has(app) || wanted == nil, let usual = friend.firstChoice {
            app = usual
        }
        if case .sending = sendState { return }
        sendState = .idle
    }

    /// From ⌘K: show the screen with the cursor in the message box.
    func askToCompose(_ friend: ChatFriend? = nil) {
        if let friend { select(friend) }
        Router.shared.pane = .messages
        wantsCompose = true
    }

    /// A new favourite from an Apple Contacts card: their mobile for Messages and WhatsApp.
    static func friend(from person: ContactPerson) -> ChatFriend {
        let mobile = person.phones.first { detail in
            let label = detail.label.lowercased()
            return label.contains("mobile") || label.contains("iphone") || label.contains("cell")
        } ?? person.phones.first
        let handle = mobile?.value ?? person.emails.first?.value ?? ""
        return ChatFriend(name: person.name, contactID: person.id, messages: handle,
                          whatsapp: mobile?.value ?? "", telegram: "", preferred: .messages)
    }

    /// The Contacts card with this number, so a favourite brought in from WhatsApp gets a photo.
    private func contact(withNumber digits: String) -> ContactPerson? {
        let tail = String(digits.suffix(9))
        guard tail.count >= 8 else { return nil }
        return ContactsStore.shared.people.first { person in
            person.phones.contains { $0.value.filter { $0.isASCII && $0.isNumber }.hasSuffix(tail) }
        }
    }

    /// WhatsApp favourites from the Apps screen that aren't here yet.
    var whatsAppFavouritesToBringIn: [AppShelf.Contact] {
        let have = Set(friends.map { AppShelf.digits($0.whatsapp) }.filter { !$0.isEmpty })
        return AppShelf.shared.contacts.filter { !have.contains(AppShelf.digits($0.phone)) }
    }

    func bringInWhatsAppFavourites() {
        for saved in whatsAppFavouritesToBringIn {
            let number = "+" + AppShelf.digits(saved.phone)
            var friend = ChatFriend(name: saved.name, whatsapp: number, preferred: .whatsapp)
            if let person = contact(withNumber: AppShelf.digits(saved.phone)) {
                friend.contactID = person.id
                friend.messages = number
            }
            friends.append(friend)
        }
        if selectedID == nil, let first = friends.first { select(first) }
    }

    /// People starred on the Contacts screen who aren't here yet.
    var starredContactsToBringIn: [ContactPerson] {
        ContactsStore.shared.favouritePeople.filter { !contains(contactID: $0.id) }
    }

    func bringInStarredContacts() {
        for person in starredContactsToBringIn {
            friends.append(Self.friend(from: person))
        }
        if selectedID == nil, let first = friends.first { select(first) }
    }

    // MARK: Opening a chat

    /// One click: opens their chat in that app (or their usual one).
    func open(_ friend: ChatFriend, in wanted: ChatApp? = nil) {
        guard let app = wanted ?? friend.firstChoice, friend.has(app) else { return }
        let handle = friend.handle(for: app)
        switch app {
        case .messages:
            ContactsStore.shared.message(handle)
        case .whatsapp:
            NSWorkspace.shared.open(Self.whatsAppURL(handle, text: nil))
        case .telegram:
            if let url = Self.telegramURL(handle, text: nil) { NSWorkspace.shared.open(url) }
        }
        noteRecent(friend, app)
    }

    /// Whether some app on this Mac opens links like "tg://…".
    static func canOpen(scheme: String) -> Bool {
        guard let url = URL(string: "\(scheme)://") else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
    }

    /// WhatsApp's own link when WhatsApp is installed, otherwise wa.me in the browser.
    static func whatsAppURL(_ phone: String, text: String?) -> URL {
        let digits = ContactsStore.whatsAppNumber(phone)
        var parts = URLComponents()
        var items: [URLQueryItem] = []
        if canOpen(scheme: "whatsapp") {
            parts.scheme = "whatsapp"
            parts.host = "send"
            items.append(URLQueryItem(name: "phone", value: digits))
        } else {
            parts.scheme = "https"
            parts.host = "wa.me"
            parts.path = "/" + digits
        }
        if let text, !text.isEmpty { items.append(URLQueryItem(name: "text", value: text)) }
        parts.queryItems = items.isEmpty ? nil : items
        return parts.url ?? URL(string: "https://wa.me/\(digits)")!
    }

    /// Telegram's own link when Telegram is installed, otherwise t.me in the browser. A number
    /// opens the chat for that number (if they let people find them by it); anything else is a username.
    static func telegramURL(_ handle: String, text: String?) -> URL? {
        var value = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = value.range(of: "t.me/") { value = String(value[range.upperBound...]) }
        if value.hasPrefix("@") { value.removeFirst() }
        let digits = value.filter { $0.isASCII && $0.isNumber }
        let looksLikeNumber = digits.count >= 6 && value.allSatisfy { $0.isNumber || " +-()".contains($0) }
        let installed = canOpen(scheme: "tg")
        var parts = URLComponents()
        var items: [URLQueryItem] = []
        if looksLikeNumber {
            let number = ContactsStore.whatsAppNumber(value)
            if installed {
                parts.scheme = "tg"
                parts.host = "resolve"
                items.append(URLQueryItem(name: "phone", value: number))
            } else {
                parts.scheme = "https"
                parts.host = "t.me"
                parts.path = "/+" + number
            }
        } else {
            let username = value.filter { $0.isLetter || $0.isNumber || $0 == "_" }
            guard !username.isEmpty else { return nil }
            if installed {
                parts.scheme = "tg"
                parts.host = "resolve"
                items.append(URLQueryItem(name: "domain", value: username))
            } else {
                parts.scheme = "https"
                parts.host = "t.me"
                parts.path = "/" + username
            }
        }
        if let text, !text.isEmpty { items.append(URLQueryItem(name: "text", value: text)) }
        parts.queryItems = items.isEmpty ? nil : items
        return parts.url
    }

    private func noteRecent(_ friend: ChatFriend, _ app: ChatApp) {
        var list = recent.filter { !($0.friendID == friend.id && $0.app == app) }
        list.insert(RecentChat(friendID: friend.id, app: app, date: Date()), at: 0)
        recent = Array(list.prefix(12))
    }

    /// A recent chat with the person it was with.
    struct RecentRow: Identifiable {
        var chat: RecentChat
        var friend: ChatFriend
        var id: UUID { chat.id }
    }

    /// Recent chats with people who are still in your favourites.
    var recentRows: [RecentRow] {
        recent.compactMap { chat in friend(chat.friendID).map { RecentRow(chat: chat, friend: $0) } }
    }

    // MARK: Sending

    var canSend: Bool {
        guard let friend = selected, friend.has(app) else { return false }
        if case .sending = sendState { return false }
        return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sends what's in the box to the chosen person in the chosen app.
    func send() async {
        guard canSend, let friend = selected else { return }
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = friend.handle(for: app)
        let app = self.app
        sendState = .sending

        switch app {
        case .messages:
            let result = await Self.sendIMessage(body, to: handle)
            if let problem = result {
                sendState = .failed(problem)
                return
            }
            sendState = .sent("Sent to \(friend.firstName) in Messages.")

        case .whatsapp:
            if MacControl.canControl {
                switch await WhatsAppStore.shared.send(body, toPhone: ContactsStore.whatsAppNumber(handle)) {
                case .sent: sendState = .sent("Sent to \(friend.firstName) on WhatsApp.")
                case .unsure(let why): sendState = .unsure(why)
                case .failed(let why):
                    sendState = .failed(why)
                    return
                case .idle, .sending: sendState = .idle
                }
            } else {
                NSWorkspace.shared.open(Self.whatsAppURL(handle, text: body))
                sendState = .unsure("Opened in WhatsApp with your message typed in. Press Return there to send it. (Allow Life Dashboard under Accessibility and it presses Send for you.)")
            }

        case .telegram:
            guard let url = Self.telegramURL(handle, text: body) else {
                sendState = .failed("That Telegram username doesn't look right. Edit \(friend.firstName) to fix it.")
                return
            }
            // Telegram fills the box in on most versions; the clipboard is there in case it doesn't.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(body, forType: .string)
            NSWorkspace.shared.open(url)
            sendState = .unsure("Opened \(friend.firstName)'s chat in Telegram with your message. Press Return there to send it (it's on the clipboard too, if the box is empty).")
        }
        draft = ""
        noteRecent(friend, app)
    }

    /// Sends an iMessage (or, if that fails, a text through the iPhone) with the Messages app.
    /// Returns nil when Messages took it, or what went wrong in plain words.
    private static func sendIMessage(_ text: String, to handle: String) async -> String? {
        let target = handle.contains("@") ? handle : ContactsStore.dialable(handle)
        let script = """
        tell application "Messages"
            try
                set theService to 1st account whose service type = iMessage
                send \(Shell.quoted(text)) to participant \(Shell.quoted(target)) of theService
            on error
                set theService to 1st account whose service type = SMS
                send \(Shell.quoted(text)) to participant \(Shell.quoted(target)) of theService
            end try
        end tell
        """
        let result = await Shell.appleScript(script, timeout: 30)
        if result.ok { return nil }
        let error = result.error
        if error.contains("-1743") || error.localizedCaseInsensitiveContains("not authori") {
            return "Life Dashboard isn't allowed to control Messages yet. Allow it in System Settings, Privacy & Security, Automation (Life Dashboard, Messages), then send again."
        }
        if error.contains("-1728") || error.contains("-1719") || error.localizedCaseInsensitiveContains("can't get account") {
            return "Messages couldn't find an account to send from. Check Messages is signed in to iMessage on this Mac (or that your iPhone forwards texts to it)."
        }
        if error.contains("-1712") || result.status == 15 || result.status == -1 && error.isEmpty {
            return "Messages didn't answer in time. Open Messages and try again."
        }
        let short = error.split(separator: "\n").first.map(String.init) ?? "an unknown problem"
        return "Messages couldn't send it (\(short))."
    }

    // MARK: Home and ⌘K

    var homeDetail: String {
        guard !friends.isEmpty else { return "Message anyone in one click" }
        if let last = recentRows.first {
            return "Last: \(last.friend.firstName), \(last.chat.date.formatted(.relative(presentation: .named)))"
        }
        return "\(friends.count) favourite\(friends.count == 1 ? "" : "s")"
    }

    /// True when ⌘K already lists someone with this WhatsApp number from the Messages screen.
    func coversInSearch(whatsApp phone: String) -> Bool {
        let digits = AppShelf.digits(phone)
        guard showInSearch, !digits.isEmpty else { return false }
        return friends.contains { AppShelf.digits($0.whatsapp) == digits }
    }

    /// "Message Sam" for each favourite: Return opens their usual app; ⌘K on the row has the others.
    func paletteCommands() -> [PaletteCommand] {
        var list: [PaletteCommand] = [
            PaletteCommand(id: "messages.compose", title: "Send a message", subtitle: "To one of your favourites, in Messages, WhatsApp or Telegram",
                           symbol: "bubble.left.and.bubble.right.fill", group: "Actions",
                           keywords: "message text imessage sms whatsapp telegram chat send write") {
                MessagesStore.shared.askToCompose()
            }
        ]
        guard showInSearch else { return list }
        for friend in friends {
            guard let usual = friend.firstChoice else { continue }
            var actions: [PaletteAction] = []
            for app in friend.apps where app != usual {
                actions.append(PaletteAction(title: "Open in \(app.title)", symbol: app.symbol) {
                    MessagesStore.shared.open(friend, in: app)
                })
            }
            actions.append(PaletteAction(title: "Write a message here", symbol: "square.and.pencil") {
                MessagesStore.shared.askToCompose(friend)
            })
            list.append(PaletteCommand(id: "messages.friend.\(friend.id.uuidString)", title: "Message \(friend.name)",
                                       subtitle: "Open the chat in \(usual.title)", symbol: usual.symbol, group: "People",
                                       keywords: "message text chat \(friend.apps.map { $0.title }.joined(separator: " ")) imessage",
                                       accessory: usual.title, verb: "Open in \(usual.title)", actions: actions) {
                MessagesStore.shared.open(friend)
            })
        }
        return list
    }
}

// MARK: - Screen

struct MessagesView: View {
    @ObservedObject private var store = MessagesStore.shared
    @ObservedObject private var contacts = ContactsStore.shared
    @State private var adding = false
    @State private var editing: ChatFriend? = nil
    @FocusState private var draftFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Messages", subtitle: subtitle) {
                    Button {
                        adding = true
                    } label: {
                        Label("Add someone", systemImage: "person.badge.plus")
                    }
                    Button("Open Messages") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Messages.app"))
                    }
                }

                if store.friends.isEmpty {
                    welcomeCard
                } else {
                    friendsGrid
                    HStack(alignment: .top, spacing: Theme.gap) {
                        composer
                        recentPanel
                            .frame(width: 320)
                    }
                    bringInRow
                    Toggle("Show \u{201C}Message\u{201D} for each person in ⌘K, to open their chat from anywhere", isOn: $store.showInSearch)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Text("Tip: click a coloured button to open that chat, or write below and Send (⌘↩). Right-click someone to edit, move or remove them. Only who you messaged and when is kept here, never what you wrote, and it stays on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(isPresented: $adding) {
            AddChatFriendSheet()
        }
        .sheet(item: $editing) { friend in
            ChatFriendForm(friend: friend, isNew: false) { saved in
                store.update(saved)
                editing = nil
            } cancel: {
                editing = nil
            } remove: {
                store.remove(friend)
                editing = nil
            }
        }
        .task {
            if contacts.access == .granted && contacts.people.isEmpty { await contacts.load() }
            if store.wantsCompose { focusDraft() }
        }
        .onChange(of: store.wantsCompose) { _, wants in
            if wants { focusDraft() }
        }
    }

    private func focusDraft() {
        store.wantsCompose = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            draftFocused = true
        }
    }

    private var subtitle: String {
        let count = store.friends.count
        if count == 0 { return "Your favourite people, one click from a chat in Messages, WhatsApp or Telegram." }
        return "\(count) favourite\(count == 1 ? "" : "s"), one click from a chat."
    }

    // MARK: Empty

    private var welcomeCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "bubble.left.and.bubble.right.fill", color: Theme.seriesA, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your people, one click away")
                        .font(.headline)
                    Text("Add the people you message most. Each one gets a Messages, WhatsApp and Telegram button that opens your chat with them, and you can write and send a message right here. They show up in ⌘K too, so \u{201C}Message Sam\u{201D} works from any app.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Add someone") { adding = true }
                            .buttonStyle(.borderedProminent)
                        bringInButtons
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    @ViewBuilder
    private var bringInButtons: some View {
        let whatsApp = store.whatsAppFavouritesToBringIn.count
        let starred = contacts.access == .granted ? store.starredContactsToBringIn.count : 0
        if starred > 0 {
            Button("Add your \(starred) starred contact\(starred == 1 ? "" : "s")") { store.bringInStarredContacts() }
        }
        if whatsApp > 0 {
            Button("Bring in \(whatsApp) WhatsApp favourite\(whatsApp == 1 ? "" : "s")") { store.bringInWhatsAppFavourites() }
        }
    }

    @ViewBuilder
    private var bringInRow: some View {
        let any = !store.whatsAppFavouritesToBringIn.isEmpty
            || (contacts.access == .granted && !store.starredContactsToBringIn.isEmpty)
        if any {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.ember)
                Text("More people you might want here:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                bringInButtons
                    .controlSize(.small)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: People

    private var friendsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: Theme.gap)], spacing: Theme.gap) {
            ForEach(store.friends) { friend in
                FriendCard(friend: friend, isSelected: store.selectedID == friend.id) {
                    store.select(friend)
                }
                .contextMenu { menu(for: friend) }
            }
        }
    }

    @ViewBuilder
    private func menu(for friend: ChatFriend) -> some View {
        ForEach(friend.apps) { app in
            Button("Open in \(app.title)") { store.open(friend, in: app) }
        }
        Button("Write a message") {
            store.select(friend)
            focusDraft()
        }
        Divider()
        Button("Edit…") { editing = friend }
        if let id = friend.contactID, contacts.person(id) != nil {
            Button("Show in Contacts") { ContactsStore.shared.show(id) }
        }
        Button("Move earlier") { store.move(friend, by: -1) }
            .disabled(store.friends.first?.id == friend.id)
        Button("Move later") { store.move(friend, by: 1) }
            .disabled(store.friends.last?.id == friend.id)
        Divider()
        Button("Remove from Messages", role: .destructive) { store.remove(friend) }
    }

    // MARK: Sending

    private var availableApps: [ChatApp] {
        store.selected?.apps ?? []
    }

    private var composer: some View {
        Panel("Send a message") {
            if let friend = store.selected {
                Text("to \(friend.firstName)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Picker("To", selection: Binding(get: { store.selectedID }, set: { id in
                        if let friend = store.friend(id) { store.select(friend) }
                    })) {
                        ForEach(store.friends) { friend in
                            Text(friend.name).tag(Optional(friend.id))
                        }
                    }
                    .frame(maxWidth: 240)
                    if availableApps.count > 1 {
                        Picker("App", selection: $store.app) {
                            ForEach(availableApps) { app in
                                Text(app.title).tag(app)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 300)
                    } else if let only = availableApps.first {
                        Label(only.title, systemImage: only.symbol)
                            .font(.callout)
                            .foregroundStyle(only.color)
                    }
                    Spacer(minLength: 0)
                }

                if availableApps.isEmpty {
                    Text("There's no number or username for \(store.selected?.firstName ?? "them") yet. Right-click their card and choose Edit to add one.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    TextField("Message", text: $store.draft, axis: .vertical)
                        .lineLimit(3...8)
                        .textFieldStyle(.roundedBorder)
                        .focused($draftFocused)

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        sendStatus
                        Spacer(minLength: 8)
                        Button {
                            Task { await store.send() }
                        } label: {
                            if store.sendState == .sending {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Send", systemImage: "arrow.up.circle.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(store.app.color)
                        .disabled(!store.canSend)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Send (⌘↩)")
                    }

                    Text(note(for: store.app))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var sendStatus: some View {
        switch store.sendState {
        case .idle, .sending:
            EmptyView()
        case .sent(let text):
            Label(text, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(Theme.good)
        case .unsure(let text):
            Label(text, systemImage: "arrow.up.forward.app.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Theme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(for app: ChatApp) -> String {
        switch app {
        case .messages:
            return "Sent straight from here through the Messages app on this Mac: an iMessage, or a text through your iPhone if they don't have iMessage. The first time, macOS asks if Life Dashboard may control Messages."
        case .whatsapp:
            return MacControl.canControl
                ? "Typed into WhatsApp and sent for you, then you're brought back here."
                : "Opens the chat in WhatsApp with your message typed in. Allow Life Dashboard under Accessibility and it presses Send for you."
        case .telegram:
            return "Opens the chat in Telegram with your message typed in; press Return there to send it."
        }
    }

    // MARK: Recent

    private var recentPanel: some View {
        Panel("Recently") {
            Text("From here and ⌘K")
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            let rows = store.recentRows
            if rows.isEmpty {
                EmptyHint(symbol: "clock", title: "No one yet",
                          message: "People you message from here or ⌘K show up here, newest first. Only who and when is kept.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rows) { row in
                        Button {
                            store.select(row.friend, app: row.chat.app)
                            focusDraft()
                        } label: {
                            HStack(spacing: 10) {
                                ChatFriendAvatar(friend: row.friend, size: 26)
                                Text(row.friend.name)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: row.chat.app.symbol)
                                    .font(.caption)
                                    .foregroundStyle(row.chat.app.color)
                                Text(row.chat.date, format: .relative(presentation: .named))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Write to \(row.friend.firstName) in \(row.chat.app.title)")
                    }
                }
            }
        }
    }
}

// MARK: - Pieces

/// Their photo from Contacts when they came from there, otherwise their initials in their own colour.
struct ChatFriendAvatar: View {
    var friend: ChatFriend
    var size: CGFloat
    @ObservedObject var contacts = ContactsStore.shared

    var body: some View {
        if let id = friend.contactID, let person = contacts.person(id) {
            ContactAvatar(person: person, size: size)
        } else {
            ZStack {
                LinearGradient(colors: [friend.tint.opacity(0.75), friend.tint], startPoint: .top, endPoint: .bottom)
                Text(friend.initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white)
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
        }
    }
}

/// One person: photo, name, and a button for each app.
private struct FriendCard: View {
    var friend: ChatFriend
    var isSelected: Bool
    var select: () -> Void

    var body: some View {
        Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ChatFriendAvatar(friend: friend, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(friend.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    ForEach(ChatApp.allCases) { app in
                        ChatAppButton(app: app, enabled: friend.has(app), name: friend.firstName) {
                            MessagesStore.shared.open(friend, in: app)
                        }
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent.opacity(0.8) : Color.clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .onTapGesture(perform: select)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(friend.name)
    }

    private var caption: String {
        guard let usual = friend.firstChoice else { return "No numbers yet. Right-click, Edit." }
        return "Usually \(usual.title)"
    }
}

/// A coloured pill that opens the chat in one app; grey when there's no number for it.
private struct ChatAppButton: View {
    var app: ChatApp
    var enabled: Bool
    var name: String
    var action: () -> Void

    var body: some View {
        let colour = enabled ? app.color : Color.secondary
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: app.symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(app.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(colour)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(colour.opacity(enabled ? 0.14 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(enabled ? "Open \(name)'s chat in \(app.title)" : "No \(app.title) for \(name) yet. Right-click the card and choose Edit to add one.")
        .accessibilityLabel("\(app.title), \(name)")
    }
}

// MARK: - Adding and editing

/// Pick someone from Contacts (or type them in), then check their details.
struct AddChatFriendSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var contacts = ContactsStore.shared
    @ObservedObject private var store = MessagesStore.shared
    @State private var search = ""
    @State private var draft: ChatFriend? = nil

    var body: some View {
        if let draft {
            ChatFriendForm(friend: draft, isNew: true) { saved in
                store.add(saved)
                dismiss()
            } cancel: {
                self.draft = nil
            } remove: {}
        } else {
            picker
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add someone")
                .font(.title3.weight(.semibold))
            switch contacts.access {
            case .granted:
                TextField("Search Contacts", text: $search)
                    .textFieldStyle(.roundedBorder)
                let found = Array(contacts.matches(search).filter { !$0.phones.isEmpty || !$0.emails.isEmpty }.prefix(80))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(found) { person in
                            let added = store.contains(contactID: person.id)
                            Button {
                                draft = MessagesStore.friend(from: person)
                            } label: {
                                HStack(spacing: 10) {
                                    ContactAvatar(person: person, size: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(person.name).lineLimit(1)
                                        Text(person.phones.first?.value ?? person.emails.first?.value ?? "")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    if added {
                                        Text("Added")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(added)
                        }
                        if found.isEmpty {
                            EmptyHint(symbol: "magnifyingglass", title: "No one matches",
                                      message: "Try part of a name, or type them in instead.")
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel))
            case .notAsked:
                Text("Connect Contacts to pick people from your address book, with their photos. Or type someone in.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect Contacts") {
                    Task { await contacts.requestAccess() }
                }
                Spacer()
            case .denied:
                Text("Contacts access is off, so type someone in. (To pick from Contacts, allow Life Dashboard in System Settings, Privacy & Security, Contacts.)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            HStack {
                Button("Type someone in instead") {
                    draft = ChatFriend(name: search.trimmingCharacters(in: .whitespaces))
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 460, height: 520)
        .task {
            if contacts.access == .granted && contacts.people.isEmpty { await contacts.load() }
        }
    }
}

/// Name, the number or username for each app, and which app a click opens.
struct ChatFriendForm: View {
    @State var friend: ChatFriend
    var isNew: Bool
    var save: (ChatFriend) -> Void
    var cancel: () -> Void
    var remove: () -> Void
    @ObservedObject var contacts = ContactsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ChatFriendAvatar(friend: friend, size: 44)
                Text(isNew ? "Add \(friend.name.isEmpty ? "someone" : friend.name)" : "Edit \(friend.name)")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Name")
                        .gridColumnAlignment(.trailing)
                    TextField("Name", text: $friend.name)
                        .textFieldStyle(.roundedBorder)
                }
                ForEach(ChatApp.allCases) { app in
                    GridRow {
                        Label(app.title, systemImage: app.symbol)
                            .foregroundStyle(app.color)
                        HStack(spacing: 6) {
                            TextField(app.fieldHint, text: binding(for: app))
                                .textFieldStyle(.roundedBorder)
                            if !choices(for: app).isEmpty {
                                Menu {
                                    ForEach(choices(for: app)) { detail in
                                        Button("\(detail.label): \(detail.value)") { binding(for: app).wrappedValue = detail.value }
                                    }
                                } label: {
                                    Image(systemName: "person.crop.circle")
                                }
                                .menuStyle(.button)
                                .buttonStyle(.borderless)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .help("Use a number or email from their Contacts card")
                            }
                        }
                    }
                }
                GridRow {
                    Text("A click opens")
                    Picker("A click opens", selection: $friend.preferred) {
                        ForEach(ChatApp.allCases) { app in
                            Text(app.title).tag(app)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            Text("Fill in only the apps you use with them. WhatsApp and Telegram numbers work best with the country code (+61…). Telegram finds people by number only if they allow it, so a username is surer.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if !isNew {
                    Button("Remove", role: .destructive) { remove() }
                }
                Spacer()
                Button(isNew ? "Back" : "Cancel") { cancel() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    var tidy = friend
                    tidy.name = tidy.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tidy.has(tidy.preferred), let first = tidy.apps.first { tidy.preferred = first }
                    save(tidy)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(friend.name.trimmingCharacters(in: .whitespaces).isEmpty || friend.apps.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private func binding(for app: ChatApp) -> Binding<String> {
        switch app {
        case .messages: return $friend.messages
        case .whatsapp: return $friend.whatsapp
        case .telegram: return $friend.telegram
        }
    }

    /// Numbers (and, for Messages, emails) from their Contacts card.
    private func choices(for app: ChatApp) -> [PersonDetail] {
        guard let id = friend.contactID, let person = contacts.person(id) else { return [] }
        return app == .messages ? person.phones + person.emails : person.phones
    }
}
