import SwiftUI

// The iPhone app to match full-screen Joey on the Mac (Joey, 21 Nov 2026): the dark cyan Joey look,
// More's pages in folders, and Settings laid out like the Mac's (a row of sections across the top).

// MARK: - The Joey look

enum JoeyLook {
    static let cyan = Color(lookHex: 0x4FD8F5)
    static var isOn: Bool { LookStore.backgroundID == "joey" }

    /// Switches the app to the Joey look once; after that it's a normal choice in Settings.
    @MainActor static func applyOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "look.joeyApplied") else { return }
        defaults.set(true, forKey: "look.joeyApplied")
        AppLook.shared.background = "joey"
        AppLook.shared.accent = "cyan"
    }
}

/// Faint grid lines and a glow from the top, like the HUD on the Mac. Only with the Joey background.
struct JoeyHUDWash: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [JoeyLook.cyan.opacity(0.16), .clear], center: .top, startRadius: 10, endRadius: 520)
            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 34
                var x: CGFloat = 0
                while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                var y: CGFloat = 0
                while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                context.stroke(path, with: .color(JoeyLook.cyan.opacity(0.05)), lineWidth: 0.5)
            }
        }
    }
}

// MARK: - Settings, laid out like the Mac's

struct SettingsScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, account, joey, mac, pages, data, updates
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "General"
            case .account: return "Account"
            case .joey: return Words.assistant
            case .mac: return Words.computer
            case .pages: return "Pages"
            case .data: return "Data"
            case .updates: return "Updates"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .account: return "person.crop.circle"
            case .joey: return "circle.hexagongrid.circle"
            case .mac: return Words.isPC ? "pc" : "desktopcomputer"
            case .pages: return "square.grid.2x2"
            case .data: return "heart.text.square"
            case .updates: return "arrow.triangle.2.circlepath"
            }
        }
    }

    @State private var tab: Tab = .general

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Tab.allCases) { item in
                        Button {
                            Haptics.tap()
                            tab = item
                        } label: {
                            Label(item.title, systemImage: item.symbol)
                                .font(.subheadline.weight(tab == item ? .semibold : .regular))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Capsule().fill(tab == item ? Color.accentColor.opacity(0.22) : Color.clear))
                                .foregroundStyle(tab == item ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(Capsule().fill(Palette.card))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            Group {
                switch tab {
                case .general: GeneralSettings()
                case .account: AccountSettings()
                case .joey: JoeySettings()
                case .mac: ConnectionSettings()
                case .pages: PagesSettings()
                case .data: DataSettings()
                case .updates: UpdateSettings()
                }
            }
            .scrollContentBackground(.hidden)
        }
        .pageWash()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var look = AppLook.shared

    var body: some View {
        List {
            Section("You") {
                TextField("Your name", text: $look.name)
                    .textContentType(.givenName)
                Text("Used for the greeting on Today. Leave it empty to use the name from the \(Words.computer).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Joey look", isOn: Binding(
                    get: { look.background == "joey" },
                    set: { on in
                        look.background = on ? "joey" : "system"
                        if on { look.accent = "cyan" }
                    }))
            } footer: {
                Text("The dark, glowing look of full-screen Joey on the \(Words.computer).")
            }
            Section {
                Toggle("Sounds and haptics", isOn: Binding(get: { Haptics.isOn }, set: { Haptics.isOn = $0; look.objectWillChange.send() }))
            } footer: {
                Text("Clicks, whooshes and buzzes you can feel for taps, and when \(Words.assistant) wakes and finishes. Sounds follow the ring/silent switch.")
            }
            Section("Background") {
                Swatches(list: LookColors.backgrounds, selected: look.background) { look.background = $0 }
            }
            Section("Accent colour") {
                Swatches(list: LookColors.accents, selected: look.accent) { look.accent = $0 }
            }
        }
    }
}

private struct JoeySettings: View {
    @ObservedObject private var speaker = Speaker.shared
    @ObservedObject private var live = JoeyLive.shared

    var body: some View {
        List {
            Section {
                Toggle("Speak replies", isOn: $speaker.speakReplies)
            } footer: {
                Text("\(Words.assistant) reads answers out loud on this iPhone.")
            }
            Section {
                Toggle("Smart answers", isOn: Binding(get: { PhoneBrain.smart }, set: { PhoneBrain.smart = $0; speaker.objectWillChange.send() }))
                Toggle("Show on the Lock Screen while working", isOn: Binding(get: { JoeyLive.isOn }, set: { JoeyLive.isOn = $0; speaker.objectWillChange.send() }))
                Button("Try the Live Activity") { JoeyLive.shared.tryIt() }
                if let problem = live.problem {
                    Text(problem).font(.footnote).foregroundStyle(Palette.warn)
                }
            } header: {
                Text("Without the \(Words.computer)")
            } footer: {
                Text("When your \(Words.computer) can't be reached, \(Words.assistant) answers on this iPhone through your account. Smart answers sends questions to the smartest model (Opus); commands always use the quick one. The Lock Screen and Dynamic Island show him thinking and talking.")
            }
            Section {
                Toggle("\(Words.computer) timers on the Lock Screen", isOn: Binding(get: { MacTimerLive.isOn }, set: {
                    MacTimerLive.isOn = $0
                    if !$0 { MacTimerLive.sync([]) }
                    speaker.objectWillChange.send()
                }))
            } footer: {
                Text("While one of \(Words.assistant)'s timers runs on the \(Words.computer), its countdown shows on the Lock Screen and in the Dynamic Island. It updates whenever this app sees the timers.")
            }
            Section {
                LabeledContent("Name", value: Words.assistant)
            } footer: {
                Text("Change the name, personality and voice on the \(Words.computer), in Settings, \(Words.assistant).")
            }
        }
    }
}

/// The connection to the computer, including reaching it from anywhere.
struct ConnectionSettings: View {
    @EnvironmentObject var client: LinkClient
    @State private var confirmUnpair = false
    @State private var newAddress = ""
    @State private var adding = false
    @State private var note: String?
    @State private var anywhere: AnywhereDTO?
    /// Whether the Mac answers through Tailscale right now (nil: no Tailscale address known yet).
    @State private var tailscaleOK: Bool?

    var body: some View {
        List {
            Section {
                LabeledContent(Words.computer, value: client.macName)
                LabeledContent("Status", value: statusText)
                if let host = client.workingHost {
                    LabeledContent("Reached through", value: route(host))
                }
            } header: {
                Text("Connection")
            }

            Section {
                LabeledContent("Home Wi-Fi", value: "Automatic")
                LabeledContent("Tailscale", value: tailscaleText)
                if tailscaleOK == false && client.reach != .connected {
                    Button {
                        openTailscale()
                    } label: {
                        Label("Connect Tailscale", systemImage: "network.badge.shield.half.filled")
                    }
                }
                LabeledContent("Away relay", value: anywhere.map { $0.relay ? "On" : "Off" } ?? "–")
                LabeledContent("Screen while away", value: anywhere.map { $0.awayScreen ? "Allowed" : "Off" } ?? "–")
            } header: {
                Text("From anywhere")
            } footer: {
                Text("Away from home this app reaches your \(Words.computer) through Tailscale (install the Tailscale app on this iPhone and sign in with the same account), or the away relay if Tailscale is off. Everything is sealed with this phone's key either way.")
            }

            Section {
                HStack {
                    TextField("Another address for the \(Words.computer)", text: $newAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    if adding {
                        ProgressView()
                    } else {
                        Button("Add") { add() }
                            .disabled(newAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                Button("Unpair this iPhone", role: .destructive) { confirmUnpair = true }
            }
        }
        .task {
            anywhere = try? await client.call("anywhere.hosts", as: AnywhereDTO.self, timeout: 10)
            tailscaleOK = await client.tailscaleReachable()
        }
        .refreshable {
            tailscaleOK = await client.tailscaleReachable()
        }
        .confirmationDialog("Unpair this iPhone from \(client.macName)?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair", role: .destructive) { client.unpair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll need to scan a new code on the \(Words.computer) to use this app again.")
        }
    }

    private var tailscaleText: String {
        switch tailscaleOK {
        case true?: return "Reachable now"
        case false?: return "Not reachable (is Tailscale on?)"
        case nil: return anywhere?.tailscale == nil && client.tailscaleHosts.isEmpty ? "Not set up on the \(Words.computer)" : "Checking…"
        }
    }

    /// Opens the Tailscale app (iOS doesn't let other apps switch its VPN on), or its App Store page.
    private func openTailscale() {
        UIApplication.shared.open(URL(string: "tailscale://")!) { opened in
            if !opened { UIApplication.shared.open(URL(string: "https://apps.apple.com/app/tailscale/id1470499037")!) }
        }
    }

    private func route(_ host: String) -> String {
        if host == AwayRelay.host { return "Away relay" }
        if host.hasSuffix(".ts.net") || host.hasPrefix("100.") { return "Tailscale (\(host))" }
        return "Home network (\(host))"
    }

    private var statusText: String {
        switch client.reach {
        case .connected: return "Connected"
        case .unreachable: return "Can't reach it"
        case .refused: return "No longer paired"
        case .unknown: return "Not checked yet"
        }
    }

    private func add() {
        let address = newAddress
        adding = true
        note = nil
        Task {
            let worked = await client.addHost(address)
            adding = false
            if worked {
                newAddress = ""
                note = "Added. Life Dashboard answered at that address."
            } else {
                note = "Life Dashboard didn't answer at that address, so it wasn't added."
            }
        }
    }
}

private struct PagesSettings: View {
    @ObservedObject private var layout = HubLayout.shared
    @ObservedObject private var pages = MyPages.shared
    @State private var making = false

    var body: some View {
        List {
            Section {
                ForEach(layout.order, id: \.self) { page in
                    HStack(spacing: 12) {
                        Image(systemName: page.info.symbol)
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(lookHex: page.info.color)))
                        Text(page.info.title)
                        Spacer()
                        Toggle("", isOn: Binding(get: { !layout.hidden.contains(page) }, set: { layout.set(page, shown: $0) }))
                            .labelsHidden()
                    }
                }
                .onMove { layout.move(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("Pages on More")
                    Spacer()
                    EditButton().font(.caption)
                }
            } footer: {
                Text("Switch pages off to hide them from their folders. Tap Edit to change the order inside each folder.")
            }

            Section {
                ForEach(pages.pages) { page in
                    NavigationLink {
                        MyPageEditor(pageID: page.id)
                    } label: {
                        Label(page.title, systemImage: page.symbol)
                    }
                }
                .onDelete { pages.remove(at: $0) }
                Button {
                    making = true
                } label: {
                    Label("Make a page", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Your own pages")
            } footer: {
                Text("Describe a page (\u{201C}YouTube, Netflix, lock my Mac, volume 30\u{201D}) and it's built straight away from buttons, links and notes. Swipe to delete.")
            }
        }
        .sheet(isPresented: $making) { MakePageSheet() }
    }
}

private struct DataSettings: View {
    @EnvironmentObject var health: HealthSync

    var body: some View {
        List {
            Section {
                LabeledContent("Apple Health") {
                    Text(!health.isAvailable ? "Not on this device" : (health.isOn ? (health.isSyncing ? "Sending…" : "Automatic") : "Waiting for permission"))
                }
                if let problem = health.problem {
                    Text(problem).font(.footnote).foregroundStyle(Palette.warn)
                }
            } footer: {
                Text("Steps and sleep go to your \(Words.computer) by themselves whenever you open the app. To stop it, turn Life Dashboard off in the Health app, under Sharing, Apps.")
            }
        }
    }
}

private struct UpdateSettings: View {
    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–")
            } footer: {
                Text("Your \(Words.computer) builds and installs new versions of this app by itself whenever its code changes, while the iPhone is nearby and unlocked.")
            }
        }
    }
}

/// Colour swatches (Settings, General).
private struct Swatches: View {
    var list: [LookColors.Swatch]
    var selected: String
    var pick: (String) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 14) {
            ForEach(list) { swatch in
                Button {
                    Haptics.tap()
                    pick(swatch.id)
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            if swatch.id == "system" {
                                Circle().fill(LinearGradient(colors: [.white, .black], startPoint: .leading, endPoint: .trailing))
                            } else {
                                Circle().fill(Color(lookHex: swatch.hex))
                            }
                            if swatch.id == "joey" {
                                Circle().stroke(JoeyLook.cyan, lineWidth: 2).padding(6)
                            }
                            Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1)
                            if swatch.id == selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(swatch.dark || swatch.id == "system" ? .white : .black)
                            }
                        }
                        .frame(width: 42, height: 42)
                        Text(swatch.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}
