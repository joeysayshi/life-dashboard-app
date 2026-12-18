import SwiftUI

/// The journal on the phone (18 Dec): today's note and what you're grateful for, the same fields as
/// the Mac's Journal, saved into the synced copy (PhoneStore) so they show on the Mac within a
/// minute. Past days below. Needs the Life Dashboard account (signed in, in Settings).
struct JournalScreen: View {
    @ObservedObject private var store = PhoneStore.shared
    @ObservedObject private var account = PhoneAccount.shared
    @State private var note = ""
    @State private var gratitude = ""
    @State private var loaded = false
    @State private var saving: Task<Void, Never>?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if account.isSignedIn && store.hasCopy {
                    let _ = store.version
                    Card(title: "Today", trailing: Date().formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                        field("What happened today?", text: $note)
                        Divider()
                        Label("Grateful for", systemImage: "heart").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        field("One good thing", text: $gratitude)
                    }
                    let past = store.journal.filter { !Calendar.current.isDateInToday($0.date) }
                    if !past.isEmpty {
                        Text("Earlier").font(.headline).padding(.top, 4)
                        ForEach(past) { day in
                            Card(title: day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                                 trailing: day.mood.map { Self.mood($0) }) {
                                if !day.note.isEmpty { Text(day.note).fixedSize(horizontal: false, vertical: true) }
                                if !day.gratitude.isEmpty {
                                    Label(day.gratitude, systemImage: "heart.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .textSelection(.enabled)
                        }
                    }
                } else {
                    Hint(symbol: "book.closed", title: "Sign in to write your journal here",
                         message: "Sign in to your Life Dashboard account in Settings, Account, and your journal syncs with the \(Words.computer).")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .pageWash()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Journal")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { typing = false }
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: saveNow)
        .onChange(of: note) { _, _ in saveSoon() }
        .onChange(of: gratitude) { _, _ in saveSoon() }
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text, axis: .vertical)
            .lineLimit(3...12)
            .focused($typing)
    }

    private func load() {
        let day = store.day()
        note = day["note"] as? String ?? ""
        gratitude = day["gratitude"] as? String ?? ""
        loaded = true
    }

    /// Saved a moment after you stop typing, so the copy isn't rewritten on every key.
    private func saveSoon() {
        guard loaded else { return }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        guard loaded, account.isSignedIn, store.hasCopy else { return }
        let day = store.day()
        guard (day["note"] as? String ?? "") != note || (day["gratitude"] as? String ?? "") != gratitude else { return }
        store.setDay(["note": note, "gratitude": gratitude])
    }

    static func mood(_ value: Int) -> String {
        ["", "Rough", "Meh", "OK", "Good", "Great"][min(5, max(1, value))]
    }
}
