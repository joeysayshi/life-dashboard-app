import Foundation
import AVFoundation

/// The little sounds Tap In makes: a bright rising two-note chime when you tap in (on),
/// and a softer falling one when you leave (off). Made in code, so there are no sound files.
/// They play at the Mac's own volume, so they stay quiet if the Mac is muted.
@MainActor
enum TapInChime {
    private static var player: AVAudioPlayer?
    private static let onSound = TapInChime.chime(notes: [659.25, 987.77], gap: 0.11, brightness: 1.0)   // E5 then B5
    private static let offSound = TapInChime.chime(notes: [987.77, 659.25], gap: 0.13, brightness: 0.7)  // B5 then E5

    static func playOn() { play(onSound, volume: 0.55) }
    static func playOff() { play(offSound, volume: 0.45) }

    private static func play(_ data: Data, volume: Float) {
        player?.stop()
        guard let made = try? AVAudioPlayer(data: data) else { return }
        made.volume = volume
        made.play()
        player = made
    }

    /// Bell-like notes: each one a few soft harmonics that fade out, the second starting a beat after the first.
    private static func chime(notes: [Double], gap: Double, brightness: Double) -> Data {
        let rate = 44_100
        let length = gap * Double(notes.count - 1) + 0.9
        let count = Int(Double(rate) * length)
        var mix = [Double](repeating: 0, count: count)
        for (index, frequency) in notes.enumerated() {
            let start = Int(Double(rate) * gap * Double(index))
            let partials: [(ratio: Double, level: Double)] = [(1, 1), (2.0, 0.35 * brightness), (3.01, 0.12 * brightness), (4.2, 0.05 * brightness)]
            for n in 0..<(count - start) {
                let t = Double(n) / Double(rate)
                // A quick 4 ms fade-in so it doesn't click, then a bell-like fade.
                let attack = min(1, t / 0.004)
                var sample = 0.0
                for partial in partials {
                    let decay = exp(-t * (4.5 + partial.ratio * 1.8))
                    sample += partial.level * decay * sin(2 * Double.pi * frequency * partial.ratio * t)
                }
                mix[start + n] += sample * attack * (index == notes.count - 1 ? 1 : 0.8)
            }
        }
        let peak = mix.map { abs($0) }.max() ?? 1
        let scale = peak > 0 ? 0.8 / peak : 0
        let samples = mix.map { Int16(max(-1, min(1, $0 * scale)) * Double(Int16.max)) }

        var data = Data()
        func put32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8))
        put32(36 + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        put32(16)
        put16(1)                        // PCM
        put16(1)                        // mono
        put32(UInt32(rate))
        put32(UInt32(rate * 2))         // bytes per second
        put16(2)                        // bytes per frame
        put16(16)                       // bits per sample
        data.append(contentsOf: Array("data".utf8))
        put32(byteCount)
        for sample in samples { put16(UInt16(bitPattern: sample)) }
        return data
    }
}
