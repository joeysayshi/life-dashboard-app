import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox

// MARK: - Core Audio, in small pieces

/// A speaker, headphones, microphone or audio interface macOS knows about.
struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let outputChannels: Int
    let inputChannels: Int
    let transport: UInt32

    var symbol: String {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return name.lowercased().contains("airpods") ? "airpods" : "headphones"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "square.stack.3d.down.right"
        case kAudioDeviceTransportTypeBuiltIn:
            return inputChannels > 0 && outputChannels == 0 ? "mic" : "speaker.wave.2"
        default: return outputChannels > 0 ? "hifispeaker" : "mic"
        }
    }

    var kindText: String {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeBuiltIn: return "Built in"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        case kAudioDeviceTransportTypeAggregate: return "Combined"
        default: return "Audio device"
        }
    }
}

/// Thin wrappers over Core Audio's property calls.
enum AudioHAL {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func value<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var addr = addr
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(object, &addr),
              AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &result) == noErr else { return nil }
        return result
    }

    @discardableResult
    private static func set<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ newValue: T) -> Bool {
        var addr = addr
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(object, &addr),
              AudioObjectIsPropertySettable(object, &addr, &settable) == noErr, settable.boolValue else { return false }
        var value = newValue
        return AudioObjectSetPropertyData(object, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private static func name(_ object: AudioObjectID) -> String {
        var addr = address(kAudioObjectPropertyName)
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &cfName) == noErr, let cfName else { return "Unknown" }
        return cfName.takeRetainedValue() as String
    }

    private static func channels(_ device: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func devices() -> [AudioDevice] {
        objectList(system, kAudioHardwarePropertyDevices).map { id in
            AudioDevice(id: id, name: name(id),
                        outputChannels: channels(id, kAudioObjectPropertyScopeOutput),
                        inputChannels: channels(id, kAudioObjectPropertyScopeInput),
                        transport: value(id, address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0)
        }
    }

    static func defaultDevice(input: Bool) -> AudioDeviceID {
        value(system, address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice),
              AudioDeviceID(0)) ?? 0
    }

    /// Switches where sound goes (or comes from). Alert sounds follow the output.
    static func makeDefault(_ device: AudioDeviceID, input: Bool) {
        if input {
            set(system, address(kAudioHardwarePropertyDefaultInputDevice), device)
        } else {
            set(system, address(kAudioHardwarePropertyDefaultOutputDevice), device)
            set(system, address(kAudioHardwarePropertyDefaultSystemOutputDevice), device)
        }
    }

    /// 0...1, from the main control or, failing that, the first channel.
    static func volume(_ device: AudioDeviceID, input: Bool) -> Float? {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1, 2] {
            if let level = value(device, address(kAudioDevicePropertyVolumeScalar, scope, element), Float32(0)) {
                return level
            }
        }
        return nil
    }

    static func setVolume(_ device: AudioDeviceID, input: Bool, _ level: Float) {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        let clamped = Float32(min(1, max(0, level)))
        if set(device, address(kAudioDevicePropertyVolumeScalar, scope, kAudioObjectPropertyElementMain), clamped) { return }
        // No main control: set each channel (most USB and Bluetooth devices).
        for element: AudioObjectPropertyElement in [1, 2] {
            set(device, address(kAudioDevicePropertyVolumeScalar, scope, element), clamped)
        }
    }

    static func isMuted(_ device: AudioDeviceID, input: Bool) -> Bool {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        return (value(device, address(kAudioDevicePropertyMute, scope), UInt32(0)) ?? 0) != 0
    }

    static func setMuted(_ device: AudioDeviceID, input: Bool, _ muted: Bool) {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        set(device, address(kAudioDevicePropertyMute, scope), UInt32(muted ? 1 : 0))
    }

    static func sampleRate(_ device: AudioDeviceID) -> Double? {
        value(device, address(kAudioDevicePropertyNominalSampleRate), Float64(0))
    }

    static func sampleRates(_ device: AudioDeviceID) -> [Double] {
        var addr = address(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &ranges) == noErr else { return [] }
        let common: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        return common.filter { rate in ranges.contains { $0.mMinimum <= rate && rate <= $0.mMaximum } }
    }

    static func setSampleRate(_ device: AudioDeviceID, _ rate: Double) {
        set(device, address(kAudioDevicePropertyNominalSampleRate), Float64(rate))
    }

    /// Apps making sound right now (macOS 14.2 and later).
    static func soundingApps() -> [pid_t] {
        guard #available(macOS 14.2, *) else { return [] }
        return objectList(system, kAudioHardwarePropertyProcessObjectList).compactMap { process in
            guard (value(process, address(kAudioProcessPropertyIsRunningOutput), UInt32(0)) ?? 0) != 0 else { return nil }
            return value(process, address(kAudioProcessPropertyPID), pid_t(0))
        }
    }
}

// MARK: - The store

@MainActor
final class SoundStore: ObservableObject {
    static let shared = SoundStore()

    struct PlayingApp: Identifiable, Hashable {
        let id: pid_t
        let name: String
        let bundleID: String?
        let icon: NSImage?
    }

    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var output: AudioDeviceID = 0
    @Published private(set) var input: AudioDeviceID = 0
    @Published var outputVolume: Double = 0.5
    @Published var inputVolume: Double = 0.5
    @Published private(set) var outputMuted = false
    @Published private(set) var inputMuted = false
    @Published private(set) var hasOutputVolume = true
    @Published private(set) var hasInputVolume = true
    @Published private(set) var sampleRate: Double?
    @Published private(set) var sampleRates: [Double] = []
    @Published private(set) var playing: [PlayingApp] = []
    @Published var musicVolume: Double = 50
    @Published var spotifyVolume: Double = 50

    /// Saved volume per output, so switching to headphones brings back their level.
    private var remembered: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "sound.perDevice") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "sound.perDevice") }
    }

    private var poller: Timer?
    private var dragging = false

    var outputs: [AudioDevice] { devices.filter { $0.outputChannels > 0 } }
    var inputs: [AudioDevice] { devices.filter { $0.inputChannels > 0 } }
    var currentOutput: AudioDevice? { devices.first { $0.id == output } }

    func attach() {
        refresh()
        poller?.invalidate()
        poller = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { SoundStore.shared.refresh() }
        }
        Task { await refreshAppVolumes() }
    }

    func detach() {
        poller?.invalidate()
        poller = nil
    }

    func refresh() {
        devices = AudioHAL.devices()
        output = AudioHAL.defaultDevice(input: false)
        input = AudioHAL.defaultDevice(input: true)
        if !dragging {
            let out = AudioHAL.volume(output, input: false)
            hasOutputVolume = out != nil
            outputVolume = Double(out ?? 1)
            let inp = AudioHAL.volume(input, input: true)
            hasInputVolume = inp != nil
            inputVolume = Double(inp ?? 1)
        }
        outputMuted = AudioHAL.isMuted(output, input: false)
        inputMuted = AudioHAL.isMuted(input, input: true)
        sampleRate = AudioHAL.sampleRate(output)
        sampleRates = AudioHAL.sampleRates(output)
        // One row per app, even when several of its processes are making sound.
        var apps: [PlayingApp] = []
        for pid in AudioHAL.soundingApps() {
            guard let app = NSRunningApplication(processIdentifier: pid) else { continue }
            let name = app.localizedName ?? "App"
            if apps.contains(where: { $0.name == name }) { continue }
            apps.append(PlayingApp(id: pid, name: name, bundleID: app.bundleIdentifier, icon: app.icon))
        }
        playing = apps
    }

    func choose(_ device: AudioDevice, input isInput: Bool) {
        Haptic.tap()
        if !isInput, let current = currentOutput {
            var saved = remembered
            saved[current.name] = outputVolume
            remembered = saved
        }
        AudioHAL.makeDefault(device.id, input: isInput)
        if !isInput, let level = remembered[device.name] {
            AudioHAL.setVolume(device.id, input: false, Float(level))
        }
        refresh()
    }

    func setOutputVolume(_ level: Double, editing: Bool) {
        dragging = editing
        outputVolume = level
        AudioHAL.setVolume(output, input: false, Float(level))
        if level > 0 && outputMuted { AudioHAL.setMuted(output, input: false, false) }
    }

    func setInputVolume(_ level: Double, editing: Bool) {
        dragging = editing
        inputVolume = level
        AudioHAL.setVolume(input, input: true, Float(level))
    }

    func toggleOutputMute() {
        AudioHAL.setMuted(output, input: false, !outputMuted)
        refresh()
    }

    func toggleInputMute() {
        AudioHAL.setMuted(input, input: true, !inputMuted)
        refresh()
    }

    func setSampleRate(_ rate: Double) {
        AudioHAL.setSampleRate(output, rate)
        refresh()
    }

    /// Volume steps for the deck and Joey: +n, -n.
    func nudge(by step: Double) {
        let level = min(1, max(0, outputVolume + step))
        setOutputVolume(level, editing: false)
    }

    // Music and Spotify have their own volume inside the app, separate from the Mac's.

    func refreshAppVolumes() async {
        if MacActions.isRunning("Music"),
           let level = Double(await Shell.appleScript("tell application \"Music\" to get sound volume").text) {
            musicVolume = level
        }
        if MacActions.isRunning("Spotify"),
           let level = Double(await Shell.appleScript("tell application \"Spotify\" to get sound volume").text) {
            spotifyVolume = level
        }
    }

    func setAppVolume(_ app: String, _ level: Double) {
        let value = Int(level.rounded())
        if app == "Music" { musicVolume = level } else { spotifyVolume = level }
        Task { _ = await Shell.appleScript("tell application \(Shell.quoted(app)) to set sound volume to \(value)") }
    }
}

// MARK: - Screen

struct SoundView: View {
    @ObservedObject private var sound = SoundStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Sound", subtitle: subtitle)

                HStack(alignment: .top, spacing: Theme.gap) {
                    outputPanel
                    VStack(spacing: Theme.gap) {
                        playingPanel
                        inputPanel
                    }
                    .frame(maxWidth: 380)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .onAppear { sound.attach() }
        .onDisappear { sound.detach() }
    }

    private var subtitle: String {
        guard let device = sound.currentOutput else { return "Every speaker, headphone and microphone on this Mac." }
        return "Playing through \(device.name)"
    }

    // MARK: Output

    private var outputPanel: some View {
        Panel("Output") {
            VStack(alignment: .leading, spacing: 16) {
                bigVolume
                Divider()
                VStack(spacing: 6) {
                    ForEach(sound.outputs) { device in
                        deviceRow(device, isOn: device.id == sound.output) { sound.choose(device, input: false) }
                    }
                }
                if sound.sampleRates.count > 1, let rate = sound.sampleRate {
                    Divider()
                    HStack {
                        Text("Sample rate").foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: Binding(get: { rate }, set: { sound.setSampleRate($0) })) {
                            ForEach(sound.sampleRates, id: \.self) { value in
                                Text(String(format: "%.1f kHz", value / 1000)).tag(value)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                }
            }
        }
    }

    private var bigVolume: some View {
        HStack(spacing: 18) {
            ZStack {
                ProgressRing(progress: sound.outputMuted ? 0 : sound.outputVolume,
                             color: sound.outputMuted ? .secondary : Theme.accent, lineWidth: 8)
                Text(sound.outputMuted ? "Muted" : "\(Int((sound.outputVolume * 100).rounded()))")
                    .font(.stat(sound.outputMuted ? 15 : 26))
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        sound.toggleOutputMute()
                    } label: {
                        Image(systemName: sound.outputMuted ? "speaker.slash.fill" : "speaker.fill")
                            .frame(width: 20)
                    }
                    .buttonStyle(.borderless)
                    .help(sound.outputMuted ? "Unmute" : "Mute")
                    Slider(value: Binding(get: { sound.outputVolume },
                                          set: { sound.setOutputVolume($0, editing: true) }),
                           in: 0...1, onEditingChanged: { editing in
                        if !editing { sound.setOutputVolume(sound.outputVolume, editing: false) }
                    })
                    .disabled(!sound.hasOutputVolume)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                if !sound.hasOutputVolume {
                    Text("This device sets its own volume (use its buttons or the app playing).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                        Button("\(Int(level * 100))") { sound.setOutputVolume(level, editing: false) }
                            .controlSize(.small)
                    }
                }
                .disabled(!sound.hasOutputVolume)
            }
        }
    }

    private func deviceRow(_ device: AudioDevice, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                Image(systemName: device.symbol)
                    .font(.system(size: 17))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .background(Circle().fill(isOn ? Theme.accent : Theme.track))
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).lineLimit(1)
                    Text(device.kindText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if isOn {
                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isOn ? Theme.accent.opacity(0.1) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Apps playing

    private var playingPanel: some View {
        Panel("Playing now") {
            VStack(alignment: .leading, spacing: 10) {
                if sound.playing.isEmpty {
                    EmptyHint(symbol: "speaker.zzz", title: "Nothing's playing",
                              message: "Apps making sound show up here.")
                }
                ForEach(sound.playing) { app in
                    HStack(spacing: 10) {
                        if let icon = app.icon {
                            Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                        }
                        Text(app.name).lineLimit(1)
                        Spacer()
                        Image(systemName: "waveform")
                            .foregroundStyle(Theme.accent)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                    }
                }
                appVolume("Spotify", value: sound.spotifyVolume)
                appVolume("Music", value: sound.musicVolume)
            }
        }
    }

    @ViewBuilder
    private func appVolume(_ app: String, value: Double) -> some View {
        if MacActions.isRunning(app) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(app) volume").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { value }, set: { sound.setAppVolume(app, $0) }), in: 0...100)
                    Text("\(Int(value))").font(.stat(13)).frame(width: 30, alignment: .trailing)
                }
            }
        }
    }

    // MARK: Input

    private var inputPanel: some View {
        Panel("Microphone") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        sound.toggleInputMute()
                    } label: {
                        Image(systemName: sound.inputMuted ? "mic.slash.fill" : "mic.fill").frame(width: 20)
                    }
                    .buttonStyle(.borderless)
                    .help(sound.inputMuted ? "Unmute the microphone" : "Mute the microphone")
                    Slider(value: Binding(get: { sound.inputVolume },
                                          set: { sound.setInputVolume($0, editing: true) }),
                           in: 0...1, onEditingChanged: { editing in
                        if !editing { sound.setInputVolume(sound.inputVolume, editing: false) }
                    })
                    .disabled(!sound.hasInputVolume)
                }
                VStack(spacing: 6) {
                    ForEach(sound.inputs) { device in
                        deviceRow(device, isOn: device.id == sound.input) { sound.choose(device, input: true) }
                    }
                }
            }
        }
    }
}
