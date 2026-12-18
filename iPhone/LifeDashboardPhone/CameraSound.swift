import AVFoundation
import SwiftUI

/// Two-way sound with the Mac's security camera. Listening plays the Mac microphone's sound
/// here ("camera.listen", collected again as soon as each answer comes back); talking sends
/// this phone's microphone to the Mac's speakers in short pieces ("camera.talk") while the
/// Talk button is held. Both are 16-bit mono at 16 kHz. Nothing is saved on either side.
@MainActor
final class CameraSound: ObservableObject {
    static let shared = CameraSound()

    @Published private(set) var listening = false
    @Published private(set) var talking = false
    @Published var problem: String?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var attached = false
    private var tapInstalled = false
    private var listenTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?

    private let lock = NSLock()
    private nonisolated(unsafe) var outgoing = Data()

    private init() {}

    // MARK: Listening

    func startListening() {
        guard !listening else { return }
        do {
            try startEngine()
        } catch {
            problem = error.localizedDescription
            return
        }
        listening = true
        problem = nil
        player.volume = talking ? 0 : 1
        if !player.isPlaying { player.play() }
        listenTask = Task { [weak self] in
            var after = 0
            while !Task.isCancelled {
                do {
                    let sound: CameraSoundDTO = try await LinkClient.shared.call(
                        "camera.listen", ["after": .number(Double(after))], timeout: 10)
                    guard let self, !Task.isCancelled else { return }
                    after = sound.seq
                    for chunk in sound.chunks { self.schedule(chunk) }
                    self.problem = nil
                } catch is CancellationError {
                    return
                } catch {
                    self?.problem = error.localizedDescription
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    func stopListening() {
        listenTask?.cancel()
        listenTask = nil
        listening = false
        player.stop()
        stopEngineIfIdle()
    }

    private func schedule(_ base64: String) {
        guard let pcm = Data(base64Encoded: base64) else { return }
        let frames = pcm.count / 2
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            for i in 0..<frames {
                out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32_768
            }
        }
        player.scheduleBuffer(buffer)
        if !player.isPlaying { player.play() }
    }

    // MARK: Talking

    /// Starts sending this phone's microphone to the Mac (while the Talk button is held).
    func startTalking() {
        guard !talking else { return }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                problem = "Life Dashboard isn't allowed to use this iPhone's microphone. Turn it on in Settings, Life Dashboard."
                return
            }
            do {
                try startEngine(withMicrophone: true)
            } catch {
                problem = error.localizedDescription
                return
            }
            talking = true
            problem = nil
            // Mute what the Mac hears while talking, so your own voice doesn't come back.
            player.volume = 0
            lock.withLock { outgoing = Data() }
            sendTask = Task {
                while !Task.isCancelled {
                    await self.sendPending()
                    if !self.talking { break }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
        }
    }

    func stopTalking() {
        guard talking else { return }
        talking = false
        player.volume = 1
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        // The last piece still goes; sendTask stops after it.
        Task { await sendPending() }
        sendTask = nil
        stopEngineIfIdle()
    }

    private func sendPending() async {
        let piece: Data = lock.withLock {
            let taken = outgoing
            outgoing = Data()
            return taken
        }
        guard !piece.isEmpty else { return }
        do {
            _ = try await LinkClient.shared.run("camera.talk", ["pcm": .string(piece.base64EncodedString())], timeout: 8)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Nonisolated so the tap's closure runs on the audio thread without main-actor checks.
    private nonisolated func installTap(on input: AVAudioInputNode, converter: AVAudioConverter,
                                        inFormat: AVAudioFormat, outFormat: AVAudioFormat) {
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            self?.take(buffer, converter: converter, outFormat: outFormat)
        }
    }

    private nonisolated func take(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, outFormat: AVAudioFormat) {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * outFormat.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData else { return }
        let data = Data(bytes: samples[0], count: Int(out.frameLength) * 2)
        lock.lock()
        outgoing.append(data)
        // Don't let it pile up if the Mac can't be reached: keep the last 3 seconds.
        if outgoing.count > 96_000 { outgoing.removeFirst(outgoing.count - 96_000) }
        lock.unlock()
    }

    // MARK: The audio engine

    private func startEngine(withMicrophone: Bool = false) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try audio.setActive(true)
        if !attached {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            attached = true
        }
        if withMicrophone, !tapInstalled {
            // Adding the microphone changes the engine, so it starts again with it.
            let wasPlaying = player.isPlaying
            engine.stop()
            let input = engine.inputNode
            let inFormat = input.outputFormat(forBus: 0)
            guard inFormat.sampleRate > 0,
                  let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
                throw LinkError("This iPhone's microphone isn't available right now.")
            }
            installTap(on: input, converter: converter, inFormat: inFormat, outFormat: outFormat)
            tapInstalled = true
            engine.prepare()
            try engine.start()
            if wasPlaying || listening { player.play() }
            return
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    private func stopEngineIfIdle() {
        guard !listening, !talking else { return }
        // Give the last piece of talk a moment to finish playing out before letting go.
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !self.listening, !self.talking else { return }
            self.engine.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// Leaving the camera screen stops everything.
    func stopAll() {
        stopTalking()
        stopListening()
    }
}
