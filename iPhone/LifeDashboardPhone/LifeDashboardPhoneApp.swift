import SwiftUI
import SafariServices

@main
struct LifeDashboardPhoneApp: App {
    @StateObject private var client = LinkClient.shared
    @StateObject private var health = HealthSync.shared
    @StateObject private var speaker = Speaker.shared
    @StateObject private var account = PhoneAccount.shared

    init() {
        MainActor.assumeIsolated {
            JoeyLive.shared.cleanUp()
            // Security camera notifications: the background check has to be registered at launch.
            CameraAlerts.shared.setUp()
            if LinkClient.shared.isPaired {
                // Find My: picks up background location updates if sharing is on.
                _ = PhoneLocator.shared
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(client)
                .environmentObject(health)
                .environmentObject(speaker)
                .environmentObject(account)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var client: LinkClient
    @EnvironmentObject var health: HealthSync
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var look = AppLook.shared
    @ObservedObject private var account = PhoneAccount.shared
    @State private var booted = false

    var body: some View {
        Group {
            // Paired with a Mac, or signed in to the account (which works with the Mac off).
            if client.isPaired || account.isSignedIn {
                MainTabs()
                    .overlay {
                        if !booted && JoeyLook.isOn { BootOverlay(done: $booted) }
                    }
            } else {
                PairingScreen()
            }
        }
        // "Talk to Joey" from a widget, the control or the Action Button.
        .onOpenURL { url in
            switch url.host {
            case "talk":
                _ = JoeyRequest.takeListen()
                JoeyNav.shared.talk()
            case "joey": JoeyNav.shared.tab = JoeyNav.joeyTab
            case "today": JoeyNav.shared.tab = 0
            case "add": JoeyNav.shared.addTask()
            default: break
            }
        }
        .sheet(item: Binding(get: { account.signInPage.map(SignInPage.init) }, set: { if $0 == nil { account.signInPage = nil } })) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
        // Your colours (More, Settings).
        .tint(LookStore.accentColor)
        .preferredColorScheme(LookStore.scheme)
        .onChange(of: scenePhase) { _, phase in
            CameraAlerts.shared.foreground(phase == .active && client.isPaired)
            PhoneStore.shared.foreground(phase == .active)
            MacStatus.shared.foreground(phase == .active)
            if phase == .active {
                if JoeyRequest.takeListen() { JoeyNav.shared.talk() }
                Task { await account.refresh() }
            }
            if phase == .active, client.isPaired {
                client.refreshRoute()
                PhoneLocator.shared.refreshNow()
                Task { await health.syncIfDue() }
            }
        }
        .task {
            JoeyLook.applyOnce()
            PhoneStore.shared.foreground(scenePhase == .active)
            MacStatus.shared.foreground(scenePhase == .active)
            if JoeyRequest.takeListen() { JoeyNav.shared.talk() }
            if client.isPaired {
                client.refreshRoute()
                CameraAlerts.shared.foreground(scenePhase == .active)
                // Apple Health is automatic: asked once, then steps and sleep go across on every open.
                if health.isAvailable && !health.isOn && !UserDefaults.standard.bool(forKey: "health.autoAsked") {
                    UserDefaults.standard.set(true, forKey: "health.autoAsked")
                    await health.turnOn()
                }
                await health.syncIfDue()
            }
        }
    }
}

struct MainTabs: View {
    @ObservedObject private var nav = JoeyNav.shared

    var body: some View {
        TabView(selection: $nav.tab) {
            TodayScreen(talk: nav.talk)
                .withJoeyStrip()
                .tabItem { Label("Mission", systemImage: "scope") }
                .tag(0)
            AssistantScreen()
                .withJoeyStrip()
                .tabItem { Label(Words.assistant, systemImage: "circle.hexagongrid.circle.fill") }
                .tag(1)
            MacScreen()
                .withJoeyStrip()
                .tabItem { Label(Words.computer, systemImage: Words.isPC ? "pc" : "desktopcomputer") }
                .tag(2)
            MusicScreen()
                .withJoeyStrip()
                .tabItem { Label("Music", systemImage: "music.note") }
                .tag(3)
            MoreScreen()
                .withJoeyStrip()
                .tabItem { Label("More", systemImage: "ellipsis.circle.fill") }
                .tag(4)
        }
        .sensoryFeedback(.selection, trigger: nav.tab)
    }
}

extension View {
    /// Joey's live core and the Mac's status, across the top of a tab.
    func withJoeyStrip() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            JoeyStrip { JoeyNav.shared.talk() }
        }
    }
}

/// The account's sign-in page, in a Safari sheet inside the app.
struct SignInPage: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}


/// A strip across the top of a screen when the Mac can't be reached or has unpaired this phone.
struct ConnectionStrip: View {
    @EnvironmentObject var client: LinkClient

    var body: some View {
        switch client.reach {
        case .unreachable where PhoneAccount.shared.isSignedIn:
            strip("Can't reach \(client.macName) right now. Your list, habits, journal and \(Words.assistant) still work from your account.",
                  symbol: "icloud.fill", color: HUD.cyan)
        case .unreachable:
            strip("Can't reach \(client.macName). Is it awake with Life Dashboard open? Away from home, turn on Tailscale on this iPhone.",
                  symbol: "wifi.exclamationmark", color: Palette.ember)
        case .refused where !client.isPaired:
            EmptyView()
        case .refused:
            strip("\(client.macName) no longer accepts this iPhone. Pair again from More.",
                  symbol: "lock.slash.fill", color: Palette.warn)
        default:
            EmptyView()
        }
    }

    private func strip(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassCard(14)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.5), lineWidth: 1))
    }
}

struct SafariView: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
