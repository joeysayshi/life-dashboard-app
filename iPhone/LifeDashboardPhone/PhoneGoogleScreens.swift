import SwiftUI

// Mail and Google Home straight from this iPhone (GoogleCore), shown instead of the Mac's when the
// Mac can't be reached and Google is connected in Settings, Account.

/// The Google Home board synced from the Mac, with each button sent to Google Assistant from here.
struct PhoneHomeBoard: View {
    @ObservedObject private var store = PhoneStore.shared
    @State private var replies: [String: String] = [:]
    @State private var busy: Set<String> = []

    var body: some View {
        let devices = store.homeDevices
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("From this iPhone: your \(Words.computer) isn't reachable.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    quick("All lights on", "lightbulb.fill", "turn on all the lights")
                    quick("All lights off", "lightbulb.slash", "turn off all the lights")
                }
                if devices.isEmpty {
                    Hint(symbol: "plus.circle", title: "No devices yet",
                         message: "Add them on the \(Words.computer): full-screen Joey, Home, Edit. The board syncs through your account.")
                }
                ForEach(rooms(devices), id: \.self) { room in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(room.uppercased())
                            .font(.caption.weight(.semibold)).tracking(1.5)
                            .foregroundStyle(.secondary)
                        ForEach(devices.filter { $0.room == room }) { device in
                            row(device)
                        }
                    }
                }
                if let all = replies["all"] {
                    Text(all).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Google Home")
    }

    private func rooms(_ devices: [HomeDeviceDTO]) -> [String] {
        var seen: [String] = []
        for d in devices where !seen.contains(d.room) { seen.append(d.room) }
        return seen
    }

    private func row(_ device: HomeDeviceDTO) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).font(.headline)
                if let reply = replies[device.id] {
                    Text(reply).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if busy.contains(device.id) {
                ProgressView()
            } else if device.kind == "routine" {
                Button("Run") { send(device.id, device.name) }.buttonStyle(.borderedProminent)
            } else {
                Button("On") { send(device.id, "turn on the \(device.name)") }.buttonStyle(.borderedProminent)
                Button("Off") { send(device.id, "turn off the \(device.name)") }.buttonStyle(.bordered)
            }
        }
        .padding(14)
        .glassCard(16)
    }

    private func quick(_ title: String, _ symbol: String, _ command: String) -> some View {
        Button {
            send("all", command)
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .glassCard(14)
        }
        .buttonStyle(PressScale())
    }

    private func send(_ id: String, _ command: String) {
        Haptics.tap()
        busy.insert(id)
        Task {
            let answer = await GoogleCore.home(command)
            busy.remove(id)
            replies[id] = answer
        }
    }
}

/// Gmail's newest messages, read-only, straight from Google.
struct PhoneMailList: View {
    @State private var mail: [GoogleCore.Mail] = []
    @State private var query = "in:inbox"
    @State private var problem: String?
    @State private var loading = true
    @State private var started = Date()

    var body: some View {
        List {
            if loading && mail.isEmpty {
                PatientLoading(since: started, usual: 8, what: "Getting mail")
                    .listRowBackground(Color.clear)
            } else if let problem {
                Hint(symbol: "exclamationmark.triangle", title: "Couldn't load mail", message: problem)
                    .listRowBackground(Color.clear)
            } else if mail.isEmpty {
                Hint(symbol: "tray", title: "Nothing here", message: "No messages match.")
                    .listRowBackground(Color.clear)
            }
            ForEach(mail) { message in
                NavigationLink {
                    PhoneMailDetail(message: message)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(Self.sender(message.from)).font(.headline.weight(message.unread ? .bold : .regular)).lineLimit(1)
                            Spacer()
                            if let date = message.date {
                                Text(date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(message.subject).font(.subheadline).lineLimit(1)
                        Text(message.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Gmail search")
        .onSubmit(of: .search) { Task { await load() } }
        .navigationTitle("Mail")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        started = Date()
        defer { loading = false }
        do {
            mail = try await GoogleCore.searchMail(query, max: 20)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    static func sender(_ from: String) -> String {
        if let cut = from.firstIndex(of: "<") {
            let name = from[..<cut].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if !name.isEmpty { return name }
        }
        return from
    }
}

private struct PhoneMailDetail: View {
    var message: GoogleCore.Mail
    @State private var body_: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(message.subject).font(.title3.weight(.semibold))
                Text(message.from).font(.subheadline).foregroundStyle(.secondary)
                Divider()
                if let body_ {
                    Text(body_).textSelection(.enabled)
                } else {
                    PatientLoading(since: Date(), usual: 5, what: "Opening")
                }
            }
            .padding(16)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { body_ = (try? await GoogleCore.readMail(message.id)) ?? message.snippet }
    }
}
