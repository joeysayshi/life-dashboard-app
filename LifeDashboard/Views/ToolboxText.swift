import SwiftUI
import AppKit
import Security

// Toolbox: text and colour. Word count, text tools, Morse code, passwords, placeholder text,
// colour tools, contrast checker and gradients. Nothing leaves the Mac.

private func editor(_ text: Binding<String>, height: CGFloat = 200) -> some View {
    TextEditor(text: text).font(.body).frame(minHeight: height).scrollContentBackground(.hidden)
        .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
}

// MARK: - Word count

struct TextStatsView: View {
    @State private var text = ""

    var body: some View {
        let words = text.split { $0.isWhitespace || $0.isNewline }.filter { $0.contains { $0.isLetter || $0.isNumber } }
        let sentences = text.split { ".!?".contains($0) }.filter { $0.contains { $0.isLetter } }.count
        let paragraphs = text.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let common = Dictionary(grouping: words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count > 3 }, by: { $0 })
            .map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }.prefix(6)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                StatTile(value: "\(words.count)", label: "Words", color: Theme.accent)
                StatTile(value: "\(text.count)", label: "Characters", detail: "\(text.filter { !$0.isWhitespace }.count) without spaces")
                StatTile(value: "\(sentences)", label: "Sentences", detail: "\(paragraphs) paragraphs")
                StatTile(value: "\(max(1, Int((Double(words.count) / 238).rounded(.up)))) min", label: "To read", detail: "\(max(1, Int((Double(words.count) / 150).rounded(.up)))) min to say")
            }
            editor($text, height: 260)
            HStack {
                Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Button("Clear") { text = "" }
                Spacer()
                if !common.isEmpty {
                    Text("Most used: " + common.map { "\($0.0) (\($0.1))" }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Text tools

struct TextToolsView: View {
    @State private var text = ""

    private func lines() -> [String] { text.components(separatedBy: "\n") }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            editor($text, height: 260)
            FlowRow(spacing: 6) {
                Group {
                    Button("UPPER") { text = text.uppercased() }
                    Button("lower") { text = text.lowercased() }
                    Button("Title Case") { text = text.capitalized }
                    Button("Sentence case") { text = Self.sentenceCase(text) }
                    Button("Sort A–Z") { text = lines().sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: "\n") }
                    Button("Sort Z–A") { text = lines().sorted { $0.localizedStandardCompare($1) == .orderedDescending }.joined(separator: "\n") }
                    Button("Reverse lines") { text = lines().reversed().joined(separator: "\n") }
                    Button("Shuffle lines") { text = lines().shuffled().joined(separator: "\n") }
                }
                Group {
                    Button("Remove duplicates") { var seen = Set<String>(); text = lines().filter { seen.insert($0).inserted }.joined(separator: "\n") }
                    Button("Remove blank lines") { text = lines().filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n") }
                    Button("Trim spaces") { text = lines().map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n") }
                    Button("Number lines") { text = lines().enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") }
                    Button("Bullet lines") { text = lines().map { "• \($0)" }.joined(separator: "\n") }
                    Button("Join into one line") { text = lines().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ") }
                    Button("Commas to lines") { text = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n") }
                    Button("Lines to commas") { text = lines().filter { !$0.isEmpty }.joined(separator: ", ") }
                }
            }
            .controlSize(.small)
            HStack {
                Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Button("Copy") { Paste.copy(text) }.disabled(text.isEmpty)
                Button("Clear") { text = "" }
                Spacer()
                Text("\(lines().count) lines").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    static func sentenceCase(_ s: String) -> String {
        var out = ""
        var capitalise = true
        for ch in s.lowercased() {
            if capitalise && ch.isLetter { out += String(ch).uppercased(); capitalise = false } else { out.append(ch) }
            if ".!?\n".contains(ch) { capitalise = true }
        }
        return out
    }
}

// MARK: - Morse code

struct MorseView: View {
    static let table: [Character: String] = [
        "a": ".-", "b": "-...", "c": "-.-.", "d": "-..", "e": ".", "f": "..-.", "g": "--.", "h": "....", "i": "..", "j": ".---",
        "k": "-.-", "l": ".-..", "m": "--", "n": "-.", "o": "---", "p": ".--.", "q": "--.-", "r": ".-.", "s": "...", "t": "-",
        "u": "..-", "v": "...-", "w": ".--", "x": "-..-", "y": "-.--", "z": "--..", "0": "-----", "1": ".----", "2": "..---",
        "3": "...--", "4": "....-", "5": ".....", "6": "-....", "7": "--...", "8": "---..", "9": "----.", ".": ".-.-.-",
        ",": "--..--", "?": "..--..", "!": "-.-.--", "'": ".----.", "/": "-..-.", "@": ".--.-.", "&": ".-...", ":": "---...", "=": "-...-",
    ]
    @State private var text = "SOS"
    @State private var morse = ""
    @State private var playing = false

    static func encode(_ s: String) -> String {
        s.lowercased().split(separator: " ").map { word in word.compactMap { table[$0] }.joined(separator: " ") }.joined(separator: " / ")
    }

    static func decode(_ s: String) -> String {
        let back = Dictionary(uniqueKeysWithValues: table.map { ($1, $0) })
        return s.components(separatedBy: "/").map { word in
            String(word.split(separator: " ").compactMap { back[String($0)] })
        }.joined(separator: " ").uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel("Text") {
                TextField("Type here", text: $text).textFieldStyle(.roundedBorder)
                    .onChange(of: text) { _, new in morse = Self.encode(new) }
            }
            Panel("Morse") {
                TextField(". - / . -", text: $morse).textFieldStyle(.roundedBorder).font(.title3.monospaced())
                    .onSubmit { text = Self.decode(morse) }
                HStack {
                    Button(playing ? "Playing…" : "Play It") { play() }.disabled(playing || morse.isEmpty)
                    Button("Copy") { Paste.copy(morse) }
                    Button("Morse → Text") { text = Self.decode(morse) }
                    Spacer()
                    Text("Space between letters, / between words").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { morse = Self.encode(text) }
    }

    private func play() {
        playing = true
        var delay = 0.0
        let unit = 0.12
        for ch in morse {
            switch ch {
            case ".":
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { ToolSound.play("Tink") }
                delay += unit * 2
            case "-":
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { ToolSound.play("Morse") }
                delay += unit * 4
            case " ": delay += unit * 2
            case "/": delay += unit * 4
            default: break
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { playing = false }
    }
}

// MARK: - Passwords

struct PasswordView: View {
    @AppStorage("toolbox.password.length") private var length = 20.0
    @AppStorage("toolbox.password.upper") private var upper = true
    @AppStorage("toolbox.password.digits") private var digits = true
    @AppStorage("toolbox.password.symbols") private var symbols = true
    @AppStorage("toolbox.password.phrase") private var phrase = false
    @AppStorage("toolbox.password.words") private var wordCount = 5
    @State private var result = ""

    static let words = """
    apple river candle forest pebble window garden rocket violet marble ocean breeze silver lantern meadow pepper copper \
    falcon thunder harbor canyon maple orbit velvet tiger cactus walnut glacier ember sunset pocket puzzle ribbon saddle \
    timber banjo comet dragon feather galaxy hammock island jungle kettle lemon mango nectar olive panda quartz radar \
    salmon tulip umbrella valley wizard yogurt zebra anchor bamboo cobalt dolphin engine fossil gravel honey igloo jacket \
    koala ladder magnet nickel oyster parrot quiver raven sprout tunnel urchin vortex willow yonder zipper acorn beacon \
    cedar dune eagle fable goblet hazel ivory jigsaw kayak lagoon mosaic noodle opal pixel quill rhythm summit tidal
    """.split(separator: " ").map(String.init)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 12) {
                    Text(result.isEmpty ? " " : result)
                        .font(.title2.monospaced()).textSelection(.enabled).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 50)
                    let bits = entropy
                    HStack {
                        ProgressBar(progress: min(1, bits / 128), color: bits >= 80 ? Theme.good : (bits >= 50 ? Theme.ember : Theme.warn)).frame(width: 200)
                        Text("\(Int(bits)) bits · \(bits >= 80 ? "very strong" : (bits >= 60 ? "strong" : (bits >= 45 ? "fair" : "weak")))").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("New One") { make() }.keyboardShortcut(.space, modifiers: [])
                        Button("Copy") { copyConcealed(result) }.buttonStyle(.borderedProminent).tint(Theme.accent)
                    }
                }
            }
            Panel("Kind") {
                Picker("", selection: $phrase) {
                    Text("Password").tag(false)
                    Text("Passphrase").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)
                if phrase {
                    Stepper("\(wordCount) words", value: $wordCount, in: 3...10)
                } else {
                    HStack { Text("Length \(Int(length))"); Slider(value: $length, in: 8...64, step: 1) }
                    HStack { Toggle("A–Z", isOn: $upper); Toggle("0–9", isOn: $digits); Toggle("!@#", isOn: $symbols) }
                }
            }
            Text("Made on this Mac with the system's secure random numbers. It's never saved, and it's copied so the clipboard history skips it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { make() }
        .onChange(of: phrase) { _, _ in make() }
        .onChange(of: length) { _, _ in make() }
        .onChange(of: upper) { _, _ in make() }
        .onChange(of: digits) { _, _ in make() }
        .onChange(of: symbols) { _, _ in make() }
        .onChange(of: wordCount) { _, _ in make() }
    }

    private var pool: [Character] {
        var s = "abcdefghijkmnopqrstuvwxyz"
        if upper { s += "ABCDEFGHJKLMNPQRSTUVWXYZ" }
        if digits { s += "23456789" }
        if symbols { s += "!@#$%^&*-_=+?" }
        return Array(s)
    }

    private var entropy: Double {
        phrase ? Double(wordCount) * log2(Double(Self.words.count)) : length * log2(Double(pool.count))
    }

    private static func secureIndex(_ n: Int) -> Int {
        var r: UInt32 = 0
        _ = SecRandomCopyBytes(kSecRandomDefault, 4, &r)
        return Int(r % UInt32(n))
    }

    private func make() {
        if phrase {
            result = (0..<wordCount).map { _ in Self.words[Self.secureIndex(Self.words.count)] }.joined(separator: "-")
        } else {
            let p = pool
            result = String((0..<Int(length)).map { _ in p[Self.secureIndex(p.count)] })
        }
    }

    /// Copies with the "concealed" marker so clipboard history apps (ours included) skip it.
    private func copyConcealed(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        LauncherHUD.show("Copied", symbol: "key.fill")
    }
}

// MARK: - Placeholder text

struct LoremView: View {
    @State private var paragraphs = 3
    @State private var style = 0
    static let latin = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."
    static let english = "The morning light spilled across the quiet street as the first café opened its doors. A gentle breeze carried the smell of fresh bread past the park, where a dog chased leaves in slow circles. Somewhere a radio played an old song, and for a moment the whole town seemed to hum along. By noon the market was busy with voices, colour and the clatter of crates."

    var body: some View {
        let source = style == 0 ? Self.latin : Self.english
        let sentences = source.components(separatedBy: ". ").map { $0.hasSuffix(".") ? $0 : $0 + "." }
        let text = (0..<paragraphs).map { i in
            (0..<sentences.count).map { sentences[($0 + i) % sentences.count] }.joined(separator: " ")
        }.joined(separator: "\n\n")
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $style) { Text("Lorem ipsum").tag(0); Text("Plain English").tag(1) }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Stepper("\(paragraphs) paragraphs", value: $paragraphs, in: 1...12)
                Spacer()
                Button("Copy") { Paste.copy(text) }.buttonStyle(.borderedProminent).tint(Theme.accent)
            }
            Surface { Text(text).textSelection(.enabled).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - Colours

struct RGB: Equatable {
    var r: Double, g: Double, b: Double

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        r = Double(ns.redComponent); g = Double(ns.greenComponent); b = Double(ns.blueComponent)
    }
    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    var hex: String { String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }
    var rgbText: String { "rgb(\(Int((r * 255).rounded())), \(Int((g * 255).rounded())), \(Int((b * 255).rounded())))" }

    var hsl: (h: Double, s: Double, l: Double) {
        let mx = max(r, g, b), mn = min(r, g, b)
        let l = (mx + mn) / 2
        guard mx != mn else { return (0, 0, l) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h: Double
        if mx == r { h = (g - b) / d + (g < b ? 6 : 0) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        return (h, s, l)
    }
    var hslText: String { let v = hsl; return "hsl(\(Int(v.h.rounded())), \(Int((v.s * 100).rounded()))%, \(Int((v.l * 100).rounded()))%)" }

    static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> RGB {
        let c = (1 - abs(2 * l - 1)) * s
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double) = hh < 1 ? (c, x, 0) : hh < 2 ? (x, c, 0) : hh < 3 ? (0, c, x) : hh < 4 ? (0, x, c) : hh < 5 ? (x, 0, c) : (c, 0, x)
        let m = l - c / 2
        return RGB(r: r1 + m, g: g1 + m, b: b1 + m)
    }

    static func fromHex(_ s: String) -> RGB? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        return RGB(r: Double((v >> 16) & 255) / 255, g: Double((v >> 8) & 255) / 255, b: Double(v & 255) / 255)
    }

    var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let l1 = max(a.luminance, b.luminance), l2 = min(a.luminance, b.luminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }
}

struct ColourSwatch: View {
    var rgb: RGB
    var size: CGFloat = 44
    var body: some View {
        Button { Paste.copy(rgb.hex) } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 8).fill(rgb.color).frame(width: size, height: size)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline))
                Text(rgb.hex).font(.system(size: 9).monospaced()).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .help("Copy \(rgb.hex)")
    }
}

struct ColourToolsView: View {
    @AppStorage("toolbox.colour.hex") private var hex = "#3987E5"
    @AppStorage("toolbox.colour.recent") private var recentRaw = ""
    @State private var hexField = ""

    private var rgb: RGB { RGB.fromHex(hex) ?? RGB(r: 0.2, g: 0.5, b: 0.9) }

    var body: some View {
        let c = rgb, h = c.hsl
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 14).fill(c.color).frame(width: 120, height: 120)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            ColorPicker("Colour", selection: Binding(get: { c.color }, set: { set(RGB($0)) }), supportsOpacity: false)
                            TextField("#RRGGBB", text: $hexField).textFieldStyle(.roundedBorder).frame(width: 100)
                                .onSubmit { if let v = RGB.fromHex(hexField) { set(v) } }
                            Button("Pick from Screen") {
                                NSColorSampler().show { picked in
                                    if let picked { Task { @MainActor in set(RGB(Color(nsColor: picked))) } }
                                }
                            }
                        }
                        ToolCopyRow(label: "Hex", value: c.hex)
                        ToolCopyRow(label: "RGB", value: c.rgbText)
                        ToolCopyRow(label: "HSL", value: c.hslText)
                        ToolCopyRow(label: "SwiftUI", value: String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", c.r, c.g, c.b))
                    }
                }
            }
            Panel("Lighter and darker") {
                HStack(spacing: 8) {
                    ForEach([0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1], id: \.self) { l in
                        ColourSwatch(rgb: RGB.fromHSL(h.h, h.s, l))
                    }
                }
            }
            Panel("Goes with") {
                VStack(alignment: .leading, spacing: 10) {
                    harmony("Opposite", [0, 180])
                    harmony("Neighbours", [-30, 0, 30])
                    harmony("Triad", [0, 120, 240])
                    harmony("Square", [0, 90, 180, 270])
                }
            }
            let recent = recentRaw.split(separator: ",").compactMap { RGB.fromHex(String($0)) }
            if !recent.isEmpty {
                Panel("Recent") {
                    HStack(spacing: 8) {
                        ForEach(Array(recent.enumerated()), id: \.offset) { _, r in
                            ColourSwatch(rgb: r).onTapGesture(count: 2) { set(r) }
                        }
                    }
                }
            }
        }
        .onAppear { hexField = hex }
    }

    private func harmony(_ name: String, _ offsets: [Double]) -> some View {
        let h = rgb.hsl
        return HStack(spacing: 8) {
            Text(name).font(.callout).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            ForEach(offsets, id: \.self) { o in ColourSwatch(rgb: RGB.fromHSL(h.h + o, h.s, h.l), size: 36) }
        }
    }

    private func set(_ v: RGB) {
        hex = v.hex
        hexField = v.hex
        var list = recentRaw.split(separator: ",").map(String.init).filter { $0 != v.hex }
        list.insert(v.hex, at: 0)
        recentRaw = list.prefix(12).joined(separator: ",")
    }
}

struct ContrastView: View {
    @AppStorage("toolbox.contrast.fg") private var fgHex = "#FFFFFF"
    @AppStorage("toolbox.contrast.bg") private var bgHex = "#3987E5"

    var body: some View {
        let fg = RGB.fromHex(fgHex) ?? RGB(r: 1, g: 1, b: 1), bg = RGB.fromHex(bgHex) ?? RGB(r: 0, g: 0, b: 0)
        let ratio = RGB.contrast(fg, bg)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                ColorPicker("Text", selection: Binding(get: { fg.color }, set: { fgHex = RGB($0).hex }), supportsOpacity: false)
                ColorPicker("Background", selection: Binding(get: { bg.color }, set: { bgHex = RGB($0).hex }), supportsOpacity: false)
                Button("Swap") { let t = fgHex; fgHex = bgHex; bgHex = t }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("The quick brown fox").font(.largeTitle.weight(.bold))
                Text("Normal body text looks like this at a regular size, to check it's easy to read.").font(.body)
                Text("Small caption text").font(.caption)
            }
            .foregroundStyle(fg.color)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(bg.color))
            HStack(spacing: 10) {
                StatTile(value: String(format: "%.2f : 1", ratio), label: "Contrast", color: ratio >= 4.5 ? Theme.good : Theme.warn)
                pass("Normal text AA", ratio >= 4.5)
                pass("Normal text AAA", ratio >= 7)
                pass("Large text AA", ratio >= 3)
                pass("Large text AAA", ratio >= 4.5)
            }
        }
    }

    private func pass(_ name: String, _ ok: Bool) -> some View {
        StatTile(value: ok ? "Pass" : "Fail", label: name, color: ok ? Theme.good : Theme.warn)
    }
}

struct GradientView: View {
    @AppStorage("toolbox.gradient.a") private var aHex = "#F09A2E"
    @AppStorage("toolbox.gradient.b") private var bHex = "#3987E5"
    @State private var steps = 7
    @State private var angle = 90.0

    var body: some View {
        let a = RGB.fromHex(aHex) ?? RGB(r: 1, g: 0.6, b: 0.2), b = RGB.fromHex(bHex) ?? RGB(r: 0.2, g: 0.5, b: 0.9)
        let list = (0..<steps).map { a.mix(b, Double($0) / Double(max(steps - 1, 1))) }
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                ColorPicker("From", selection: Binding(get: { a.color }, set: { aHex = RGB($0).hex }), supportsOpacity: false)
                ColorPicker("To", selection: Binding(get: { b.color }, set: { bHex = RGB($0).hex }), supportsOpacity: false)
                Button("Swap") { let t = aHex; aHex = bHex; bHex = t }
                Stepper("\(steps) steps", value: $steps, in: 3...12)
            }
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [a.color, b.color],
                                     startPoint: UnitPoint(x: 0.5 - cos(angle * .pi / 180) / 2, y: 0.5 - sin(angle * .pi / 180) / 2),
                                     endPoint: UnitPoint(x: 0.5 + cos(angle * .pi / 180) / 2, y: 0.5 + sin(angle * .pi / 180) / 2)))
                .frame(height: 140)
            HStack { Text("Angle"); Slider(value: $angle, in: 0...360, step: 15); Text("\(Int(angle))°").monospacedDigit() }
            HStack(spacing: 8) { ForEach(Array(list.enumerated()), id: \.offset) { ColourSwatch(rgb: $0.element) } }
            HStack {
                Button("Copy Steps") { Paste.copy(list.map(\.hex).joined(separator: ", ")) }
                Button("Copy CSS") { Paste.copy("linear-gradient(\(Int(angle))deg, \(a.hex), \(b.hex))") }
            }
        }
    }
}
