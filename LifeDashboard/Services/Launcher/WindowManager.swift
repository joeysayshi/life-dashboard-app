import SwiftUI
import Carbon.HIToolbox

/// Where a window can go, like Raycast's Window Management.
enum WindowSpot: String, CaseIterable, Identifiable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, almostMaximize, center, reasonableSize
    case nextDisplay, restore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left Quarter"
        case .topRight: return "Top Right Quarter"
        case .bottomLeft: return "Bottom Left Quarter"
        case .bottomRight: return "Bottom Right Quarter"
        case .leftThird: return "First Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Last Third"
        case .leftTwoThirds: return "First Two Thirds"
        case .rightTwoThirds: return "Last Two Thirds"
        case .maximize: return "Maximize"
        case .almostMaximize: return "Almost Maximize"
        case .center: return "Center"
        case .reasonableSize: return "Reasonable Size"
        case .nextDisplay: return "Next Display"
        case .restore: return "Restore"
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .leftThird, .centerThird, .rightThird: return "rectangle.split.3x1"
        case .leftTwoThirds, .rightTwoThirds: return "rectangle.split.2x1"
        case .maximize: return "arrow.up.left.and.arrow.down.right"
        case .almostMaximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .reasonableSize: return "macwindow"
        case .nextDisplay: return "display.2"
        case .restore: return "arrow.uturn.backward"
        }
    }

    /// The shortcut it gets when window shortcuts are on (⌃⌥ plus a key), shown in the box.
    var shortcutKey: (code: Int, label: String)? {
        switch self {
        case .leftHalf: return (kVK_LeftArrow, "←")
        case .rightHalf: return (kVK_RightArrow, "→")
        case .topHalf: return (kVK_UpArrow, "↑")
        case .bottomHalf: return (kVK_DownArrow, "↓")
        case .maximize: return (kVK_Return, "↩")
        case .center: return (kVK_ANSI_C, "C")
        case .topLeft: return (kVK_ANSI_U, "U")
        case .topRight: return (kVK_ANSI_I, "I")
        case .bottomLeft: return (kVK_ANSI_J, "J")
        case .bottomRight: return (kVK_ANSI_K, "K")
        case .leftThird: return (kVK_ANSI_D, "D")
        case .centerThird: return (kVK_ANSI_F, "F")
        case .rightThird: return (kVK_ANSI_G, "G")
        case .leftTwoThirds: return (kVK_ANSI_E, "E")
        case .rightTwoThirds: return (kVK_ANSI_T, "T")
        case .nextDisplay: return (kVK_ANSI_N, "N")
        case .restore: return (kVK_Delete, "⌫")
        case .almostMaximize, .reasonableSize: return nil
        }
    }

    var shortcutLabel: String {
        guard let key = shortcutKey else { return "" }
        return "⌃⌥" + key.label
    }

    /// The new frame inside a screen's usable area (bottom-left origin, like AppKit).
    func frame(in area: CGRect, current: CGRect) -> CGRect {
        let x = area.minX, y = area.minY, w = area.width, h = area.height
        switch self {
        case .leftHalf: return CGRect(x: x, y: y, width: w / 2, height: h)
        case .rightHalf: return CGRect(x: x + w / 2, y: y, width: w / 2, height: h)
        case .topHalf: return CGRect(x: x, y: y + h / 2, width: w, height: h / 2)
        case .bottomHalf: return CGRect(x: x, y: y, width: w, height: h / 2)
        case .topLeft: return CGRect(x: x, y: y + h / 2, width: w / 2, height: h / 2)
        case .topRight: return CGRect(x: x + w / 2, y: y + h / 2, width: w / 2, height: h / 2)
        case .bottomLeft: return CGRect(x: x, y: y, width: w / 2, height: h / 2)
        case .bottomRight: return CGRect(x: x + w / 2, y: y, width: w / 2, height: h / 2)
        case .leftThird: return CGRect(x: x, y: y, width: w / 3, height: h)
        case .centerThird: return CGRect(x: x + w / 3, y: y, width: w / 3, height: h)
        case .rightThird: return CGRect(x: x + 2 * w / 3, y: y, width: w / 3, height: h)
        case .leftTwoThirds: return CGRect(x: x, y: y, width: 2 * w / 3, height: h)
        case .rightTwoThirds: return CGRect(x: x + w / 3, y: y, width: 2 * w / 3, height: h)
        case .maximize: return area
        case .almostMaximize: return area.insetBy(dx: w * 0.05, dy: h * 0.05)
        case .center:
            let width = min(current.width, w), height = min(current.height, h)
            return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        case .reasonableSize:
            let width = min(w, max(800, w * 0.6)), height = min(h, max(600, h * 0.7))
            return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        case .nextDisplay, .restore:
            return current
        }
    }
}

/// Moves and resizes the front window of whatever app you're in, through Accessibility.
@MainActor
enum WindowManager {
    /// Frames before the last move, for Restore.
    private static var previous: [String: CGRect] = [:]

    static func apply(_ spot: WindowSpot) {
        guard AXIsProcessTrusted() else {
            MacControl.askToControl()
            LauncherHUD.show("Allow Life Dashboard in Accessibility to move windows", symbol: "hand.raised.fill")
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = focusedWindow(of: element), let current = frame(of: window) else {
            LauncherHUD.show("No window to move", symbol: "macwindow")
            return
        }
        let key = "\(app.processIdentifier)-\(title(of: window))"
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let screen = screens.first { $0.frame.contains(CGPoint(x: current.midX, y: current.midY)) } ?? NSScreen.main ?? screens[0]

        var target: CGRect
        switch spot {
        case .restore:
            guard let saved = previous[key] else {
                LauncherHUD.show("Nothing to restore", symbol: "arrow.uturn.backward")
                return
            }
            target = saved
        case .nextDisplay:
            guard screens.count > 1, let index = screens.firstIndex(of: screen) else {
                LauncherHUD.show("Only one display", symbol: "display")
                return
            }
            let next = screens[(index + 1) % screens.count]
            let from = screen.visibleFrame, to = next.visibleFrame
            // Same place and size, in proportion.
            target = CGRect(x: to.minX + (current.minX - from.minX) / from.width * to.width,
                            y: to.minY + (current.minY - from.minY) / from.height * to.height,
                            width: min(to.width, current.width / from.width * to.width),
                            height: min(to.height, current.height / from.height * to.height))
        default:
            target = spot.frame(in: screen.visibleFrame, current: current)
        }
        target = target.integral
        if spot != .restore { previous[key] = current }
        set(window, to: target)
    }

    // MARK: Accessibility

    private static func focusedWindow(of app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func title(of window: AXUIElement) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success else { return "" }
        return (value as? String) ?? ""
    }

    /// Accessibility measures from the top-left of the main display; AppKit from its bottom-left.
    private static var mainHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(x: point.x, y: mainHeight - point.y - size.height, width: size.width, height: size.height)
    }

    private static func set(_ window: AXUIElement, to rect: CGRect) {
        var point = CGPoint(x: rect.minX, y: mainHeight - rect.maxY)
        var size = rect.size
        guard let position = AXValueCreate(.cgPoint, &point), let dimensions = AXValueCreate(.cgSize, &size) else { return }
        // Size, move, then size again: some apps won't grow past the screen edge until they've moved.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
    }
}

/// ⌃⌥ plus a key moves the front window from any app (⌃⌥← left half, ⌃⌥↩ maximize and so on).
/// Off until switched on in Settings, Search.
@MainActor
final class WindowShortcuts: ObservableObject {
    static let shared = WindowShortcuts()

    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "windowShortcuts.on")
            apply()
        }
    }

    /// Shortcuts macOS or another app already had.
    @Published private(set) var taken: [String] = []

    private init() {
        isOn = UserDefaults.standard.bool(forKey: "windowShortcuts.on")
    }

    func apply() {
        GlobalSearch.shared.removeExtraHotKeys()
        taken = []
        guard isOn else { return }
        let modifiers = UInt32(controlKey | optionKey)
        for (index, spot) in WindowSpot.allCases.enumerated() {
            guard let key = spot.shortcutKey else { continue }
            let ok = GlobalSearch.shared.addExtraHotKey(id: UInt32(100 + index),
                                                        key: HotKey(keyCode: UInt32(key.code), modifiers: modifiers)) {
                WindowManager.apply(spot)
            }
            if !ok { taken.append(spot.shortcutLabel) }
        }
    }
}
