import AVFoundation

/// Sound for the security camera, used from the iPhone app: listening through this Mac's
/// microphone, talking through its speakers, and a loud alarm. Nothing is saved: listening
/// keeps only the last few seconds in memory for the phone to collect, and stops by itself
/// 6 seconds after the phone stops asking. Its methods are called on the main actor; the
/// microphone's audio thread only touches `chunks`, behind `lock`.
@MainActor
final class SecurityCamAudio: ObservableObject {
    static let shared = SecurityCamAudio()
    /// 16-bit mono PCM at this rate, both ways.
    static let rate: Double = 16_000

    @Published private(set) var listening = false
    @Published private(set) var alarmOn = false
    @Published private(set) var lastTalkAt: Date?

    private let lock = NSLock()
    private nonisolated(unsafe) var chunks: [(seq: Int, data: Data)] = []
    private nonisolated(unsafe) var seq = 0

    private var listenEngine: AVAudioEngine?
    private var listenStop: Task<Void, Never>?

    private var outEngine: AVAudioEngine?
    private let talkNode = AVAudioPlayerNode()
    private let alarmNode = AVAudioPlayerNode()
    private let talkFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let alarmFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
    private var alarmStop: Task<Void, Never>?
    private var outputStop: Task<Void, Never>?

    private init() {}

    // MARK: Listening

    /// Sound since chunk `after` (the last few seconds at most), starting the microphone if
    /// it isn't on yet. Waits up to about half a second for something new.
    func listen(after: Int) async throws -> CameraSoundDTO {
        try startListening()
        listenStop?.cancel()
        listenStop = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self.stopListening()
        }
        for _ in 0..<8 {
            let (latest, fresh) = newChunks(after: after)
            if !fresh.isEmpty || Task.isCancelled {
                return CameraSoundDTO(seq: latest, rate: Self.rate, chunks: fresh.map { $0.base64EncodedString() })
            }
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        return CameraSoundDTO(seq: newChunks(after: after).0, rate: Self.rate, chunks: [])
    }

    private func newChunks(after: Int) -> (Int, [Data]) {
        lock.lock()
        defer { lock.unlock() }
        let newer = chunks.filter { $0.seq > after }
        // Starting out (or far behind): only the last half second or so, to keep the delay short.
        let picked = (after == 0 || newer.count > 24) ? Array(newer.suffix(4)) : newer
        return (seq, picked.map(\.data))
    }

    private func startListening() throws {
        guard listenEngine == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            throw LinkError("The Mac is asking for permission to use its microphone. Allow it there, then try again.")
        default:
            throw LinkError("Life Dashboard isn't allowed to use the Mac's microphone. Turn it on in System Settings, Privacy & Security, Microphone.")
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw LinkError("No microphone was found on the Mac.")
        }
        installTap(on: input, format: inFormat, converter: converter, outFormat: outFormat)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw LinkError("Couldn't start the Mac's microphone: \(error.localizedDescription)")
        }
        lock.lock()
        chunks = []
        lock.unlock()
        listenEngine = engine
        listening = true
    }

    /// Nonisolated so the tap's closure isn't tied to the main actor: it runs on the audio thread.
    private nonisolated func installTap(on input: AVAudioInputNode, format: AVAudioFormat,
                                        converter: AVAudioConverter, outFormat: AVAudioFormat) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.take(buffer, converter: converter, outFormat: outFormat)
        }
    }

    /// On the audio thread.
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
        seq += 1
        chunks.append((seq, data))
        if chunks.count > 80 { chunks.removeFirst(chunks.count - 80) }
        lock.unlock()
    }

    func stopListening() {
        listenStop?.cancel()
        listenStop = nil
        guard let engine = listenEngine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        listenEngine = nil
        listening = false
    }

    // MARK: Talking

    /// Plays a piece of the phone's voice (16-bit mono PCM at 16 kHz) through the speakers.
    func play(pcm: Data) throws {
        let frames = pcm.count / 2
        guard frames > 0, frames <= 16_000 * 5 else { return }
        try startOutput()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: talkFormat, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            for i in 0..<frames {
                let value = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                out[i] = Float(value) / 32_768
            }
        }
        talkNode.scheduleBuffer(buffer)
        if !talkNode.isPlaying { talkNode.play() }
        lastTalkAt = Date()
        scheduleOutputStop()
    }

    // MARK: The alarm

    /// A loud two-tone siren through the speakers, until it's turned off (or for 3 minutes).
    /// It doesn't change the Mac's own volume setting.
    func setAlarm(_ on: Bool) throws {
        alarmStop?.cancel()
        alarmStop = nil
        guard on else {
            alarmNode.stop()
            alarmOn = false
            scheduleOutputStop()
            return
        }
        try startOutput()
        if !alarmOn {
            alarmNode.stop()
            alarmNode.scheduleBuffer(sirenBuffer(), at: nil, options: .loops)
            alarmNode.volume = 1
            alarmNode.play()
            alarmOn = true
        }
        alarmStop = Task { @MainActor in
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled else { return }
            try? self.setAlarm(false)
        }
    }

    /// One second of a rising-then-falling tone, looped.
    private func sirenBuffer() -> AVAudioPCMBuffer {
        let rate = alarmFormat.sampleRate
        let count = AVAudioFrameCount(rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: alarmFormat, frameCapacity: count)!
        buffer.frameLength = count
        let out = buffer.floatChannelData![0]
        var phase = 0.0
        for i in 0..<Int(count) {
            let t = Double(i) / rate
            // 700 Hz up to 1500 Hz over half a second, then back down.
            let sweep = t < 0.5 ? t / 0.5 : (1 - t) / 0.5
            let frequency = 700 + 800 * sweep
            phase += 2 * .pi * frequency / rate
            // A square-ish wave is much louder to the ear than a sine at the same level.
            let wave = tanh(4 * sin(phase))
            out[i] = Float(0.9 * wave)
        }
        return buffer
    }

    // MARK: The speakers

    private func startOutput() throws {
        outputStop?.cancel()
        if let outEngine, outEngine.isRunning { return }
        let engine = outEngine ?? AVAudioEngine()
        if outEngine == nil {
            engine.attach(talkNode)
            engine.attach(alarmNode)
            engine.connect(talkNode, to: engine.mainMixerNode, format: talkFormat)
            engine.connect(alarmNode, to: engine.mainMixerNode, format: alarmFormat)
            outEngine = engine
        }
        engine.mainMixerNode.outputVolume = 1
        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw LinkError("Couldn't play sound on the Mac: \(error.localizedDescription)")
        }
    }

    /// Lets go of the speakers a little while after the last sound.
    private func scheduleOutputStop() {
        outputStop?.cancel()
        outputStop = Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, !self.alarmOn else { return }
            self.talkNode.stop()
            self.outEngine?.stop()
        }
    }
}
