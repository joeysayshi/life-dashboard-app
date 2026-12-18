import SwiftUI
import UIKit
import AudioToolbox

enum Palette {
    static var page: Color { LookStore.pageColor }
    static var card: Color { LookStore.cardColor }
    static let track = Color.primary.opacity(0.12)
    static let hairline = Color.primary.opacity(0.08)

    static let good = Color(light: 0x16996A, dark: 0x2DB884)
    static let ember = Color(light: 0xE8830C, dark: 0xF09A2E)
    static let warn = Color(light: 0xD23F3A, dark: 0xF0706A)
    static let water = Color(light: 0x2A78D6, dark: 0x4C9BF0)
    static let coffee = Color(light: 0x8A5A36, dark: 0xB98A62)
}

extension Color {
    /// A colour with separate light and dark values, each given as 0xRRGGBB.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension Font {
    /// New York, for titles. Everything else is San Francisco.
    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// Rounded digits that don't jiggle as they change.
    static func stat(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

/// The surface most content sits on.
struct Card<Content: View>: View {
    var title: String? = nil
    var trailing: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.headline)
                    Spacer(minLength: 8)
                    if let trailing {
                        Text(trailing)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(18)
    }
}

struct Ring: View {
    var progress: Double
    var color: Color = .accentColor
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle()
                .stroke(Palette.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .animation(.easeOut(duration: 0.3), value: progress)
    }
}

struct CheckMark: View {
    var isOn: Bool
    var color: Color = .accentColor
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(isOn ? color : Color.secondary.opacity(0.5), lineWidth: 1.5)
            if isOn {
                Circle().fill(color)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Shown when a screen has nothing yet, or couldn't load.
struct Hint: View {
    var symbol: String
    var title: String
    var message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
    }
}

/// What a screen shows before its first answer from the Mac.
struct Loading: View {
    var problem: String?

    var body: some View {
        if let problem {
            Hint(symbol: "wifi.exclamationmark", title: "Not connected", message: problem)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
        }
    }
}

extension Double {
    /// "7", "7.5": drops a trailing ".0".
    var trimmed: String {
        if self == rounded() && abs(self) < 1e12 { return String(Int(self)) }
        return String(format: "%.1f", self)
    }
}

enum TimeText {
    /// "25:00" from seconds.
    static func clock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    static func time(_ stamp: Double) -> String {
        Date(timeIntervalSince1970: stamp).formatted(date: .omitted, time: .shortened)
    }
}

/// Taps you can feel, with a click or whoosh to match. Both follow "Sounds and haptics"
/// (Settings, General; UserDefaults fx.on, on). Sounds also follow the ring/silent switch.
enum Haptics {
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "fx.on") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "fx.on") }
    }

    static func tap() {
        guard isOn else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Sounds.play(.click)
    }

    static func success() {
        guard isOn else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Sounds.play(.whoosh)
    }

    /// Something didn't go through.
    static func warning() {
        guard isOn else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        Sounds.play(.buzz)
    }

    /// A crisp tick for picking between options.
    static func select() {
        guard isOn else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

/// The app's little sounds: iOS's own system sounds, so nothing extra is bundled.
enum Sounds {
    enum Kind {
        case click, whoosh, buzz
        /// Joey starts listening or working, and finishes.
        case wake, done
    }

    static func play(_ kind: Kind) {
        guard Haptics.isOn else { return }
        let id: SystemSoundID
        switch kind {
        case .click: id = 1104
        case .whoosh: id = 1001
        case .buzz: id = 1073
        case .wake: id = 1113
        case .done: id = 1114
        }
        AudioServicesPlaySystemSound(id)
        if kind == .wake || kind == .done {
            UIImpactFeedbackGenerator(style: kind == .wake ? .medium : .soft).impactOccurred()
        }
    }
}

// MARK: - Liquid Glass

extension View {
    /// A card in Liquid Glass on iOS 26 and later, and the solid card before that.
    @ViewBuilder
    func glassCard(_ radius: CGFloat = 18) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self.background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.card))
        }
    }

    /// The page behind the cards: the solid background chosen in Settings.
    func pageWash() -> some View {
        background(PageWash())
    }
}

struct PageWash: View {
    @ObservedObject private var look = AppLook.shared

    var body: some View {
        let _ = look.version
        return ZStack {
            // One solid colour, chosen in More, Settings.
            Palette.page
            if JoeyLook.isOn { JoeyHUDWash() }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
