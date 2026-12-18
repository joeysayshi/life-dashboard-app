import SwiftUI
import AppKit

// Toolbox: everyday life. Days since, plant care, who owes who, time until, a colour palette maker,
// emoji to copy, the NATO alphabet, Braille, fancy text and pixel art.

// MARK: - Days since

@MainActor
final class DaysSince: ObservableObject {
    static let shared = DaysSince()
    struct Item: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var since: Date; var best = 0 }
    @Published var items: [Item] = ToolSaved.load("toolbox.daysSince", as: [Item].self) ?? [] { didSet { ToolSaved.save(items, "toolbox.daysSince") } }
}

struct DaysSinceView: View {
    @ObservedObject private var d = DaysSince.shared
    @State private var name = ""
    @State private var since = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                ForEach($d.items) { $item in
                    let days = max(0, -Countdowns.days(until: item.since))
                    Surface(padding: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.name).font(.headline)
                            Text("\(days)").font(.system(size: 46, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("days · best \(max(item.best, days))").font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("Reset to Today") { item.best = max(item.best, days); item.since = Date() }.controlSize(.small)
                                Spacer()
                                Button { d.items.removeAll { $0.id == item.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            Panel("Track something new") {
                HStack {
                    TextField("e.g. Days since I skipped the gym", text: $name).textFieldStyle(.roundedBorder)
                    DatePicker("", selection: $since, displayedComponents: .date).labelsHidden()
                    Button("Add") { d.items.append(.init(name: name.isEmpty ? "Days since" : name, since: since)); name = "" }
                }
            }
        }
    }
}

// MARK: - Plant care

@MainActor
final class Plants: ObservableObject {
    static let shared = Plants()
    struct Plant: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var everyDays: Int; var watered: Date }
    @Published var plants: [Plant] = ToolSaved.load("toolbox.plants", as: [Plant].self) ?? [] { didSet { ToolSaved.save(plants, "toolbox.plants") } }
    var dueCount: Int { plants.filter { Plants.daysLeft($0) <= 0 }.count }
    static func daysLeft(_ p: Plant) -> Int { p.everyDays - max(0, -Countdowns.days(until: p.watered)) }
}

struct PlantsView: View {
    @ObservedObject private var p = Plants.shared
    @State private var name = ""
    @State private var every = 7

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if p.plants.isEmpty { Surface { EmptyHint(symbol: "leaf", title: "No plants yet", message: "Add your plants and how often they like water.") } }
            ForEach($p.plants) { $plant in
                let left = Plants.daysLeft(plant)
                Surface(padding: 12) {
                    HStack {
                        SymbolBadge(symbol: "leaf.fill", color: left <= 0 ? Theme.ember : Theme.good, size: 34)
                        VStack(alignment: .leading) {
                            Text(plant.name).font(.headline)
                            Text(left < 0 ? "\(-left) days overdue" : (left == 0 ? "Water today" : "Water in \(left) days")).font(.callout)
                                .foregroundStyle(left <= 0 ? Theme.ember : .secondary)
                        }
                        Spacer()
                        Stepper("every \(plant.everyDays) d", value: $plant.everyDays, in: 1...60).fixedSize()
                        Button("Watered") { plant.watered = Date(); ToolSound.play("Bottle") }.buttonStyle(.borderedProminent).tint(Theme.good)
                        Button { p.plants.removeAll { $0.id == plant.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
            }
            Panel("Add a plant") {
                HStack {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                    Stepper("Water every \(every) days", value: $every, in: 1...60)
                    Button("Add") { p.plants.append(.init(name: name.isEmpty ? "Plant" : name, everyDays: every, watered: Date())); name = "" }
                }
            }
        }
    }
}

// MARK: - Who owes who

struct WhoOwesView: View {
    struct Spend: Identifiable { let id = UUID(); var who: String; var what: String; var amount: Double }
    @AppStorage("toolbox.owes.people") private var peopleRaw = "Joey, Sam, Alex"
    @State private var spends: [Spend] = []
    @State private var who = ""
    @State private var what = ""
    @State private var amount = 0.0

    var body: some View {
        let people = peopleRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let total = spends.reduce(0) { $0 + $1.amount }
        let share = people.isEmpty ? 0 : total / Double(people.count)
        let balance = Dictionary(uniqueKeysWithValues: people.map { p in (p, spends.filter { $0.who == p }.reduce(0) { $0 + $1.amount } - share) })
        let settle = Self.settle(balance)
        VStack(alignment: .leading, spacing: 16) {
            Panel("People") {
                TextField("Names, separated by commas", text: $peopleRaw).textFieldStyle(.roundedBorder)
            }
            Panel("Who paid for what") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(spends) { s in
                        HStack { Text(s.who).bold(); Text(s.what).foregroundStyle(.secondary); Spacer(); Text(String(format: "$%.2f", s.amount)).monospacedDigit()
                            Button { spends.removeAll { $0.id == s.id } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless) }
                    }
                    HStack {
                        Picker("", selection: $who) { ForEach(people, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 120)
                        TextField("What", text: $what).textFieldStyle(.roundedBorder)
                        Text("$"); ToolNumberField(title: "amount", value: $amount)
                        Button("Add") {
                            guard amount > 0 else { return }
                            spends.append(.init(who: who.isEmpty ? (people.first ?? "") : who, what: what, amount: amount)); what = ""; amount = 0
                        }
                    }
                }
            }
            Panel("Settle up (each share $\(String(format: "%.2f", share)))") {
                VStack(alignment: .leading, spacing: 4) {
                    if settle.isEmpty { Text("Everyone's even.").foregroundStyle(.secondary) }
                    ForEach(Array(settle.enumerated()), id: \.offset) { _, s in
                        Text("\(s.0) pays \(s.1) $\(String(format: "%.2f", s.2))").font(.callout.weight(.medium))
                    }
                    if !settle.isEmpty {
                        Button("Copy") { Paste.copy(settle.map { "\($0.0) pays \($0.1) $\(String(format: "%.2f", $0.2))" }.joined(separator: "\n")) }.padding(.top, 4)
                    }
                }
            }
        }
        .onAppear { if who.isEmpty { who = people.first ?? "" } }
    }

    /// The fewest payments, roughly: biggest debtor pays biggest creditor until even.
    static func settle(_ balance: [String: Double]) -> [(String, String, Double)] {
        var owe = balance.filter { $0.value < -0.005 }.map { ($0.key, -$0.value) }.sorted { $0.1 > $1.1 }
        var get = balance.filter { $0.value > 0.005 }.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
        var out: [(String, String, Double)] = []
        var i = 0, j = 0
        while i < owe.count && j < get.count {
            let pay = min(owe[i].1, get[j].1)
            out.append((owe[i].0, get[j].0, pay))
            owe[i].1 -= pay; get[j].1 -= pay
            if owe[i].1 < 0.005 { i += 1 }
            if get[j].1 < 0.005 { j += 1 }
        }
        return out
    }
}

// MARK: - Time until

struct TimeUntilView: View {
    @State private var target = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let cal = Calendar.current
            // The chosen time today, or tomorrow once it's passed.
            let hm = cal.dateComponents([.hour, .minute], from: target)
            let today = cal.date(bySettingHour: hm.hour ?? 17, minute: hm.minute ?? 0, second: 0, of: ctx.date) ?? ctx.date
            let t = today < ctx.date ? (cal.date(byAdding: .day, value: 1, to: today) ?? today) : today
            let left = t.timeIntervalSince(ctx.date)
            let weekend = cal.nextDate(after: ctx.date, matching: DateComponents(hour: 17, weekday: 6), matchingPolicy: .nextTime) ?? ctx.date
            VStack(alignment: .leading, spacing: 16) {
                Surface {
                    VStack(spacing: 10) {
                        DatePicker("Until", selection: $target, displayedComponents: .hourAndMinute).frame(maxWidth: 200)
                        ToolBigReadout(value: IntervalTimer.clock(left), caption: "until \(t.formatted(date: .omitted, time: .shortened))\(cal.isDateInTomorrow(t) ? " tomorrow" : "")")
                    }
                    .frame(maxWidth: .infinity)
                }
                HStack(spacing: 12) {
                    StatTile(value: TimeInterval(cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: ctx.date)!).timeIntervalSince(ctx.date)).formattedDuration, label: "Until midnight")
                    StatTile(value: cal.isDateInWeekend(ctx.date) ? "It's the weekend!" : weekend.timeIntervalSince(ctx.date).formattedDuration, label: "Until Friday 5 pm")
                }
            }
        }
    }
}

// MARK: - Palette maker

struct PaletteMakerView: View {
    @State private var colours: [RGB] = (0..<5).map { _ in RGB.fromHSL(Double.random(in: 0..<360), 0.6, 0.55) }
    @State private var locked: Set<Int> = []
    @State private var mood = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 0) {
                ForEach(colours.indices, id: \.self) { i in
                    VStack(spacing: 8) {
                        Spacer()
                        Text(colours[i].hex).font(.callout.monospaced().bold())
                            .foregroundStyle(colours[i].luminance > 0.45 ? Color.black : Color.white)
                        Button { if locked.contains(i) { locked.remove(i) } else { locked.insert(i) } } label: {
                            Image(systemName: locked.contains(i) ? "lock.fill" : "lock.open").foregroundStyle(colours[i].luminance > 0.45 ? Color.black : Color.white)
                        }
                        .buttonStyle(.borderless)
                        Button { Paste.copy(colours[i].hex) } label: { Image(systemName: "doc.on.doc").foregroundStyle(colours[i].luminance > 0.45 ? Color.black : Color.white) }
                            .buttonStyle(.borderless)
                    }
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, minHeight: 220)
                    .background(colours[i].color)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            HStack {
                Picker("", selection: $mood) { Text("Any").tag(0); Text("Soft").tag(1); Text("Bold").tag(2); Text("Dark").tag(3); Text("Matching").tag(4) }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                Button("New Palette") { make() }.buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.space, modifiers: [])
                Button("Copy All") { Paste.copy(colours.map(\.hex).joined(separator: ", ")) }
            }
            Text("Lock the colours you like, then press Space for new ones.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func make() {
        let base = Double.random(in: 0..<360)
        for i in colours.indices where !locked.contains(i) {
            switch mood {
            case 1: colours[i] = RGB.fromHSL(Double.random(in: 0..<360), Double.random(in: 0.25...0.45), Double.random(in: 0.75...0.88))
            case 2: colours[i] = RGB.fromHSL(Double.random(in: 0..<360), Double.random(in: 0.75...0.95), Double.random(in: 0.45...0.58))
            case 3: colours[i] = RGB.fromHSL(Double.random(in: 0..<360), Double.random(in: 0.3...0.6), Double.random(in: 0.12...0.3))
            case 4: colours[i] = RGB.fromHSL(base + Double(i) * 24, 0.55, 0.3 + Double(i) * 0.12)
            default: colours[i] = RGB.fromHSL(Double.random(in: 0..<360), Double.random(in: 0.4...0.8), Double.random(in: 0.35...0.75))
            }
        }
    }
}

// MARK: - Emoji

struct EmojiView: View {
    static let groups: [(String, String)] = [
        ("Faces", "😀😄😂🥹😊😍🥰😎🤓🤔😴😅😬🙃😉😇🤩🥳😭😤🤯😱🫠"),
        ("Hands", "👍👎👏🙌🙏👋🤝✌️🤞👌🤙💪🫶👀"),
        ("Hearts", "❤️🧡💛💚💙💜🖤🤍💔💖✨⭐️🔥💯"),
        ("Things", "☕️🍕🍔🌮🍣🍰🎂🎉🎁📦📱💻⌚️🎧📚✏️📌🔑🏠🚗✈️"),
        ("Nature", "🌞🌙⛅️🌧️❄️🌈🌊🌸🌻🌴🍀🐶🐱🐼🦊🐸"),
        ("Signs", "✅❌⚠️❓❗️➡️⬅️⬆️⬇️🔁⏰📅💡🎯🏆"),
    ]
    @AppStorage("toolbox.emoji.recent") private var recent = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !recent.isEmpty { row("Recent", recent) }
            ForEach(Self.groups, id: \.0) { row($0.0, $0.1) }
            Text("Click to copy. For every emoji, press ⌃⌘Space anywhere.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ list: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            FlowRow(spacing: 4) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, e in
                    Button {
                        Paste.copy(String(e), message: "Copied \(e)")
                        recent = String((String(e) + recent.replacingOccurrences(of: String(e), with: "")).prefix(16))
                    } label: { Text(String(e)).font(.system(size: 28)).frame(width: 40, height: 40) }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - NATO alphabet

struct NATOView: View {
    static let words: [Character: String] = [
        "a": "Alfa", "b": "Bravo", "c": "Charlie", "d": "Delta", "e": "Echo", "f": "Foxtrot", "g": "Golf", "h": "Hotel", "i": "India",
        "j": "Juliett", "k": "Kilo", "l": "Lima", "m": "Mike", "n": "November", "o": "Oscar", "p": "Papa", "q": "Quebec", "r": "Romeo",
        "s": "Sierra", "t": "Tango", "u": "Uniform", "v": "Victor", "w": "Whiskey", "x": "X-ray", "y": "Yankee", "z": "Zulu",
        "0": "Zero", "1": "One", "2": "Two", "3": "Three", "4": "Four", "5": "Five", "6": "Six", "7": "Seven", "8": "Eight", "9": "Nine",
    ]
    @State private var text = "Joey"

    var body: some View {
        let spelled = text.lowercased().map { ch -> String in ch == " " ? "(space)" : (Self.words[ch] ?? String(ch)) }
        VStack(alignment: .leading, spacing: 14) {
            TextField("Something to spell out", text: $text).textFieldStyle(.roundedBorder).font(.title3)
            FlowRow(spacing: 8) {
                ForEach(Array(spelled.enumerated()), id: \.offset) { _, w in
                    Text(w).font(.title3.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.12)))
                }
            }
            Button("Copy") { Paste.copy(spelled.joined(separator: " ")) }
            Text("Handy for spelling names and codes over the phone.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Braille

struct BrailleView: View {
    static let map: [Character: String] = [
        "a": "⠁", "b": "⠃", "c": "⠉", "d": "⠙", "e": "⠑", "f": "⠋", "g": "⠛", "h": "⠓", "i": "⠊", "j": "⠚", "k": "⠅", "l": "⠇", "m": "⠍",
        "n": "⠝", "o": "⠕", "p": "⠏", "q": "⠟", "r": "⠗", "s": "⠎", "t": "⠞", "u": "⠥", "v": "⠧", "w": "⠺", "x": "⠭", "y": "⠽", "z": "⠵",
        " ": " ", ".": "⠲", ",": "⠂", "?": "⠦", "!": "⠖", "'": "⠄", "-": "⠤",
    ]
    @State private var text = "hello"

    var body: some View {
        let out = String(text.lowercased().map { Self.map[$0].map { Character($0) } ?? $0 })
        VStack(alignment: .leading, spacing: 14) {
            TextField("Text", text: $text).textFieldStyle(.roundedBorder).font(.title3)
            Text(out).font(.system(size: 44)).textSelection(.enabled)
            Button("Copy") { Paste.copy(out) }
            Text("Grade 1 (letter by letter) Braille, shown with Unicode dots.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Fancy text

struct FancyTextView: View {
    @State private var text = "Life Dashboard"

    static func shift(_ s: String, upper: UInt32, lower: UInt32, digit: UInt32? = nil) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { u in
            if (65...90).contains(u.value) { return UnicodeScalar(upper + u.value - 65) ?? u }
            if (97...122).contains(u.value) { return UnicodeScalar(lower + u.value - 97) ?? u }
            if let digit, (48...57).contains(u.value) { return UnicodeScalar(digit + u.value - 48) ?? u }
            return u
        }))
    }

    static func styles(_ s: String) -> [(String, String)] {
        let flip: [Character: Character] = ["a": "ɐ", "b": "q", "c": "ɔ", "d": "p", "e": "ǝ", "f": "ɟ", "g": "ƃ", "h": "ɥ", "i": "ᴉ", "j": "ɾ", "k": "ʞ", "l": "l", "m": "ɯ",
                                            "n": "u", "o": "o", "p": "d", "q": "b", "r": "ɹ", "s": "s", "t": "ʇ", "u": "n", "v": "ʌ", "w": "ʍ", "x": "x", "y": "ʎ", "z": "z", ".": "˙", "!": "¡", "?": "¿"]
        return [
            ("Bold", shift(s, upper: 0x1D400, lower: 0x1D41A, digit: 0x1D7CE)),
            ("Bold sans", shift(s, upper: 0x1D5D4, lower: 0x1D5EE, digit: 0x1D7EC)),
            ("Italic sans", shift(s, upper: 0x1D608, lower: 0x1D622)),
            ("Monospace", shift(s, upper: 0x1D670, lower: 0x1D68A, digit: 0x1D7F6)),
            ("Double-struck", shift(s, upper: 0x1D538, lower: 0x1D552, digit: 0x1D7D8)),
            ("Wide", String(String.UnicodeScalarView(s.unicodeScalars.map { (33...126).contains($0.value) ? (UnicodeScalar($0.value + 0xFEE0) ?? $0) : $0 }))),
            ("Upside down", String(s.lowercased().reversed().map { flip[$0] ?? $0 })),
            ("Spaced", s.map(String.init).joined(separator: " ")),
            ("Struck", s.map { String($0) + "\u{0336}" }.joined()),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Text", text: $text).textFieldStyle(.roundedBorder).font(.title3)
            ForEach(Self.styles(text), id: \.0) { style in
                HStack {
                    Text(style.0).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                    Text(style.1).font(.title3).textSelection(.enabled).lineLimit(1)
                    Spacer()
                    Button { Paste.copy(style.1) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                }
            }
            Text("These are special Unicode letters: fun for bios and messages, but screen readers may read them oddly.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Pixel art

struct PixelArtView: View {
    @AppStorage("toolbox.pixel.size") private var size = 16
    @State private var cells: [Int: RGB] = [:]
    @State private var colour = Color(red: 0.2, green: 0.5, blue: 0.9)
    @State private var erase = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ColorPicker("Colour", selection: $colour, supportsOpacity: false)
                Toggle("Rubber", isOn: $erase).toggleStyle(.button)
                Picker("", selection: $size) { Text("12×12").tag(12); Text("16×16").tag(16); Text("24×24").tag(24) }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    .onChange(of: size) { _, _ in cells = [:] }
                Spacer()
                Button("Clear") { cells = [:] }
                Button("Save…") { save() }
            }
            GeometryReader { geo in
                let cell = min(geo.size.width, 480) / CGFloat(size)
                Canvas { ctx, _ in
                    for y in 0..<size { for x in 0..<size {
                        let r = CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)
                        if let c = cells[y * size + x] { ctx.fill(Path(r), with: .color(c.color)) }
                        ctx.stroke(Path(r), with: .color(.primary.opacity(0.08)), lineWidth: 0.5)
                    } }
                }
                .frame(width: cell * CGFloat(size), height: cell * CGFloat(size))
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let x = Int(v.location.x / cell), y = Int(v.location.y / cell)
                    guard (0..<size).contains(x), (0..<size).contains(y) else { return }
                    if erase { cells[y * size + x] = nil } else { cells[y * size + x] = RGB(colour) }
                })
            }
            .frame(height: 480)
        }
    }

    private func save() {
        let px = 20
        let image = NSImage(size: NSSize(width: size * px, height: size * px))
        image.lockFocus()
        for (i, c) in cells {
            NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1).setFill()
            NSRect(x: (i % size) * px, y: (size - 1 - i / size) * px, width: px, height: px).fill()
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Pixel art.png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let url = panel.url { try? png.write(to: url) }
    }
}
