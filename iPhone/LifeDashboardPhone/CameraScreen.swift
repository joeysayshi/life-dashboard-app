import AVKit
import SwiftUI
import UIKit

/// The Mac's security camera: a live look (each new picture is asked for as soon as the last
/// one arrives, up to about 12 a second), listening and talking, the alarm, recording a clip,
/// arming and disarming, and the photos and clips it saved when something moved, which play
/// here and can be saved or shared. Works from anywhere the phone can reach the Mac (Wi-Fi,
/// Tailscale or the relay).
struct CameraScreen: View {
    @EnvironmentObject var client: LinkClient
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var sound = CameraSound.shared
    @ObservedObject private var alerts = CameraAlerts.shared

    @State private var image: UIImage?
    @State private var frame: Int?
    @State private var armed = false
    @State private var alarm = false
    @State private var recording = false
    @State private var problem: String?
    @State private var busy = false
    @State private var events: [CameraEventDTO] = []
    @State private var opened: CameraEventDTO?
    @State private var confirmAlarm = false
    @State private var fps: Double = 0

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                live
                controls
                armCard
                movement
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .pageWash()
        .navigationTitle("Security camera")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadEvents() }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else {
                sound.stopAll()
                return
            }
            await alerts.askPermission()
            await loadEvents()
            await watch()
        }
        .onDisappear { sound.stopAll() }
        .sheet(item: $opened) { event in
            CameraEventSheet(event: event)
                .environmentObject(client)
        }
        .confirmationDialog("Sound the alarm on the \(Words.computer)?", isPresented: $confirmAlarm, titleVisibility: .visible) {
            Button("Sound the Alarm", role: .destructive) { act("alarm.on") }
        } message: {
            Text("A loud siren plays through its speakers until you stop it here (or for 3 minutes).")
        }
    }

    // MARK: Live

    private var live: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.9))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else if let problem {
                Hint(symbol: "video.slash", title: "Can't show the camera", message: problem)
                    .padding(20)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                if armed { badge("Armed", symbol: "record.circle", color: Palette.warn) }
                if recording { badge("Recording", symbol: "video.fill", color: Palette.warn) }
                if alarm { badge("Alarm", symbol: "bell.fill", color: Palette.ember) }
            }
            .padding(10)
        }
        .overlay(alignment: .bottomTrailing) {
            if image != nil, fps > 0 {
                Text("LIVE · \(Int(fps.rounded())) fps")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .foregroundStyle(.white)
                    .padding(10)
            }
        }
    }

    private func badge(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(color))
            .foregroundStyle(.white)
    }

    // MARK: Listen, talk, alarm, record

    private var controls: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    controlButton(sound.listening ? "Stop" : "Listen",
                                  symbol: sound.listening ? "ear.fill" : "ear",
                                  on: sound.listening) {
                        if sound.listening { sound.stopListening() } else { sound.startListening() }
                    }
                    talkButton
                    controlButton(alarm ? "Stop alarm" : "Alarm", symbol: alarm ? "bell.slash.fill" : "bell.fill",
                                  on: alarm, tint: Palette.ember) {
                        if alarm { act("alarm.off") } else { confirmAlarm = true }
                    }
                    controlButton(recording ? "Recording" : "Record", symbol: "record.circle", on: recording) {
                        act("record")
                    }
                }
                if let issue = sound.problem {
                    Text(issue)
                        .font(.footnote)
                        .foregroundStyle(Palette.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Hold Talk to speak through the \(Words.computer)'s speakers. Record saves a 30 second clip now, armed or not.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func controlButton(_ title: String, symbol: String, on: Bool, tint: Color = Palette.good,
                               action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            controlLabel(title, symbol: symbol, on: on, tint: tint)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func controlLabel(_ title: String, symbol: String, on: Bool, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title3)
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(on ? tint : Color.secondary.opacity(0.15)))
        .foregroundStyle(on ? .white : .primary)
    }

    /// Talks while held down.
    private var talkButton: some View {
        controlLabel(sound.talking ? "Talking" : "Talk", symbol: sound.talking ? "mic.fill" : "mic",
                     on: sound.talking, tint: Palette.good)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !sound.talking {
                            Haptics.tap()
                            sound.startTalking()
                        }
                    }
                    .onEnded { _ in sound.stopTalking() }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Hold to talk")
    }

    // MARK: Arming and notifications

    private var armCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                if image != nil, let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(Palette.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    act(armed ? "disarm" : "arm")
                } label: {
                    Label(armed ? "Disarm" : "Arm", systemImage: armed ? "shield.slash" : "shield.lefthalf.filled")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(armed ? Palette.good : Palette.warn)
                .disabled(busy)
                Text(armed
                     ? "Watching for movement. Each time something moves, a photo and a short clip are saved on the \(Words.computer)."
                     : "Disarmed: you can still look, listen and record, but nothing is saved by itself.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Toggle("Notify me on this iPhone", isOn: Binding(get: { alerts.isOn }, set: { alerts.isOn = $0 }))
                if alerts.isOn, alerts.permission == .denied {
                    Text("Notifications are off for Life Dashboard. Turn them on in Settings, Notifications, Life Dashboard.")
                        .font(.footnote)
                        .foregroundStyle(Palette.warn)
                        .fixedSize(horizontal: false, vertical: true)
                } else if alerts.isOn {
                    Text("Comes straight away while the app is open or near the \(Words.computer). Away from home with the app closed, iOS decides when it may check, so a notice can be late.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Saved events

    @ViewBuilder
    private var movement: some View {
        Card(title: "Movement", trailing: events.isEmpty ? nil : "\(events.count) recent") {
            if events.isEmpty {
                Text("Photos and clips taken while armed show up here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(events, id: \.id) { event in
                        Button {
                            opened = event
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                if let thumb = CameraEventSheet.picture(event.thumb) {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .aspectRatio(4 / 3, contentMode: .fill)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay {
                                            if event.clipSeconds != nil {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.system(size: 30))
                                                    .foregroundStyle(.white.opacity(0.92))
                                                    .shadow(radius: 3)
                                            }
                                        }
                                }
                                HStack {
                                    Text(CameraEventSheet.when(event))
                                    Spacer(minLength: 4)
                                    if let seconds = event.clipSeconds {
                                        Text("\(Int(seconds.rounded())) s")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Talking to the Mac

    /// Asks for each new picture as soon as the last one arrives (the Mac waits for a fresh
    /// frame before answering), until the screen goes away.
    private func watch() async {
        var lastEvents = Date()
        var stamps: [Date] = []
        while !Task.isCancelled {
            do {
                var params: [String: JSONValue] = [:]
                if let frame { params["after"] = .number(Double(frame)) }
                let shot: CameraDTO = try await client.call("camera.get", params, timeout: 20)
                armed = shot.armed
                alarm = shot.alarm ?? false
                let wasRecording = recording
                recording = shot.recording ?? false
                if shot.frame != frame, let fresh = CameraEventSheet.picture(shot.jpeg) {
                    image = fresh
                    frame = shot.frame
                    let now = Date()
                    stamps.append(now)
                    stamps.removeAll { now.timeIntervalSince($0) > 2 }
                    fps = Double(stamps.count) / 2
                }
                problem = nil
                // The list changes rarely: every 15 seconds, and as soon as a clip finishes.
                if Date().timeIntervalSince(lastEvents) > 15 || (wasRecording && !recording) {
                    lastEvents = Date()
                    await loadEvents()
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                problem = error.localizedDescription
                fps = 0
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func loadEvents() async {
        guard let list: CameraEventsDTO = try? await client.call("camera.events", timeout: 20) else { return }
        events = list.events
        armed = list.armed
    }

    private func act(_ action: String) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                _ = try await client.run("camera.do", ["action": .string(action)], timeout: 20)
                switch action {
                case "arm": armed = true
                case "disarm": armed = false
                case "alarm.on": alarm = true
                case "alarm.off": alarm = false
                case "record": recording = true
                default: break
                }
                problem = nil
                Haptics.success()
            } catch {
                problem = error.localizedDescription
                Haptics.warning()
            }
            busy = false
        }
    }
}

/// One saved event: the clip (downloaded in pieces, then kept on this phone so it plays again
/// straight away) or the photo, with Save / Share.
struct CameraEventSheet: View {
    let event: CameraEventDTO
    @EnvironmentObject var client: LinkClient
    @Environment(\.dismiss) private var dismiss

    @State private var fileURL: URL?
    @State private var player: AVPlayer?
    @State private var progress: Double = 0
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    media
                    if let problem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(Palette.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    share
                }
                .padding(16)
            }
            .navigationTitle(Self.when(event))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await download() }
            .onDisappear { player?.pause() }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var media: some View {
        if let player {
            VideoPlayer(player: player)
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if let thumb = Self.picture(event.thumb) {
            Image(uiImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    if event.clipSeconds != nil, problem == nil {
                        VStack(spacing: 8) {
                            ProgressView(value: progress)
                                .tint(.white)
                                .frame(maxWidth: 180)
                            Text("Getting the clip… \(Int(progress * 100))%")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.55)))
                    }
                }
        }
    }

    @ViewBuilder
    private var share: some View {
        if let fileURL {
            ShareLink(item: fileURL) {
                Label("Save or share the clip", systemImage: "square.and.arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            Text("Choose Save Video to put it in Photos, or Save to Files.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if event.clipSeconds == nil, let thumb = Self.picture(event.thumb) {
            ShareLink(item: Image(uiImage: thumb),
                      preview: SharePreview("Security camera photo", image: Image(uiImage: thumb))) {
                Label("Save or share the photo", systemImage: "square.and.arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    /// Downloads the clip in 512 KB pieces ("camera.clip"), or uses the copy already here.
    private func download() async {
        guard event.clipSeconds != nil else { return }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CameraClips", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = folder.appendingPathComponent("Security camera \(Self.fileStamp(event)).mp4")
        if !FileManager.default.fileExists(atPath: saved.path) {
            var data = Data()
            var total = event.clipBytes ?? 0
            do {
                repeat {
                    let part: CameraClipPartDTO = try await client.call(
                        "camera.clip", ["id": .string(event.id), "offset": .number(Double(data.count))], timeout: 40)
                    guard let piece = Data(base64Encoded: part.data), !piece.isEmpty else { break }
                    data.append(piece)
                    total = part.total
                    progress = total > 0 ? min(1, Double(data.count) / Double(total)) : 0
                } while data.count < total && !Task.isCancelled
                guard !Task.isCancelled else { return }
                guard total > 0, data.count >= total else {
                    problem = "The clip didn't come through completely. Try again."
                    return
                }
                try data.write(to: saved, options: .atomic)
            } catch is CancellationError {
                return
            } catch {
                problem = error.localizedDescription
                return
            }
        }
        fileURL = saved
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let made = AVPlayer(url: saved)
        player = made
        made.play()
    }

    static func picture(_ base64: String) -> UIImage? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }

    static func when(_ event: CameraEventDTO) -> String {
        Date(timeIntervalSince1970: event.at).formatted(date: .abbreviated, time: .shortened)
    }

    /// A file name part like "2026-11-22 at 14.05.33".
    static func fileStamp(_ event: CameraEventDTO) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: Date(timeIntervalSince1970: event.at))
    }
}

extension CameraEventDTO: Identifiable {}
