import SwiftUI

// Toolbox: calculators. Units, tip and split, percentages and GST, dates, time zones,
// sleep cycles, running pace, BMI, recipe scaling and ages. All worked out on the Mac.

private func fmt(_ v: Double, _ digits: Int = 2) -> String {
    v.formatted(.number.precision(.fractionLength(0...digits)))
}

// MARK: - Units

struct UnitConverterView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case length = "Length", mass = "Weight", temperature = "Temperature", volume = "Volume", cooking = "Cooking"
        case speed = "Speed", area = "Area", data = "Data", time = "Time", energy = "Energy"
        var id: String { rawValue }

        var units: [(String, Dimension)] {
            switch self {
            case .length: return [("mm", UnitLength.millimeters), ("cm", UnitLength.centimeters), ("m", UnitLength.meters), ("km", UnitLength.kilometers),
                                  ("in", UnitLength.inches), ("ft", UnitLength.feet), ("yd", UnitLength.yards), ("mi", UnitLength.miles), ("nautical mi", UnitLength.nauticalMiles)]
            case .mass: return [("g", UnitMass.grams), ("kg", UnitMass.kilograms), ("t", UnitMass.metricTons), ("oz", UnitMass.ounces), ("lb", UnitMass.pounds), ("st", UnitMass.stones)]
            case .temperature: return [("°C", UnitTemperature.celsius), ("°F", UnitTemperature.fahrenheit), ("K", UnitTemperature.kelvin)]
            case .volume: return [("mL", UnitVolume.milliliters), ("L", UnitVolume.liters), ("m³", UnitVolume.cubicMeters), ("fl oz (US)", UnitVolume.fluidOunces),
                                  ("pint (US)", UnitVolume.pints), ("gallon (US)", UnitVolume.gallons), ("pint (UK)", UnitVolume.imperialPints), ("gallon (UK)", UnitVolume.imperialGallons)]
            case .cooking: return [("tsp", UnitVolume.teaspoons), ("tbsp", UnitVolume.tablespoons), ("cup", UnitVolume.metricCups), ("cup (US)", UnitVolume.cups), ("mL", UnitVolume.milliliters), ("L", UnitVolume.liters)]
            case .speed: return [("km/h", UnitSpeed.kilometersPerHour), ("m/s", UnitSpeed.metersPerSecond), ("mph", UnitSpeed.milesPerHour), ("knots", UnitSpeed.knots)]
            case .area: return [("m²", UnitArea.squareMeters), ("km²", UnitArea.squareKilometers), ("ha", UnitArea.hectares), ("acre", UnitArea.acres), ("ft²", UnitArea.squareFeet), ("mi²", UnitArea.squareMiles)]
            case .data: return [("KB", UnitInformationStorage.kilobytes), ("MB", UnitInformationStorage.megabytes), ("GB", UnitInformationStorage.gigabytes), ("TB", UnitInformationStorage.terabytes),
                                ("Mbit", UnitInformationStorage.megabits), ("Gbit", UnitInformationStorage.gigabits)]
            case .time: return [("seconds", UnitDuration.seconds), ("minutes", UnitDuration.minutes), ("hours", UnitDuration.hours)]
            case .energy: return [("kJ", UnitEnergy.kilojoules), ("Cal (kcal)", UnitEnergy.kilocalories), ("kWh", UnitEnergy.kilowattHours), ("J", UnitEnergy.joules)]
            }
        }
    }

    @AppStorage("toolbox.units.kind") private var kindRaw = Kind.length.rawValue
    @State private var value = 1.0
    @State private var from = 0
    @State private var to = 1

    private var kind: Kind { Kind(rawValue: kindRaw) ?? .length }

    var body: some View {
        let units = kind.units
        let f = min(from, units.count - 1), t = min(to, units.count - 1)
        let measure = Measurement(value: value, unit: units[f].1)
        let result = measure.converted(to: units[t].1).value
        VStack(alignment: .leading, spacing: 16) {
            Picker("Kind", selection: $kindRaw) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .onChange(of: kindRaw) { _, _ in from = 0; to = 1 }
            Surface {
                HStack(spacing: 12) {
                    ToolNumberField(title: "Amount", value: $value, width: 120)
                    Picker("", selection: $from) { ForEach(units.indices, id: \.self) { Text(units[$0].0).tag($0) } }.labelsHidden().frame(width: 120)
                    Button { swap(&from, &to) } label: { Image(systemName: "arrow.left.arrow.right") }.buttonStyle(.borderless)
                    Picker("", selection: $to) { ForEach(units.indices, id: \.self) { Text(units[$0].0).tag($0) } }.labelsHidden().frame(width: 120)
                    Text("= \(fmt(result, 4))").font(.title2.weight(.semibold)).monospacedDigit().textSelection(.enabled)
                    Button { Paste.copy(fmt(result, 4)) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                }
            }
            Panel("\(fmt(value, 4)) \(units[f].0) is") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], alignment: .leading, spacing: 6) {
                    ForEach(units.indices.filter { $0 != f }, id: \.self) { i in
                        HStack {
                            Text(fmt(measure.converted(to: units[i].1).value, 4)).monospacedDigit().textSelection(.enabled)
                            Text(units[i].0).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if kind == .cooking {
                Text("A metric cup is 250 mL (used in Australia); a US cup is about 237 mL. A tablespoon is 15 mL here (20 mL in some Aussie recipes).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Tip and split

struct TipView: View {
    @State private var bill = 120.0
    @AppStorage("toolbox.tip.percent") private var tip = 10.0
    @AppStorage("toolbox.tip.people") private var people = 2
    @AppStorage("toolbox.tip.roundUp") private var roundUp = false

    var body: some View {
        let tipAmount = bill * tip / 100
        let total = bill + tipAmount
        var each = total / Double(max(people, 1))
        if roundUp { each = each.rounded(.up) }
        return VStack(alignment: .leading, spacing: 16) {
            Panel("Bill") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("Amount $"); ToolNumberField(title: "Bill", value: $bill, width: 120) }
                    HStack {
                        Text("Tip")
                        Picker("", selection: $tip) {
                            ForEach([0.0, 5, 10, 12.5, 15, 18, 20], id: \.self) { Text("\(fmt($0))%").tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    Stepper("Split \(people) \(people == 1 ? "way" : "ways")", value: $people, in: 1...30)
                    Toggle("Round each share up to the next dollar", isOn: $roundUp)
                }
            }
            HStack(spacing: 12) {
                StatTile(value: "$" + fmt(each), label: "Each pays", color: Theme.accent)
                StatTile(value: "$" + fmt(total), label: "Total")
                StatTile(value: "$" + fmt(tipAmount), label: "Tip")
            }
            Button("Copy the Split") {
                Paste.copy("Bill $\(fmt(bill)) + \(fmt(tip))% tip = $\(fmt(total)). Split \(people) ways: $\(fmt(each)) each.")
            }
        }
    }
}

// MARK: - Percentages and GST

struct PercentView: View {
    @State private var a = 15.0
    @State private var b = 200.0
    @State private var from = 80.0
    @State private var to = 100.0
    @State private var amount = 110.0
    @AppStorage("toolbox.percent.gst") private var gst = 10.0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel("Percent of") {
                HStack {
                    ToolNumberField(title: "%", value: $a); Text("% of"); ToolNumberField(title: "number", value: $b)
                    Text("= \(fmt(a * b / 100))").font(.title3.weight(.semibold)).textSelection(.enabled)
                }
                HStack {
                    ToolNumberField(title: "part", value: $a); Text("is what % of"); ToolNumberField(title: "whole", value: $b)
                    Text("= \(b == 0 ? "–" : fmt(a / b * 100))%").font(.title3.weight(.semibold)).textSelection(.enabled)
                }
            }
            Panel("Change") {
                HStack {
                    Text("From"); ToolNumberField(title: "from", value: $from); Text("to"); ToolNumberField(title: "to", value: $to)
                    let change = from == 0 ? 0 : (to - from) / abs(from) * 100
                    Text("\(change >= 0 ? "up" : "down") \(fmt(abs(change)))%").font(.title3.weight(.semibold))
                        .foregroundStyle(change >= 0 ? Theme.good : Theme.warn)
                }
                HStack(spacing: 6) {
                    Text("Discounts:").font(.caption).foregroundStyle(.secondary)
                    ForEach([10.0, 20, 25, 30, 50], id: \.self) { d in
                        Text("\(fmt(d))% off \(fmt(from)) = \(fmt(from * (1 - d / 100)))").font(.caption).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                }
            }
            Panel("GST") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Amount $"); ToolNumberField(title: "amount", value: $amount, width: 110)
                        Text("GST rate"); ToolNumberField(title: "rate", value: $gst, width: 60); Text("%")
                    }
                    ToolCopyRow(label: "Add GST: total", value: "$" + fmt(amount * (1 + gst / 100)))
                    ToolCopyRow(label: "GST added", value: "$" + fmt(amount * gst / 100))
                    ToolCopyRow(label: "Take GST out: before GST", value: "$" + fmt(amount / (1 + gst / 100)))
                    ToolCopyRow(label: "GST inside it", value: "$" + fmt(amount - amount / (1 + gst / 100)))
                }
            }
        }
    }
}

// MARK: - Dates

struct DateCalcView: View {
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(30 * 86400)
    @State private var base = Date()
    @State private var days = 90

    var body: some View {
        let cal = Calendar.current
        let d = cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: end)).day ?? 0
        let parts = cal.dateComponents([.year, .month, .day], from: cal.startOfDay(for: min(start, end)), to: cal.startOfDay(for: max(start, end)))
        let workdays = Self.workdays(from: min(start, end), to: max(start, end))
        let added = cal.date(byAdding: .day, value: days, to: base) ?? base
        return VStack(alignment: .leading, spacing: 16) {
            Panel("Between two dates") {
                HStack {
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("to", selection: $end, displayedComponents: .date)
                }
                HStack(spacing: 12) {
                    StatTile(value: "\(abs(d))", label: "Days", color: Theme.accent)
                    StatTile(value: fmt(Double(abs(d)) / 7, 1), label: "Weeks")
                    StatTile(value: "\(workdays)", label: "Weekdays")
                    StatTile(value: "\(parts.year ?? 0)y \(parts.month ?? 0)m \(parts.day ?? 0)d", label: "Years, months, days")
                }
            }
            Panel("Add or take away days") {
                HStack {
                    DatePicker("Start", selection: $base, displayedComponents: .date)
                    Stepper("\(days >= 0 ? "+" : "")\(days) days", value: $days, in: -3650...3650)
                    Spacer()
                }
                HStack(spacing: 6) {
                    ForEach([7, 14, 30, 60, 90, 100, 180, 365], id: \.self) { n in
                        Button("\(n)") { days = n }.controlSize(.small)
                    }
                }
                Text(added.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                    .font(.title2.weight(.semibold)).textSelection(.enabled)
            }
        }
    }

    static func workdays(from: Date, to: Date) -> Int {
        let cal = Calendar.current
        var count = 0
        var day = cal.startOfDay(for: from)
        let end = cal.startOfDay(for: to)
        var guardCount = 0
        while day < end && guardCount < 40000 {
            let wd = cal.component(.weekday, from: day)
            if wd != 1 && wd != 7 { count += 1 }
            day = cal.date(byAdding: .day, value: 1, to: day) ?? end
            guardCount += 1
        }
        return count
    }
}

// MARK: - Time zones

struct ZonesView: View {
    @AppStorage("toolbox.zones.list") private var raw = "Europe/London,America/New_York,America/Los_Angeles,Asia/Tokyo,Asia/Singapore"
    @State private var hourOffset = 0.0
    @State private var adding = ""

    private var zones: [TimeZone] { raw.split(separator: ",").compactMap { TimeZone(identifier: String($0)) } }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let base = Calendar.current.date(byAdding: .minute, value: Int(hourOffset * 60), to: context.date) ?? context.date
            VStack(alignment: .leading, spacing: 16) {
                Panel("Here") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(base.formatted(date: .omitted, time: .shortened)).font(.system(size: 40, weight: .semibold, design: .rounded))
                        Slider(value: $hourOffset, in: -24...24, step: 0.5) { Text("Move the time") }
                        HStack {
                            Text(hourOffset == 0 ? "Now" : "\(hourOffset > 0 ? "+" : "")\(fmt(hourOffset, 1)) h from now").foregroundStyle(.secondary)
                            Spacer()
                            if hourOffset != 0 { Button("Back to now") { hourOffset = 0 }.buttonStyle(.link) }
                        }
                        .font(.callout)
                    }
                }
                Panel("Elsewhere") {
                    VStack(spacing: 8) {
                        ForEach(zones, id: \.identifier) { zone in
                            let f = Self.formatter(zone)
                            let hour = Calendar.current.dateComponents(in: zone, from: base).hour ?? 12
                            HStack {
                                Image(systemName: (7..<21).contains(hour) ? "sun.max.fill" : "moon.fill")
                                    .foregroundStyle((7..<21).contains(hour) ? Theme.ember : Theme.seriesA).frame(width: 20)
                                VStack(alignment: .leading) {
                                    Text(Self.city(zone)).font(.headline)
                                    Text(Self.difference(zone, at: base)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(f.string(from: base)).font(.title3.weight(.semibold)).monospacedDigit()
                                Button {
                                    raw = zones.filter { $0 != zone }.map(\.identifier).joined(separator: ",")
                                } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                            }
                            Divider()
                        }
                        HStack {
                            TextField("Add a city, e.g. Paris", text: $adding).textFieldStyle(.roundedBorder).onSubmit(add)
                            Button("Add", action: add)
                        }
                        if !adding.isEmpty {
                            let found = Self.search(adding)
                            ForEach(found.prefix(5), id: \.self) { id in
                                Button(id.replacingOccurrences(of: "_", with: " ")) { adding = id; add() }.buttonStyle(.link)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
    }

    private func add() {
        let id = TimeZone(identifier: adding) != nil ? adding : (Self.search(adding).first ?? "")
        guard !id.isEmpty, !raw.contains(id) else { return }
        raw = (zones.map(\.identifier) + [id]).joined(separator: ",")
        adding = ""
    }

    static func search(_ text: String) -> [String] {
        let needle = text.lowercased().replacingOccurrences(of: " ", with: "_")
        return TimeZone.knownTimeZoneIdentifiers.filter { $0.lowercased().contains(needle) }
    }

    static func city(_ zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
    }

    static func formatter(_ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.timeZone = zone
        f.dateFormat = "EEE h:mm a"
        return f
    }

    static func difference(_ zone: TimeZone, at date: Date) -> String {
        let diff = Double(zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 3600
        if diff == 0 { return "Same time as here" }
        return "\(fmt(abs(diff), 1)) h \(diff > 0 ? "ahead" : "behind")"
    }
}

// MARK: - Sleep

struct SleepCalcView: View {
    @State private var wake = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @AppStorage("toolbox.sleep.fallAsleep") private var fallAsleep = 15

    var body: some View {
        let cycle: TimeInterval = 90 * 60
        let lead = TimeInterval(fallAsleep * 60)
        VStack(alignment: .leading, spacing: 16) {
            Panel("I want to wake up at") {
                HStack {
                    DatePicker("", selection: $wake, displayedComponents: .hourAndMinute).labelsHidden()
                    Stepper("Takes me \(fallAsleep) min to fall asleep", value: $fallAsleep, in: 0...60, step: 5)
                }
                Text("Go to sleep at one of these:").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach([6, 5, 4, 3], id: \.self) { n in
                        let t = wake.addingTimeInterval(-Double(n) * cycle - lead)
                        times(t, n)
                    }
                }
            }
            Panel("If I go to bed now") {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    HStack(spacing: 10) {
                        ForEach([3, 4, 5, 6], id: \.self) { n in
                            times(context.date.addingTimeInterval(Double(n) * cycle + lead), n)
                        }
                    }
                }
            }
            Text("A sleep cycle is about 90 minutes. Waking at the end of one usually feels easier than in the middle.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func times(_ t: Date, _ n: Int) -> some View {
        VStack(spacing: 2) {
            Text(t.formatted(date: .omitted, time: .shortened)).font(.title3.weight(.semibold))
                .foregroundStyle(n >= 5 ? Theme.good : .primary)
            Text("\(n) cycles · \(fmt(Double(n) * 1.5, 1)) h").font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Running pace

struct PaceView: View {
    @AppStorage("toolbox.pace.km") private var km = 5.0
    @AppStorage("toolbox.pace.minutes") private var minutes = 28.0
    @AppStorage("toolbox.pace.seconds") private var seconds = 30.0

    var body: some View {
        let total = minutes * 60 + seconds
        let pace = km > 0 ? total / km : 0
        let speed = total > 0 ? km / (total / 3600) : 0
        VStack(alignment: .leading, spacing: 16) {
            Panel("Your run") {
                HStack {
                    ToolNumberField(title: "km", value: $km, width: 80); Text("km in")
                    ToolNumberField(title: "min", value: $minutes, width: 60); Text("min")
                    ToolNumberField(title: "sec", value: $seconds, width: 60); Text("s")
                }
                HStack(spacing: 6) {
                    ForEach([("5K", 5.0), ("10K", 10.0), ("Half", 21.0975), ("Marathon", 42.195)], id: \.0) { r in
                        Button(r.0) { km = r.1 }.controlSize(.small)
                    }
                }
            }
            HStack(spacing: 12) {
                StatTile(value: Self.clock(pace) + " /km", label: "Pace", color: Theme.accent)
                StatTile(value: fmt(speed, 1) + " km/h", label: "Speed")
                StatTile(value: Self.clock(pace * 1.609344) + " /mi", label: "Pace per mile")
            }
            if km > 0 && total > 0 {
                Panel("If you kept it up (rough guess)") {
                    VStack(spacing: 6) {
                        ForEach([("5K", 5.0), ("10K", 10.0), ("Half marathon", 21.0975), ("Marathon", 42.195)], id: \.0) { r in
                            // Riegel's formula: time grows a little faster than distance.
                            let t = total * pow(r.1 / km, 1.06)
                            ToolCopyRow(label: r.0, value: Self.clock(t))
                        }
                    }
                }
            }
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - BMI

struct BMIView: View {
    @AppStorage("toolbox.bmi.cm") private var cm = 175.0
    @AppStorage("toolbox.bmi.kg") private var kg = 70.0

    var body: some View {
        let m = cm / 100
        let bmi = m > 0 ? kg / (m * m) : 0
        let (label, colour): (String, Color) = bmi < 18.5 ? ("Below the usual range", Theme.seriesA)
            : bmi < 25 ? ("In the usual range", Theme.good) : bmi < 30 ? ("Above the usual range", Theme.ember) : ("Well above the usual range", Theme.warn)
        VStack(alignment: .leading, spacing: 16) {
            Panel("You") {
                HStack {
                    Text("Height"); ToolNumberField(title: "cm", value: $cm, width: 80); Text("cm")
                    Text("Weight"); ToolNumberField(title: "kg", value: $kg, width: 80); Text("kg")
                }
            }
            Surface {
                VStack(spacing: 10) {
                    ToolBigReadout(value: fmt(bmi, 1), caption: label, color: colour)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            HStack(spacing: 0) {
                                Theme.seriesA.frame(width: geo.size.width * 3.5 / 25)
                                Theme.good.frame(width: geo.size.width * 6.5 / 25)
                                Theme.ember.frame(width: geo.size.width * 5 / 25)
                                Theme.warn
                            }
                            .clipShape(Capsule())
                            Circle().fill(.white).stroke(.black.opacity(0.3)).frame(width: 14, height: 14)
                                .offset(x: geo.size.width * min(1, max(0, (bmi - 15) / 25)) - 7)
                        }
                    }
                    .frame(height: 14)
                    let low = 18.5 * m * m, high = 24.9 * m * m
                    Text("For \(fmt(cm, 0)) cm, the usual range is about \(fmt(low, 0))–\(fmt(high, 0)) kg.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Text("BMI is a rough guide only: it doesn't know about muscle, age or build.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Recipe scaler

struct RecipeScalerView: View {
    @AppStorage("toolbox.recipe.text") private var text = "2 cups flour\n1 1/2 tsp baking powder\n200 g butter\n3 eggs\n½ cup sugar\n1 pinch salt"
    @AppStorage("toolbox.recipe.from") private var from = 4
    @AppStorage("toolbox.recipe.to") private var to = 6

    var body: some View {
        let factor = Double(to) / Double(max(from, 1))
        HStack(alignment: .top, spacing: 16) {
            Panel("Recipe") {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $text).frame(minHeight: 240).scrollContentBackground(.hidden)
                        .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    Stepper("Makes \(from)", value: $from, in: 1...100)
                    Stepper("I want \(to)", value: $to, in: 1...100)
                    HStack(spacing: 6) {
                        Button("Half") { to = max(1, from / 2) }
                        Button("Double") { to = from * 2 }
                        Button("Triple") { to = from * 3 }
                    }
                    .controlSize(.small)
                }
            }
            Panel("Scaled ×\(fmt(factor))") {
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { Self.scale(String($0), by: factor) }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).textSelection(.enabled) }
                    Button("Copy") { Paste.copy(lines.joined(separator: "\n")) }.padding(.top, 6)
                }
            }
        }
    }

    private static let vulgar: [Character: Double] = ["½": 0.5, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "¼": 0.25, "¾": 0.75, "⅛": 0.125]

    /// Scales the amount at the start of a line ("1 1/2 tsp", "½ cup", "200 g").
    static func scale(_ line: String, by factor: Double) -> String {
        var rest = Substring(line.trimmingCharacters(in: .whitespaces))
        var amount = 0.0
        var found = false
        while let word = rest.split(separator: " ", maxSplits: 1).first {
            var value: Double?
            if let v = Double(word) { value = v }
            else if word.count == 1, let v = vulgar[word.first!] { value = v }
            else if word.contains("/") {
                let p = word.split(separator: "/")
                if p.count == 2, let a = Double(p[0]), let b = Double(p[1]), b != 0 { value = a / b }
            } else if let last = word.last, let v = vulgar[last], let whole = Double(word.dropLast()) { value = whole + v }
            guard let value else { break }
            amount += value; found = true
            rest = rest.dropFirst(word.count).drop { $0 == " " }
        }
        guard found else { return line }
        return pretty(amount * factor) + " " + rest
    }

    static func pretty(_ v: Double) -> String {
        let whole = Int(v)
        let frac = v - Double(whole)
        let marks: [(Double, String)] = [(0.125, "⅛"), (0.25, "¼"), (1.0 / 3, "⅓"), (0.5, "½"), (2.0 / 3, "⅔"), (0.75, "¾")]
        if frac < 0.06 { return "\(whole)" }
        if frac > 0.94 { return "\(whole + 1)" }
        if v < 20, let m = marks.min(by: { abs($0.0 - frac) < abs($1.0 - frac) }), abs(m.0 - frac) < 0.05 {
            return whole == 0 ? m.1 : "\(whole) \(m.1)"
        }
        return fmt(v, 1)
    }
}

// MARK: - Ages and birthdays

struct AgeView: View {
    @AppStorage("toolbox.age.people") private var raw = ""
    @State private var name = ""
    @State private var born = Calendar.current.date(byAdding: .year, value: -30, to: Date()) ?? Date()

    private struct Person: Hashable { var name: String; var born: Date }

    private var people: [Person] {
        raw.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "|")
            guard p.count == 2, let t = Double(p[1]) else { return nil }
            return Person(name: String(p[0]), born: Date(timeIntervalSince1970: t))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel("Add someone") {
                HStack {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                    DatePicker("Born", selection: $born, displayedComponents: .date)
                    Button("Add") {
                        let line = "\(name.isEmpty ? "Someone" : name.replacingOccurrences(of: "|", with: " "))|\(born.timeIntervalSince1970)"
                        raw = raw.isEmpty ? line : raw + "\n" + line
                        name = ""
                    }
                }
            }
            let sorted = people.sorted { Self.nextBirthday($0.born) < Self.nextBirthday($1.born) }
            if sorted.isEmpty {
                Surface { EmptyHint(symbol: "birthday.cake", title: "Nobody added yet", message: "Add family and friends to see ages and the next birthdays.") }
            }
            ForEach(sorted, id: \.self) { p in
                let cal = Calendar.current
                let parts = cal.dateComponents([.year, .month, .day], from: p.born, to: Date())
                let next = Self.nextBirthday(p.born)
                let days = Countdowns.days(until: next)
                let turning = cal.component(.year, from: next) - cal.component(.year, from: p.born)
                Surface(padding: 14) {
                    HStack {
                        SymbolBadge(symbol: "birthday.cake.fill", color: days <= 7 ? Theme.ember : Theme.accent, size: 36)
                        VStack(alignment: .leading) {
                            Text(p.name).font(.headline)
                            Text("\(parts.year ?? 0) years, \(parts.month ?? 0) months, \(parts.day ?? 0) days · \((cal.dateComponents([.day], from: p.born, to: Date()).day ?? 0).formatted()) days alive")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(days == 0 ? "Birthday today! 🎉" : "\(days) days").font(.title3.weight(.semibold))
                            Text("turns \(turning) on \(next.formatted(.dateTime.weekday(.abbreviated).day().month()))").font(.caption).foregroundStyle(.secondary)
                        }
                        Button {
                            raw = people.filter { $0 != p }.map { "\($0.name)|\($0.born.timeIntervalSince1970)" }.joined(separator: "\n")
                        } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    static func nextBirthday(_ born: Date, now: Date = Date()) -> Date {
        let cal = Calendar.current
        var c = cal.dateComponents([.month, .day], from: born)
        c.year = cal.component(.year, from: now)
        let this = cal.date(from: c) ?? now
        return this < cal.startOfDay(for: now) ? (cal.date(byAdding: .year, value: 1, to: this) ?? this) : this
    }
}
