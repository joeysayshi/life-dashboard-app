// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import SwiftUI

/// Draws the tracked hand's skeleton (bones + joint dots) over the camera
/// preview, using the same normalized coordinates Vision reports.
struct HandSkeletonOverlay: View {
    let pose: HandPose

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let connections: [(HandPose.Point?, HandPose.Point?)] = [
                    (pose.wrist, pose.thumbTip),
                    (pose.wrist, pose.indexMCP),
                    (pose.indexMCP, pose.indexTip),
                    (pose.wrist, pose.middleMCP),
                    (pose.middleMCP, pose.middleTip),
                    (pose.wrist, pose.ringMCP),
                    (pose.ringMCP, pose.ringTip),
                    (pose.wrist, pose.littleMCP),
                    (pose.littleMCP, pose.littleTip)
                ]

                for (a, b) in connections {
                    guard let a, let b else { continue }
                    var path = Path()
                    path.move(to: convert(a.location, in: size))
                    path.addLine(to: convert(b.location, in: size))
                    context.stroke(path, with: .color(.white.opacity(0.65)), lineWidth: 2)
                }

                let points: [(HandPose.Point?, Color)] = [
                    (pose.wrist, .white),
                    (pose.thumbTip, .yellow),
                    (pose.indexTip, .green),
                    (pose.middleTip, .cyan),
                    (pose.ringTip, .blue),
                    (pose.littleTip, .purple)
                ]

                for (point, color) in points {
                    guard let point else { continue }
                    let p = convert(point.location, in: size)
                    let radius: CGFloat = 6
                    let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// Vision points are normalized with origin at the bottom-left; SwiftUI
    /// Canvas draws with origin top-left, so Y is flipped here.
    private func convert(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
    }
}
