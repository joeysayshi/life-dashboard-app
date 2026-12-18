import SwiftUI
import AuthenticationServices
import CryptoKit

/// Settings, Account: the Life Dashboard account (so the app works with the Mac off), its sync,
/// Google on this iPhone (Gmail and Google Home), weather and the widgets' Google Home buttons.
struct AccountSettings: View {
    @ObservedObject private var account = PhoneAccount.shared
    @ObservedObject private var store = PhoneStore.shared
    @ObservedObject private var google = GooglePhoneSignIn.shared
    @State private var weatherHere = PhoneWeather.usePhoneLocation

    var body: some View {
        List {
            Section {
                if account.isSignedIn {
                    LabeledContent("Signed in as", value: account.email ?? "…")
                    LabeledContent("Joey credit", value: account.balanceText)
                    LabeledContent("Synced") {
                        if store.syncing {
                            ProgressView()
                        } else {
                            Text(store.lastSynced.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Not yet")
                        }
                    }
                    if let problem = store.problem {
                        Text(problem).font(.footnote).foregroundStyle(Palette.warn)
                    }
                    Button("Sync now") { Task { await store.sync() } }
                    Button("Account page") { account.signInPage = PhoneAccount.server }
                    Button("Sign out", role: .destructive) { account.signOut() }
                } else {
                    Button {
                        account.signIn()
                    } label: {
                        Label(account.isSigningIn ? "Waiting for the sign-in…" : "Sign in to Life Dashboard", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .disabled(account.isSigningIn)
                    if account.isSigningIn {
                        Button("Cancel", role: .cancel) { account.cancelSignIn() }
                    }
                }
                if let problem = account.problem {
                    Text(problem).font(.footnote).foregroundStyle(Palette.warn)
                }
            } header: {
                Text("Life Dashboard account")
            } footer: {
                Text("The same account as on your \(Words.computer). Signed in, your list, habits, journal and check-in work on this iPhone with the \(Words.computer) off, and sync through the account (each change joins the other side's, item by item). \(Words.assistant) answers here through the account too, using your Joey credit.")
            }

            Section {
                if google.connected {
                    LabeledContent("Connected", value: GoogleCore.email ?? "Google")
                    Button("Disconnect Google", role: .destructive) { google.disconnect() }
                } else {
                    TextField("iOS client ID (…apps.googleusercontent.com)", text: $google.clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    GoogleConnectButton()
                }
                if let problem = google.problem {
                    Text(problem).font(.footnote).foregroundStyle(Palette.warn)
                }
            } header: {
                Text("Google on this iPhone")
            } footer: {
                Text("For Mail (read-only) and Google Home without the \(Words.computer). Needs, once, an iOS sign-in client in the same Google Cloud project as the \(Words.computer)'s: console.cloud.google.com, APIs & Services, Credentials, Create credentials, OAuth client ID, Application type iOS, Bundle ID com.example.LifeDashboardPhone, Create. Paste its Client ID here and press Connect. Unlocking, opening garages and disarming are never sent to Google Home from here.")
            }

            Section {
                Toggle("Use this iPhone's location for weather", isOn: $weatherHere)
                    .onChange(of: weatherHere) { _, on in
                        PhoneWeather.usePhoneLocation = on
                        Task { await PhoneWeather.shared.refresh() }
                    }
            } header: {
                Text("Weather")
            } footer: {
                Text("With the \(Words.computer) out of reach, the weather comes straight from Open-Meteo for the city set on the \(Words.computer). On: for where this iPhone is instead (only rounded coordinates are sent).")
            }

            WidgetButtonsSection()
        }
    }
}

/// Which Google Home commands the Weather and Home widget shows (up to four).
private struct WidgetButtonsSection: View {
    @ObservedObject private var store = PhoneStore.shared
    @State private var chosen = Set(WidgetSnapshot.load().homeButtons.map(\.id))

    private var choices: [WidgetSnapshot.HomeButton] {
        store.homeDevices.flatMap { device -> [WidgetSnapshot.HomeButton] in
            let symbol = Self.symbol(device.kind)
            if device.kind == "routine" {
                return [.init(id: device.id + ".run", title: device.name, command: device.name, symbol: symbol)]
            }
            return [.init(id: device.id + ".on", title: "\(device.name) on", command: "turn on the \(device.name)", symbol: symbol),
                    .init(id: device.id + ".off", title: "\(device.name) off", command: "turn off the \(device.name)", symbol: symbol)]
        }
    }

    var body: some View {
        Section {
            if choices.isEmpty {
                Text("Your Google Home board syncs from the \(Words.computer) (full-screen Joey, Home). Nothing on it yet.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(choices) { button in
                Button {
                    toggle(button)
                } label: {
                    HStack {
                        Label(button.title, systemImage: button.symbol)
                            .foregroundStyle(Color.primary)
                        Spacer()
                        if chosen.contains(button.id) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
                .disabled(!chosen.contains(button.id) && chosen.count >= 4)
            }
        } header: {
            Text("Widget buttons")
        } footer: {
            Text("Pick up to four for the Weather and Home widget. They work from the Home Screen without opening the app, once Google is connected above.")
        }
    }

    private func toggle(_ button: WidgetSnapshot.HomeButton) {
        Haptics.select()
        if chosen.contains(button.id) { chosen.remove(button.id) } else if chosen.count < 4 { chosen.insert(button.id) }
        let picked = choices.filter { chosen.contains($0.id) }
        WidgetSnapshot.update { $0.homeButtons = picked }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "light": return "lightbulb.fill"
        case "plug": return "poweroutlet.type.i.fill"
        case "fan": return "fan.fill"
        case "thermostat": return "thermometer.medium"
        case "tv": return "tv.fill"
        case "speaker": return "hifispeaker.fill"
        case "blinds": return "blinds.horizontal.closed"
        case "routine": return "sparkles"
        default: return "house.fill"
        }
    }
}

// MARK: - Google sign-in on the phone

/// Signs in to Google with the iOS client (no secret; PKCE), asking for Gmail read-only and Google
/// Assistant. The refresh token goes to the App Group keychain (GoogleCore), for the widgets too.
@MainActor
final class GooglePhoneSignIn: ObservableObject {
    static let shared = GooglePhoneSignIn()

    @Published var clientID = GoogleCore.clientID { didSet { GoogleCore.clientID = clientID } }
    @Published private(set) var connected = GoogleCore.isSignedIn
    @Published private(set) var working = false
    @Published var problem: String?

    func connect(using session: WebAuthenticationSession) async {
        problem = nil
        guard let scheme = GoogleCore.redirectScheme else {
            problem = "That doesn't look like an iOS client ID. It ends in .apps.googleusercontent.com."
            return
        }
        working = true
        defer { working = false }
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let redirect = "\(scheme):/oauth2redirect"
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: GoogleCore.clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleCore.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        do {
            let back = try await session.authenticate(using: parts.url!, callbackURLScheme: scheme)
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let code = items.first(where: { $0.name == "code" })?.value else {
                problem = "Google didn't give access. Try again and allow both Gmail and Google Assistant."
                return
            }
            try await GoogleCore.finishSignIn(code: code, verifier: verifier, redirect: redirect)
            connected = true
            Haptics.success()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    func disconnect() {
        GoogleCore.signOut()
        connected = false
    }

    private static func randomString(_ length: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in letters[Int.random(in: 0..<letters.count)] })
    }
}

private struct GoogleConnectButton: View {
    @Environment(\.webAuthenticationSession) private var session
    @ObservedObject private var google = GooglePhoneSignIn.shared

    var body: some View {
        Button {
            Task { await google.connect(using: session) }
        } label: {
            Label(google.working ? "Connecting…" : "Connect Google", systemImage: "g.circle.fill")
        }
        .disabled(google.working || google.clientID.isEmpty)
    }
}
