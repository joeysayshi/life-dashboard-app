import SwiftUI
import AppKit
import AVFoundation

// Toolbox: a calculator, trip and power costs, aspect ratios, special characters, speak text,
// a talk timer, workday progress, a tone generator and a water glass.

private func fmt(_ v: Double, _ digits: Int = 2) -> String { v.formatted(.number.precision(.fractionLength(0...digits))) }

// MARK: - Calculator

struct CalculatorToolView: View {
    @State private var display = "0"
    @State private var stored: Double?
    @State private var pending: String?
    @State private var fresh = true
    @State private var history: [String] = []

    private let keys: [[String]] = [["C", "±", "%", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["0", ".", "⌫", "="]]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 8) {
                Text(display).font(.system(size: 44, weight: .light, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.4).frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 8)
                    .textSelection(.enabled)
                ForEach(keys, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(row, id: \.self) { k in
                            Button { press(k) } label: {
                                Text(k).font(.title2.weight(.medium)).frame(width: 64, height: 48)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(["÷", "×", "−", "+", "="].contains(k) ? Theme.accent.opacity(pending == k ? 0.5 : 0.25) : Color.primary.opacity(0.07)))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(Self.key(k), modifiers: [])
                        }
                    }
                }
            }
            .frame(width: 300)
            Panel("History") {
                VStack(alignment: .leading, spacing: 4) {
                    if history.isEmpty { Text("Sums you do show here.").foregroundStyle(.secondary).font(.callout) }
                    ForEach(Array(history.enumerated()), id: \.offset) { _, h in
                        Text(h).font(.callout.monospacedDigit()).textSelection(.enabled)
                    }
                    if !history.isEmpty { Button("Copy All") { Paste.copy(history.joined(separator: "\n")) }.padding(.top, 4) }
                }
            }
        }
    }

    private static func key(_ k: String) -> KeyEquivalent {
        switch k {
        case "÷": return "/"
        case "×": return "*"
        case "−": return "-"
        case "=": return .return
        case "⌫": return .delete
        case "C": return .escape
        default: return KeyEquivalent(Character(k))
        }
    }

    private var value: Double { Double(display) ?? 0 }

    private func show(_ v: Double) {
        display = v.isFinite ? (v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(format: "%.10g", v)) : "Error"
    }

    private func press(_ k: String) {
        switch k {
        case "0"..."9":
            display = fresh || display == "0" ? k : display + k; fresh = false
        case ".":
            if fresh { display = "0."; fresh = false } else if !display.contains(".") { display += "." }
        case "C": display = "0"; stored = nil; pending = nil; fresh = true
        case "±": show(-value)
        case "%": show(stored.map { $0 * value / 100 } ?? value / 100)
        case "⌫": display = display.count > 1 ? String(display.dropLast()) : "0"
        case "=":
            if let s = stored, let p = pending {
                let r = Self.apply(p, s, value)
                history.insert("\(fmt(s, 8)) \(p) \(fmt(value, 8)) = \(fmt(r, 8))", at: 0)
                if history.count > 20 { history.removeLast() }
                show(r)
            }
            stored = nil; pending = nil; fresh = true
        default:
            if let s = stored, let p = pending, !fresh { show(Self.apply(p, s, value)) }
            stored = value; pending = k; fresh = true
        }
    }

    static func apply(_ op: String, _ a: Double, _ b: Double) -> Double {
        switch op { case "+": return a + b; case "−": return a - b; case "×": return a * b; default: return b == 0 ? .nan : a / b }
    }
}

// MARK: - Trip cost

struct TripCostView: View {
    @AppStorage("toolbox.trip.km") private var km = 200.0
    @AppStorage("toolbox.trip.use") private var use = 7.5
    @AppStorage("toolbox.trip.price") private var price = 2.0
    @AppStorage("toolbox.trip.people") private var people = 1
    @AppStorage("toolbox.trip.return") private var both = false

    var body: some View {
        let dist = km * (both ? 2 : 1)
        let litres = dist * use / 100
        let cost = litres * price
        VStack(alignment: .leading, spacing: 16) {
            Panel("Trip") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Distance"); ToolNumberField(title: "km", value: $km); Text("km"); Toggle("There and back", isOn: $both) }
                    HStack { Text("Car uses"); ToolNumberField(title: "L/100km", value: $use); Text("L per 100 km") }
                    HStack { Text("Fuel costs $"); ToolNumberField(title: "price", value: $price); Text("a litre") }
                    Stepper("Split between \(people)", value: $people, in: 1...10)
                }
            }
            HStack(spacing: 12) {
                StatTile(value: "$" + fmt(cost), label: "Fuel", color: Theme.accent)
                StatTile(value: "$" + fmt(cost / Double(max(people, 1))), label: "Each")
                StatTile(value: fmt(litres, 1) + " L", label: "Litres", detail: "\(fmt(dist, 0)) km")
            }
        }
    }
}

// MARK: - Power cost

struct PowerCostView: View {
    @AppStorage("toolbox.power.watts") private var watts = 100.0
    @AppStorage("toolbox.power.hours") private var hours = 8.0
    @AppStorage("toolbox.power.price") private var price = 0.30

    private static let devices: [(String, Double)] = [("Mac mini", 30), ("Studio Display", 40), ("TV", 120), ("Heater", 2000), ("Aircon", 1500), ("Fridge", 150), ("Kettle", 2200), ("LED bulb", 9), ("Gaming PC", 450), ("Phone charger", 10)]

    var body: some View {
        let kwhDay = watts * hours / 1000
        VStack(alignment: .leading, spacing: 16) {
            Panel("Device") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { ToolNumberField(title: "W", value: $watts); Text("watts for"); ToolNumberField(title: "h", value: $hours, width: 60); Text("hours a day") }
                    HStack { Text("Electricity $"); ToolNumberField(title: "price", value: $price, width: 70); Text("per kWh") }
                    FlowRow(spacing: 6) {
                        ForEach(Self.devices, id: \.0) { d in Button("\(d.0) \(Int(d.1)) W") { watts = d.1 }.controlSize(.small) }
                    }
                }
            }
            HStack(spacing: 12) {
                StatTile(value: "$" + fmt(kwhDay * price), label: "A day", detail: fmt(kwhDay, 2) + " kWh", color: Theme.accent)
                StatTile(value: "$" + fmt(kwhDay * price * 7), label: "A week")
                StatTile(value: "$" + fmt(kwhDay * price * 30.4), label: "A month")
                StatTile(value: "$" + fmt(kwhDay * price * 365, 0), label: "A year")
            }
        }
    }
}

// MARK: - Aspect ratio

struct AspectView: View {
    @State private var w = 1920.0
    @State private var h = 1080.0
    @State private var newW = 1280.0

    var body: some View {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = max(1, gcd(Int(w), Int(h)))
        let newH = w > 0 ? newW * h / w : 0
        return VStack(alignment: .leading, spacing: 16) {
            Panel("Size") {
                HStack { ToolNumberField(title: "W", value: $w); Text("×"); ToolNumberField(title: "H", value: $h)
                    Text("= \(Int(w) / g):\(Int(h) / g)").font(.title3.weight(.semibold)); Text("(\(fmt(h > 0 ? w / h : 0, 3)))").foregroundStyle(.secondary) }
                HStack { Text("New width"); ToolNumberField(title: "W", value: $newW); Text("→ height \(fmt(newH, 1))").font(.title3.weight(.semibold)) }
                FlowRow(spacing: 6) {
                    ForEach([("16:9", 16.0, 9.0), ("4:3", 4, 3), ("1:1", 1, 1), ("3:2", 3, 2), ("21:9", 21, 9), ("9:16 (stories)", 9, 16), ("4:5 (posts)", 4, 5)], id: \.0) { r in
                        Button(r.0) { h = (w * r.2 / r.1).rounded() }.controlSize(.small)
                    }
                }
            }
            RoundedRectangle(cornerRadius: 6).fill(Theme.accent.opacity(0.25))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.accent))
                .aspectRatio(h > 0 ? w / h : 1, contentMode: .fit)
                .frame(maxWidth: 360, maxHeight: 240)
        }
    }
}

// MARK: - Special characters

struct CharactersView: View {
    static let groups: [(String, [String])] = [
        ("Punctuation", ["—", "–", "…", "“", "”", "‘", "’", "«", "»", "•", "·", "¶", "§", "†", "‽"]),
        ("Money", ["$", "€", "£", "¥", "¢", "₹", "₩", "₿", "₱", "₫"]),
        ("Maths", ["×", "÷", "±", "≈", "≠", "≤", "≥", "∞", "√", "π", "°", "½", "¼", "¾", "²", "³", "‰", "∑", "Δ"]),
        ("Arrows", ["→", "←", "↑", "↓", "↔", "⇒", "⇐", "↗", "↘", "⟶", "↩", "⤴"]),
        ("Marks", ["✓", "✔", "✗", "✘", "★", "☆", "♥", "©", "®", "™", "℃", "№", "⌘", "⌥", "⇧", "⌃", "⏎", "⌫"]),
        ("Accents", ["é", "è", "ê", "ë", "á", "à", "â", "ä", "ñ", "ç", "ö", "ü", "ø", "å", "æ", "ß"]),
    ]
    @AppStorage("toolbox.chars.recent") private var recent = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !recent.isEmpty { row("Recent", recent.map(String.init)) }
            ForEach(Self.groups, id: \.0) { g in row(g.0, g.1) }
            Text("Click one to copy it.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ chars: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            FlowRow(spacing: 6) {
                ForEach(chars, id: \.self) { c in
                    Button {
                        Paste.copy(c, message: "Copied \(c)")
                        recent = String((c + recent.replacingOccurrences(of: c, with: "")).prefix(16))
                    } label: {
                        Text(c).font(.title2).frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Speak text

struct SpeakTextView: View {
    @State private var text = "Hello! This is your Mac talking."
    @AppStorage("toolbox.speak.rate") private var rate = 0.5
    @AppStorage("toolbox.speak.voice") private var voiceID = ""
    @StateObject private var speaker = Speaker()

    final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
        let synth = AVSpeechSynthesizer()
        @Published var speaking = false
        override init() { super.init(); synth.delegate = self }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { self.speaking = false } }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { DispatchQueue.main.async { self.speaking = false } }
    }

    var body: some View {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }.sorted { $0.name < $1.name }
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $text).frame(minHeight: 160).scrollContentBackground(.hidden)
                .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            HStack {
                Picker("Voice", selection: $voiceID) {
                    Text("System voice").tag("")
                    ForEach(voices, id: \.identifier) { Text("\($0.name) (\($0.language))").tag($0.identifier) }
                }
                .frame(maxWidth: 300)
                Text("Speed"); Slider(value: $rate, in: 0.3...0.65).frame(width: 120)
            }
            HStack {
                Button(speaker.speaking ? "Stop" : "Speak") {
                    if speaker.speaking { speaker.synth.stopSpeaking(at: .immediate); return }
                    let u = AVSpeechUtterance(string: text)
                    u.rate = Float(rate)
                    if !voiceID.isEmpty { u.voice = AVSpeechSynthesisVoice(identifier: voiceID) }
                    speaker.speaking = true
                    speaker.synth.speak(u)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent)
                Button("Paste and Speak") { text = NSPasteboard.general.string(forType: .string) ?? text }
            }
            Text("Spoken by the Mac's own voices; nothing is sent anywhere.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Talk timer

struct TalkTimerView: View {
    @AppStorage("toolbox.talk.minutes") private var minutes = 10
    @State private var started: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let total = Double(minutes * 60)
            let used = started.map { ctx.date.timeIntervalSince($0) } ?? 0
            let left = total - used
            let colour: Color = left <= 0 ? Theme.warn : (left <= 60 ? Theme.ember : (left <= total * 0.25 ? Color.yellow : Theme.good))
            VStack(spacing: 16) {
                Text(left >= 0 ? IntervalTimer.clock(left) : "+" + IntervalTimer.clock(-left))
                    .font(.system(size: 110, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 220)
                    .background(RoundedRectangle(cornerRadius: 22).fill(started == nil ? Color.secondary : colour))
                Text(left <= 0 ? "Time's up" : (left <= 60 ? "Last minute" : " ")).font(.title3.weight(.semibold))
                HStack {
                    Stepper("\(minutes) min talk", value: $minutes, in: 1...120)
                    Button(started == nil ? "Start" : "Reset") { started = started == nil ? Date() : nil }
                        .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.space, modifiers: [])
                }
                Text("Green, then yellow for the last quarter, orange for the last minute, red when you're over.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Workday progress

struct WorkdayView: View {
    @AppStorage("toolbox.workday.start") private var startMinutes = 9 * 60
    @AppStorage("toolbox.workday.end") private var endMinutes = 17 * 60

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let cal = Calendar.current
            let c = cal.dateComponents([.hour, .minute], from: ctx.date)
            let now = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            let span = max(1, endMinutes - startMinutes)
            let p = Double(now - startMinutes) / Double(span)
            VStack(alignment: .leading, spacing: 16) {
                Surface {
                    VStack(spacing: 12) {
                        ToolBigReadout(value: p < 0 ? "Not started" : (p >= 1 ? "Done for the day" : "\(Int(p * 100))%"),
                                       caption: p < 0 ? "Starts in \(TimeInterval((startMinutes - now) * 60).formattedDuration)"
                                       : (p >= 1 ? "Finished \(TimeInterval((now - endMinutes) * 60).formattedDuration) ago" : "\(TimeInterval((endMinutes - now) * 60).formattedDuration) to go"))
                        ProgressBar(progress: p, color: Theme.accent, height: 14)
                    }
                }
                Panel("Hours") {
                    HStack {
                        DatePicker("Start", selection: binding($startMinutes), displayedComponents: .hourAndMinute)
                        DatePicker("End", selection: binding($endMinutes), displayedComponents: .hourAndMinute)
                    }
                }
            }
        }
    }

    private func binding(_ m: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: m.wrappedValue / 60, minute: m.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); m.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
}

// MARK: - Tone generator

final class ToneEngine {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private var phase = 0.0
    private let lock = NSLock()
    private var frequency = 440.0

    func set(_ f: Double) { lock.lock(); frequency = f; lock.unlock() }
    var volume: Float { get { engine.mainMixerNode.outputVolume } set { engine.mainMixerNode.outputVolume = newValue } }

    func start() {
        guard node == nil else { return }
        let rate = engine.outputNode.inputFormat(forBus: 0).sampleRate
        let n = AVAudioSourceNode { [weak self] _, _, count, list -> OSStatus in
            guard let self else { return noErr }
            self.lock.lock(); let f = self.frequency; self.lock.unlock()
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            for i in 0..<Int(count) {
                let v = Float(sin(self.phase) * 0.25)
                self.phase += 2 * .pi * f / rate
                if self.phase > 2 * .pi { self.phase -= 2 * .pi }
                for b in buffers { b.mData?.assumingMemoryBound(to: Float.self)[i] = v }
            }
            return noErr
        }
        engine.attach(n)
        engine.connect(n, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        node = n
        try? engine.start()
    }

    func stop() { engine.stop(); if let node { engine.detach(node) }; node = nil }
}

struct ToneView: View {
    @State private var engine = ToneEngine()
    @State private var playing = false
    @AppStorage("toolbox.tone.hz") private var hz = 440.0
    @State private var volume = 0.4

    private static let notes: [(String, Double)] = [("C4", 261.63), ("D4", 293.66), ("E4", 329.63), ("F4", 349.23), ("G4", 392.0), ("A4", 440.0), ("B4", 493.88), ("C5", 523.25),
                                                     ("Guitar E2", 82.41), ("A2", 110), ("D3", 146.83), ("G3", 196), ("B3", 246.94), ("E4", 329.63)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 12) {
                    ToolBigReadout(value: "\(fmt(hz, 1)) Hz", caption: playing ? "Playing" : "Stopped")
                    Slider(value: Binding(get: { log2(hz) }, set: { hz = pow(2, $0); engine.set(hz) }), in: log2(40)...log2(4000))
                    HStack { Image(systemName: "speaker.fill"); Slider(value: $volume, in: 0...1).onChange(of: volume) { _, v in engine.volume = Float(v) }; Image(systemName: "speaker.wave.3.fill") }
                        .frame(maxWidth: 300)
                    Button(playing ? "Stop" : "Play") {
                        if playing { engine.stop() } else { engine.set(hz); engine.volume = Float(volume); engine.start() }
                        playing.toggle()
                    }
                    .buttonStyle(.borderedProminent).tint(playing ? Theme.warn : Theme.accent)
                    .keyboardShortcut(.space, modifiers: [])
                }
                .frame(maxWidth: .infinity)
            }
            Panel("Notes for tuning") {
                FlowRow(spacing: 6) {
                    ForEach(Self.notes, id: \.0) { n in Button(n.0) { hz = n.1; engine.set(hz) }.controlSize(.small) }
                }
            }
            Text("Keep the volume low at first; very high or low tones can be hard to hear but still loud.").font(.caption).foregroundStyle(.secondary)
        }
        .onDisappear { engine.stop(); playing = false }
    }
}

// MARK: - Water glass

struct WaterGlassView: View {
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        let log = store.log()
        let target = max(1, store.data.settings.waterTarget)
        let p = min(1, Double(log.water) / Double(target))
        VStack(spacing: 16) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 18).stroke(Theme.seriesA.opacity(0.6), lineWidth: 4).frame(width: 140, height: 220)
                RoundedRectangle(cornerRadius: 14).fill(Theme.seriesA.opacity(0.7)).frame(width: 128, height: max(0, 208 * p)).padding(.bottom, 6)
                    .animation(.spring, value: p)
            }
            Text("\(log.water) of \(target) glasses").font(.title2.weight(.semibold))
            HStack {
                Button { store.updateLog(Date()) { $0.water = max(0, $0.water - 1) } } label: { Image(systemName: "minus").frame(width: 40) }
                Button { store.updateLog(Date()) { $0.water += 1 }; ToolSound.play("Bottle") } label: { Label("A Glass", systemImage: "drop.fill").frame(minWidth: 90) }
                    .buttonStyle(.borderedProminent).tint(Theme.seriesA)
            }
            Text("The same count as Today's check-in.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
