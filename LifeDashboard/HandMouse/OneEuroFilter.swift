// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics

/// Classic "1-euro filter" (Casiez, Roussel, Vogel 2012) -- an adaptive
/// low-pass filter that keeps slow movements smooth while staying
/// responsive to fast movements. This is what keeps the cursor from
/// shaking while your hand is nearly still, without adding noticeable lag
/// when you move quickly.
final class OneEuroFilter1D {
    private var minCutoff: Double
    private var beta: Double
    private var dCutoff: Double

    private var xPrev: Double?
    private var dxPrev: Double = 0
    private var tPrev: TimeInterval?

    init(minCutoff: Double = 1.0, beta: Double = 0.02, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    func update(minCutoff: Double, beta: Double) {
        self.minCutoff = minCutoff
        self.beta = beta
    }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    func filter(_ x: Double, timestamp: TimeInterval) -> Double {
        guard let tPrev, let xPrev else {
            self.tPrev = timestamp
            self.xPrev = x
            return x
        }
        let dt = max(timestamp - tPrev, 1.0 / 240.0) // guard against zero/negative dt
        self.tPrev = timestamp

        // Derivative, filtered.
        let dx = (x - xPrev) / dt
        let aD = alpha(cutoff: dCutoff, dt: dt)
        let dxHat = aD * dx + (1 - aD) * dxPrev
        dxPrev = dxHat

        // Adaptive cutoff: moving faster lowers smoothing so we track with
        // less lag; moving slowly raises smoothing to kill jitter.
        let cutoff = minCutoff + beta * abs(dxHat)
        let a = alpha(cutoff: cutoff, dt: dt)
        let xHat = a * x + (1 - a) * xPrev
        self.xPrev = xHat
        return xHat
    }

    func reset() {
        xPrev = nil
        dxPrev = 0
        tPrev = nil
    }
}

/// Convenience wrapper that filters a CGPoint's x and y independently.
final class OneEuroFilter2D {
    let x: OneEuroFilter1D
    let y: OneEuroFilter1D

    init(minCutoff: Double = 1.0, beta: Double = 0.02, dCutoff: Double = 1.0) {
        x = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        y = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    func update(minCutoff: Double, beta: Double) {
        x.update(minCutoff: minCutoff, beta: beta)
        y.update(minCutoff: minCutoff, beta: beta)
    }

    func filter(_ point: CGPoint, timestamp: TimeInterval) -> CGPoint {
        CGPoint(
            x: x.filter(Double(point.x), timestamp: timestamp),
            y: y.filter(Double(point.y), timestamp: timestamp)
        )
    }

    func reset() {
        x.reset()
        y.reset()
    }
}
