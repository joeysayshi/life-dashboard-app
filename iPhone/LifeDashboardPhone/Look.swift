import SwiftUI

// The app's look and your choices, set in More, Settings: a solid background colour (no washes),
// an accent colour, your name, and which pages show on More and in what order.

/// The colours on offer. Plain solids.
enum LookColors {
    struct Swatch: Identifiable, Hashable {
        var id: String
        var name: String
        var hex: UInt32
        /// True when text on it should be light.
        var dark: Bool
    }

    static let backgrounds: [Swatch] = [
        Swatch(id: "system", name: "Automatic", hex: 0, dark: false),
        Swatch(id: "joey", name: "Joey", hex: 0x061019, dark: true),
        Swatch(id: "black", name: "Black", hex: 0x000000, dark: true),
        Swatch(id: "graphite", name: "Graphite", hex: 0x1C1C1E, dark: true),
        Swatch(id: "navy", name: "Navy", hex: 0x0E1A2E, dark: true),
        Swatch(id: "forest", name: "Forest", hex: 0x0F2A1E, dark: true),
        Swatch(id: "plum", name: "Plum", hex: 0x2A1330, dark: true),
        Swatch(id: "maroon", name: "Maroon", hex: 0x34110F, dark: true),
        Swatch(id: "slate", name: "Slate", hex: 0x2B3440, dark: true),
        Swatch(id: "white", name: "White", hex: 0xFFFFFF, dark: false),
        Swatch(id: "sand", name: "Sand", hex: 0xF3EBDD, dark: false),
        Swatch(id: "mint", name: "Mint", hex: 0xE3F4EC, dark: false),
        Swatch(id: "sky", name: "Sky", hex: 0xE4EEFB, dark: false),
        Swatch(id: "blush", name: "Blush", hex: 0xF9E6EA, dark: false),
    ]

    static let accents: [Swatch] = [
        Swatch(id: "cyan", name: "Joey cyan", hex: 0x4FD8F5, dark: false),
        Swatch(id: "indigo", name: "Indigo", hex: 0x7C7CF2, dark: true),
        Swatch(id: "blue", name: "Blue", hex: 0x2F80ED, dark: true),
        Swatch(id: "teal", name: "Teal", hex: 0x1EA7B8, dark: true),
        Swatch(id: "green", name: "Green", hex: 0x22A86B, dark: true),
        Swatch(id: "yellow", name: "Yellow", hex: 0xE6B000, dark: false),
        Swatch(id: "orange", name: "Orange", hex: 0xF08A24, dark: true),
        Swatch(id: "red", name: "Red", hex: 0xE5484D, dark: true),
        Swatch(id: "pink", name: "Pink", hex: 0xE5609E, dark: true),
        Swatch(id: "purple", name: "Purple", hex: 0x9B5DE5, dark: true),
        Swatch(id: "mono", name: "Mono", hex: 0x8E8E93, dark: true),
    ]
}

/// Read anywhere, any thread (plain UserDefaults).
enum LookStore {
    static var backgroundID: String { UserDefaults.standard.string(forKey: "look.background") ?? "system" }
    static var accentID: String { UserDefaults.standard.string(forKey: "look.accent") ?? "indigo" }
    static var name: String { UserDefaults.standard.string(forKey: "look.name") ?? "" }

    static var background: LookColors.Swatch? {
        LookColors.backgrounds.first { $0.id == backgroundID && $0.id != "system" }
    }

    static var pageColor: Color {
        guard let swatch = background else { return Color(uiColor: .systemGroupedBackground) }
        return Color(lookHex: swatch.hex)
    }

    /// Cards: a step lighter (or darker) than the page.
    static var cardColor: Color {
        guard let swatch = background else { return Color(uiColor: .secondarySystemGroupedBackground) }
        return swatch.dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
    }

    static var accentColor: Color {
        Color(lookHex: (LookColors.accents.first { $0.id == accentID } ?? LookColors.accents[0]).hex)
    }

    static var scheme: ColorScheme? {
        guard let swatch = background else { return nil }
        return swatch.dark ? .dark : .light
    }
}

/// The settings screen and everything that redraws when they change.
@MainActor
final class AppLook: ObservableObject {
    static let shared = AppLook()

    @Published var background = LookStore.backgroundID { didSet { save("look.background", background) } }
    @Published var accent = LookStore.accentID { didSet { save("look.accent", accent) } }
    @Published var name = LookStore.name { didSet { save("look.name", name) } }
    /// Bumped on every change so the whole app redraws in the new colours.
    @Published private(set) var version = 0

    private func save(_ key: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: key)
        version += 1
    }
}

extension Color {
    init(lookHex hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

