import SwiftUI

enum Theme {
    static let window = Color(nsColor: .windowBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let hairline = Color.primary.opacity(0.08)
    static let track = Color.primary.opacity(0.13)
    static let corner: CGFloat = 14
    static let gap: CGFloat = 16
    static let pagePadding: CGFloat = 28

    /// Warm amber used for streaks and anything "lit".
    static let ember = Color(light: 0xE8830C, dark: 0xF09A2E)
    static let good = Color(light: 0x16996A, dark: 0x2DB884)
    static let warn = Color(light: 0xD23F3A, dark: 0xF0706A)

    /// Two-series chart colours (first and second slots of the categorical palette).
    static let seriesA = Color(light: 0x2A78D6, dark: 0x3987E5)
    static let seriesB = Color(light: 0xEB6834, dark: 0xD95926)
}

extension Font {
    /// New York, for page titles and the big date. Everything else is San Francisco.
    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// Rounded digits that don't jiggle as they change.
    static func stat(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

// MARK: - Panel

/// The surface most content sits on.
struct Panel<Trailing: View, Content: View>: View {
    let title: String
    let trailing: Trailing
    let content: Content

    init(_ title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.headline)
                Spacer(minLength: 8)
                trailing
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
    }
}

extension Panel where Trailing == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, trailing: { EmptyView() }, content: content)
    }
}

/// A plain surface with no title, for rows and cards.
struct Surface<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .cardBackground()
    }
}

// MARK: - Page header

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let trailing: Trailing

    init(_ title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.display(30))
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 16)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String) {
        self.init(title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

// MARK: - Small pieces

struct ProgressRing: View {
    var progress: Double
    var color: Color = Theme.accent
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .animation(.easeOut(duration: 0.3), value: progress)
    }
}

struct ProgressBar: View {
    var progress: Double
    var color: Color = Theme.accent
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(color)
                    .frame(width: max(progress > 0 ? height : 0, geo.size.width * CGFloat(min(max(progress, 0), 1))))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.3), value: progress)
    }
}

struct CheckCircle: View {
    var isOn: Bool
    var color: Color = Theme.accent
    var size: CGFloat = 20
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(isOn ? color : Color.secondary.opacity(0.55), lineWidth: 1.5)
                if isOn {
                    Circle().fill(color)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(Color.white)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Mark as not done" : "Mark as done")
    }
}

struct AreaTag: View {
    var area: LifeArea

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(area.color)
                .frame(width: 7, height: 7)
            Text(area.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct SymbolBadge: View {
    var symbol: String
    var color: Color
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(color.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(color)
            )
    }
}

struct EmptyHint: View {
    var symbol: String
    var title: String
    var message: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.callout.weight(.medium))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }
}

struct StatTile: View {
    var value: String
    var label: String
    var detail: String = ""
    var color: Color = .primary

    var body: some View {
        Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.stat(26))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                // Always present so a row of tiles lines up, with or without detail.
                Text(detail.isEmpty ? " " : detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Pickers

struct MoodPicker: View {
    @Binding var value: Int?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { level in
                Button {
                    value = (value == level) ? nil : level
                } label: {
                    Image(systemName: Mood.symbol(level))
                        .font(.system(size: 15))
                        .frame(width: 36, height: 30)
                        .foregroundStyle(value == level ? Color.white : Color.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(value == level ? Mood.color(level) : Theme.track)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Mood.name(level))
                .accessibilityLabel(Mood.name(level))
            }
        }
    }
}

/// Five rising bars, like signal strength.
struct LevelPicker: View {
    @Binding var value: Int?
    var color: Color = Theme.ember

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(1...5, id: \.self) { level in
                Button {
                    value = (value == level) ? nil : level
                } label: {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill((value ?? 0) >= level ? color : Theme.track)
                        .frame(width: 20, height: CGFloat(8 + level * 4))
                        .frame(width: 20, height: 30, alignment: .bottom)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Level \(level)")
            }
        }
    }
}

struct AreaPicker: View {
    var title: String = "Area"
    @Binding var selection: LifeArea

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(LifeArea.allCases) { area in
                Label(area.title, systemImage: area.symbol).tag(area)
            }
        }
    }
}

struct OptionalAreaPicker: View {
    var title: String = "Area"
    var noneLabel: String = "No area"
    @Binding var selection: LifeArea?

    var body: some View {
        Picker(title, selection: $selection) {
            Text(noneLabel).tag(LifeArea?.none)
            Divider()
            ForEach(LifeArea.allCases) { area in
                Label(area.title, systemImage: area.symbol).tag(LifeArea?.some(area))
            }
        }
    }
}

struct SymbolPicker: View {
    @Binding var selection: String
    var color: Color

    static let choices = [
        "figure.walk", "figure.run", "dumbbell.fill", "bicycle", "heart.fill", "bed.double.fill",
        "moon.fill", "drop.fill", "fork.knife", "leaf.fill", "book.fill", "pencil",
        "brain.head.profile", "graduationcap.fill", "music.note", "paintbrush.fill", "hammer.fill", "laptopcomputer",
        "shippingbox.fill", "banknote.fill", "creditcard.fill", "chart.line.uptrend.xyaxis", "person.2.fill", "phone.fill",
        "bubble.left.and.bubble.right.fill", "house.fill", "airplane", "camera.fill", "gamecontroller.fill", "sparkles",
        "sun.max.fill", "flame.fill", "scalemass.fill", "iphone", "pills.fill", "cup.and.saucer.fill"
    ]

    private let columns = Array(repeating: GridItem(.fixed(34), spacing: 6), count: 9)

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(SymbolPicker.choices, id: \.self) { symbol in
                Button {
                    selection = symbol
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 14))
                        .frame(width: 34, height: 30)
                        .foregroundStyle(selection == symbol ? Color.white : Color.primary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selection == symbol ? color : Theme.track)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Helpers

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    /// A colour with separate light and dark appearances.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

func clamp<T: Comparable>(_ value: T, _ lower: T, _ upper: T) -> T {
    min(max(value, lower), upper)
}

extension View {
    /// Standard page scaffold: scrolls, padded, on the window background
    /// (with a soft wash of colour behind it when Liquid Glass is on, so the glass has something to show).
    func pageBackground() -> some View {
        modifier(PageBackground())
    }

    /// The card look shared by Panel, Surface and StatTile: Liquid Glass on macOS 26 and later
    /// (Settings, General, "Liquid Glass"), otherwise the solid card with a soft shadow.
    func cardBackground(cornerRadius: CGFloat = Theme.corner) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius))
    }
}

enum LiquidGlass {
    static let key = "theme.liquidGlass"

    /// True when this Mac can show Liquid Glass (macOS 26 or later).
    static var isAvailable: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }
}

struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat
    @AppStorage(LiquidGlass.key) private var glass = true

    @AppStorage(JoeyLook.key) private var joeyLook = true
    @AppStorage("interface") private var interface = "full"
    @AppStorage(AccentChoice.key) private var accent = ""

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if joeyLook && interface == "full" {
            // Joey's look: a dark, slightly see-through card edged in the glow colour.
            content
                .environment(\.colorScheme, .dark)
                .background(shape.fill(JarvisStyle.ink.opacity(0.55)))
                .background(shape.fill(JoeyLook.glow.opacity(0.05)))
                .overlay(shape.strokeBorder(JoeyLook.glow.opacity(0.28), lineWidth: 1))
        } else if #available(macOS 26, *), glass {
            content
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(
                    shape
                        .fill(Theme.panel)
                        .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
                )
                .overlay(
                    shape.strokeBorder(Theme.hairline, lineWidth: 1)
                )
        }
    }
}

struct PageBackground: ViewModifier {
    @AppStorage(LiquidGlass.key) private var glass = true
    @AppStorage(JoeyLook.key) private var joeyLook = true
    @AppStorage("interface") private var interface = "full"
    @AppStorage(AccentChoice.key) private var accent = ""

    func body(content: Content) -> some View {
        if joeyLook && interface == "full" {
            // Inside full-screen Joey every page matches Joey: dark ink with a soft glow (JoeyLook).
            content
                .environment(\.colorScheme, .dark)
                .background {
                    ZStack {
                        JarvisStyle.ink
                        RadialGradient(colors: [JoeyLook.glow.opacity(0.16), .clear],
                                       center: .topLeading, startRadius: 0, endRadius: 760)
                        RadialGradient(colors: [JarvisStyle.blue.opacity(0.14), .clear],
                                       center: .bottomTrailing, startRadius: 0, endRadius: 820)
                    }
                    .ignoresSafeArea()
                }
        } else if LiquidGlass.isAvailable && glass {
            content.background {
                ZStack {
                    Theme.window
                    RadialGradient(colors: [Theme.ember.opacity(0.22), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: 700)
                    RadialGradient(colors: [Theme.seriesA.opacity(0.20), .clear],
                                   center: .bottomTrailing, startRadius: 0, endRadius: 800)
                    RadialGradient(colors: [Theme.good.opacity(0.10), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 500)
                }
                .ignoresSafeArea()
            }
        } else {
            content.background(Theme.window)
        }
    }
}
