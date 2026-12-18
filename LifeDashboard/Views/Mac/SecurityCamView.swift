import SwiftUI
import AppKit

/// The Security Camera screen: a live look through the chosen camera, arming and disarming,
/// and the photos and clips saved when something moved. The iPhone app gets the same through PhoneRPC.
struct SecurityCamView: View {
    @ObservedObject private var cam = SecurityCam.shared
    @ObservedObject private var sound = SecurityCamAudio.shared
    @State private var preview: NSImage?
    @State private var cameras: [SecurityCam.CameraChoice] = []
    @State private var confirmClear = false

    private let columns = [GridItem(.adaptive(minimum: 170), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Security Camera", subtitle: subtitle) {
                    Toggle("Armed", isOn: Binding(get: { cam.armed }, set: { cam.armed = $0 }))
                        .toggleStyle(.switch)
                        .tint(Theme.warn)
                }

                HStack(alignment: .top, spacing: Theme.gap) {
                    livePanel
                    settingsPanel
                        .frame(maxWidth: 340)
                }

                eventsPanel
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onAppear { cameras = SecurityCam.availableCameras() }
        .task {
            while !Task.isCancelled {
                if let shot = try? await cam.look() { preview = NSImage(data: shot.jpeg) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private var subtitle: String {
        if cam.armed {
            if let last = cam.lastMotionAt {
                return "Armed. Last movement \(last.formatted(date: .omitted, time: .shortened))."
            }
            return "Armed. Watching for movement."
        }
        return "Disarmed. A live look still works; nothing is saved unless a clip is asked for from the phone."
    }

    // MARK: Live

    private var livePanel: some View {
        Panel("Live") {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.85))
                if let preview {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if let problem = cam.problem {
                    EmptyHint(symbol: "video.slash", title: "Can't see the camera", message: problem)
                        .foregroundStyle(.white)
                } else {
                    ProgressView()
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    if cam.armed { badge("Armed", symbol: "record.circle") }
                    if cam.recordingID != nil { badge("Recording", symbol: "video.fill") }
                    if sound.listening { badge("Phone listening", symbol: "ear") }
                }
                .padding(10)
            }
            if sound.alarmOn {
                Button {
                    try? sound.setAlarm(false)
                } label: {
                    Label("Stop the Alarm", systemImage: "bell.slash.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.warn)
                .padding(.top, 8)
            }
        }
    }

    private func badge(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Theme.warn))
            .foregroundStyle(.white)
    }

    // MARK: Settings

    private var settingsPanel: some View {
        Panel("Camera") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Camera", selection: Binding(get: { cam.chosenCamera }, set: { cam.chosenCamera = $0 })) {
                    Text("System default").tag("")
                    ForEach(cameras) { camera in
                        Text(camera.name).tag(camera.id)
                    }
                }
                .labelsHidden()

                Toggle("Record a video clip when something moves",
                       isOn: Binding(get: { cam.recordsClips }, set: { cam.recordsClips = $0 }))
                Toggle("Include sound in clips",
                       isOn: Binding(get: { cam.clipSound }, set: { cam.clipSound = $0 }))
                    .disabled(!cam.recordsClips)
                Toggle("Also send alerts to ntfy",
                       isOn: Binding(get: { cam.alsoNtfy }, set: { cam.alsoNtfy = $0 }))

                Text("When armed, each time something moves a photo and a clip (20 seconds, longer while it keeps moving, up to 90) are saved, at most one every 20 seconds. The newest 100 are kept on this Mac only. The iPhone app notifies you by itself; ntfy is only used if switched on above.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if cam.alsoNtfy, TapIn.shared.alertTopic.isEmpty {
                    Text("No ntfy alert topic is set up yet. Set one up on the Tap In screen.")
                        .font(.footnote)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("From the iPhone app (Mac, Security camera) you can watch live, listen, talk through this Mac's speakers, sound an alarm and play back or download clips. Switch it off for the phone in Settings, iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Events

    private var eventsPanel: some View {
        Panel("Movement", trailing: {
            if !cam.events.isEmpty {
                Button("Clear All", role: .destructive) { confirmClear = true }
                    .buttonStyle(.borderless)
            }
        }) {
            if cam.events.isEmpty {
                EmptyHint(symbol: "figure.walk.motion", title: "Nothing yet",
                          message: "Photos and clips taken while armed show up here.")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(cam.events) { event in
                        eventTile(event)
                    }
                }
            }
        }
        .confirmationDialog("Delete every saved photo and clip?", isPresented: $confirmClear) {
            Button("Delete All", role: .destructive) { cam.clearEvents() }
        } message: {
            Text("They're removed from this Mac for good.")
        }
    }

    private func eventTile(_ event: SecurityCam.Event) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image = NSImage(contentsOf: event.fileURL) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(4 / 3, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        if event.clipSeconds != nil {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(.white.opacity(0.9))
                                .shadow(radius: 3)
                        }
                    }
            }
            HStack {
                Text(event.at.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                if let seconds = event.clipSeconds {
                    Text("\(Int(seconds.rounded())) s")
                } else if cam.recordingID == event.id {
                    Text("Recording…")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .onTapGesture(count: 2) {
            NSWorkspace.shared.open(event.clipSeconds != nil ? event.clipURL : event.fileURL)
        }
        .help(event.clipSeconds != nil ? "Double-click to play the clip" : "Double-click to open")
    }
}
