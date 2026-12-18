import Foundation
import CryptoKit

// MARK: - Handy tools in the search box (overnight, 12–13 Dec)

/// Small Raycast-style tools for the ⌘K box, worked out on this Mac from the words typed. Each one
/// answers with a card like the calculator's (question, answer, what kind) and Return copies the
/// answer. Foundation only, so it can be tested on its own:
/// `swiftc -O Services/Launcher/LauncherToolsCore.swift ../Tools/LauncherToolsTests/main.swift -o /tmp/lt && /tmp/lt`
/// (from LifeDashboard/; must print all passed).
///
/// What it understands (one tool per line, start of the box):
/// - uuid · lorem [n] [words] · roll [2d6] / dice · flip / coin · random 1-100 · pick a, b, c
/// - count <text> · upper / lower / title / sentence / camel / snake / kebab <text> · reverse <text> · slug <text>
/// - base64 <text> · base64 decode <text> · urlencode / urldecode <text> · sha256 / md5 <text> · unicode <char>
/// - #ff8800 / rgb 255 136 0 · hex 255 / bin 10 / 0xff / 0b1010 · roman 2026 / roman MMXXVI
/// - week number · unix / timestamp / a 10- or 13-digit time · days until <date> / days since <date> · age <birthday>
/// - what percent is 30 of 80 · split 120 4 · moon
/// The ones that read the clipboard, the screen or the Mac itself are in LauncherTools.swift.
enum LauncherToolsCore {
    struct Answer: Equatable {
        /// What was asked, as shown on the card.
        var question: String
        /// The answer, big on the card.
        var answer: String
        /// What kind of answer, under the card ("UUID", "Dice").
        var note: String
        /// What Return copies.
        var copy: String
        /// The SF Symbol for the row.
        var symbol: String = "wand.and.stars"
        /// Other forms worth copying (title, text), shown as ⌘K actions.
        var extras: [(String, String)] = []

        static func == (a: Answer, b: Answer) -> Bool {
            a.question == b.question && a.answer == b.answer && a.note == b.note && a.copy == b.copy
        }
    }

    /// Every tool that recognises the words. Usually none or one.
    static func answers(_ input: String, now: Date = Date()) -> [Answer] {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count < 2000 else { return [] }
        let lower = text.lowercased()
        let (head, rest) = split(text)
        let word = head.lowercased()
        var out: [Answer] = []

        switch word {
        case "uuid", "guid":
            let id = UUID().uuidString
            let wantsLower = rest.lowercased().contains("lower")
            let shown = wantsLower ? id.lowercased() : id
            out.append(Answer(question: "New UUID", answer: shown, note: "UUID", copy: shown, symbol: "number",
                              extras: [("Copy in Lower Case", id.lowercased())]))
        case "lorem", "ipsum":
            out.append(lorem(rest))
        case "roll", "dice", "die":
            if let a = dice(rest) { out.append(a) }
        case "flip", "coin":
            if rest.isEmpty || rest.lowercased() == "a coin" || rest.lowercased() == "coin" {
                let side = Bool.random() ? "Heads" : "Tails"
                out.append(Answer(question: "Flip a coin", answer: side, note: "Coin", copy: side, symbol: "circle.lefthalf.filled"))
            }
        case "random", "rand":
            if let a = random(rest) { out.append(a) }
        case "pick", "choose":
            if let a = pick(rest) { out.append(a) }
        case "count", "wc":
            if !rest.isEmpty { out.append(count(rest)) }
        case "upper", "uppercase", "lower", "lowercase", "title", "titlecase", "sentence",
             "camel", "camelcase", "snake", "snakecase", "kebab", "kebabcase":
            if !rest.isEmpty, let a = changeCase(word, rest) { out.append(a) }
        case "reverse":
            if !rest.isEmpty {
                let r = String(rest.reversed())
                out.append(Answer(question: rest, answer: r, note: "Reversed", copy: r, symbol: "arrow.left.arrow.right"))
            }
        case "slug", "slugify":
            if !rest.isEmpty {
                let s = slug(rest)
                if !s.isEmpty { out.append(Answer(question: rest, answer: s, note: "Slug", copy: s, symbol: "link")) }
            }
        case "base64", "b64":
            if let a = base64(rest) { out.append(a) }
        case "unbase64":
            if let a = base64("decode " + rest) { out.append(a) }
        case "urlencode", "encode":
            if !rest.isEmpty, let e = rest.addingPercentEncoding(withAllowedCharacters: urlSafe) {
                out.append(Answer(question: rest, answer: e, note: "URL encoded", copy: e, symbol: "percent"))
            }
        case "urldecode", "decode":
            if !rest.isEmpty, let d = rest.removingPercentEncoding, d != rest {
                out.append(Answer(question: rest, answer: d, note: "URL decoded", copy: d, symbol: "percent"))
            }
        case "sha256", "sha", "md5", "hash":
            if !rest.isEmpty { out.append(hash(word, rest)) }
        case "unicode", "char", "codepoint":
            if let a = unicode(rest) { out.append(a) }
        case "rgb", "rgba":
            if let a = colour(text) { out.append(a) }
        case "hex", "bin", "binary", "oct", "octal", "dec", "decimal":
            if let a = bases(word, rest) { out.append(a) }
        case "roman":
            if let a = roman(rest) { out.append(a) }
        case "weeknumber":
            out.append(week(now))
        case "week":
            if ["number", "no", "no.", "#"].contains(rest.lowercased()) { out.append(week(now)) }
        case "unix", "timestamp", "epoch":
            out.append(unix(rest, now: now))
        case "days", "day":
            if let a = days(rest, now: now) { out.append(a) }
        case "age", "born", "birthday":
            if let a = age(rest, now: now) { out.append(a) }
        case "split":
            if let a = splitBill(rest) { out.append(a) }
        case "moon":
            if rest.isEmpty || ["phase", "today", "tonight"].contains(rest.lowercased()) { out.append(moon(now)) }
        default:
            break
        }

        // Forms that don't start with a keyword.
        if out.isEmpty {
            if text.hasPrefix("#") || lower.hasPrefix("rgb("), let a = colour(text) { out.append(a) }
            else if lower.hasPrefix("0x") || lower.hasPrefix("0b") || lower.hasPrefix("0o"), let a = bases("dec", text) { out.append(a) }
            else if let a = unixNumber(text) { out.append(a) }
            else if let a = percentOf(lower) { out.append(a) }
            else if lower == "moon phase" { out.append(moon(now)) }
            else if ["what week", "what week is it", "what week is it?", "which week"].contains(lower) { out.append(week(now)) }
        }
        return out
    }

    // MARK: Helpers

    /// Letters, digits and - . _ ~ stay; everything else is %-encoded.
    static let urlSafe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    /// The first word and everything after it.
    static func split(_ text: String) -> (String, String) {
        guard let space = text.firstIndex(where: { $0 == " " }) else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]).trimmingCharacters(in: .whitespaces))
    }

    static func grouped(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    // MARK: Lorem ipsum

    private static let loremWords = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua ut enim ad minim veniam quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur excepteur sint occaecat cupidatat non proident sunt in culpa qui officia deserunt mollit anim id est laborum".split(separator: " ").map(String.init)

    static func lorem(_ rest: String) -> Answer {
        let parts = rest.lowercased().split(separator: " ").map(String.init)
        let n = max(1, min(50, parts.compactMap { Int($0) }.first ?? 1))
        if parts.contains(where: { $0.hasPrefix("word") }) {
            let words = (0..<n).map { loremWords[$0 % loremWords.count] }
            var s = words.joined(separator: " ")
            s = s.prefix(1).uppercased() + s.dropFirst()
            return Answer(question: "Lorem ipsum, \(n) word\(n == 1 ? "" : "s")", answer: s, note: "Placeholder text", copy: s, symbol: "text.alignleft")
        }
        let paragraph = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."
        let n2 = min(n, 10)
        let s = Array(repeating: paragraph, count: n2).joined(separator: "\n\n")
        return Answer(question: "Lorem ipsum, \(n2) paragraph\(n2 == 1 ? "" : "s")", answer: n2 == 1 ? String(paragraph.prefix(90)) + "…" : "\(n2) paragraphs",
                      note: "Placeholder text", copy: s, symbol: "text.alignleft")
    }

    // MARK: Dice, coins, random numbers, picking

    /// "roll", "roll d20", "roll 2d6", "roll 3d6+2".
    static func dice(_ rest: String) -> Answer? {
        var spec = rest.lowercased().replacingOccurrences(of: " ", with: "")
        if spec.isEmpty || spec == "dice" || spec == "adie" || spec == "a" { spec = "1d6" }
        if spec.hasPrefix("d") { spec = "1" + spec }
        var bonus = 0
        if let plus = spec.firstIndex(where: { $0 == "+" || $0 == "-" }) {
            guard let b = Int(spec[plus...]) else { return nil }
            bonus = b
            spec = String(spec[..<plus])
        }
        let parts = spec.split(separator: "d").map(String.init)
        guard parts.count == 2, let count = Int(parts[0]), let sides = Int(parts[1]),
              (1...100).contains(count), (2...1000).contains(sides) else { return nil }
        let rolls = (0..<count).map { _ in Int.random(in: 1...sides) }
        let total = rolls.reduce(0, +) + bonus
        let label = "\(count)d\(sides)\(bonus == 0 ? "" : (bonus > 0 ? "+\(bonus)" : "\(bonus)"))"
        let detail = count > 1 || bonus != 0 ? rolls.map(String.init).joined(separator: " + ") + (bonus == 0 ? "" : (bonus > 0 ? " + \(bonus)" : " − \(-bonus)")) : ""
        return Answer(question: detail.isEmpty ? "Roll \(label)" : "Roll \(label): \(detail)", answer: String(total), note: "Dice",
                      copy: String(total), symbol: "dice.fill")
    }

    /// "random", "random 1-100", "random 1 to 6", "random 50".
    static func random(_ rest: String) -> Answer? {
        let nums = rest.replacingOccurrences(of: "to", with: " ").replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ",", with: " ").split(separator: " ").compactMap { Int($0) }
        var low = 1, high = 100
        if nums.count == 1 { high = nums[0] }
        if nums.count >= 2 { low = min(nums[0], nums[1]); high = max(nums[0], nums[1]) }
        guard !rest.isEmpty ? !nums.isEmpty : true, high >= low, high - low < 1_000_000_000_000 else { return nil }
        let n = Int.random(in: low...high)
        return Answer(question: "Random number from \(low) to \(high)", answer: String(n), note: "Random", copy: String(n), symbol: "shuffle")
    }

    /// "pick pizza, sushi, tacos" or "choose tea or coffee".
    static func pick(_ rest: String) -> Answer? {
        let normal = rest.replacingOccurrences(of: " or ", with: ",")
        let choices = normal.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard choices.count >= 2, let one = choices.randomElement() else { return nil }
        return Answer(question: "Pick from " + choices.joined(separator: ", "), answer: one, note: "Picked at random", copy: one, symbol: "hand.point.right.fill")
    }

    // MARK: Text

    static func count(_ text: String) -> Answer {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        let chars = text.count
        let noSpaces = text.filter { !$0.isWhitespace }.count
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        let sentences = max(text.isEmpty ? 0 : 1, text.filter { ".!?".contains($0) }.count)
        let minutes = max(1, Int((Double(words) / 230).rounded(.up)))
        let answer = "\(grouped(words)) word\(words == 1 ? "" : "s") · \(grouped(chars)) character\(chars == 1 ? "" : "s")"
        let question = "\(grouped(noSpaces)) without spaces · \(lines) line\(lines == 1 ? "" : "s") · \(sentences) sentence\(sentences == 1 ? "" : "s") · about \(minutes) min to read"
        return Answer(question: question, answer: answer, note: "Count", copy: String(words), symbol: "textformat.123")
    }

    static func words(_ text: String) -> [String] {
        // Split camelCase and anything that isn't a letter or digit.
        var spaced = ""
        var previous: Character?
        for ch in text {
            if let p = previous, p.isLowercase, ch.isUppercase { spaced.append(" ") }
            spaced.append(ch.isLetter || ch.isNumber ? ch : " ")
            previous = ch
        }
        return spaced.split(separator: " ").map(String.init)
    }

    static func changeCase(_ how: String, _ text: String) -> Answer? {
        let result: String
        let note: String
        switch how {
        case "upper", "uppercase": result = text.uppercased(); note = "UPPER CASE"
        case "lower", "lowercase": result = text.lowercased(); note = "lower case"
        case "title", "titlecase":
            let small: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "in", "of", "on", "or", "the", "to", "with"]
            let parts = text.lowercased().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            result = parts.enumerated().map { i, w in
                (i > 0 && i < parts.count - 1 && small.contains(w)) ? w : w.prefix(1).uppercased() + w.dropFirst()
            }.joined(separator: " ")
            note = "Title Case"
        case "sentence":
            let l = text.lowercased()
            result = l.prefix(1).uppercased() + l.dropFirst()
            note = "Sentence case"
        case "camel", "camelcase":
            let w = words(text).map { $0.lowercased() }
            guard let first = w.first else { return nil }
            result = first + w.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            note = "camelCase"
        case "snake", "snakecase":
            result = words(text).map { $0.lowercased() }.joined(separator: "_"); note = "snake_case"
        default:
            result = words(text).map { $0.lowercased() }.joined(separator: "-"); note = "kebab-case"
        }
        guard !result.isEmpty else { return nil }
        return Answer(question: text, answer: result, note: note, copy: result, symbol: "textformat")
    }

    static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
        return words(folded.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: ""))
            .map { $0.lowercased() }.joined(separator: "-")
    }

    static func base64(_ rest: String) -> Answer? {
        let (first, after) = split(rest)
        if first.lowercased() == "decode" || first.lowercased() == "-d" {
            let cleaned = after.trimmingCharacters(in: .whitespacesAndNewlines)
            var padded = cleaned.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while padded.count % 4 != 0 { padded += "=" }
            guard let data = Data(base64Encoded: padded), let s = String(data: data, encoding: .utf8) else { return nil }
            return Answer(question: cleaned, answer: s, note: "Base64 decoded", copy: s, symbol: "lock.open")
        }
        let source = (first.lowercased() == "encode" || first.lowercased() == "-e") ? after : rest
        guard !source.isEmpty else { return nil }
        let e = Data(source.utf8).base64EncodedString()
        return Answer(question: source, answer: e, note: "Base64", copy: e, symbol: "lock")
    }

    static func hash(_ kind: String, _ text: String) -> Answer {
        if kind == "md5" {
            let d = Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            return Answer(question: text, answer: d, note: "MD5", copy: d, symbol: "number.square")
        }
        let d = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return Answer(question: text, answer: d, note: "SHA-256", copy: d, symbol: "number.square")
    }

    /// "unicode é" → U+00E9, its name and UTF-8 bytes. "unicode U+1F600" → the character.
    static func unicode(_ rest: String) -> Answer? {
        let t = rest.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let upper = t.uppercased()
        if upper.hasPrefix("U+") || (upper.hasPrefix("0X") && t.count > 2) {
            guard let value = UInt32(upper.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(value) else { return nil }
            let s = String(Character(scalar))
            return Answer(question: upper, answer: s, note: scalar.properties.name?.capitalized ?? "Character", copy: s, symbol: "character")
        }
        guard let first = t.first else { return nil }
        let scalars = String(first).unicodeScalars
        let codes = scalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
        let name = scalars.compactMap { $0.properties.name }.joined(separator: " + ").capitalized
        let bytes = Array(String(first).utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
        return Answer(question: "\(first)  ·  \(name.isEmpty ? "Character" : name)", answer: codes, note: "UTF-8: \(bytes)", copy: codes, symbol: "character")
    }

    // MARK: Colours

    /// "#ff8800", "#f80", "rgb 255 136 0", "rgb(255, 136, 0)".
    static func colour(_ text: String) -> Answer? {
        var r = 0, g = 0, b = 0
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") {
            var hex = String(t.dropFirst())
            guard hex.count == 3 || hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard let v = Int(hex, radix: 16) else { return nil }
            r = (v >> 16) & 255; g = (v >> 8) & 255; b = v & 255
        } else {
            let nums = t.lowercased().replacingOccurrences(of: "rgba", with: "").replacingOccurrences(of: "rgb", with: "")
                .components(separatedBy: CharacterSet(charactersIn: " ,()")).compactMap { Int($0) }
            guard nums.count >= 3, nums.prefix(3).allSatisfy({ (0...255).contains($0) }) else { return nil }
            r = nums[0]; g = nums[1]; b = nums[2]
        }
        let hex = String(format: "#%02X%02X%02X", r, g, b)
        let rgb = "rgb(\(r), \(g), \(b))"
        let (h, s, l) = hsl(r, g, b)
        let hslText = "hsl(\(h), \(s)%, \(l)%)"
        let swift = String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(r) / 255, Double(g) / 255, Double(b) / 255)
        let fromHex = t.hasPrefix("#")
        return Answer(question: fromHex ? hex : rgb, answer: fromHex ? rgb : hex, note: hslText, copy: fromHex ? rgb : hex,
                      symbol: "paintpalette.fill",
                      extras: [("Copy \(hex)", hex), ("Copy \(rgb)", rgb), ("Copy \(hslText)", hslText), ("Copy as SwiftUI Color", swift)])
    }

    static func hsl(_ r: Int, _ g: Int, _ b: Int) -> (Int, Int, Int) {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf)
        let l = (mx + mn) / 2
        guard mx != mn else { return (0, 0, Int((l * 100).rounded())) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h: Double
        if mx == rf { h = (gf - bf) / d + (gf < bf ? 6 : 0) }
        else if mx == gf { h = (bf - rf) / d + 2 }
        else { h = (rf - gf) / d + 4 }
        h *= 60
        return (Int(h.rounded()) % 360, Int((s * 100).rounded()), Int((l * 100).rounded()))
    }

    // MARK: Numbers

    /// "hex 255" → 0xFF, "bin 10" → 0b1010, "dec 0xff" → 255, a bare "0xff" or "0b1010" too.
    static func bases(_ how: String, _ rest: String) -> Answer? {
        let t = rest.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "")
        guard !t.isEmpty else { return nil }
        var value: Int?
        if t.hasPrefix("0x") { value = Int(t.dropFirst(2), radix: 16) }
        else if t.hasPrefix("0b") { value = Int(t.dropFirst(2), radix: 2) }
        else if t.hasPrefix("0o") { value = Int(t.dropFirst(2), radix: 8) }
        else { value = Int(t) }
        guard let n = value, n >= 0 else { return nil }
        let hex = "0x" + String(n, radix: 16).uppercased()
        let bin = "0b" + String(n, radix: 2)
        let oct = "0o" + String(n, radix: 8)
        let shown: String
        switch how {
        case "hex": shown = hex
        case "bin", "binary": shown = bin
        case "oct", "octal": shown = oct
        default: shown = String(n)
        }
        let all = "\(n) · \(hex) · \(bin) · \(oct)"
        return Answer(question: rest, answer: shown, note: all, copy: shown, symbol: "number",
                      extras: [("Copy \(n)", String(n)), ("Copy \(hex)", hex), ("Copy \(bin)", bin), ("Copy \(oct)", oct)])
    }

    private static let romanTable: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]

    static func roman(_ rest: String) -> Answer? {
        let t = rest.trimmingCharacters(in: .whitespaces)
        if let n = Int(t) {
            guard (1...3999).contains(n) else { return nil }
            var left = n, s = ""
            for (v, r) in romanTable { while left >= v { s += r; left -= v } }
            return Answer(question: t, answer: s, note: "Roman numerals", copy: s, symbol: "building.columns")
        }
        let up = t.uppercased()
        guard !up.isEmpty, up.allSatisfy({ "MDCLXVI".contains($0) }) else { return nil }
        var total = 0, i = up.startIndex
        while i < up.endIndex {
            guard let match = romanTable.first(where: { up[i...].hasPrefix($0.1) }) else { return nil }
            total += match.0
            i = up.index(i, offsetBy: match.1.count)
        }
        // Only accept it if it writes back the same way (so "IIII" isn't read as 4).
        guard let back = roman(String(total)), back.answer == up else { return nil }
        return Answer(question: up, answer: String(total), note: "Roman numerals", copy: String(total), symbol: "building.columns")
    }

    /// "what percent is 30 of 80", "30 is what percent of 80".
    static func percentOf(_ lower: String) -> Answer? {
        let patterns = [#"^what (?:percent|percentage|%) is ([\d.]+) of ([\d.]+)\??$"#, #"^([\d.]+) is what (?:percent|percentage|%) of ([\d.]+)\??$"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
                  let ra = Range(m.range(at: 1), in: lower), let rb = Range(m.range(at: 2), in: lower),
                  let a = Double(lower[ra]), let b = Double(lower[rb]), b != 0 else { continue }
            let pct = a / b * 100
            let shown = (pct == pct.rounded() ? String(Int(pct)) : String(format: "%.2f", pct)) + "%"
            return Answer(question: "\(lower[ra]) of \(lower[rb])", answer: shown, note: "Percentage", copy: shown, symbol: "percent")
        }
        return nil
    }

    /// "split 120 4", "split 120 between 4", "split 85.50 3 ways".
    static func splitBill(_ rest: String) -> Answer? {
        let nums = rest.replacingOccurrences(of: "$", with: "").split(separator: " ").compactMap { Double($0) }
        guard nums.count >= 2, nums[1] >= 1, nums[1] <= 1000, nums[1] == nums[1].rounded() else { return nil }
        let each = nums[0] / nums[1]
        let shown = String(format: "%.2f", each)
        return Answer(question: "\(String(format: "%.2f", nums[0])) split \(Int(nums[1])) ways", answer: shown, note: "Each person pays",
                      copy: shown, symbol: "person.2.fill")
    }

    // MARK: Dates and times

    static func week(_ now: Date) -> Answer {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = .current
        let w = iso.component(.weekOfYear, from: now)
        let cal = Calendar.current
        let dayOfYear = cal.ordinality(of: .day, in: .year, for: now) ?? 0
        let daysInYear = cal.range(of: .day, in: .year, for: now)?.count ?? 365
        let left = daysInYear - dayOfYear
        let pct = Int((Double(dayOfYear) / Double(daysInYear) * 100).rounded())
        return Answer(question: "Day \(dayOfYear) of \(daysInYear) · \(left) day\(left == 1 ? "" : "s") left this year · \(pct)% gone",
                      answer: "Week \(w)", note: "ISO week number", copy: String(w), symbol: "calendar")
    }

    /// "unix" → now; "unix 1700000000" → its date.
    static func unix(_ rest: String, now: Date) -> Answer {
        if let a = unixNumber(rest) { return a }
        let n = Int(now.timeIntervalSince1970)
        return Answer(question: "Now, \(now.formatted(date: .abbreviated, time: .standard))", answer: String(n), note: "Unix time",
                      copy: String(n), symbol: "clock.arrow.2.circlepath",
                      extras: [("Copy in Milliseconds", String(Int64(now.timeIntervalSince1970 * 1000))), ("Copy as ISO 8601", ISO8601DateFormatter().string(from: now))])
    }

    /// A 10-digit (seconds) or 13-digit (milliseconds) number from 2001 to 2286 reads as a time.
    static func unixNumber(_ text: String) -> Answer? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard (t.count == 10 || t.count == 13), t.first == "1", t.allSatisfy(\.isNumber), let n = Double(t) else { return nil }
        let date = Date(timeIntervalSince1970: t.count == 13 ? n / 1000 : n)
        let shown = date.formatted(date: .complete, time: .standard)
        return Answer(question: t, answer: shown, note: "Unix time\(t.count == 13 ? " (milliseconds)" : ""), in your time zone",
                      copy: shown, symbol: "clock.arrow.2.circlepath",
                      extras: [("Copy as ISO 8601", ISO8601DateFormatter().string(from: date))])
    }

    /// Named days people count to.
    static func namedDay(_ text: String, now: Date) -> Date? {
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        let names: [String: (Int, Int)] = [
            "christmas": (12, 25), "xmas": (12, 25), "christmas day": (12, 25), "christmas eve": (12, 24),
            "boxing day": (12, 26), "new year": (1, 1), "new years": (1, 1), "new year's": (1, 1), "new years day": (1, 1),
            "new year's day": (1, 1), "new years eve": (12, 31), "new year's eve": (12, 31), "halloween": (10, 31),
            "valentines": (2, 14), "valentine's day": (2, 14), "valentines day": (2, 14), "australia day": (1, 26),
            "anzac day": (4, 25)
        ]
        guard let (m, d) = names[text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))] else { return nil }
        guard var date = cal.date(from: DateComponents(year: year, month: m, day: d)) else { return nil }
        if date < cal.startOfDay(for: now) { date = cal.date(byAdding: .year, value: 1, to: date) ?? date }
        return date
    }

    /// A date in words ("25 dec", "March 3 2027", "next friday"), using the Mac's date reader.
    static func readDate(_ text: String, now: Date, forward: Bool) -> Date? {
        if let named = namedDay(text, now: now) { return named }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              var date = match.date else { return nil }
        let cal = Calendar.current
        // "25 dec" that's already gone this year means next year when counting forward.
        let hasYear = text.range(of: #"\b\d{4}\b"#, options: .regularExpression) != nil
        if forward, !hasYear, date < cal.startOfDay(for: now) {
            date = cal.date(byAdding: .year, value: 1, to: date) ?? date
        }
        if !forward, !hasYear, date > now {
            date = cal.date(byAdding: .year, value: -1, to: date) ?? date
        }
        return date
    }

    /// "days until christmas", "days until 25 dec", "days since 1 jan 2020", "days between 1 jan and 3 mar".
    static func days(_ rest: String, now: Date) -> Answer? {
        let (how, what) = split(rest)
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        switch how.lowercased() {
        case "until", "till", "til", "to":
            guard let date = readDate(what, now: now, forward: true) else { return nil }
            let n = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: date)).day ?? 0
            let weeks = n >= 14 ? " · \(n / 7) weeks \(n % 7) day\(n % 7 == 1 ? "" : "s")" : ""
            return Answer(question: "Until \(date.formatted(date: .complete, time: .omitted))\(weeks)",
                          answer: n == 0 ? "Today" : "\(grouped(n)) day\(n == 1 ? "" : "s")", note: "Days until", copy: String(n), symbol: "calendar.badge.clock")
        case "since", "from", "ago":
            guard let date = readDate(what, now: now, forward: false) else { return nil }
            let n = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: today).day ?? 0
            return Answer(question: "Since \(date.formatted(date: .complete, time: .omitted))",
                          answer: "\(grouped(n)) day\(n == 1 ? "" : "s")", note: "Days since", copy: String(n), symbol: "calendar.badge.clock")
        case "between":
            let parts = what.components(separatedBy: " and ")
            guard parts.count == 2, let a = readDate(parts[0], now: now, forward: true), let b = readDate(parts[1], now: now, forward: true) else { return nil }
            let n = abs(cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0)
            return Answer(question: "\(a.formatted(date: .abbreviated, time: .omitted)) to \(b.formatted(date: .abbreviated, time: .omitted))",
                          answer: "\(grouped(n)) day\(n == 1 ? "" : "s")", note: "Days between", copy: String(n), symbol: "calendar.badge.clock")
        default:
            return nil
        }
    }

    /// "age 14 march 1990": years, months and days, and the days to the next birthday.
    static func age(_ rest: String, now: Date) -> Answer? {
        guard !rest.isEmpty, let born = readDate(rest, now: now, forward: false), born < now else { return nil }
        let cal = Calendar.current
        let parts = cal.dateComponents([.year, .month, .day], from: cal.startOfDay(for: born), to: cal.startOfDay(for: now))
        let y = parts.year ?? 0, m = parts.month ?? 0, d = parts.day ?? 0
        var next = cal.date(bySetting: .year, value: cal.component(.year, from: now), of: born) ?? born
        if let n = cal.date(from: DateComponents(year: cal.component(.year, from: now), month: cal.component(.month, from: born), day: cal.component(.day, from: born))) { next = n }
        if cal.startOfDay(for: next) < cal.startOfDay(for: now) { next = cal.date(byAdding: .year, value: 1, to: next) ?? next }
        let toNext = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: next)).day ?? 0
        let nextText = toNext == 0 ? "Birthday today!" : "Next birthday in \(toNext) day\(toNext == 1 ? "" : "s"), turning \(y + 1)"
        return Answer(question: "Born \(born.formatted(date: .complete, time: .omitted)) · \(nextText)",
                      answer: "\(y) year\(y == 1 ? "" : "s"), \(m) month\(m == 1 ? "" : "s"), \(d) day\(d == 1 ? "" : "s")",
                      note: "Age", copy: String(y), symbol: "birthday.cake.fill")
    }

    // MARK: The moon

    /// Today's moon phase, worked out from a known new moon (6 Jan 2000, 18:14 UTC).
    static func moonPhase(_ now: Date) -> (fraction: Double, name: String, symbol: String, lit: Int, daysToFull: Int, daysToNew: Int) {
        let synodic = 29.530588853
        let known = Date(timeIntervalSince1970: 947_182_440)
        var age = now.timeIntervalSince(known) / 86_400
        age = age.truncatingRemainder(dividingBy: synodic)
        if age < 0 { age += synodic }
        let f = age / synodic
        let lit = Int(((1 - cos(2 * Double.pi * f)) / 2 * 100).rounded())
        let names: [(Double, String, String)] = [
            (0.0339, "New moon", "moonphase.new.moon"), (0.216, "Waxing crescent", "moonphase.waxing.crescent"),
            (0.284, "First quarter", "moonphase.first.quarter"), (0.466, "Waxing gibbous", "moonphase.waxing.gibbous"),
            (0.534, "Full moon", "moonphase.full.moon"), (0.716, "Waning gibbous", "moonphase.waning.gibbous"),
            (0.784, "Last quarter", "moonphase.last.quarter"), (0.966, "Waning crescent", "moonphase.waning.crescent"),
            (1.01, "New moon", "moonphase.new.moon")
        ]
        let entry = names.first { f < $0.0 } ?? names[0]
        let toFull = Int(((0.5 - f + (f > 0.5 ? 1 : 0)) * synodic).rounded())
        let toNew = Int(((1 - f) * synodic).rounded())
        return (f, entry.1, entry.2, lit, toFull, toNew)
    }

    static func moon(_ now: Date) -> Answer {
        let m = moonPhase(now)
        let next = m.daysToFull <= m.daysToNew
            ? (m.daysToFull == 0 ? "Full tonight" : "Full moon in \(m.daysToFull) day\(m.daysToFull == 1 ? "" : "s")")
            : (m.daysToNew == 0 ? "New moon tonight" : "New moon in \(m.daysToNew) day\(m.daysToNew == 1 ? "" : "s")")
        return Answer(question: "\(m.lit)% lit · \(next)", answer: m.name, note: "Moon tonight", copy: m.name, symbol: m.symbol)
    }
}
