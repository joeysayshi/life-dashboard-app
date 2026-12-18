import SwiftUI

/// The Joey tab (Joey's design, 18 Dec): past conversations as big rounded cards in two staggered
/// columns (date, title, the start of the answer), with search at the bottom left, a new
/// conversation at the bottom right and the menu at the top right. Tapping a card opens that
/// conversation. The cards are the Mac's Joey's chats while the Mac is reachable (chats.* on the
/// Mac), otherwise this phone's own (PhoneBrain).
struct AssistantScreen: View {
    @EnvironmentObject var client: LinkClient
    @EnvironmentObject var speaker: Speaker
    @ObservedObject private var account = PhoneAccount.shared
    @ObservedObject private var brain = PhoneBrain.shared
    @ObservedObject private var nav = JoeyNav.shared
    @StateObject private var feed = Feed<ChatsDTO>("chats.list", every: 8)

    @State private var open = false
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    /// Without the Mac (not paired, out of reach, or not sharing its chats because Tap In is Away)
    /// and signed in, Joey answers on this phone.
    private var onPhone: Bool {
        account.isSignedIn && (!client.isPaired || client.reach == .unreachable || client.reach == .refused || macSaysNo)
    }

    /// The Mac answered but wouldn't list its chats (Away), as opposed to still loading.
    private var macSaysNo: Bool {
        client.reach == .connected && feed.value == nil && feed.hasLoaded && feed.problem != nil
    }

    private var chats: [ChatSummaryDTO] {
        let all = onPhone ? brain.summaries : (feed.value?.chats ?? [])
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return all }
        return all.filter { $0.title.lowercased().contains(words) || $0.preview.lowercased().contains(words) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView {
                    VStack(spacing: 0) {
                        AnsweringFrom(place: onPhone ? "this iPhone" : client.macName,
                                      symbol: onPhone ? "iphone" : (Words.isPC ? "pc" : "desktopcomputer"))
                        if searching {
                            searchField
                        }
                        if chats.isEmpty {
                            empty
                        } else {
                            columns
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 110)
                }
                .refreshable { await feed.refresh() }
                floatingButtons
            }
            .pageWash()
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topTrailing) { menu.padding(.trailing, 16).padding(.top, 4) }
            .navigationDestination(isPresented: $open) {
                if onPhone { PhoneJoeyScreen() } else { MacJoeyChat() }
            }
        }
        .polling(feed)
        .alert("That didn't work", isPresented: Binding(get: { feed.notice != nil }, set: { if !$0 { feed.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(feed.notice ?? "")
        }
        .onChange(of: nav.listenRequests) { _, _ in
            // "Talk to Joey" from anywhere: open the conversation going now; it starts listening.
            if !open { open = true }
        }
        .onAppear {
            if nav.takePendingListenPeek() { open = true }
        }
    }

    // MARK: The cards

    /// Two columns, the right one starting lower, like a staggered wall of cards.
    private var columns: some View {
        let list = chats
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                ForEach(Array(list.enumerated()).filter { $0.offset % 2 == 0 }.map(\.element)) { card($0) }
            }
            VStack(spacing: 14) {
                ForEach(Array(list.enumerated()).filter { $0.offset % 2 == 1 }.map(\.element)) { card($0) }
            }
            .padding(.top, 70)
        }
        .padding(.top, 14)
    }

    private func card(_ chat: ChatSummaryDTO) -> some View {
        Button {
            openChat(chat.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.dateText(chat.date))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(chat.title.isEmpty ? "New Conversation" : chat.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                if !chat.preview.isEmpty {
                    Text(chat.preview)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(7)
                        .multilineTextAlignment(.leading)
                }
                if chat.id == "current" {
                    Text("NOW")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(HUD.cyan)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 250, alignment: .topLeading)
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Color(light: 0xEDEDF0, dark: 0x262626)))
            .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        }
        .buttonStyle(PressScale())
        .contextMenu {
            Button(role: .destructive) {
                delete(chat.id)
            } label: {
                Label("Delete conversation", systemImage: "trash")
            }
        }
        .accessibilityLabel("\(chat.title), \(Self.dateText(chat.date)). \(chat.preview)")
    }

    private var empty: some View {
        VStack(spacing: 10) {
            if !onPhone, macSaysNo {
                // Not signed in, and the Mac won't list its chats (Away): the conversation going now still works.
                Hint(symbol: "lock.fill", title: "Past conversations are hidden", message: feed.problem ?? "")
                Button {
                    Haptics.tap()
                    open = true
                } label: {
                    Label("Talk to Joey", systemImage: "waveform")
                        .font(.headline)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .glassCard(22)
                }
                .buttonStyle(PressScale())
            } else if !onPhone, feed.value == nil {
                Loading(problem: feed.hasLoaded ? feed.problem : nil)
            } else {
                Hint(symbol: "bubble.left.and.bubble.right", title: query.isEmpty ? "No conversations yet" : "Nothing matches",
                     message: query.isEmpty ? "Tap the pencil to start one, or tap Joey's core at the top to talk." : "Try other words.")
            }
        }
        .padding(.top, 40)
    }

    // MARK: Buttons

    private var floatingButtons: some View {
        VStack {
            Spacer()
            HStack {
                circleButton("magnifyingglass", label: "Search") {
                    withAnimation(.easeOut(duration: 0.2)) { searching.toggle() }
                    if searching { searchFocused = true } else { query = "" }
                }
                Spacer()
                circleButton("square.and.pencil", label: "New conversation") { newChat() }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    private var menu: some View {
        Menu {
            Toggle("Read replies aloud", isOn: $speaker.speakReplies)
            Toggle("Smart answers (Opus for questions)", isOn: Binding(get: { PhoneBrain.smart }, set: { PhoneBrain.smart = $0; speaker.objectWillChange.send() }))
            Divider()
            Button { newChat() } label: { Label("New conversation", systemImage: "square.and.pencil") }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 50, height: 50)
                .glassCircle()
        }
        .accessibilityLabel("Menu")
    }

    private func circleButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 64, height: 64)
                .glassCircle()
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search conversations", text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glassCard(22)
        .padding(.top, 6)
    }

    // MARK: Actions

    private func openChat(_ id: String) {
        if onPhone {
            brain.open(id)
            open = true
        } else {
            Task {
                if await feed.send("chats.open", ["id": .string(id)]) { open = true }
            }
        }
    }

    private func newChat() {
        if onPhone {
            brain.newChat()
            open = true
        } else {
            Task {
                if await feed.send("chats.new") { open = true }
            }
        }
    }

    private func delete(_ id: String) {
        if onPhone {
            brain.delete(id)
        } else {
            Task { await feed.send("chats.delete", ["id": .string(id)]) }
        }
    }

    /// "Today", "Yesterday", else "5/12/2026" (Australian order).
    static func dateText(_ stamp: Double) -> String {
        let date = Date(timeIntervalSince1970: stamp)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU")
        formatter.dateFormat = "d/M/yyyy"
        return formatter.string(from: date)
    }
}

extension View {
    /// A round Liquid Glass button on iOS 26 and later, a solid one before that.
    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self.background(Circle().fill(Color(light: 0xE5E5EA, dark: 0x2E2E2E)))
        }
    }
}
