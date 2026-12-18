import SwiftUI
import AppKit

// MARK: - Your iPhone on the Mac (18 Dec, Joey's request)

/// The iPhone screen: opens Apple's iPhone Mirroring (com.apple.ScreenContinuity) and lets Joey use
/// the phone through it with his usual screen tools ("Joey, open WhatsApp on my iPhone").
/// The phone must be switched on, locked and near the Mac; nothing here can wake a phone that's off.
/// Never while Tap In is Away (the same rule as all screen control), and Joey only touches the phone
/// when "See and control the screen" is on. Nothing new is stored or sent anywhere.
@MainActor
enum IPhoneMirror {
    static let bundleID = "com.apple.ScreenContinuity"

    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static var isRunning: Bool { NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID } }

    /// Opens iPhone Mirroring. Returns why it couldn't, or nil.
    @discardableResult
    static func open() -> String? {
        guard TapIn.shared.state != .away else { return "Tap In is Away, so the iPhone stays closed." }
        guard let url = appURL else { return "iPhone Mirroring isn't on this Mac (it needs macOS 15 or later)." }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        return nil
    }

    /// Hands a request to Joey with what he needs to know about the phone's window.
    static func ask(_ request: String) {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, TapIn.shared.state != .away else { return }
        // With iPhone-use on, Joey works on the phone directly (Services/IPhoneUse.swift); otherwise through Mirroring.
        if IPhoneUse.isOn && IPhoneUse.isInstalled {
            Assistant.shared.send("On my iPhone (use the use_iphone tool): \(text)")
        } else {
            open()
            Assistant.shared.send("On my iPhone (through the iPhone Mirroring window): \(text)")
        }
    }

    /// The extra lines for Joey's instructions while he can control the screen.
    nonisolated static let promptHint = """
    - When the use_iphone tool is available, use it for anything on the iPhone instead of iPhone Mirroring \
    (it's faster and doesn't move the Mac's mouse); fall back to iPhone Mirroring only if use_iphone can't connect.
    - The user's iPhone can be used through Apple's iPhone Mirroring app (open_app "iPhone Mirroring"). \
    Its window is the real phone: click to tap, scroll to swipe, type to type. cmd+1 is the Home Screen, \
    cmd+2 the App Switcher, cmd+3 Spotlight (the quickest way to open an app on the phone: cmd+3, type its name, return). \
    If the window asks for the phone's passcode or says the iPhone is in use or out of reach, stop and tell the user; \
    never enter a passcode. Ask before sending messages, paying, deleting or changing settings on the phone.

    """
}

struct IPhoneMirrorView: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var phoneUse = IPhoneUse.shared
    @AppStorage(IPhoneUse.key) private var useOn = false
    @State private var request = ""
    @State private var note: String?
    @State private var running = IPhoneMirror.isRunning

    private static let starters = ["Open WhatsApp", "What's my battery at?", "Check my latest notifications",
                                   "Turn on Do Not Disturb", "Open the camera roll"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("iPhone", subtitle: subtitle) {
                    Button {
                        note = IPhoneMirror.open()
                    } label: {
                        Label(running ? "Show iPhone" : "Open iPhone", systemImage: "iphone")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(tapIn.state == .away)
                }
                if let note {
                    Text(note).foregroundStyle(Theme.warn)
                }
                directPanel
                askPanel
                howPanel
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            running = IPhoneMirror.isRunning
        }
    }

    private var subtitle: String {
        if tapIn.state == .away { return "Tap In is Away, so your iPhone can't be used from here until you're back." }
        return running ? "iPhone Mirroring is open. Use it with the mouse, or ask Joey below."
                       : "Your iPhone in a window, through Apple's iPhone Mirroring. Joey can use it too."
    }

    private var askPanel: some View {
        Panel("Ask Joey to do it on your iPhone") {
            VStack(alignment: .leading, spacing: 12) {
                if !store.data.settings.computerUse {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "hand.raised.fill").foregroundStyle(Theme.warn)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Joey needs \u{201C}See and control the screen\u{201D} to use the iPhone window.")
                            Toggle("Let Joey see and control the screen", isOn: $store.data.settings.computerUse)
                                .toggleStyle(.switch)
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField("Open Spotify and play my liked songs", text: $request)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(send)
                    Button("Ask Joey", action: send)
                        .buttonStyle(.borderedProminent)
                        .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty || !canAsk)
                }
                HStack(spacing: 8) {
                    ForEach(Self.starters, id: \.self) { starter in
                        Button(starter) {
                            request = starter
                            send()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!canAsk)
                    }
                }
                Text("Joey opens iPhone Mirroring and works in its window, so you can watch. He asks before sending, buying, deleting or changing settings, and never types your passcode.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Joey on the phone directly, through iPhone-use, with a live view.
    private var directPanel: some View {
        Panel("Joey uses your iPhone directly") {
            VStack(alignment: .leading, spacing: 10) {
                if !IPhoneUse.isInstalled {
                    Text("Install iPhone-use (iphone-use.com) and plug your iPhone in to let Joey tap and type on it without iPhone Mirroring.")
                        .foregroundStyle(.secondary)
                } else {
                    Toggle("Let Joey use my iPhone (plugged in or on the same Wi-Fi, unlocked)", isOn: $useOn)
                        .toggleStyle(.switch)
                    if useOn {
                        HStack(spacing: 10) {
                            Picker("iPhone", selection: $phoneUse.device) {
                                ForEach(phoneUse.phones) { phone in
                                    Text("\(phone.name) (\(phone.connection))").tag(phone.id)
                                }
                            }
                            .frame(maxWidth: 320)
                            Button("Refresh") { Task { await phoneUse.refreshPhones() } }
                            Button {
                                Task { note = await phoneUse.watch() }
                            } label: {
                                Label("Watch live", systemImage: "play.rectangle")
                            }
                            if phoneUse.session != nil {
                                Button("Stop") { Task { await phoneUse.disconnect() } }
                            }
                        }
                        Text(phoneUse.session != nil
                             ? "Connected. Joey's last step: \(phoneUse.lastAction.isEmpty ? "none yet" : phoneUse.lastAction)."
                             : "Joey connects when you ask for something. A window shows the phone while he works. It never moves the Mac's mouse, never opens Wallet or Passwords and never types your passcode.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { await phoneUse.refreshPhones() }
    }

    private var canAsk: Bool { store.data.settings.computerUse && tapIn.state != .away }

    private var howPanel: some View {
        Panel("Good to know") {
            VStack(alignment: .leading, spacing: 8) {
                Label("Your iPhone has to be switched on, locked and near the Mac. It can't be woken up if it's turned off.", systemImage: "lock.iphone")
                Label("Using the phone itself pauses the window; lock it again and it comes back.", systemImage: "hand.tap")
                Label("Shortcuts in the window: \u{2318}1 Home Screen, \u{2318}2 App Switcher, \u{2318}3 Spotlight.", systemImage: "keyboard")
                Label("Or just say \u{201C}Hey Joey, on my iPhone, open Maps\u{201D}.", systemImage: "waveform")
            }
            .foregroundStyle(.secondary)
        }
    }

    private func send() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, canAsk else { return }
        request = ""
        note = nil
        IPhoneMirror.ask(text)
    }
}
