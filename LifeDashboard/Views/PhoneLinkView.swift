import SwiftUI

/// Settings for the iPhone companion app: switch the link on or off, pair a phone, remove one.
struct PhoneSettings: View {
    @EnvironmentObject var link: PhoneLink
    @State private var showPairing = false
    @State private var showBrowserPairing = false
    @State private var projectMissing = false

    private var confirmed: [PairedDevice] {
        link.devices.filter { $0.confirmed && !$0.isBrowser }
    }

    private var browsers: [PairedDevice] {
        link.devices.filter { $0.confirmed && $0.isBrowser }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Let paired devices connect", isOn: Binding(
                    get: { link.status != .off },
                    set: { link.setOn($0) }
                ))
                LabeledContent("Status") {
                    Text(PhoneLinkText.status(link))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Let them see and control the screen", isOn: Binding(
                    get: { link.allowsScreen },
                    set: { link.allowsScreen = $0 }
                ))
                Toggle("Let them see the security camera and arm it", isOn: Binding(
                    get: { link.allowsCamera },
                    set: { link.allowsCamera = $0 }
                ))
            }
            RemoteRelaySection()
            Section {
                Toggle("Use the Mac from my iPhone while I'm away", isOn: Binding(
                    get: { PhoneAnywhere.awayScreen },
                    set: { PhoneAnywhere.awayScreen = $0; link.objectWillChange.send() }
                ))
                LabeledContent("Tailscale", value: PhoneAnywhere.tailscaleName ?? "Not found on this Mac")
            } header: {
                Text("From anywhere")
            } footer: {
                Text("The iPhone tries your home network, then Tailscale (if it's on the phone), then the relay above. With the switch on, the phone can see and control the screen while Tap In has locked the Mac: the lock stays on this screen and lets clicks through until 2 minutes after the phone's last request. Tap In stays Away and the phone still can't tap in.")
            }

            ScreenShareSettings()

            Section("Paired iPhones") {
                if confirmed.isEmpty {
                    Text("None yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(confirmed) { device in
                    HStack {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name)
                            Text(PhoneLinkText.lastSeen(device))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", role: .destructive) {
                            link.remove(device.id)
                        }
                    }
                }
                Button("Pair an iPhone…") {
                    showPairing = true
                }
            }
            Section("Web page") {
                Text("See this Mac's screen, click and type from any web browser, on a phone, tablet or another computer. Nothing to install: pair a browser once and keep the page bookmarked.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(browsers) { device in
                    HStack {
                        Image(systemName: "globe")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name)
                            Text(PhoneLinkText.lastSeen(device))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", role: .destructive) {
                            link.remove(device.id)
                        }
                    }
                }
                Button("Pair a browser…") {
                    showBrowserPairing = true
                }
                .disabled(!link.allowsScreen)
                if !link.allowsScreen {
                    Text("Switch on the screen setting above first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                RemoteDueSettings()
                RemoteGoodnightSettings()
            }
            Section("Getting the app onto your iPhone") {
                Text("The iPhone app is installed from Xcode. Plug your iPhone into this Mac, open the project, choose your Apple ID as the Team under Signing & Capabilities, pick your iPhone at the top of the Xcode window, and press Run.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open the iPhone project in Xcode") {
                        projectMissing = !PhoneLink.openPhoneProject()
                    }
                    if projectMissing {
                        Text("It isn't at \(PhoneLink.phoneProject.path).")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Text("The iPhone app and the web page talk to this Mac directly, over your Wi-Fi or a VPN. Everything they send and receive is encrypted with a key that only this Mac and that one device hold. Remove a device here and it can no longer connect. A paired browser can see and control the screen and nothing else. macOS may ask once whether Life Dashboard can accept incoming connections; it needs that to hear them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showPairing) {
            PairingSheet()
                .sharedObjects()
        }
        .sheet(isPresented: $showBrowserPairing) {
            BrowserPairingSheet()
                .sharedObjects()
        }
    }
}

enum PhoneLinkText {
    /// How an address is described in the browser pairing window.
    static func describe(host: String, kind: PhoneLink.HostKind) -> String {
        switch kind {
        case .name: return "\(host)  (this network, by name)"
        case .home: return "\(host)  (this network)"
        case .vpn: return "\(host)  (VPN, such as Tailscale)"
        case .carrier: return "\(host)  (mobile broadband)"
        case .other: return host
        }
    }

    static func status(_ link: PhoneLink) -> String {
        switch link.status {
        case .off: return "Off"
        case .starting: return "Starting"
        case .listening: return "Listening on port \(String(link.port))"
        case .failed(let why): return why
        }
    }

    static func lastSeen(_ device: PairedDevice) -> String {
        guard let seen = device.lastSeen else { return "Never connected" }
        if Date().timeIntervalSince(seen) < 120 { return "Connected just now" }
        return "Last connected \(Day.relativePhrase(seen)) at \(seen.formatted(date: .omitted, time: .shortened))"
    }
}

/// Shows the pairing code for one phone, and reports when that phone has connected.
struct PairingSheet: View {
    @EnvironmentObject var link: PhoneLink
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                Text(link.offerWasAccepted ? "Paired" : "Pair your iPhone")
                    .font(.display(26))

                if link.offerWasAccepted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Theme.good)
                        .padding(.vertical, 30)
                    Text("\(pairedName) is connected. You can close this.")
                        .foregroundStyle(.secondary)
                } else if let offer = link.offer {
                    Text("Open Life Dashboard on your iPhone, tap Scan the code, and point it here. The phone needs to be on the same Wi-Fi as this Mac.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let image = PhoneLink.qrImage(for: offer.encoded()) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 250, height: 250)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                            .accessibilityLabel("Pairing code")
                    }
                    if case .failed(let why) = link.status {
                        Label(why, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Waiting for your iPhone")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("This code is a key to this Mac. Don't share a photo of it. It stops working when you close this window.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView()
                        .padding(40)
                }
            }
            .padding(24)

            Divider()
            HStack {
                if !link.offerWasAccepted, let offer = link.offer {
                    Button(copied ? "Copied" : "Copy the code instead") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(offer.encoded(), forType: .string)
                        copied = true
                    }
                    .help("For pasting into the iPhone app when the camera can't be used")
                }
                Spacer()
                Button(link.offerWasAccepted ? "Done" : "Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 460)
        .onAppear {
            link.beginPairing()
        }
        .onChange(of: link.offer == nil) { _, gone in
            // The phone this window was for has been removed again, so there is nothing left to show.
            if gone { dismiss() }
        }
        .onDisappear {
            // The code shouldn't linger on the clipboard once pairing is over.
            if let offer = link.offer, NSPasteboard.general.string(forType: .string) == offer.encoded() {
                NSPasteboard.general.clearContents()
            }
            link.endPairing()
        }
    }

    private var pairedName: String {
        guard let offer = link.offer else { return "Your iPhone" }
        return link.devices.first { $0.id == offer.device }?.name ?? "Your iPhone"
    }
}

/// Shows the link, as a QR code, that pairs one web browser with this Mac's screen.
struct BrowserPairingSheet: View {
    @EnvironmentObject var link: PhoneLink
    @Environment(\.dismiss) private var dismiss

    private static let other = "other"

    @State private var hosts: [(host: String, kind: PhoneLink.HostKind)] = []
    @State private var choice = ""
    @State private var custom = ""
    @State private var copiedLink: String?

    private var host: String {
        choice == BrowserPairingSheet.other ? custom : choice
    }

    private var address: String? {
        link.browserLink(host: host)
    }

    private var hasVPN: Bool {
        hosts.contains { $0.kind == .vpn }
    }

    private var chosenKind: PhoneLink.HostKind {
        hosts.first { $0.host == choice }?.kind ?? .other
    }

    private var reachNote: String {
        if choice == BrowserPairingSheet.other {
            return "Type a name or address that the other device can use to reach this Mac, such as its VPN name."
        }
        switch chosenKind {
        case .vpn:
            return "Works anywhere, at home or away, whenever the other device has the same VPN switched on."
        case .name, .home:
            return hasVPN
                ? "Works while the other device is on the same network as this Mac. To use it away from home, choose the VPN address instead."
                : "Works while the other device is on the same network as this Mac. To use it away from home, install a VPN such as Tailscale on this Mac and on that device, then open this window again and choose its address."
        case .carrier:
            return "This is the address a mobile carrier gave this Mac. Other devices can't normally reach it, at home or away. Choose another address."
        case .other:
            return "Works wherever the other device can reach this address."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                Text(link.offerWasAccepted ? "Paired" : "Pair a browser")
                    .font(.display(26))

                if link.offerWasAccepted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Theme.good)
                        .padding(.vertical, 30)
                    Text("\(pairedName) is connected. Bookmark the page there to come back to it. You can close this.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else if link.offer != nil {
                    Text("Point the camera of the phone, tablet or computer you want to use at this code, or copy the link and open it there. The page shows this Mac's screen and lets you click and type.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Address in the link", selection: $choice) {
                            ForEach(hosts, id: \.host) { entry in
                                Text(PhoneLinkText.describe(host: entry.host, kind: entry.kind)).tag(entry.host)
                            }
                            Text("Another address…").tag(BrowserPairingSheet.other)
                        }
                        .pickerStyle(.radioGroup)
                        if choice == BrowserPairingSheet.other {
                            TextField("Name or address", text: $custom)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                        }
                        Text(reachNote)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let address, let image = PhoneLink.qrImage(for: address) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 230, height: 230)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                            .accessibilityLabel("Pairing link as a code")
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.track)
                            .frame(width: 258, height: 258)
                            .overlay {
                                Text("Enter an address to make the code.")
                                    .foregroundStyle(.secondary)
                            }
                    }
                    if case .failed(let why) = link.status {
                        Label(why, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Waiting for the browser")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("This code is a key to this Mac's screen, mouse and keyboard. Don't share a photo of it. It stops working when you close this window, unless a browser has used it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView()
                        .padding(40)
                }
            }
            .padding(24)

            Divider()
            HStack {
                if !link.offerWasAccepted, let address {
                    Button(copiedLink == address ? "Copied" : "Copy the link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address, forType: .string)
                        copiedLink = address
                    }
                    .help("For opening on the other device when its camera can't be used")
                }
                Spacer()
                Button(link.offerWasAccepted ? "Done" : "Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 480)
        .onAppear {
            hosts = PhoneLink.hostChoices()
            // A VPN address works everywhere, so it is offered first when there is one.
            let vpn = hosts.first(where: { $0.kind == .vpn })
            let home = hosts.first(where: { $0.kind == .home })
            choice = (vpn ?? home ?? hosts.first)?.host ?? BrowserPairingSheet.other
            link.beginPairing(browser: true)
        }
        .onChange(of: link.offer == nil) { _, gone in
            // The browser this window was for has been forgotten again, so there is nothing left to show.
            if gone { dismiss() }
        }
        .onDisappear {
            // The link shouldn't linger on the clipboard once pairing is over.
            if let copiedLink, NSPasteboard.general.string(forType: .string) == copiedLink {
                NSPasteboard.general.clearContents()
            }
            link.endPairing()
        }
    }

    private var pairedName: String {
        guard let offer = link.offer else { return "The browser" }
        return link.devices.first { $0.id == offer.device }?.name ?? "The browser"
    }
}

/// Use this Mac from a work computer's browser (Services/ScreenShare.swift).
struct ScreenShareSettings: View {
    @ObservedObject private var share = ScreenShare.shared
    @State private var on = ScreenShare.isOn
    @State private var away = ScreenShare.whileAway
    @State private var alert = ScreenShare.alertOnStart
    @State private var keepAwake = ScreenShare.keepAwake
    @State private var atLogin = ScreenShare.openAtLogin

    var body: some View {
        Section {
            Toggle("Use this Mac from a work computer", isOn: $on)
                .onChange(of: on) { _, value in ScreenShare.isOn = value }
            if on {
                Toggle("Also while I'm away", isOn: $away)
                    .onChange(of: away) { _, value in ScreenShare.whileAway = value }
                Toggle("Send a Tap In alert for each session and wrong password", isOn: $alert)
                    .onChange(of: alert) { _, value in ScreenShare.alertOnStart = value }
                Toggle("Keep the Mac awake so it can be reached", isOn: $keepAwake)
                    .onChange(of: keepAwake) { _, value in ScreenShare.keepAwake = value }
                Toggle("Open Life Dashboard when I log in", isOn: $atLogin)
                    .onChange(of: atLogin) { _, value in
                        ScreenShare.openAtLogin = value
                        atLogin = ScreenShare.openAtLogin
                    }
                if share.connected {
                    HStack {
                        Label("A browser is using this Mac now", systemImage: "display")
                        Spacer()
                        Button("End it") { ScreenShare.shared.end("Ended on the Mac.") }
                    }
                }
                if let latest = share.log.first {
                    LabeledContent("Last", value: "\(latest.started.formatted(date: .abbreviated, time: .shortened)): \(latest.note)")
                }
            }
        } header: {
            Text("From a work computer")
        } footer: {
            Text("Open \(ScreenShare.site) in any browser and type this Mac's password. The picture and your keyboard and mouse go straight between the two computers, encrypted. Five wrong passwords in an hour and the Mac refuses every browser for an hour; each one sends a Tap In alert if that's on. A session ends after 5 minutes without use. While you're away the lock stays on this screen and Tap In stays Away, as for the iPhone. Needs Screen Recording and Accessibility, which Life Dashboard already has for Joey.")
        }
    }
}
