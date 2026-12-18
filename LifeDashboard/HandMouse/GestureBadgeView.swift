// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import SwiftUI

/// A small pill showing the most recently recognized gesture -- icon, label,
/// and a color that maps to the same color used in the on-screen click
/// ripple, so what you see in the dashboard and what flashes on-screen tell
/// a consistent story.
struct GestureBadgeView: View {
    let gesture: GestureType

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.bold())
            Text(label)
                .font(.caption.bold())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.18))
        .foregroundStyle(color)
        .clipShape(Capsule())
        .animation(.easeOut(duration: 0.2), value: gesture)
    }

    private var icon: String {
        switch gesture {
        case .leftClick: return "hand.point.up.left.fill"
        case .rightClick: return "hand.point.up.right.fill"
        case .doubleClick: return "hand.tap.fill"
        case .dragStart, .dragging: return "hand.draw.fill"
        case .dragEnd: return "hand.raised.fill"
        case .scroll: return "arrow.up.arrow.down"
        case .missionControl: return "square.grid.3x3.fill"
        case .swipeLeft: return "arrow.left"
        case .swipeRight: return "arrow.right"
        case .none: return "hand.point.up.left"
        }
    }

    private var label: String {
        switch gesture {
        case .leftClick: return "Left Click"
        case .rightClick: return "Right Click"
        case .doubleClick: return "Double Click"
        case .dragStart, .dragging: return "Dragging"
        case .dragEnd: return "Drag End"
        case .scroll: return "Scrolling"
        case .missionControl: return "Mission Control"
        case .swipeLeft: return "Swipe Left"
        case .swipeRight: return "Swipe Right"
        case .none: return "Idle"
        }
    }

    private var color: Color {
        switch gesture {
        case .leftClick: return .green
        case .rightClick: return .orange
        case .doubleClick: return .blue
        case .dragStart, .dragging, .dragEnd: return .purple
        case .scroll: return .cyan
        case .missionControl, .swipeLeft, .swipeRight: return .pink
        case .none: return .secondary
        }
    }
}
