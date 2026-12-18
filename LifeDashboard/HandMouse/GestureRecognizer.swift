// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import CoreGraphics

protocol GestureRecognizerDelegate: AnyObject {
    func gestureRecognizer(_ recognizer: GestureRecognizer, didRecognize gesture: GestureType, at point: CGPoint)
    func gestureRecognizer(_ recognizer: GestureRecognizer, didScroll deltaY: Double, deltaX: Double)
}

/// Turns a stream of HandPose frames into discrete gesture events: clicks,
/// double-clicks, drag start/end, scroll, Mission Control, and desktop
/// swipes. All thresholds are adjustable through HandMouseSettings so accidental
/// clicks can be tuned out per-user.
final class GestureRecognizer {
    weak var delegate: GestureRecognizerDelegate?
    var settings: HandMouseSettings

    private var state = PinchState()
    private var recentWristPositions: [(t: TimeInterval, x: Double)] = []

    init(settings: HandMouseSettings) {
        self.settings = settings
    }

    func reset() {
        state = PinchState()
        recentWristPositions.removeAll()
    }

    func process(pose: HandPose, mappedCursorPoint: CGPoint, timestamp: TimeInterval) {
        guard pose.isValid else { return }

        handlePinches(pose: pose, cursorPoint: mappedCursorPoint, timestamp: timestamp)
        handleScroll(pose: pose, timestamp: timestamp)
        handleMissionControlAndSwipes(pose: pose, timestamp: timestamp)
    }

    // MARK: - Pinch: left click / right click / double click / drag

    private func handlePinches(pose: HandPose, cursorPoint: CGPoint, timestamp: TimeInterval) {
        let leftDistance = HandPose.distance(pose.thumbTip, pose.indexTip)
        let rightDistance = HandPose.distance(pose.thumbTip, pose.middleTip)

        // --- Left pinch: click / double click / drag ---
        if let d = leftDistance {
            if !state.isPinchingLeft && d < settings.pinchThreshold {
                state.isPinchingLeft = true
                state.pinchStartTime = timestamp
            } else if state.isPinchingLeft && d > settings.pinchReleaseThreshold {
                state.isPinchingLeft = false
                let heldDuration = timestamp - (state.pinchStartTime ?? timestamp)

                if state.isDragging {
                    delegate?.gestureRecognizer(self, didRecognize: .dragEnd, at: cursorPoint)
                    state.isDragging = false
                } else if heldDuration < settings.dragHoldDuration {
                    // A short pinch could be the first half of a double click.
                    if timestamp - state.lastClickTime <= settings.doubleClickInterval {
                        delegate?.gestureRecognizer(self, didRecognize: .doubleClick, at: cursorPoint)
                        state.lastClickTime = 0
                    } else {
                        delegate?.gestureRecognizer(self, didRecognize: .leftClick, at: cursorPoint)
                        state.lastClickTime = timestamp
                    }
                }
            } else if state.isPinchingLeft && !state.isDragging {
                let heldDuration = timestamp - (state.pinchStartTime ?? timestamp)
                if heldDuration >= settings.dragHoldDuration {
                    state.isDragging = true
                    delegate?.gestureRecognizer(self, didRecognize: .dragStart, at: cursorPoint)
                }
            } else if state.isDragging {
                delegate?.gestureRecognizer(self, didRecognize: .dragging, at: cursorPoint)
            }
        }

        // --- Right pinch: right click -- ignored mid-drag to avoid conflicts ---
        if let d = rightDistance, !state.isDragging {
            if !state.isPinchingRight && d < settings.pinchThreshold {
                state.isPinchingRight = true
            } else if state.isPinchingRight && d > settings.pinchReleaseThreshold {
                state.isPinchingRight = false
                delegate?.gestureRecognizer(self, didRecognize: .rightClick, at: cursorPoint)
            }
        }
    }

    // MARK: - Two-finger scroll (index + middle extended, ring curled)

    private func handleScroll(pose: HandPose, timestamp: TimeInterval) {
        let indexExtended = HandPose.isExtended(tip: pose.indexTip, knuckle: pose.indexMCP, wrist: pose.wrist)
        let middleExtended = HandPose.isExtended(tip: pose.middleTip, knuckle: pose.middleMCP, wrist: pose.wrist)
        let ringCurled = !HandPose.isExtended(tip: pose.ringTip, knuckle: pose.ringMCP, wrist: pose.wrist)

        let scrollPoseActive = indexExtended && middleExtended && ringCurled
            && !state.isPinchingLeft && !state.isPinchingRight

        guard scrollPoseActive, let indexY = pose.indexTip?.location.y, let middleY = pose.middleTip?.location.y else {
            state.isScrolling = false
            state.lastScrollY = nil
            return
        }

        let avgY = (Double(indexY) + Double(middleY)) / 2.0
        defer { state.lastScrollY = avgY }

        guard let lastY = state.lastScrollY else {
            state.isScrolling = true
            return
        }

        let deltaNormalized = avgY - lastY // Vision Y grows upward
        let pixels = deltaNormalized * settings.scrollSensitivity
        if abs(pixels) > 0.5 {
            delegate?.gestureRecognizer(self, didScroll: pixels, deltaX: 0)
        }
    }

    // MARK: - Mission Control (open palm held still) and desktop swipes (open palm swiped fast)

    private func handleMissionControlAndSwipes(pose: HandPose, timestamp: TimeInterval) {
        let fingers: [(HandPose.Point?, HandPose.Point?)] = [
            (pose.indexTip, pose.indexMCP), (pose.middleTip, pose.middleMCP),
            (pose.ringTip, pose.ringMCP), (pose.littleTip, pose.littleMCP)
        ]
        let extendedCount = fingers.filter { HandPose.isExtended(tip: $0.0, knuckle: $0.1, wrist: pose.wrist) }.count
        let isOpenPalm = extendedCount >= 4

        guard let wristX = pose.wrist?.location.x else { return }
        recentWristPositions.append((t: timestamp, x: Double(wristX)))
        recentWristPositions.removeAll { timestamp - $0.t > 0.4 }

        guard isOpenPalm, let oldest = recentWristPositions.first, let newest = recentWristPositions.last else { return }

        let canFireAgain = state.lastSystemGestureTime == nil || timestamp - state.lastSystemGestureTime! > 0.8

        // Mission Control: open palm held nearly still for a beat.
        let travel = abs(newest.x - oldest.x)
        let duration = timestamp - oldest.t
        if duration > 0.45 && travel < 0.03 && canFireAgain {
            state.lastSystemGestureTime = timestamp
            delegate?.gestureRecognizer(self, didRecognize: .missionControl, at: .zero)
            return
        }

        // Swipe desktops: open palm moving quickly and consistently left or
        // right over a short window.
        guard recentWristPositions.count >= 4 else { return }
        let dt = newest.t - oldest.t
        guard dt > 0.05 else { return }
        let velocity = (newest.x - oldest.x) / dt // normalized units / second
        if abs(velocity) > 1.8 && canFireAgain {
            state.lastSystemGestureTime = timestamp
            delegate?.gestureRecognizer(self, didRecognize: velocity > 0 ? .swipeRight : .swipeLeft, at: .zero)
            recentWristPositions.removeAll()
        }
    }
}
