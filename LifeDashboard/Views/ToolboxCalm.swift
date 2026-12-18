import SwiftUI
import AppKit
import AVFoundation

// Toolbox: calm and make. Background noise, breathing, sketchpad, sticky notes, checklists,
// life in weeks and three good things. All kept on this Mac.

// MARK: - Background noise

/// Makes white, pink or brown noise with AVAudioEngine. The sound is generated on the Mac;
/// nothing is downloaded or recorded.
final class NoiseEngine {
    enum Colour: String, CaseIterable, Identifiable { case white = "White", pink = "Pink", brown = "Brown"; var id: String { rawValue } }

    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private let lock = NSLock()
    private var colour: Colour = .pink
    private var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0, brown = 0.0

    func setColour(_ c: Colour) { lock.lock(); colour = c; lock.unlock() }

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    private func sample() -> Float {
        let white = Double.random(in: -1...1)
        lock.lock(); let c = colour; lock.unlock()
        switch c {
        case .white:
            return Float(white * 0.3)
        case .pink:
            // Paul Kellet's pink noise filter.
            b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520; b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522; b5 = -0.7616 * b5 - white * 0.0168980
            let p = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
            b6 = white * 0.115926
            return Float(p * 0.06)
        case .brown:
            brown = (brown + 0.02 * white) / 1.02
            return Float(brown * 2.5)
        }
    }

    func start() {
        guard source == nil else { return }
        let format = engine.outputNode.inputFormat(forBus: 0)
        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for frame in 0..<Int(frameCount) {
                let v = self.sample()
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = v
                }
            }
            return noErr
        }
        let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: mono)
        source = node
        try? engine.start()
    }

    func stop() {
        engine.stop()
        if let source { engine.detach(source) }
        source = nil
    }
}

@MainActor
final class NoisePlayer: ObservableObject {
    static let shared = NoisePlayer()
    private let engine = NoiseEngine()
    private var fade: Timer?

    @Published private(set) var isPlaying = false
    @Published var colour: NoiseEngine.Colour = NoiseEngine.Colour(rawValue: UserDefaults.standard.string(forKey: "toolbox.noise.colour") ?? "") ?? .pink {
        didSet { engine.setColour(colour); UserDefaults.standard.set(colour.rawValue, forKey: "toolbox.noise.colour") }
    }
    @Published var volume = UserDefaults.standard.object(forKey: "toolbox.noise.volume") as? Double ?? 0.5 {
        didSet { engine.volume = Float(volume); UserDefaults.standard.set(volume, forKey: "toolbox.noise.volume") }
    }
    @Published private(set) var stopsAt: Date?

    func toggle() { isPlaying ? stop() : play() }

    func play() {
        engine.setColour(colour)
        engine.volume = Float(volume)
        engine.start()
        isPlaying = true
    }

    func stop() {
        fade?.invalidate(); fade = nil
        engine.stop()
        isPlaying = false
        stopsAt = nil
        engine.volume = Float(volume)
    }

    /// Stops after some minutes, fading out over the last 30 seconds.
    func sleepTimer(minutes: Int?) {
        fade?.invalidate()
        guard let minutes else { stopsAt = nil; return }
        if !isPlaying { play() }
        stopsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        fade = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                let p = NoisePlayer.shared
                guard let end = p.stopsAt else { return }
                let left = end.timeIntervalSinceNow
                if left <= 0 { p.stop() } else if left < 30 { p.engine.volume = Float(p.volume * left / 30) }
            }
        }
    }
}

struct NoiseView: View {
    @ObservedObject private var n = NoisePlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 16) {
                    Image(systemName: n.isPlaying ? "waveform" : "waveform.slash")
                        .font(.system(size: 56)).foregroundStyle(n.isPlaying ? Theme.accent : .secondary)
                        .symbolEffect(.variableColor.iterative, isActive: n.isPlaying)
                    Picker("", selection: $n.colour) { ForEach(NoiseEngine.Colour.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 300)
                    HStack { Image(systemName: "speaker.fill"); Slider(value: $n.volume, in: 0...1); Image(systemName: "speaker.wave.3.fill") }
                        .frame(maxWidth: 340)
                    Button {
                        n.toggle()
                    } label: { Label(n.isPlaying ? "Stop" : "Play", systemImage: n.isPlaying ? "stop.fill" : "play.fill").frame(minWidth: 90) }
                    .buttonStyle(.borderedProminent).tint(n.isPlaying ? Theme.warn : Theme.accent)
                    .keyboardShortcut(.space, modifiers: [])
                    if let end = n.stopsAt {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("Stops in \(IntervalTimer.clock(max(0, end.timeIntervalSince(ctx.date))))").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Panel("Sleep timer") {
                HStack(spacing: 6) {
                    ForEach([15, 30, 45, 60, 90], id: \.self) { m in Button("\(m) min") { n.sleepTimer(minutes: m) } }
                    Button("Off") { n.sleepTimer(minutes: nil) }
                }
                .controlSize(.small)
            }
            Text("White is bright like a fan, pink is softer like rain, brown is deep like a waterfall. Made on the Mac, nothing streamed.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Breathe

struct BreatheToolView: View {
    struct Pattern: Hashable { var name: String; var steps: [(String, Double)]
        static func == (a: Pattern, b: Pattern) -> Bool { a.name == b.name }
        func hash(into h: inout Hasher) { h.combine(name) }
    }
    static let patterns = [
        Pattern(name: "Box 4-4-4-4", steps: [("Breathe in", 4), ("Hold", 4), ("Breathe out", 4), ("Hold", 4)]),
        Pattern(name: "Relax 4-7-8", steps: [("Breathe in", 4), ("Hold", 7), ("Breathe out", 8)]),
        Pattern(name: "Even 5-5", steps: [("Breathe in", 5), ("Breathe out", 5)]),
        Pattern(name: "Calm 4-6", steps: [("Breathe in", 4), ("Breathe out", 6)]),
    ]
    @AppStorage("toolbox.breathe.pattern") private var patternName = "Box 4-4-4-4"
    @State private var started: Date?
    @State private var minutes = 3

    private var pattern: Pattern { Self.patterns.first { $0.name == patternName } ?? Self.patterns[0] }

    var body: some View {
        VStack(spacing: 16) {
            Picker("", selection: $patternName) { ForEach(Self.patterns, id: \.name) { Text($0.name).tag($0.name) } }
                .pickerStyle(.segmented).labelsHidden()
            TimelineView(.animation) { ctx in
                let (word, scale, left) = state(at: ctx.date)
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.accent.opacity(0.12)).frame(width: 240, height: 240)
                        Circle().fill(Theme.accent.opacity(0.5)).frame(width: 240 * scale, height: 240 * scale)
                        Text(word).font(.title2.weight(.semibold))
                    }
                    .frame(height: 250)
                    if let started {
                        let rest = Double(minutes * 60) - ctx.date.timeIntervalSince(started)
                        Text(rest > 0 ? "\(IntervalTimer.clock(rest)) left" : "Done. Nicely breathed.").foregroundStyle(.secondary)
                            .onChange(of: rest <= 0) { _, done in if done { self.started = nil; ToolSound.play("Glass") } }
                    } else {
                        Text(left).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Stepper("\(minutes) min", value: $minutes, in: 1...30)
                Button(started == nil ? "Start" : "Stop") { started = started == nil ? Date() : nil }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .keyboardShortcut(.space, modifiers: [])
                Button("Small Floating Window") { BreathePanel.show() }
            }
        }
    }

    private func state(at now: Date) -> (String, Double, String) {
        guard let started else { return ("Ready", 0.45, "Press Start and follow the circle.") }
        let total = pattern.steps.reduce(0) { $0 + $1.1 }
        var t = now.timeIntervalSince(started).truncatingRemainder(dividingBy: total)
        var prevScale = 0.45
        for (word, length) in pattern.steps {
            if t < length {
                let p = t / length
                let scale: Double
                switch word {
                case "Breathe in": scale = 0.45 + 0.55 * p
                case "Breathe out": scale = 1 - 0.55 * p
                default: scale = prevScale
                }
                return (word, scale, "")
            }
            t -= length
            prevScale = word == "Breathe in" ? 1 : (word == "Breathe out" ? 0.45 : prevScale)
        }
        return ("", 0.45, "")
    }
}

// MARK: - Sketchpad

struct SketchView: View {
    struct Stroke { var points: [CGPoint]; var colour: Color; var width: CGFloat }
    @State private var strokes: [Stroke] = []
    @State private var current: Stroke?
    @State private var colour: Color = .primary
    @State private var width: CGFloat = 4
    @State private var undone: [Stroke] = []

    private let palette: [Color] = [.primary, Theme.seriesA, Theme.seriesB, Theme.good, Theme.warn, .purple, .yellow, .white]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(Array(palette.enumerated()), id: \.offset) { _, c in
                    Circle().fill(c).frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Theme.hairline))
                        .overlay(Circle().stroke(Theme.accent, lineWidth: colour == c ? 2 : 0).padding(-3))
                        .onTapGesture { colour = c }
                }
                ColorPicker("", selection: $colour).labelsHidden()
                Slider(value: $width, in: 1...24).frame(width: 120)
                Spacer()
                Button { if let s = strokes.popLast() { undone.append(s) } } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z", modifiers: .command).disabled(strokes.isEmpty)
                Button { if let s = undone.popLast() { strokes.append(s) } } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(undone.isEmpty)
                Button("Clear") { strokes = []; undone = [] }
                Button("Copy") { copyImage() }
                Button("Save…") { saveImage() }
            }
            canvas
                .frame(minHeight: 420)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .textBackgroundColor)))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.hairline))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if current == nil { current = Stroke(points: [v.location], colour: colour, width: width) } else { current?.points.append(v.location) }
                    }
                    .onEnded { _ in if let c = current { strokes.append(c); undone = [] }; current = nil })
        }
    }

    private var canvas: some View {
        Canvas { ctx, _ in
            for s in strokes + (current.map { [$0] } ?? []) {
                var p = Path()
                if let first = s.points.first {
                    p.move(to: first)
                    if s.points.count == 1 { p.addEllipse(in: CGRect(x: first.x - s.width / 2, y: first.y - s.width / 2, width: s.width, height: s.width)) }
                    for pt in s.points.dropFirst() { p.addLine(to: pt) }
                }
                ctx.stroke(p, with: .color(s.colour), style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round))
            }
        }
    }

    @MainActor private func render() -> NSImage? {
        let r = ImageRenderer(content: canvas.frame(width: 900, height: 600).background(Color.white).environment(\.colorScheme, .light))
        r.scale = 2
        return r.nsImage
    }

    @MainActor private func copyImage() {
        guard let img = render() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        LauncherHUD.show("Sketch copied", symbol: "photo")
    }

    @MainActor private func saveImage() {
        guard let img = render(), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Sketch.png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let url = panel.url { try? png.write(to: url) }
    }
}

// MARK: - Sticky notes

@MainActor
final class StickyNotes: ObservableObject {
    static let shared = StickyNotes()
    static let reopenKey = "toolbox.stickies.reopen"

    struct Note: Codable, Identifiable, Hashable {
        var id = UUID()
        var text = ""
        var colour = 0
        var isOpen = true
    }
    static let colours: [Color] = [Color(light: 0xFFF3A3, dark: 0x6B5F1E), Color(light: 0xC9F2D0, dark: 0x1F5A2C), Color(light: 0xCFE5FF, dark: 0x1D3F66),
                                   Color(light: 0xFFD6E0, dark: 0x6A2535), Color(light: 0xE6D9FF, dark: 0x42306B)]

    @Published var notes: [Note] = ToolSaved.load("toolbox.stickies", as: [Note].self) ?? [] {
        didSet { ToolSaved.save(notes, "toolbox.stickies") }
    }
    private var panels: [UUID: NSPanel] = [:]

    /// At launch: opens the notes that were open, when that's switched on.
    func restore() {
        guard UserDefaults.standard.object(forKey: Self.reopenKey) as? Bool ?? true else { return }
        for n in notes where n.isOpen { show(n.id) }
    }

    func new() {
        let n = Note(colour: notes.count % Self.colours.count)
        notes.append(n)
        show(n.id)
    }

    func show(_ id: UUID) {
        if let p = panels[id] { p.orderFrontRegardless(); return }
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[i].isOpen = true
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 220),
                        styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .utilityWindow],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces]
        p.setFrameAutosaveName("Sticky.\(id.uuidString)")
        p.contentView = NSHostingView(rootView: StickyNoteView(id: id))
        if !p.setFrameUsingName("Sticky.\(id.uuidString)") {
            p.center()
            p.setFrameOrigin(NSPoint(x: p.frame.minX + CGFloat(panels.count * 24), y: p.frame.minY - CGFloat(panels.count * 24)))
        }
        p.orderFrontRegardless()
        panels[id] = p
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { _ in
            Task { @MainActor in
                let s = StickyNotes.shared
                s.panels[id] = nil
                if let j = s.notes.firstIndex(where: { $0.id == id }) { s.notes[j].isOpen = false }
            }
        }
    }

    func delete(_ id: UUID) {
        panels[id]?.close()
        notes.removeAll { $0.id == id }
    }
}

private struct StickyNoteView: View {
    let id: UUID
    @ObservedObject private var s = StickyNotes.shared

    var body: some View {
        if let i = s.notes.firstIndex(where: { $0.id == id }) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Spacer()
                    ForEach(0..<StickyNotes.colours.count, id: \.self) { c in
                        Circle().fill(StickyNotes.colours[c]).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.black.opacity(0.2)))
                            .onTapGesture { s.notes[i].colour = c }
                    }
                }
                .padding(.top, 8).padding(.trailing, 10)
                TextEditor(text: $s.notes[i].text)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(8)
            }
            .background(StickyNotes.colours[s.notes[i].colour % StickyNotes.colours.count])
        }
    }
}

struct StickiesView: View {
    @ObservedObject private var s = StickyNotes.shared
    @AppStorage(StickyNotes.reopenKey) private var reopen = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button { s.new() } label: { Label("New Sticky Note", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                Toggle("Reopen them when Life Dashboard starts", isOn: $reopen)
            }
            if s.notes.isEmpty {
                Surface { EmptyHint(symbol: "note.text", title: "No sticky notes", message: "They float above your other windows until you close them.") }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                ForEach(s.notes) { n in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(n.text.isEmpty ? "Empty note" : n.text).lineLimit(6).font(.callout)
                            .foregroundStyle(n.text.isEmpty ? .secondary : .primary)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                        HStack {
                            Button(n.isOpen ? "Bring Forward" : "Open") { s.show(n.id) }.controlSize(.small)
                            Spacer()
                            Button { s.delete(n.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(StickyNotes.colours[n.colour % StickyNotes.colours.count]))
                }
            }
        }
    }
}

// MARK: - Checklists

@MainActor
final class Checklists: ObservableObject {
    static let shared = Checklists()
    struct Item: Codable, Identifiable, Hashable { var id = UUID(); var text: String; var done = false }
    struct List: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var items: [Item] }

    static let templates: [List] = [
        List(name: "Leaving the house", items: ["Keys", "Wallet", "Phone", "Headphones", "Water bottle", "Lights off"].map { Item(text: $0) }),
        List(name: "Packing for a trip", items: ["Passport or ID", "Chargers", "Toothbrush", "Clothes", "Medicines", "Tickets", "Sunscreen", "Sunglasses"].map { Item(text: $0) }),
        List(name: "Weekly reset", items: ["Laundry", "Vacuum", "Bins out", "Clean the desk", "Plan next week", "Groceries"].map { Item(text: $0) }),
        List(name: "Gym bag", items: ["Shoes", "Towel", "Water", "Headphones", "Change of clothes"].map { Item(text: $0) }),
    ]

    @Published var lists: [List] = ToolSaved.load("toolbox.checklists", as: [List].self) ?? [templates[0]] {
        didSet { ToolSaved.save(lists, "toolbox.checklists") }
    }
}

struct ChecklistsView: View {
    @ObservedObject private var c = Checklists.shared
    @State private var selected: UUID?
    @State private var newItem = ""

    var body: some View {
        let id = selected ?? c.lists.first?.id
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("List", selection: Binding(get: { id }, set: { selected = $0 })) {
                    ForEach(c.lists) { Text($0.name).tag(Optional($0.id)) }
                }
                .frame(maxWidth: 260)
                Menu("New List") {
                    Button("Empty List") { let l = Checklists.List(name: "New list", items: []); c.lists.append(l); selected = l.id }
                    Divider()
                    ForEach(Checklists.templates) { t in
                        Button(t.name) { var l = t; l.id = UUID(); c.lists.append(l); selected = l.id }
                    }
                }
                .fixedSize()
            }
            if let i = c.lists.firstIndex(where: { $0.id == id }) {
                Panel(c.lists[i].name) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Name", text: $c.lists[i].name).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                        let done = c.lists[i].items.filter(\.done).count
                        ProgressBar(progress: c.lists[i].items.isEmpty ? 0 : Double(done) / Double(c.lists[i].items.count), color: Theme.good)
                        Text("\(done) of \(c.lists[i].items.count) done").font(.caption).foregroundStyle(.secondary)
                        ForEach($c.lists[i].items) { $item in
                            HStack {
                                CheckCircle(isOn: item.done, color: Theme.good) { item.done.toggle() }
                                Text(item.text).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                                Spacer()
                                Button { c.lists[i].items.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.borderless).foregroundStyle(.tertiary)
                            }
                        }
                        HStack {
                            TextField("Add an item", text: $newItem).textFieldStyle(.roundedBorder)
                                .onSubmit { if !newItem.isEmpty { c.lists[i].items.append(.init(text: newItem)); newItem = "" } }
                            Button("Add") { if !newItem.isEmpty { c.lists[i].items.append(.init(text: newItem)); newItem = "" } }
                        }
                        HStack {
                            Button("Untick All") { for j in c.lists[i].items.indices { c.lists[i].items[j].done = false } }
                            Button("Copy") { Paste.copy(c.lists[i].items.map { ($0.done ? "☑︎ " : "☐ ") + $0.text }.joined(separator: "\n")) }
                            Spacer()
                            Button("Delete List", role: .destructive) { c.lists.remove(at: i); selected = nil }
                        }
                        .padding(.top, 6)
                    }
                }
            }
        }
    }
}

// MARK: - Life in weeks

struct LifeWeeksView: View {
    @AppStorage("toolbox.lifeWeeks.born") private var bornStamp = 0.0

    var body: some View {
        let born = bornStamp == 0 ? (Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()) : Date(timeIntervalSince1970: bornStamp)
        let weeks = max(0, Int(Date().timeIntervalSince(born) / (7 * 86400)))
        let total = 90 * 52
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DatePicker("Born", selection: Binding(get: { born }, set: { bornStamp = $0.timeIntervalSince1970 }), displayedComponents: .date)
                    .frame(maxWidth: 240)
                Spacer()
                Text("\(weeks.formatted()) weeks lived · \(max(0, total - weeks).formatted()) to 90").foregroundStyle(.secondary)
            }
            Canvas { ctx, size in
                let cols = 52
                let cell = min(size.width / CGFloat(cols), 9)
                for i in 0..<total {
                    let r = CGRect(x: CGFloat(i % cols) * cell, y: CGFloat(i / cols) * cell, width: cell - 2, height: cell - 2)
                    let colour: Color = i < weeks ? Theme.accent : (i == weeks ? Theme.ember : Color.primary.opacity(0.1))
                    ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(colour))
                }
            }
            .frame(width: 52 * 9, height: 90 * 9)
            Text("Each row is a year; each square a week. The orange one is this week.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Three good things

struct GratitudeView: View {
    @AppStorage("toolbox.gratitude") private var raw = "{}"
    @State private var entries: [String: [String]] = [:]

    private static let dayKey: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()
    private var today: String { Self.dayKey.string(from: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel("Today") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<3, id: \.self) { i in
                        HStack {
                            Text("\(i + 1).").foregroundStyle(.secondary)
                            TextField(["Something that went well", "Someone you're glad of", "A small nice moment"][i],
                                      text: Binding(get: { (entries[today] ?? ["", "", ""])[i] },
                                                    set: { var e = entries[today] ?? ["", "", ""]; e[i] = $0; entries[today] = e; save() }))
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
            let past = entries.filter { $0.key != today && $0.value.contains { !$0.isEmpty } }.sorted { $0.key > $1.key }.prefix(14)
            let streak = Self.streak(entries)
            if streak > 1 { Label("\(streak) days in a row", systemImage: "flame.fill").foregroundStyle(Theme.ember) }
            if !past.isEmpty {
                Panel("Earlier") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(past), id: \.key) { day, items in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.dayKey.date(from: day)?.formatted(date: .abbreviated, time: .omitted) ?? day).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ForEach(items.filter { !$0.isEmpty }, id: \.self) { Text("• " + $0).font(.callout) }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { entries = (try? JSONDecoder().decode([String: [String]].self, from: Data(raw.utf8))) ?? [:] }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries), let s = String(data: d, encoding: .utf8) { raw = s }
    }

    static func streak(_ e: [String: [String]]) -> Int {
        var n = 0
        var day = Date()
        while let items = e[dayKey.string(from: day)], items.contains(where: { !$0.isEmpty }) {
            n += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return n
    }
}
