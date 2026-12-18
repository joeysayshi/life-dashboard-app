import SwiftUI

// MARK: - Joey's core as a face of glowing dots (12 Dec)

/// An optional look for Joey's core: a simple face made of a few hundred glowing dots that
/// slowly turns its head, and whose mouth opens with his voice while he talks. It's an
/// abstract face of Joey's own, drawn from a shape worked out here (an egg-shaped head with
/// eye hollows, a nose and a jaw), not anyone's likeness.
///
/// Reactor (Views/Joey/JarvisView.swift) draws this instead of its rings while UserDefaults
/// jarvis.coreFace is on (off at first; Settings, Joey, "Full-screen Joey look"), so it shows
/// everywhere the core does: full-screen Joey, standby, the map corner. Drawing only; nothing
/// stored or sent.
enum JarvisDotFaceSettings {
    nonisolated static let key = "jarvis.coreFace"
}

struct JarvisDotFace: View {
    var mood: JarvisMood
    var size: CGFloat
    var quiet = false

    /// A point on the face: where it sits (x right, y up, z towards you) and whether it moves with the jaw.
    private struct Dot { var x: Double; var y: Double; var z: Double; var jaw: Bool }

    /// The face's dots, worked out once: rows and columns over the front of an egg-shaped head.
    private static let dots: [Dot] = {
        var made: [Dot] = []
        let rows = 30, columns = 26
        for row in 0...rows {
            let y = 1 - 2 * Double(row) / Double(rows)          // 1 (top) to -1 (chin)
            // Narrower towards the chin, like a head seen from the front.
            let halfWidth = 0.68 * sqrt(max(0, 1 - y * y)) * (y < 0 ? 1 - 0.28 * (-y) : 1)
            guard halfWidth > 0.02 else { continue }
            for column in 0...columns {
                let u = -1 + 2 * Double(column) / Double(columns)  // -1 to 1 across
                let x = u * halfWidth
                // Front of the head: rounded both ways.
                var z = 0.62 * sqrt(max(0, 1 - u * u)) * sqrt(max(0, 1 - y * y * 0.7))
                // Eye hollows.
                for side in [-1.0, 1.0] {
                    let dx = x - side * 0.26, dy = y - 0.18
                    let d = (dx * dx) / 0.016 + (dy * dy) / 0.008
                    if d < 1 { z -= 0.12 * (1 - d) }
                }
                // Brow.
                if abs(y - 0.32) < 0.05, abs(x) < 0.45 { z += 0.03 }
                // Nose: a ridge down the middle that ends in a tip.
                if abs(x) < 0.08, y < 0.15, y > -0.22 {
                    z += (0.08 - abs(x)) / 0.08 * 0.16 * (1 - (y + 0.22) / 0.37 * 0.4)
                }
                // Mouth: leave a gap for the lips to part.
                let mouth = (x * x) / 0.04 + ((y + 0.42) * (y + 0.42)) / 0.0025
                if mouth < 1 { continue }
                made.append(Dot(x: x, y: y, z: z, jaw: y < -0.42))
            }
        }
        return made
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: quiet ? 1.0 / 12 : 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, area in
                let tint = mood.tint
                let c = CGPoint(x: area.width / 2, y: area.height / 2)
                let scale = min(area.width, area.height) * 0.42
                // Slow look around; quicker little moves while thinking.
                let yaw = sin(t * 0.35) * 0.45 + (mood == .thinking ? sin(t * 3) * 0.06 : 0)
                let pitch = sin(t * 0.23) * 0.12 - 0.05
                // Mouth: follows his voice while speaking, a breath otherwise.
                let voice = mood == .speaking ? Double(AudioLevels.shared.speechNow) : 0
                let open = min(0.16, voice * 0.5) + 0.006 * (1 + sin(t * 1.4))
                let (cy, sy) = (cos(yaw), sin(yaw))
                let (cp, sp) = (cos(pitch), sin(pitch))

                // Soft glow behind the face.
                let glow = Path(ellipseIn: CGRect(x: c.x - scale * 0.9, y: c.y - scale * 1.1, width: scale * 1.8, height: scale * 2.2))
                canvas.fill(glow, with: .radialGradient(Gradient(colors: [tint.opacity(0.18), .clear]),
                                                        center: c, startRadius: 0, endRadius: scale * 1.1))

                for dot in Self.dots {
                    let y0 = dot.jaw ? dot.y - open : dot.y
                    // Turn the head: yaw round the vertical, then pitch.
                    let x1 = dot.x * cy + dot.z * sy
                    let z1 = -dot.x * sy + dot.z * cy
                    let y2 = y0 * cp - z1 * sp
                    let z2 = y0 * sp + z1 * cp
                    // A little perspective.
                    let p = 2.6 / (2.6 - z2)
                    let point = CGPoint(x: c.x + x1 * scale * p, y: c.y - y2 * scale * p)
                    // Nearer dots are brighter and bigger; the turned-away side fades.
                    let light = max(0.08, min(1, 0.35 + z2 * 1.1))
                    let r = (0.8 + z2 * 1.6) * max(1, size / 160)
                    canvas.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                                with: .color(tint.opacity(light)))
                }
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}
