import SwiftUI
import AppKit

// MARK: - Password generator in the search box (12 Dec)

/// Type "password" (or "pw", "password 24", "new password", "passphrase", "passphrase 5" or
/// "pin 6") in the ⌘K box for fresh passwords made on this Mac:
/// - Strong: letters, numbers and symbols (20 characters unless you say, or change the length in Settings).
/// - Easy to type: Apple-style groups like "fadqum-8Kepro-vytbaz", without look-alikes (0/O, 1/l/I).
/// - Passphrase: six everyday words joined by dashes, with a capital and a number.
/// - PIN: only digits, for a door code or a lock (never for an account).
/// Return copies it, ⌘↩ pastes it into the app you were in. "Generate a Password" is always in the
/// box too.
///
/// Keeping it safe:
/// - Made with the Mac's secure random numbers (SystemRandomNumberGenerator). Never saved, never
///   logged, never sent anywhere, never added to Recent, and Joey never sees it.
/// - Copied with the "concealed" marker password managers use, so Clipboard History (and other
///   clipboard apps) skip it, and the clipboard is cleared after 90 seconds if it still holds it.
/// Switches: Settings, Search, "Handy tools", "Password generator" (UserDefaults launcher.passwords,
/// on; launcher.passwords.clear, on; launcher.passwords.length, 20).
@MainActor
enum LauncherPasswords {
    static let key = "launcher.passwords"
    static let clearKey = "launcher.passwords.clear"
    static let lengthKey = "launcher.passwords.length"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var clearsClipboard: Bool { UserDefaults.standard.object(forKey: clearKey) as? Bool ?? true }
    /// The length used when you don't type one (8 to 64, default 20).
    static var defaultLength: Int {
        let n = UserDefaults.standard.integer(forKey: lengthKey)
        return n == 0 ? 20 : min(max(n, 8), 64)
    }
    /// How long a copied password stays on the clipboard.
    static let clearAfter: TimeInterval = 90

    // MARK: Rows from the words typed

    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard isOn else { return [] }
        var words = text.lowercased().split(separator: " ").map(String.init)
        // "new password", "generate password 24", "password generator".
        if let first = words.first, ["generate", "new", "make", "random", "strong"].contains(first), words.count > 1 { words.removeFirst() }
        if words.count > 1, words.last == "generator" { words.removeLast() }
        guard let head = words.first, words.count <= 2 else { return [] }
        var number: Int?
        if words.count == 2 {
            guard let n = Int(words[1]) else { return [] }
            number = n
        }
        // Keep the same passwords on screen while the same words are typed, so they don't
        // change under you when the list redraws.
        if text != madeFor {
            made = [:]
            madeFor = text
        }
        switch head {
        case "password", "pw", "pwd":
            let length = min(max(number ?? defaultLength, 8), 128)
            return [strongRow(length, card: true), easyRow(length), phraseRow(6)]
        case "passphrase":
            let count = min(max(number ?? 6, 3), 12)
            return [phraseRow(count), strongRow(defaultLength, card: false)]
        case "pin":
            guard let n = number, (4...12).contains(n) else { return [] }
            return [pinRow(n)]
        default:
            return []
        }
    }

    // MARK: Commands that are always there

    static func commands() -> [PaletteCommand] {
        guard isOn else { return [] }
        return [
            PaletteCommand(id: "tools.password", title: "Generate a Password",
                           subtitle: "Copies a strong \(defaultLength)-character password (type \u{201C}password 24\u{201D} or \u{201C}passphrase\u{201D} for more)",
                           symbol: "key.fill", group: "Tools", keywords: "password passphrase generator random strong secure new pin",
                           accessory: "Tool", verb: "Copy Password") {
                copy(strong(defaultLength), paste: false)
            }
        ]
    }

    // MARK: The rows

    private static func strongRow(_ length: Int, card: Bool) -> PaletteCommand {
        let secret = remembered("strong\(length)") { strong(length) }
        let bits = Double(length) * log2(Double(allStrong.count))
        return row(id: "password.strong", secret: secret, kind: "Strong",
                   detail: "\(length) characters · letters, numbers and symbols · \(strength(bits))",
                   symbol: "key.fill", card: card)
    }

    private static func easyRow(_ length: Int) -> PaletteCommand {
        // Groups of six, like Apple's own suggested passwords: 20 → three groups.
        let groups = max(2, (length + 1) / 7)
        let secret = remembered("easy\(groups)") { easy(groups: groups) }
        let bits = Double(groups * 6) * log2(Double(easyLowers.count + easyUppers.count + easyDigits.count))
        return row(id: "password.easy", secret: secret, kind: "Easy to type",
                   detail: "\(secret.count) characters, no look-alikes like 0 and O · \(strength(bits))",
                   symbol: "keyboard", card: false)
    }

    private static func phraseRow(_ count: Int) -> PaletteCommand {
        let secret = remembered("phrase\(count)") { passphrase(words: count) }
        let bits = Double(count) * log2(Double(wordList.count)) + log2(10) + log2(Double(count))
        return row(id: "password.phrase", secret: secret, kind: "Passphrase",
                   detail: "\(count) words, easy to remember · \(strength(bits))",
                   symbol: "text.quote", card: false)
    }

    private static func pinRow(_ length: Int) -> PaletteCommand {
        let secret = remembered("pin\(length)") { make(length: length, sets: [digits]) }
        return row(id: "password.pin", secret: secret, kind: "PIN",
                   detail: "\(length) digits, for a door code or a lock, not for accounts",
                   symbol: "number", card: true)
    }

    /// Return copies; ⌘↩ (the first action) pastes into the app you were in.
    private static func row(id: String, secret: String, kind: String, detail: String, symbol: String, card: Bool) -> PaletteCommand {
        PaletteCommand(id: id, title: secret, subtitle: detail, symbol: symbol, group: "Password",
                       accessory: kind, verb: "Copy Password",
                       actions: [PaletteAction(title: "Paste Password", symbol: "doc.on.clipboard") { copy(secret, paste: true) }],
                       card: card ? .calculation(question: detail, answer: secret.count > 160 ? String(secret.prefix(160)) + "…" : secret, note: kind) : nil,
                       remember: false) {
            copy(secret, paste: false)
        }
    }

    private static func strength(_ bits: Double) -> String {
        switch bits {
        case 100...: return "very strong"
        case 70..<100: return "strong"
        case 50..<70: return "good"
        default: return "fine for a quick code"
        }
    }

    // MARK: Copying, and clearing it again

    /// What password managers add to say "don't remember this". Clipboard History skips it.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static var clearTask: Task<Void, Never>?

    static func copy(_ secret: String, paste: Bool) {
        if paste {
            Paste.text(secret)
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(secret, forType: .string)
        }
        // Marked straight away, before Clipboard History next looks.
        NSPasteboard.general.setData(Data(), forType: concealed)
        if !paste {
            LauncherHUD.show(clearsClipboard ? "Copied. It leaves the clipboard in 90 seconds" : "Copied the password", symbol: "key.fill")
        }
        // A new password next time, even for the same words.
        made = [:]
        madeFor = ""
        scheduleClear()
    }

    private static func scheduleClear() {
        clearTask?.cancel()
        guard clearsClipboard else { return }
        let count = NSPasteboard.general.changeCount
        clearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(clearAfter * 1_000_000_000))
            guard !Task.isCancelled else { return }
            // Only if nothing else has been copied since.
            guard NSPasteboard.general.changeCount == count else { return }
            NSPasteboard.general.clearContents()
        }
    }

    // MARK: Making them

    private static var made: [String: String] = [:]
    private static var madeFor = ""

    private static func remembered(_ kind: String, _ make: () -> String) -> String {
        if let secret = made[kind] { return secret }
        let secret = make()
        made[kind] = secret
        return secret
    }

    private static let lowers = Array("abcdefghijklmnopqrstuvwxyz")
    private static let uppers = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    private static let digits = Array("0123456789")
    private static let symbols = Array("!@#$%^&*-_=+?.:~")
    private static var allStrong: [Character] { lowers + uppers + digits + symbols }
    // Easy to read and type: no 0/O/o, 1/l/I.
    private static let easyLowers = Array("abcdefghijkmnpqrstuvwxyz")
    private static let easyUppers = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
    private static let easyDigits = Array("23456789")

    /// At least one from each set, the rest from all of them, then shuffled.
    static func make(length: Int, sets: [[Character]]) -> String {
        var random = SystemRandomNumberGenerator()
        let all = sets.flatMap { $0 }
        var characters: [Character] = sets.compactMap { $0.randomElement(using: &random) }
        while characters.count < length {
            if let next = all.randomElement(using: &random) { characters.append(next) }
        }
        characters.shuffle(using: &random)
        return String(characters.prefix(max(length, 1)))
    }

    static func strong(_ length: Int) -> String {
        make(length: length, sets: [lowers, uppers, digits, symbols])
    }

    static func easy(groups: Int) -> String {
        let plain = Array(make(length: groups * 6, sets: [easyLowers, easyUppers, easyDigits]))
        return stride(from: 0, to: plain.count, by: 6).map { String(plain[$0..<min($0 + 6, plain.count)]) }.joined(separator: "-")
    }

    static func passphrase(words count: Int) -> String {
        var random = SystemRandomNumberGenerator()
        var words = (0..<count).compactMap { _ in wordList.randomElement(using: &random) }
        guard !words.isEmpty else { return strong(defaultLength) }
        // One word gets a capital and one gets a number, so sites that ask for both accept it.
        let capital = Int.random(in: 0..<words.count, using: &random)
        words[capital] = words[capital].capitalized
        let numbered = Int.random(in: 0..<words.count, using: &random)
        words[numbered] += String(Int.random(in: 0...9, using: &random))
        return words.joined(separator: "-")
    }

    /// Short everyday words, easy to spell and type.
    private static let wordList: [String] = """
    acorn actor adapt agent alarm album alert alley amber angle ankle apple apron arena armor arrow aspen atlas attic audio autumn avocado \
    bacon badge bagel baker bamboo banjo barn basil basket beach beacon beard beaver bench berry bicycle bingo biscuit blade blanket blossom \
    border bottle bounce bracket branch brave bread breeze brick bridge brook broom bubble bucket buddy buffalo bugle bundle bunny butter button \
    cabin cactus camel camera canal candle canoe canvas canyon carpet carrot castle cedar cello chalk channel cherry chess chimney cider cinema \
    circle citrus clover cobalt cocoa coconut comet copper coral cotton cougar cousin coyote crane crater crayon cricket crystal cupcake curtain \
    dancer daisy dawn delta denim desert diamond dinner dolphin donkey dragon drawer dream drum eagle easel echo eclipse elbow elder ember \
    emerald engine falcon feather fence ferry fiddle field figure finch fiord flame flannel flute forest fossil fountain fox fresh frost galaxy \
    garden garlic gecko giant ginger glacier globe goose gravel grove guitar hammer harbor harvest hazel helmet heron hiking honey horizon \
    hostel igloo indigo island ivory jacket jaguar jelly jigsaw jungle kayak kettle kitten koala ladder lagoon lantern laptop lemon lettuce \
    lilac lily limit linen lion lobster locket lotus lunar magnet mango maple marble meadow melon mentor meteor mirror mitten monkey mosaic \
    muffin museum napkin nectar needle nickel noodle north nutmeg oasis ocean olive onion opal orbit orchid otter oyster paddle panda paper \
    parrot pasta peach peanut pebble pencil pepper piano pickle pillow pilot pirate planet plaza pocket poem pony poppy potato prism pumpkin \
    puzzle quartz quill rabbit radar radio raisin ranger raven ribbon river robin rocket rover saddle salmon sandal satin scarf scooter \
    shadow shelf shell silver sketch sleigh slope socket sofa spark spider sprout squash stable stamp starfish statue summit sunset swan \
    table tango teapot tiger timber toast tomato tower tractor trail tulip tunnel turtle tuxedo umbrella unicorn valley velvet violin \
    voyage waffle walnut walrus wander window winter wizard yacht yogurt zebra zigzag
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
}

// MARK: - Settings

/// Settings, Search, "Handy tools", under the other tools.
struct LauncherPasswordsSettings: View {
    @AppStorage(LauncherPasswords.key) private var isOn = true
    @AppStorage(LauncherPasswords.clearKey) private var clears = true
    @AppStorage(LauncherPasswords.lengthKey) private var length = 20

    var body: some View {
        Toggle("Password generator in the search box", isOn: $isOn)
        if isOn {
            Stepper("Usual length: \(length) characters", value: $length, in: 8...64)
            Toggle("Take it off the clipboard after 90 seconds", isOn: $clears)
        }
        Text("Type \u{201C}password\u{201D}, \u{201C}pw 24\u{201D}, \u{201C}new password\u{201D}, \u{201C}passphrase\u{201D} or \u{201C}pin 6\u{201D}: a strong one, an easy-to-type one and a passphrase. Return copies, \u{2318}\u{21A9} pastes. Made on this Mac, never saved or sent anywhere, and Clipboard History skips it.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
