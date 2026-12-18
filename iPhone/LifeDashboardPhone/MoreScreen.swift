import SwiftUI

// MARK: - Mail

struct MailScreen: View {
    @StateObject private var feed = Feed<MailboxDTO>("mail.get", every: 60, timeout: 40)
    @EnvironmentObject var client: LinkClient

    var body: some View {
        if GoogleCore.isSignedIn && (!client.isPaired || client.reach == .unreachable || client.reach == .refused) {
            PhoneMailList()
        } else {
            macMail
        }
    }

    private var macMail: some View {
        List {
            if let box = feed.value {
                if !box.connected {
                    Hint(symbol: "envelope", title: "Gmail isn't connected",
                         message: Words.isPC
                            ? "On your PC, open Life Dashboard, go to Mail, and follow the steps there."
                            : "On your Mac, open Life Dashboard, go to Home, and sign in on the Gmail card.")
                        .listRowBackground(Color.clear)
                } else if box.needsSignIn {
                    Hint(symbol: "exclamationmark.triangle", title: "Google sign-in has expired",
                         message: Words.isPC
                            ? "On your PC, open Life Dashboard, go to Mail, and sign in again."
                            : "On your Mac, open Life Dashboard and choose Sign in again on the Gmail card.")
                        .listRowBackground(Color.clear)
                } else if let problem = box.problem {
                    Hint(symbol: "exclamationmark.triangle", title: "Couldn't load mail", message: problem)
                        .listRowBackground(Color.clear)
                } else if box.messages.isEmpty {
                    Hint(symbol: "tray", title: "Nothing here", message: "No messages match the \(Words.computer)'s inbox filter.")
                        .listRowBackground(Color.clear)
                }
                ForEach(box.messages) { message in
                    NavigationLink {
                        MailDetail(message: message)
                    } label: {
                        row(message)
                    }
                }
            } else {
                Loading(problem: feed.hasLoaded ? feed.problem : nil)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await feed.refresh() }
        .polling(feed)
    }

    private var title: String {
        if let unread = feed.value?.unread, unread > 0 { return "Mail (\(unread) unread)" }
        return "Mail"
    }

    private func row(_ message: MailDTO) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(message.unread ? Color.accentColor : Color.clear)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.from)
                        .font(.body.weight(message.unread ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let date = message.date {
                        Text(Date(timeIntervalSince1970: date).formatted(.relative(presentation: .named)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(message.subject)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(message.snippet)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct MailDetail: View {
    @EnvironmentObject var client: LinkClient
    var message: MailDTO

    @State private var text: String?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(message.subject)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline) {
                    Text(message.from)
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    if let date = message.date {
                        Text(Date(timeIntervalSince1970: date).formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Divider()
                if let text {
                    Text(text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let problem {
                    Text(problem)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            }
            .padding(16)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let fetched: MailBodyDTO = try await client.call("mail.body", ["id": .string(message.id)], timeout: 40)
                text = fetched.text
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
