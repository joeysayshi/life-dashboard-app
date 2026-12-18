import AppKit
import CoreGraphics
import SwiftUI
import Combine

// MARK: - Display brightness

/// Sets the Studio Display's brightness (or any Apple display's) straight from Life Dashboard,
/// like the brightness slider in Control Centre.
/// Apple has no public way to do this, so it uses the same DisplayServices calls macOS's own
/// brightness keys use, loaded while the app runs. If this Mac doesn't have them, `available`
/// stays false and the sliders fall back to pressing the brightness keys.
/// Which display is picked is a Mac-only setting (UserDefaults brightness.display, the display's name).
@MainActor
final class DisplayBrightness: ObservableObject {
    static let shared = DisplayBrightness()

    /// One display whose brightness can be set.
    struct Screen: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let name: String
    }

    private enum Key {
        static let display = "brightness.display"
    }

    /// Displays whose brightness can be read and set, the Studio Display first.
    @Published private(set) var screens: [Screen] = []
    /// The display the sliders change.
    @Published private(set) var current: Screen?
    /// Its brightness, 0 to 1.
    @Published private(set) var level: Double = 0.5

    /// True when at least one display's brightness can be set directly.
    var available: Bool { current != nil }

    // The DisplayServices calls, looked up once.
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Changed = @convention(c) (CGDirectDisplayID, Double) -> Void
    private let getBrightness: GetBrightness?
    private let setBrightness: SetBrightness?
    private let canChange: CanChange?
    private let changed: Changed?

    private var watchers: Set<AnyCancellable> = []

    private init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        getBrightness = symbol("DisplayServicesGetBrightness", as: GetBrightness.self)
        setBrightness = symbol("DisplayServicesSetBrightness", as: SetBrightness.self)
        canChange = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)
        changed = symbol("DisplayServicesBrightnessChanged", as: Changed.self)

        // Plugging in, unplugging or waking a display changes the list.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &watchers)
        refresh()
    }

    // MARK: Reading

    /// Finds the displays again and reads the current one's brightness.
    func refresh() {
        guard getBrightness != nil, setBrightness != nil else {
            screens = []
            current = nil
            return
        }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return }

        var found: [Screen] = []
        for id in ids.prefix(Int(count)) where CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay {
            if let canChange, !canChange(id) { continue }
            guard read(id) != nil else { continue }
            found.append(Screen(id: id, name: Self.name(of: id)))
        }
        // The Studio Display first, then other Apple displays, then the rest.
        found.sort { rank($0) < rank($1) }
        screens = found

        let saved = UserDefaults.standard.string(forKey: Key.display)
        current = found.first { $0.name == saved } ?? found.first
        if let current, let value = read(current.id) { level = value }
    }

    /// Reads just the brightness again (the keys or Control Centre may have changed it).
    func reread() {
        guard let current, let value = read(current.id) else { return }
        if abs(value - level) > 0.004 { level = value }
    }

    private func read(_ id: CGDirectDisplayID) -> Double? {
        guard let getBrightness else { return nil }
        var value: Float = 0
        guard getBrightness(id, &value) == 0, value.isFinite else { return nil }
        return Double(min(max(value, 0), 1))
    }

    private func rank(_ screen: Screen) -> Int {
        if screen.name.localizedCaseInsensitiveContains("Studio Display") { return 0 }
        if screen.name.localizedCaseInsensitiveContains("Pro Display") { return 1 }
        return CGDisplayIsBuiltin(screen.id) != 0 ? 2 : 3
    }

    private static func name(of id: CGDirectDisplayID) -> String {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == id }) {
            return screen.localizedName
        }
        return CGDisplayIsBuiltin(id) != 0 ? "Built-in display" : "Display"
    }

    // MARK: Changing

    /// Picks which display the sliders change.
    func choose(_ screen: Screen) {
        current = screen
        UserDefaults.standard.set(screen.name, forKey: Key.display)
        if let value = read(screen.id) { level = value }
    }

    /// Sets the brightness, 0 to 1. Never goes fully black, so the screen can always be seen.
    func set(_ value: Double) {
        let clamped = min(max(value, 0.02), 1)
        level = clamped
        guard let current, let setBrightness else { return }
        _ = setBrightness(current.id, Float(clamped))
        // Lets macOS know, so Control Centre shows the same level.
        changed?(current.id, clamped)
    }

    /// A step up or down (like one press of a brightness key is about 6%).
    func nudge(by step: Double) {
        guard available else {
            Task { _ = await QuickControl.system(step > 0 ? "brightnessUp" : "brightnessDown") }
            return
        }
        set(level + step)
    }
}

// MARK: - The slider

/// A brightness slider for the display Life Dashboard picked (the Studio Display when it's plugged in).
/// `compact` is the Control screen's look; otherwise it's the bigger welcome screen look, matching the volume row.
struct BrightnessSlider: View {
    var compact = false

    @ObservedObject private var brightness = DisplayBrightness.shared
    @State private var value: Double = 0.5
    @State private var editing = false
    private let poll = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if brightness.available {
                if compact { controlRow } else { welcomeRow }
            } else if compact {
                fallbackRow
            }
        }
        .onAppear {
            brightness.refresh()
            value = brightness.level
        }
        .onReceive(poll) { _ in
            if !editing { brightness.reread() }
        }
        .onChange(of: brightness.level) { _, new in
            if !editing { value = new }
        }
    }

    private var percent: Int { Int((value * 100).rounded()) }

    private var slider: some View {
        Slider(value: Binding(get: { value }, set: { new in
            value = new
            brightness.set(new)
        }), in: 0...1) { isEditing in
            editing = isEditing
        }
        .accessibilityLabel("\(brightness.current?.name ?? "Display") brightness")
        .accessibilityValue("\(percent)%")
    }

    /// Sits in the Control screen's System panel, under the volume.
    private var controlRow: some View {
        HStack(spacing: 10) {
            Button { brightness.nudge(by: -0.0625) } label: {
                Image(systemName: "sun.min.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dimmer")
            slider
                .frame(maxWidth: 320)
            Button { brightness.nudge(by: 0.0625) } label: {
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Brighter")
            Text("\(percent)%")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
            displayPicker
        }
    }

    /// The welcome screen's row, the same size as its volume row.
    private var welcomeRow: some View {
        HStack(spacing: 14) {
            Button { brightness.nudge(by: -0.0625) } label: {
                Image(systemName: value < 0.4 ? "sun.min.fill" : "sun.max.fill")
                    .font(.title2)
                    .frame(width: 32)
            }
            .buttonStyle(.plain)
            .help("Dimmer")
            .accessibilityLabel("Dimmer")

            slider

            Text("\(percent)")
                .font(.stat(16))
                .frame(width: 36, alignment: .trailing)
        }
        .frame(maxWidth: 460)
        .help(brightness.current?.name ?? "Display brightness")
    }

    /// Only shows when more than one display can be changed.
    @ViewBuilder
    private var displayPicker: some View {
        if brightness.screens.count > 1 {
            Menu {
                ForEach(brightness.screens) { screen in
                    Button {
                        brightness.choose(screen)
                        value = brightness.level
                    } label: {
                        if screen == brightness.current {
                            Label(screen.name, systemImage: "checkmark")
                        } else {
                            Text(screen.name)
                        }
                    }
                }
            } label: {
                Text(brightness.current?.name ?? "Display")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .controlSize(.small)
        } else if let name = brightness.current?.name {
            Text(name)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    /// When the display can't be set directly: buttons that press the brightness keys instead.
    private var fallbackRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .foregroundStyle(.secondary)
            Button("Dimmer") { brightness.nudge(by: -0.0625) }
            Button("Brighter") { brightness.nudge(by: 0.0625) }
            Text("This display's brightness can't be set directly, so these press the brightness keys.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
