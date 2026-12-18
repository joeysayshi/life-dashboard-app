import SwiftUI

/// The Mac itself: how it's doing, its modes and apps, volume, and the power buttons.
struct MacScreen: View {
    @EnvironmentObject var client: LinkClient
    @StateObject private var feed = Feed<MacDTO>("mac.get", every: 3)

    @State private var volume: Double = 50
    @State private var draggingVolume = false
    @State private var busy: String?
    @State private var result: String?
    @State private var problem: String?
    @State private var pendingPower: PowerAction?
    @State private var wakeInfo: PowerInfoDTO? = WakeMac.saved
    @State private var waking = false
    @State private var wakeNote: String?

    enum PowerAction: String, Identifiable {
        case sleep, restart, shutDown, emptyTrash

        var id: String { rawValue }

        var title: String {
            switch self {
            case .sleep: return "Put the \(Words.computer) to sleep?"
            case .restart: return "Restart the \(Words.computer)?"
            case .shutDown: return "Shut the \(Words.computer) down?"
            case .emptyTrash: return Words.isPC ? "Empty the Recycle Bin?" : "Empty the Trash?"
            }
        }

        var detail: String {
            switch self {
            case .sleep: return "Wake it again from this tab (Wake up), as long as this iPhone is on the same Wi-Fi."
            case .restart: return "Anything unsaved on the \(Words.computer) may be lost, and this app can't reach it until Life Dashboard is open again."
            case .shutDown: return "Anything unsaved on the \(Words.computer) may be lost, and it can only be turned back on at the \(Words.computer)."
            case .emptyTrash: return Words.isPC ? "Everything in the Recycle Bin on the PC is deleted for good." : "Everything in the Trash on the Mac is deleted for good."
            }
        }

        var confirm: String {
            switch self {
            case .sleep: return "Sleep"
            case .restart: return "Restart"
            case .shutDown: return "Shut Down"
            case .emptyTrash: return Words.isPC ? "Empty Recycle Bin" : "Empty Trash"
            }
        }
    }

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ConnectionStrip()
                    if let mac = feed.value {
                        GoodnightCard()
                        gauges(mac)
                        MacTimersCard()
                        screenLink(mac)
                        trackpadLink
                        cameraLink
                        workComputerLink
                        modes(mac)
                        sound(mac)
                        actions
                        apps(mac)
                        power
                    } else {
                        Loading(problem: feed.hasLoaded ? feed.problem : nil)
                        // Can't reach it: it may be asleep, so offer to wake it.
                        if feed.hasLoaded && feed.problem != nil { wakeCard }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .pageWash()
            .navigationTitle(feed.value?.name ?? client.macName)
            .refreshable { await feed.refresh() }
            .overlay(alignment: .bottom) {
                if let result {
                    Text(result)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.thinMaterial))
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .alert("That didn't work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .confirmationDialog(pendingPower?.title ?? "", isPresented: Binding(
                get: { pendingPower != nil },
                set: { if !$0 { pendingPower = nil } }
            ), titleVisibility: .visible, presenting: pendingPower) { action in
                Button(action.confirm, role: .destructive) {
                    perform(action.rawValue, label: action.confirm)
                }
                Button("Cancel", role: .cancel) {}
            } message: { action in
                Text(action.detail)
            }
        }
        .polling(feed)
        // While it's awake, learn (and keep) what's needed to wake it later.
        .task(id: feed.value != nil) {
            guard feed.value != nil,
                  let info: PowerInfoDTO = try? await client.call("power.info") else { return }
            WakeMac.remember(info)
            wakeInfo = info
        }
        .onChange(of: feed.value?.volume) { _, fresh in
            if let fresh, !draggingVolume { volume = Double(fresh) }
        }
    }

    // MARK: Doing things

    private func perform(_ action: String, _ extra: [String: JSONValue] = [:], label: String) {
        guard busy == nil else { return }
        busy = label
        Haptics.tap()
        var params = extra
        params["action"] = .string(action)
        Task {
            do {
                let message = try await client.run("mac.do", params, timeout: 45)
                withAnimation { result = message }
                await feed.refresh()
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                withAnimation { result = nil }
            } catch {
                problem = error.localizedDescription
            }
            busy = nil
        }
    }

    // MARK: Sections

    private func gauges(_ mac: MacDTO) -> some View {
        HStack(spacing: 10) {
            gauge("CPU", mac.cpu, detail: uptime(mac.uptime), color: Color(light: 0x2A78D6, dark: 0x3987E5))
            gauge("Memory", mac.memory, detail: "\(mac.memoryUsedGB.trimmed) of \(Int(mac.memoryTotalGB.rounded())) GB",
                  color: Color(light: 0x4A3AA7, dark: 0x9085E9))
            gauge("Disk", mac.disk, detail: "\(Int(mac.diskFreeGB.rounded())) GB free", color: Palette.good)
        }
    }

    private func gauge(_ name: String, _ value: Double, detail: String, color: Color) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Ring(progress: value, color: color, lineWidth: 6)
                Text("\(Int((value * 100).rounded()))%")
                    .font(.stat(15))
            }
            .frame(width: 66, height: 66)
            Text(name)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassCard(18)
    }

    private func uptime(_ seconds: Double) -> String {
        let days = Int(seconds / 86_400)
        if days >= 1 { return "Up \(days) day\(days == 1 ? "" : "s")" }
        let hours = Int(seconds / 3600)
        return hours >= 1 ? "Up \(hours) h" : "Just started"
    }

    /// The iPhone as a trackpad for the computer.
    private var trackpadLink: some View {
        NavigationLink {
            TrackpadScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.and.hand.point.up.left.filled")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trackpad")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                    Text("Use this iPhone as a trackpad and keyboard for the \(Words.computer).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .glassCard(18)
        }
        .buttonStyle(.plain)
    }

    /// A one-time code for using the Mac from a work computer's browser.
    private var workComputerLink: some View {
        NavigationLink {
            WorkComputerScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Work computer")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                    Text("Use the \(Words.computer) full screen from another computer's browser, and see who signed in.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .glassCard(18)
        }
        .buttonStyle(.plain)
    }

    /// The Mac's camera as a security camera: a live look, arm or disarm, and what moved.
    private var cameraLink: some View {
        NavigationLink {
            CameraScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "video.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Security camera")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                    Text("See through the \(Words.computer)'s camera, arm it, and check what moved.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .glassCard(18)
        }
        .buttonStyle(.plain)
    }

    private func screenLink(_ mac: MacDTO) -> some View {
        NavigationLink {
            RemoteScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("See and control the screen")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                    Text(mac.canSeeScreen && mac.canControl
                         ? "Tap to click, type from here."
                         : (Words.isPC
                            ? "The PC can't show its screen or be controlled right now."
                            : "The Mac still needs to allow \(mac.canSeeScreen ? "Accessibility" : "Screen Recording") for Life Dashboard."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .glassCard(18)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func modes(_ mac: MacDTO) -> some View {
        if !mac.modes.isEmpty {
            Card(title: "Modes") {
                ForEach(mac.modes) { mode in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: mode.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 26)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.name)
                                .font(.body.weight(.semibold))
                            Text(mode.summary)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Start") {
                            perform("runMode", ["id": .string(mode.id)], label: mode.name)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(busy != nil)
                    }
                }
            }
        }
    }

    private func sound(_ mac: MacDTO) -> some View {
        Card(title: "Volume", trailing: "\(Int(volume.rounded()))") {
            HStack(spacing: 12) {
                Button {
                    perform("mute", label: "Mute")
                } label: {
                    Image(systemName: "speaker.slash.fill")
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Mute")
                Slider(value: $volume, in: 0...100, step: 1) { editing in
                    draggingVolume = editing
                    if !editing {
                        let level = Int(volume.rounded())
                        Task {
                            do {
                                _ = try await client.run("mac.do", ["action": .string("volume"), "value": .number(Double(level))])
                            } catch {
                                problem = error.localizedDescription
                            }
                            await feed.refresh()
                        }
                    }
                }
                Button {
                    perform("unmute", label: "Unmute")
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Unmute")
            }
        }
    }

    private var actions: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            tile("Lock screen", "lock.fill") { perform("lock", label: "Lock") }
            tile("Sleep display", "moon.fill") { perform("sleepDisplay", label: "Sleep display") }
            tile("Light / dark", "circle.lefthalf.filled") { perform("darkMode", label: "Appearance") }
            tile("Screenshot", "camera.viewfinder") { perform("screenshot", label: "Screenshot") }
        }
    }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .glassCard(14)
        }
        .buttonStyle(.plain)
        .disabled(busy != nil)
    }

    @ViewBuilder
    private func apps(_ mac: MacDTO) -> some View {
        if !mac.apps.isEmpty {
            Card(title: "Apps", trailing: "Tap to open") {
                ForEach(mac.apps) { app in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(app.running ? Palette.good : Color.clear)
                            .overlay(Circle().strokeBorder(app.running ? Color.clear : Color.secondary.opacity(0.4), lineWidth: 1))
                            .frame(width: 9, height: 9)
                        Button {
                            perform("openApp", ["name": .string(app.name)], label: app.name)
                        } label: {
                            Text(app.name)
                                .foregroundStyle(Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if app.running {
                            Button("Quit") {
                                perform("quitApp", ["name": .string(app.name)], label: app.name)
                            }
                            .font(.subheadline)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .disabled(busy != nil)
                }
            }
        }
    }

    /// Shown when the Mac can't be reached: wake it from sleep.
    private var wakeCard: some View {
        Card(title: "Power") {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    wake()
                } label: {
                    Label(waking ? "Waking \(client.macName)…" : "Wake up \(client.macName)", systemImage: "power")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.good)
                .disabled(waking || wakeInfo == nil)
                Text(wakeHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var wakeHint: String {
        if let wakeNote { return wakeNote }
        guard let info = wakeInfo else {
            return "Open this tab once while the \(Words.computer) is awake, and it learns how to wake it from here."
        }
        if info.wakeOnNetwork == false {
            return "\"Wake for network access\" is off on the \(Words.computer). Turn it on in System Settings, Energy, so this can wake it."
        }
        return "Wakes it from sleep when this iPhone is on the same Wi-Fi. A \(Words.computer) that's shut down has to be turned on at the \(Words.computer)."
    }

    private func wake() {
        guard !waking else { return }
        waking = true
        wakeNote = nil
        Haptics.tap()
        Task {
            let awake = await WakeMac.wake()
            waking = false
            if awake {
                Haptics.success()
                wakeNote = nil
                await feed.refresh()
            } else {
                Haptics.warning()
                wakeNote = "It didn't answer. Check \"Wake for network access\" is on (System Settings, Energy), that it's asleep and not shut down, and that this iPhone is on the same Wi-Fi."
            }
        }
    }

    private var power: some View {
        Card(title: "Power") {
            HStack(spacing: 10) {
                powerButton("Sleep", "powersleep", .sleep)
                powerButton("Restart", "restart", .restart)
                powerButton("Shut down", "power", .shutDown)
            }
            Button(role: .destructive) {
                pendingPower = .emptyTrash
            } label: {
                Label(Words.isPC ? "Empty the Recycle Bin" : "Empty the Trash", systemImage: "trash")
                    .font(.subheadline)
            }
            .padding(.top, 2)
            if wakeInfo?.wakeOnNetwork == false {
                Text("To wake it from here after it sleeps, turn on \"Wake for network access\" on the \(Words.computer) (System Settings, Energy).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if wakeInfo != nil {
                Text("Put it to sleep here, and wake it again from this tab when it's asleep.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func powerButton(_ title: String, _ symbol: String, _ action: PowerAction) -> some View {
        Button {
            pendingPower = action
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.track.opacity(0.7)))
            .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
    }
}
