import SwiftUI

/// Settings, Texts: the Twilio number Life Dashboard texts from, what it texts about, and what
/// it has sent and received lately.
struct TextSettingsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var secrets: Secrets
    @EnvironmentObject var texts: TextLink

    @State private var sidDraft = ""
    @State private var tokenDraft = ""
    @State private var testResult = ""
    @State private var isTesting = false

    private var settings: Binding<TextSettings> { $store.data.settings.texts }

    var body: some View {
        Form {
            Section {
                Toggle("Text me, and take my texts as requests", isOn: settings.isOn)
                LabeledContent("Status") {
                    Text(texts.problem ?? texts.status)
                        .foregroundStyle(texts.problem == nil ? Color.secondary : Theme.warn)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Button(isTesting ? "Sending…" : "Send a test text") {
                        isTesting = true
                        Task {
                            testResult = await texts.sendTest()
                            isTesting = false
                        }
                    }
                    .disabled(isTesting)
                    if !testResult.isEmpty {
                        Text(testResult)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Joey answers anything you text, as if you typed it in the app, and texts you the updates below. It works while this Mac is awake and online. Text HELP to the Twilio number for the short commands.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Twilio") {
                secretRow("Account SID", key: .twilioSID, draft: $sidDraft, prompt: "AC…")
                secretRow("Auth token", key: .twilioToken, draft: $tokenDraft, prompt: "From the Twilio Console")
                TextField("Twilio number", text: settings.twilioNumber, prompt: Text("+61…"))
                TextField("Your mobile", text: settings.myNumber, prompt: Text("+61 4… or 04…"))
                Link("Open the Twilio Console", destination: URL(string: "https://console.twilio.com/")!)
                Text("Texts are charged to your Twilio account. The SID and token are kept in a file only your Mac user can read, and are never included in exports.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Updates") {
                timedToggle("Morning summary", isOn: settings.morning, at: settings.morningAt)
                timedToggle("Reminders for what's left", isOn: settings.reminders, at: settings.remindersAt)
                Toggle("Important new email", isOn: settings.mail)
                Toggle("Mac alerts when you're away from it", isOn: settings.alerts)
                LabeledContent("Quiet hours") {
                    HStack(spacing: 6) {
                        DatePicker("From", selection: minutes(settings.quietFrom), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                        Text("to")
                        DatePicker("Until", selection: minutes(settings.quietUntil), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                }
                Stepper("At most \(store.data.settings.texts.dailyLimit) updates a day", value: settings.dailyLimit, in: 1...100)
                Toggle("Pause all updates", isOn: settings.updatesPaused)
                Text("Mac alerts are a focus block finishing, Joey waiting for your OK, and the Mac going to sleep, sent only when nobody has used the Mac for two minutes. Answers to your own texts are always sent, even in quiet hours.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Safety") {
                TextField("Code word", text: settings.codeWord, prompt: Text("Optional"))
                Text("Only texts from your mobile are read, and Joey asks you to reply YES before anything consequential. Caller ID can be faked, so for extra safety set a code word: then only texts starting with it are acted on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Recent texts") {
                if texts.recent.isEmpty {
                    Text("Nothing sent or received since the app started.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(texts.recent) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: entry.outgoing ? "arrow.up.right" : "arrow.down.left")
                                .foregroundStyle(entry.outgoing ? Theme.accent : Theme.good)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text)
                                    .lineLimit(3)
                                Text(entry.date.formatted(date: .omitted, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func secretRow(_ title: String, key: Secrets.Key, draft: Binding<String>, prompt: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            if secrets.has(key) {
                Text("Saved")
                    .foregroundStyle(.secondary)
            }
            SecureField(title, text: draft, prompt: Text(secrets.has(key) ? "Paste to replace" : prompt))
                .labelsHidden()
                .frame(width: 200)
            Button("Save") {
                secrets.set(key, draft.wrappedValue)
                draft.wrappedValue = ""
            }
            .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            if secrets.has(key) {
                Button("Remove", role: .destructive) {
                    secrets.set(key, nil)
                }
            }
        }
    }

    private func timedToggle(_ title: String, isOn: Binding<Bool>, at: Binding<Int>) -> some View {
        HStack {
            Toggle(title, isOn: isOn)
            Spacer()
            DatePicker(title, selection: minutes(at), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .disabled(!isOn.wrappedValue)
        }
    }

    /// A time of day stored as minutes after midnight, as a date picker wants it.
    private func minutes(_ value: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: value.wrappedValue / 60, minute: value.wrappedValue % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                value.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
