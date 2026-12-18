import SwiftUI

// MARK: - Themes

/// Light, dark, or whatever the Mac is set to.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case automatic, light, dark

    var id: String { rawValue }

    var name: String {
        switch self {
        case .automatic: return "Automatic"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    /// What the whole app is drawn in. Nil means "follow the Mac".
    var nsAppearance: NSAppearance? {
        switch self {
        case .automatic: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// The colour used for buttons, switches, rings, selections and anything "chosen".
enum AccentChoice: String, CaseIterable, Identifiable {
    case app, mac, blue, purple, pink, red, orange, yellow, green, teal, graphite, custom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .app: return "Life Dashboard blue"
        case .mac: return "Same as the Mac"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .teal: return "Teal"
        case .graphite: return "Graphite"
        case .custom: return "Your own colour"
        }
    }

    /// The colour itself, a little brighter in dark mode so it reads on dark cards.
    var color: Color {
        switch self {
        case .app: return Color.accentColor
        case .mac: return Color(nsColor: .controlAccentColor)
        case .blue: return Color(light: 0x0A72E8, dark: 0x3B9BFF)
        case .purple: return Color(light: 0x8A44D4, dark: 0xB27BF2)
        case .pink: return Color(light: 0xD6336C, dark: 0xF2729C)
        case .red: return Color(light: 0xD23F3A, dark: 0xF0706A)
        case .orange: return Color(light: 0xE8830C, dark: 0xF09A2E)
        case .yellow: return Color(light: 0xC28E00, dark: 0xF2C230)
        case .green: return Color(light: 0x16996A, dark: 0x2DB884)
        case .teal: return Color(light: 0x128EA3, dark: 0x3CC3D6)
        case .graphite: return Color(light: 0x6E6E73, dark: 0x9A9AA0)
        case .custom: return Color(nsColor: NSColor(hex: AccentChoice.customHex))
        }
    }

    /// What controls are tinted with. The default leaves the app's own colour alone.
    var tint: Color? { self == .app ? nil : color }

    /// Where the choice is saved (UserDefaults).
    static let key = "theme.accent"

    /// "Your own colour" (28 Nov): picked with the colour well in Settings, General, Appearance,
    /// saved as 0xRRGGBB in UserDefaults theme.accentCustom. Same colour in light and dark.
    static let customKey = "theme.accentCustom"

    static var customHex: UInt32 {
        UInt32(truncatingIfNeeded: UserDefaults.standard.object(forKey: customKey) as? Int ?? 0x3FDBFF)
    }

    static func hex(of color: Color) -> UInt32 {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return customHex }
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent)
    }

    /// The choice saved in Settings (readable from anywhere, not just the main thread).
    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .app
    }
}

/// How the Away lock screen looks.
enum LockLook: String, CaseIterable, Identifiable {
    case dark, matchApp

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dark: return "Always dark"
        case .matchApp: return "Match the app"
        }
    }
}

extension Theme {
    /// The accent colour picked in Settings, General, Appearance. Use this instead of Color.accentColor.
    static var accent: Color { AccentChoice.current.color }
}

/// Themes: light, dark or automatic, and an accent colour, for the whole app and the lock screen.
/// Kept on this Mac only (UserDefaults theme.*), so the iPhone keeps its own look.
@MainActor
final class AppTheme: ObservableObject {
    static let shared = AppTheme()

    static let appearanceKey = "theme.appearance"
    static let accentKey = AccentChoice.key
    static let lockLookKey = "theme.lockLook"
    static let lockAccentKey = "theme.lockAccent"

    @Published var appearance: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
            apply()
        }
    }

    @Published var accent: AccentChoice {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: Self.accentKey) }
    }

    /// The colour behind "Your own colour". Setting it also picks it as the accent.
    @Published var customHex: UInt32 {
        didSet { UserDefaults.standard.set(Int(customHex), forKey: AccentChoice.customKey) }
    }

    /// Every screen in full-screen Joey drawn in Joey's dark look (JoeyLook, 28 Nov).
    @Published var joeyLook: Bool {
        didSet { UserDefaults.standard.set(joeyLook, forKey: JoeyLook.key) }
    }

    @Published var lockLook: LockLook {
        didSet { UserDefaults.standard.set(lockLook.rawValue, forKey: Self.lockLookKey) }
    }

    /// The lock screen's unlock arrow and Away sign in the accent colour (otherwise plain white or black).
    @Published var accentOnLock: Bool {
        didSet { UserDefaults.standard.set(accentOnLock, forKey: Self.lockAccentKey) }
    }

    private init() {
        let defaults = UserDefaults.standard
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Self.appearanceKey) ?? "") ?? .automatic
        accent = AccentChoice.current
        customHex = AccentChoice.customHex
        joeyLook = defaults.object(forKey: JoeyLook.key) as? Bool ?? true
        lockLook = LockLook(rawValue: defaults.string(forKey: Self.lockLookKey) ?? "") ?? .dark
        accentOnLock = defaults.object(forKey: Self.lockAccentKey) as? Bool ?? true
    }

    /// Puts the chosen light or dark look on every window (main window, menu bar panel, welcome, ⌘K box).
    func apply() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// True when nothing has been changed from how the app first looked.
    var isDefault: Bool {
        appearance == .automatic && accent == .app && lockLook == .dark && accentOnLock && joeyLook
    }

    func reset() {
        appearance = .automatic
        accent = .app
        lockLook = .dark
        accentOnLock = true
        joeyLook = true
    }

    /// True when the lock screen should be drawn light.
    var lockIsLight: Bool {
        guard lockLook == .matchApp else { return false }
        let look = appearance.nsAppearance ?? NSApp.effectiveAppearance
        return look.bestMatch(from: [.aqua, .darkAqua]) == .aqua
    }

    // MARK: ⌘K

    /// "Dark Mode", "Light Mode", "Automatic Appearance" and "Accent Colour" in the search box.
    static func paletteCommands() -> [PaletteCommand] {
        let theme = AppTheme.shared
        var list: [PaletteCommand] = AppearanceMode.allCases.map { mode in
            let title: String
            switch mode {
            case .automatic: title = "Automatic Appearance"
            case .light: title = "Light Mode"
            case .dark: title = "Dark Mode"
            }
            return PaletteCommand(id: "theme.\(mode.rawValue)", title: title,
                                  subtitle: theme.appearance == mode ? "Life Dashboard is using this now" : "Life Dashboard only; the Mac stays as it is",
                                  symbol: mode.symbol, group: "Appearance",
                                  keywords: "theme appearance look light dark mode night day automatic colour color",
                                  accessory: "Theme", verb: "Use", keepsOpen: true) {
                AppTheme.shared.appearance = mode
            }
        }
        list.append(PaletteCommand(id: "theme.accent", title: "Accent Colour",
                                   subtitle: "Now: \(theme.accent.name)", symbol: "paintpalette.fill", group: "Appearance",
                                   keywords: "theme accent colour color tint highlight",
                                   accessory: "Theme", verb: "Choose", opens: accentList()) {})
        return list
    }

    private static func accentList() -> PaletteList {
        PaletteList(id: "accent", title: "Accent Colour", symbol: "paintpalette.fill", placeholder: "Pick a colour…") { query in
            let words = PaletteView.words(query)
            return AccentChoice.allCases.filter { choice in
                words.isEmpty || words.allSatisfy { choice.name.lowercased().contains($0) }
            }.map { choice in
                PaletteCommand(id: "theme.accent.\(choice.rawValue)", title: choice.name,
                               subtitle: AppTheme.shared.accent == choice ? "In use" : "",
                               symbol: AppTheme.shared.accent == choice ? "checkmark.circle.fill" : "circle.fill",
                               group: "Accent Colour", keywords: "accent colour color",
                               accessory: "Theme", verb: "Use", remember: false) {
                    AppTheme.shared.accent = choice
                }
            }
        }
    }
}

/// Tints every control with the chosen accent, and redraws the screens when it changes so
/// everything that uses Theme.accent picks the new colour up straight away.
struct ThemedAccent: ViewModifier {
    @ObservedObject private var theme = AppTheme.shared

    func body(content: Content) -> some View {
        content
            .tint(theme.accent.tint)
            .accentColor(theme.accent.tint)
            .id("\(theme.accent.rawValue)-\(theme.customHex)-\(theme.joeyLook)")
    }
}

// MARK: - Joey's look on every screen (28 Nov)

/// When Life Dashboard opens as full-screen Joey, the classic screens shown inside it
/// (All screens) are drawn like Joey: a dark ink page with a soft glow, and cards edged in the
/// accent colour (Joey's cyan when the accent is left as Life Dashboard blue).
/// PageBackground and CardBackground in Theme.swift read this. UserDefaults theme.joeyLook (on).
enum JoeyLook {
    static let key = "theme.joeyLook"

    static var isOn: Bool {
        // Same rule as JoeyInterface.fullScreen, read straight from UserDefaults ("interface").
        (UserDefaults.standard.string(forKey: "interface") ?? "full") == "full"
            && (UserDefaults.standard.object(forKey: key) as? Bool ?? true)
    }

    /// The glow and card edges: Joey's cyan unless another accent was picked.
    static var glow: Color { AccentChoice.current == .app ? JarvisStyle.cyan : Theme.accent }
}

// MARK: - Settings

/// Settings, General, Appearance.
struct AppearanceSettingsSection: View {
    @ObservedObject private var theme = AppTheme.shared

    var body: some View {
        Section("Appearance") {
            Picker("Light or dark", selection: $theme.appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Label(mode.name, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            LabeledContent("Accent colour") {
                HStack(spacing: 8) {
                    ForEach(AccentChoice.allCases.filter { $0 != .custom }) { choice in
                        AccentSwatch(choice: choice, isOn: theme.accent == choice) {
                            theme.accent = choice
                        }
                    }
                    // Any colour at all: the colour well picks it and makes it the accent.
                    ColorPicker("Your own colour", selection: Binding(
                        get: { Color(nsColor: NSColor(hex: theme.customHex)) },
                        set: { color in
                            theme.customHex = AccentChoice.hex(of: color)
                            theme.accent = .custom
                        }), supportsOpacity: false)
                        .labelsHidden()
                        .help("Pick any colour")
                        .overlay(alignment: .bottom) {
                            if theme.accent == .custom {
                                Capsule().fill(theme.accent.color).frame(width: 14, height: 2).offset(y: 5)
                            }
                        }
                }
            }
            Text(theme.accent.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)

            Toggle("Every screen in full-screen Joey uses Joey's dark look", isOn: $theme.joeyLook)
                .help("Pages opened from All screens get Joey's dark background and cards lit in the accent colour. Off = the classic light or dark pages.")

            Picker("Lock screen", selection: $theme.lockLook) {
                ForEach(LockLook.allCases) { look in
                    Text(look.name).tag(look)
                }
            }
            Toggle("Use the accent colour on the lock screen", isOn: $theme.accentOnLock)

            HStack {
                Text("Automatic follows your Mac's light or dark setting. Only Life Dashboard changes; the rest of the Mac stays as it is. Also in ⌘K: \"Dark Mode\", \"Light Mode\", \"Accent Colour\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Button("Reset") { theme.reset() }
                    .disabled(theme.isDefault)
            }
        }
    }
}

/// One round colour button. The chosen one has a ring and a tick.
struct AccentSwatch: View {
    let choice: AccentChoice
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if choice == .mac {
                    // "Same as the Mac" is a split circle so it reads as "whatever the Mac uses".
                    Circle().fill(AngularGradient(colors: [.blue, .purple, .pink, .red, .orange, .yellow, .green, .teal, .blue],
                                                  center: .center))
                } else {
                    Circle().fill(choice.color)
                }
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 20, height: 20)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
            .padding(3)
            .overlay(Circle().strokeBorder(isOn ? choice.color : (hovering ? Theme.track : .clear), lineWidth: 2))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(choice.name)
        .accessibilityLabel(choice.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
