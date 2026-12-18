// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import AppKit
import SwiftUI

/// What kind of click just happened, purely for picking a ripple color and
/// (later, if wanted) an icon. Mission Control / swipe gestures don't get a
/// ripple since they don't have a single natural on-screen point.
enum RippleKind {
    case leftClick, rightClick, doubleClick, dragStart, dragEnd

    var color: Color {
        switch self {
        case .leftClick: return .green
        case .rightClick: return .orange
        case .doubleClick: return .blue
        case .dragStart, .dragEnd: return .purple
        }
    }
}

/// A tiny, transparent, click-through window that shows a brief animated
/// ripple wherever a gesture-triggered click lands. With hands-free control
/// there's no physical click feel to confirm something registered, so this
/// gives an immediate, visible "yes, that worked" right at the cursor --
/// system-wide, not just inside the app's own windows.
@MainActor
final class ClickFeedbackController {
    static let shared = ClickFeedbackController()

    private let window: NSWindow
    private let rippleState = RippleState()
    private let windowSize: CGFloat = 140

    private init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowSize, height: windowSize),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true // click-through: must never intercept real clicks
        window.isReleasedWhenClosed = false
        window.level = .screenSaver // sits above normal windows and the menu bar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: ClickRippleOverlayView(state: rippleState))
        window.orderFrontRegardless()
    }

    /// `quartzPoint` is in CGEvent/Quartz coordinates (origin top-left of
    /// the primary screen, Y growing downward) -- the same space
    /// CoordinateMapper and MouseController already work in -- so it's
    /// converted to AppKit's bottom-left-origin space here before
    /// positioning the window.
    func showRipple(at quartzPoint: CGPoint, kind: RippleKind) {
        guard let primary = NSScreen.screens.first else { return }
        let appKitPoint = CGPoint(x: quartzPoint.x, y: primary.frame.height - quartzPoint.y)
        window.setFrameOrigin(CGPoint(x: appKitPoint.x - windowSize / 2, y: appKitPoint.y - windowSize / 2))
        rippleState.fire(kind)
    }
}

@MainActor
private final class RippleState: ObservableObject {
    @Published var scale: CGFloat = 0.3
    @Published var opacity: Double = 0
    @Published var color: Color = .green

    /// Resets to the starting frame instantly (no animation), then animates
    /// out to the target frame. Doing the reset outside `withAnimation`
    /// means firing again mid-animation restarts cleanly instead of
    /// jumping or blending oddly.
    func fire(_ kind: RippleKind) {
        color = kind.color
        scale = 0.3
        opacity = 0.9
        withAnimation(.easeOut(duration: 0.5)) {
            scale = 1.8
            opacity = 0
        }
    }
}

private struct ClickRippleOverlayView: View {
    @ObservedObject fileprivate var state: RippleState
    private let ringDiameter: CGFloat = 36

    var body: some View {
        ZStack {
            Circle()
                .stroke(state.color, lineWidth: 3)
                .frame(width: ringDiameter, height: ringDiameter)
            Circle()
                .fill(state.color)
                .frame(width: 8, height: 8)
        }
        .scaleEffect(state.scale)
        .opacity(state.opacity)
        .frame(width: 140, height: 140)
    }
}
