import SwiftUI

// Toolbox: number tools and quick references. Savings goal, unit price, adding up hours,
// number stats, number bases, screen density, IP subnets, UUIDs, oven temperatures,
// paper sizes, web status codes, Mac shortcuts and the ASCII table.

private func fmt(_ v: Double, _ digits: Int = 2) -> String { v.formatted(.number.precision(.fractionLength(0...digits))) }

private func toolFilter<T>(_ rows: [T], _ text: String, _ key: (T) -> String) -> [T] {
    let n = text.lowercased().trimmingCharacters(in: .whitespaces)
    return n.isEmpty ? rows : rows.filter { key($0).lowercased().contains(n) }
}

// MARK: - Savings goal

struct SavingsGoalView: View {
    @AppStorage("toolbox.savings.goal") private var goal = 2000.0
    @AppStorage("toolbox.savings.have") private var have = 250.0
    @AppStorage("toolbox.savings.perWeek") private var perWeek = 50.0

    var body: some View {
        let left = max(0, goal - have)
        let weeks = perWeek > 0 ? Int((left / perWeek).rounded(.up)) : 0
        let when = Calendar.current.date(byAdding: .day, value: weeks * 7, to: Date()) ?? Date()
        VStack(alignment: .leading, spacing: 16) {
            Panel("Goal") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Saving for $"); ToolNumberField(title: "goal", value: $goal, width: 110) }
                    HStack { Text("Already have $"); ToolNumberField(title: "have", value: $have, width: 110) }
                    HStack { Text("Putting away $"); ToolNumberField(title: "per week", value: $perWeek, width: 110); Text("a week") }
                }
            }
            Surface {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressBar(progress: goal > 0 ? have / goal : 0, color: Theme.good, height: 12)
                    HStack(spacing: 12) {
                        StatTile(value: "\(Int(goal > 0 ? min(100, have / goal * 100) : 0))%", label: "There so far", color: Theme.good)
                        StatTile(value: perWeek > 0 ? "\(weeks) weeks" : "–", label: "To go", detail: perWeek > 0 ? "about \(when.formatted(.dateTime.day().month().year()))" : "")
                        StatTile(value: "$" + fmt(left, 0), label: "Still to save")
                    }
                }
            }
            Text("Plain maths only: no interest or fees are counted.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Unit price

struct UnitPriceView: View {
    struct Option: Identifiable { let id = UUID(); var name: String; var price: Double; var size: Double }
    @State private var options = [Option(name: "Small", price: 3.50, size: 500), Option(name: "Big", price: 6.00, size: 1000)]
    @AppStorage("toolbox.unitPrice.unit") private var unit = "g"

    var body: some View {
        let per = options.map { $0.size > 0 ? $0.price / $0.size : .infinity }
        let best = per.min() ?? 0
        let scale = unit == "each" ? 1.0 : 100.0
        VStack(alignment: .leading, spacing: 12) {
            Picker("Size in", selection: $unit) { Text("grams").tag("g"); Text("mL").tag("mL"); Text("items").tag("each") }.pickerStyle(.segmented).frame(maxWidth: 300)
            ForEach($options) { $o in
                let p = o.size > 0 ? o.price / o.size : .infinity
                HStack {
                    TextField("Name", text: $o.name).textFieldStyle(.roundedBorder).frame(width: 120)
                    Text("$"); ToolNumberField(title: "price", value: $o.price, width: 80)
                    Text("for"); ToolNumberField(title: "size", value: $o.size, width: 80); Text(unit)
                    Spacer()
                    Text(p.isFinite ? "$\(fmt(p * scale, 3)) per \(unit == "each" ? "item" : "100 \(unit)")" : "–").monospacedDigit()
                    if p == best && options.count > 1 { Label("Cheapest", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.good) }
                }
            }
            HStack {
                Button("Add Another") { options.append(.init(name: "Option \(options.count + 1)", price: 0, size: 0)) }
                Button("Remove Last") { if options.count > 1 { options.removeLast() } }
            }
        }
    }
}

// MARK: - Adding up hours

struct HoursCalcView: View {
    @State private var text = "1:30\n2:45\n0:50"
    @State private var from = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var to = Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: Date()) ?? Date()
    @State private var breakMinutes = 30
    @AppStorage("toolbox.hours.rate") private var rate = 0.0

    static func minutes(_ line: String) -> Int? {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if t.contains(":") {
            let p = t.split(separator: ":"); guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
            return h * 60 + (h < 0 ? -m : m)
        }
        if t.hasSuffix("h"), let h = Double(t.dropLast()) { return Int(h * 60) }
        if t.hasSuffix("m"), let m = Int(t.dropLast()) { return m }
        return Double(t).map { Int($0 * 60) }
    }

    var body: some View {
        let total = text.split(separator: "\n").compactMap { Self.minutes(String($0)) }.reduce(0, +)
        var span = Int(to.timeIntervalSince(from) / 60)
        if span < 0 { span += 24 * 60 }
        let worked = max(0, span - breakMinutes)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                Panel("Add up times") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $text).font(.body.monospaced()).frame(minHeight: 140).scrollContentBackground(.hidden)
                            .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                        Text("One per line: 1:30, 2.5, 90m or 1.5h").font(.caption).foregroundStyle(.secondary)
                        Text("Total \(total / 60) h \(total % 60) min (\(fmt(Double(total) / 60)) h)").font(.title3.weight(.semibold))
                    }
                }
                Panel("Time between") {
                    VStack(alignment: .leading, spacing: 8) {
                        DatePicker("Start", selection: $from, displayedComponents: .hourAndMinute)
                        DatePicker("Finish", selection: $to, displayedComponents: .hourAndMinute)
                        Stepper("Break \(breakMinutes) min", value: $breakMinutes, in: 0...240, step: 5)
                        Text("\(worked / 60) h \(worked % 60) min").font(.title3.weight(.semibold))
                        HStack { Text("At $"); ToolNumberField(title: "rate", value: $rate, width: 70); Text("an hour") }
                        if rate > 0 { Text("= $\(fmt(Double(worked) / 60 * rate))").font(.title3.weight(.semibold)).foregroundStyle(Theme.good) }
                    }
                }
            }
        }
    }
}

// MARK: - Number stats

struct NumberStatsView: View {
    @State private var text = "12, 7, 3, 21, 9, 15"

    var body: some View {
        let nums = text.split { ", \n\t;".contains($0) }.compactMap { Double($0) }
        let sorted = nums.sorted()
        let sum = nums.reduce(0, +)
        let mean = nums.isEmpty ? 0 : sum / Double(nums.count)
        let median = sorted.isEmpty ? 0 : (sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2)
        let sd = nums.count > 1 ? sqrt(nums.map { pow($0 - mean, 2) }.reduce(0, +) / Double(nums.count - 1)) : 0
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $text).frame(minHeight: 100).scrollContentBackground(.hidden)
                .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            Text("Numbers separated by commas, spaces or lines · \(nums.count) found").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                StatTile(value: fmt(sum), label: "Total", color: Theme.accent)
                StatTile(value: fmt(mean), label: "Average")
                StatTile(value: fmt(median), label: "Middle (median)")
                StatTile(value: fmt(sorted.first ?? 0), label: "Smallest")
                StatTile(value: fmt(sorted.last ?? 0), label: "Largest")
                StatTile(value: fmt((sorted.last ?? 0) - (sorted.first ?? 0)), label: "Range")
                StatTile(value: fmt(sd), label: "Spread (std dev)")
            }
            Button("Copy Sorted") { Paste.copy(sorted.map { fmt($0, 6) }.joined(separator: ", ")) }
        }
    }
}

// MARK: - Number bases

struct NumberBasesView: View {
    @State private var value = 2026

    static func roman(_ n: Int) -> String {
        guard n > 0 && n < 4000 else { return "–" }
        let map = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var n = n, out = ""
        for (v, s) in map { while n >= v { out += s; n -= v } }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Number"); TextField("", value: $value, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 140) }
            Panel("Written as") {
                VStack(spacing: 6) {
                    ToolCopyRow(label: "Binary", value: String(value, radix: 2))
                    ToolCopyRow(label: "Octal", value: String(value, radix: 8))
                    ToolCopyRow(label: "Hex", value: String(value, radix: 16).uppercased())
                    ToolCopyRow(label: "Roman", value: Self.roman(value))
                    ToolCopyRow(label: "In words", value: NumberFormatter.localizedString(from: NSNumber(value: value), number: .spellOut))
                    ToolCopyRow(label: "With commas", value: value.formatted())
                }
            }
            HStack(spacing: 6) {
                Text("From:").font(.caption).foregroundStyle(.secondary)
                ForEach([("binary", 2), ("hex", 16)], id: \.0) { b in
                    FromBaseField(label: b.0, radix: b.1) { value = $0 }
                }
            }
        }
    }
}

private struct FromBaseField: View {
    let label: String
    let radix: Int
    let set: (Int) -> Void
    @State private var text = ""
    var body: some View {
        TextField(label, text: $text).textFieldStyle(.roundedBorder).frame(width: 140).font(.body.monospaced())
            .onSubmit { if let v = Int(text.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: " ", with: ""), radix: radix) { set(v) } }
    }
}

// MARK: - Screen density

struct DPIView: View {
    @State private var w = 5120.0
    @State private var h = 2880.0
    @State private var inches = 27.0

    var body: some View {
        let diag = sqrt(w * w + h * h)
        let ppi = inches > 0 ? diag / inches : 0
        VStack(alignment: .leading, spacing: 16) {
            Panel("Screen") {
                HStack { ToolNumberField(title: "W", value: $w); Text("×"); ToolNumberField(title: "H", value: $h); Text("pixels at"); ToolNumberField(title: "in", value: $inches, width: 60); Text("inches") }
                HStack(spacing: 6) {
                    ForEach([("Studio Display", 5120.0, 2880.0, 27.0), ("4K 27\"", 3840, 2160, 27), ("MacBook Air 13\"", 2560, 1664, 13.6), ("iPhone 15", 2556, 1179, 6.1), ("1080p 24\"", 1920, 1080, 24)], id: \.0) { d in
                        Button(d.0) { w = d.1; h = d.2; inches = d.3 }.controlSize(.small)
                    }
                }
            }
            HStack(spacing: 12) {
                StatTile(value: fmt(ppi, 0), label: "Pixels per inch", color: Theme.accent)
                StatTile(value: fmt(w * h / 1_000_000, 1) + " MP", label: "Megapixels")
                StatTile(value: fmt(inches * w / diag * 2.54, 1) + " × " + fmt(inches * h / diag * 2.54, 1) + " cm", label: "Screen size")
            }
            Text(ppi >= 200 ? "Sharp enough that you can't see single pixels at a normal distance." : "You may see pixels up close.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - IP subnets

struct SubnetView: View {
    @State private var cidr = "192.168.1.20/24"

    static func parse(_ s: String) -> (UInt32, Int)? {
        let p = s.split(separator: "/")
        guard p.count == 2, let bits = Int(p[1]), (0...32).contains(bits) else { return nil }
        let o = p[0].split(separator: ".").compactMap { UInt32($0) }
        guard o.count == 4, o.allSatisfy({ $0 < 256 }) else { return nil }
        return ((o[0] << 24) | (o[1] << 16) | (o[2] << 8) | o[3], bits)
    }

    static func ip(_ v: UInt32) -> String { "\(v >> 24).\((v >> 16) & 255).\((v >> 8) & 255).\(v & 255)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("192.168.1.20/24", text: $cidr).textFieldStyle(.roundedBorder).font(.title3.monospaced()).frame(maxWidth: 300)
            if let (addr, bits) = Self.parse(cidr) {
                let mask: UInt32 = bits == 0 ? 0 : UInt32.max << (32 - UInt32(bits))
                let net = addr & mask, bcast = net | ~mask
                let hosts = bits >= 31 ? (bits == 32 ? 1 : 2) : Int(UInt64(1) << UInt64(32 - bits)) - 2
                Panel("Network") {
                    VStack(spacing: 6) {
                        ToolCopyRow(label: "Network", value: Self.ip(net))
                        ToolCopyRow(label: "Mask", value: Self.ip(mask))
                        ToolCopyRow(label: "First address", value: Self.ip(bits >= 31 ? net : net + 1))
                        ToolCopyRow(label: "Last address", value: Self.ip(bits >= 31 ? bcast : bcast - 1))
                        ToolCopyRow(label: "Broadcast", value: Self.ip(bcast))
                        ToolCopyRow(label: "Usable addresses", value: hosts.formatted())
                    }
                }
            } else {
                Text("Type an address with a /size, like 10.0.0.1/16.").foregroundStyle(.secondary).font(.callout)
            }
        }
    }
}

// MARK: - UUIDs

struct UUIDToolView: View {
    @State private var count = 5
    @State private var lower = true
    @State private var list: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Stepper("\(count) at a time", value: $count, in: 1...50)
                Toggle("Lower case", isOn: $lower)
                Button("Make") { make() }.buttonStyle(.borderedProminent).tint(Theme.accent)
                Button("Copy All") { Paste.copy(list.joined(separator: "\n")) }
            }
            Surface {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(list, id: \.self) { u in
                        HStack { Text(u).font(.body.monospaced()).textSelection(.enabled); Spacer(); Button { Paste.copy(u) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless) }
                    }
                }
            }
        }
        .onAppear { make() }
        .onChange(of: lower) { _, _ in make() }
    }

    private func make() { list = (0..<count).map { _ in lower ? UUID().uuidString.lowercased() : UUID().uuidString } }
}

// MARK: - References

struct OvenTempsView: View {
    static let rows: [(String, Int, Int, String)] = [
        ("Very cool", 120, 250, "½"), ("Cool", 140, 275, "1"), ("Cool", 150, 300, "2"), ("Moderately slow", 160, 325, "3"),
        ("Moderate", 180, 350, "4"), ("Moderately hot", 190, 375, "5"), ("Hot", 200, 400, "6"), ("Hot", 220, 425, "7"),
        ("Very hot", 230, 450, "8"), ("Very hot", 240, 475, "9"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow { Text("Oven").bold(); Text("°C").bold(); Text("Fan-forced °C").bold(); Text("°F").bold(); Text("Gas").bold() }
                Divider()
                ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, r in
                    GridRow { Text(r.0); Text("\(r.1)"); Text("\(r.1 - 20)").foregroundStyle(.secondary); Text("\(r.2)"); Text(r.3) }
                        .monospacedDigit()
                }
            }
            Text("Fan-forced ovens usually need about 20 °C less than the recipe says.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PaperSizesView: View {
    static let rows: [(String, Double, Double)] = [("A0", 841, 1189), ("A1", 594, 841), ("A2", 420, 594), ("A3", 297, 420), ("A4", 210, 297), ("A5", 148, 210), ("A6", 105, 148),
                                                   ("DL envelope", 110, 220), ("Business card", 90, 55), ("US Letter", 215.9, 279.4), ("US Legal", 215.9, 355.6), ("Photo 6×4", 152, 102)]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
            GridRow { Text("Size").bold(); Text("mm").bold(); Text("inches").bold(); Text("pixels at 300 dpi").bold() }
            Divider()
            ForEach(Self.rows, id: \.0) { r in
                GridRow {
                    Text(r.0)
                    Text("\(fmt(r.1, 1)) × \(fmt(r.2, 1))")
                    Text("\(fmt(r.1 / 25.4, 2)) × \(fmt(r.2 / 25.4, 2))").foregroundStyle(.secondary)
                    Text("\(Int(r.1 / 25.4 * 300)) × \(Int(r.2 / 25.4 * 300))").foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
        }
    }
}

struct HTTPCodesView: View {
    static let rows: [(Int, String, String)] = [
        (200, "OK", "It worked."), (201, "Created", "Something new was made."), (204, "No Content", "Worked, nothing to send back."),
        (301, "Moved Permanently", "It lives at a new address now."), (302, "Found", "Look at another address for now."), (304, "Not Modified", "Use the copy you already have."),
        (400, "Bad Request", "The request didn't make sense."), (401, "Unauthorized", "Sign in first."), (403, "Forbidden", "Signed in, but not allowed."),
        (404, "Not Found", "Nothing at that address."), (405, "Method Not Allowed", "Wrong kind of request for this address."), (408, "Request Timeout", "Took too long to ask."),
        (409, "Conflict", "Clashes with the current state."), (410, "Gone", "It's been removed for good."), (413, "Payload Too Large", "What was sent is too big."),
        (418, "I'm a teapot", "A joke code that stuck."), (422, "Unprocessable", "Understood, but the details are wrong."), (429, "Too Many Requests", "Slow down and try later."),
        (500, "Internal Server Error", "The server broke."), (502, "Bad Gateway", "A server in between got a bad answer."), (503, "Service Unavailable", "Down or too busy right now."),
        (504, "Gateway Timeout", "A server in between gave up waiting."),
    ]
    @State private var search = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search codes", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            ForEach(toolFilter(Self.rows, search) { "\($0.0) \($0.1) \($0.2)" }, id: \.0) { r in
                HStack(alignment: .firstTextBaseline) {
                    Text("\(r.0)").font(.body.monospaced().bold()).foregroundStyle(r.0 < 300 ? Theme.good : (r.0 < 400 ? Theme.seriesA : (r.0 < 500 ? Theme.ember : Theme.warn)))
                        .frame(width: 44, alignment: .leading)
                    Text(r.1).bold()
                    Text(r.2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct MacShortcutsView: View {
    static let rows: [(String, String)] = [
        ("⌘ Space", "Spotlight"), ("⌥ Space", "Life Dashboard search box"), ("⌘ Tab", "Switch apps"), ("⌘ `", "Switch windows of this app"),
        ("⌘ Q", "Quit the app"), ("⌘ W", "Close the window"), ("⌘ H", "Hide the app"), ("⌥ ⌘ H", "Hide the other apps"), ("⌘ M", "Minimise"),
        ("⌃ ⌘ F", "Full screen"), ("⌘ ,", "Settings"), ("⇧ ⌘ 3", "Screenshot of the whole screen"), ("⇧ ⌘ 4", "Screenshot of an area"),
        ("⇧ ⌘ 5", "Screenshot and recording tools"), ("⌃ ⌘ Q", "Lock the screen"), ("⌃ ⌘ Space", "Emoji and symbols"), ("⌘ Z", "Undo"),
        ("⇧ ⌘ Z", "Redo"), ("⌥ ⌫", "Delete a word"), ("⌘ ⌫", "Delete to the start of the line"), ("⌘ ←  /  ⌘ →", "Start / end of the line"),
        ("⌥ ←  /  ⌥ →", "Back / forward a word"), ("⌘ ↑  /  ⌘ ↓", "Top / bottom of the document"), ("⌥ ⌘ Esc", "Force quit"),
        ("⇧ ⌘ .", "Show hidden files in Finder"), ("⌘ ⇧ G", "Go to a folder in Finder"), ("Space (in Finder)", "Quick Look"), ("⌘ ⇧ T", "Reopen the closed tab (browsers)"),
    ]
    @State private var search = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search shortcuts", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                ForEach(toolFilter(Self.rows, search) { $0.0 + " " + $0.1 }, id: \.0) { r in
                    GridRow {
                        Text(r.0).font(.body.monospaced()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                        Text(r.1)
                    }
                }
            }
        }
    }
}

struct ASCIIView: View {
    @State private var search = ""
    var body: some View {
        let rows = (32...126).map { i -> (Int, String) in (i, String(UnicodeScalar(UInt8(i)))) }
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find a character or number", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], spacing: 6) {
                ForEach(toolFilter(rows, search) { "\($0.0) \($0.1) \(String($0.0, radix: 16))" }, id: \.0) { r in
                    HStack {
                        Text(r.1 == " " ? "␣" : r.1).font(.title3.monospaced().bold()).frame(width: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(r.0)").font(.caption.monospaced())
                            Text("0x" + String(r.0, radix: 16).uppercased()).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    .onTapGesture { Paste.copy(r.1) }
                }
            }
        }
    }
}
