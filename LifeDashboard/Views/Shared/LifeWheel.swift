import SwiftUI

/// Radar chart of the six life areas, each scored 1...10. Unrated areas sit at the centre.
struct LifeWheel: View {
    var scores: [LifeArea: Int]
    var showLabels: Bool = true

    private let areas = LifeArea.allCases

    private func point(_ index: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
        let angle = (-90.0 + Double(index) * 360.0 / Double(areas.count)) * Double.pi / 180
        return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
    }

    private func ring(radius: CGFloat, center: CGPoint) -> Path {
        var path = Path()
        for index in areas.indices {
            let p = point(index, radius: radius, center: center)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    private func spokes(radius: CGFloat, center: CGPoint) -> Path {
        var path = Path()
        for index in areas.indices {
            path.move(to: center)
            path.addLine(to: point(index, radius: radius, center: center))
        }
        return path
    }

    private func shape(radius: CGFloat, center: CGPoint) -> Path {
        var path = Path()
        for (index, area) in areas.enumerated() {
            let score = CGFloat(scores[area] ?? 0)
            let p = point(index, radius: radius * max(0.04, score / 10), center: center)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let radius = max(10, side / 2 - (showLabels ? 36 : 6))

            ZStack {
                ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { step in
                    ring(radius: radius * CGFloat(step), center: center)
                        .stroke(Theme.hairline, lineWidth: 1)
                }
                spokes(radius: radius, center: center)
                    .stroke(Theme.hairline, lineWidth: 1)

                shape(radius: radius, center: center)
                    .fill(Theme.accent.opacity(0.16))
                shape(radius: radius, center: center)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))

                ForEach(Array(areas.enumerated()), id: \.offset) { pair in
                    let score = scores[pair.element] ?? 0
                    Circle()
                        .fill(pair.element.color)
                        .frame(width: 9, height: 9)
                        .position(point(pair.offset, radius: radius * max(0.04, CGFloat(score) / 10), center: center))
                    if showLabels {
                        VStack(spacing: 0) {
                            Text(pair.element.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(score == 0 ? "–" : "\(score)")
                                .font(.stat(13))
                        }
                        .fixedSize()
                        .position(point(pair.offset, radius: radius + 22, center: center))
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(.easeOut(duration: 0.25), value: scores)
    }
}

extension AppStore {
    var wheelScores: [LifeArea: Int] {
        var result: [LifeArea: Int] = [:]
        for area in LifeArea.allCases {
            result[area] = wheelScore(area)
        }
        return result
    }
}
