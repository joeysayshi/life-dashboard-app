import SwiftUI

// Toolbox: party and memory games. Draw a card, a bingo caller, Secret Santa,
// A-to-Z typing speed and a number memory game.

// MARK: - Draw a card

struct CardDrawView: View {
    static let suits = [("♠", false), ("♥", true), ("♦", true), ("♣", false)]
    static let ranks = ["A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]
    @State private var deck: [(String, String, Bool)] = []
    @State private var drawn: [(String, String, Bool)] = []

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: -40) {
                ForEach(Array(drawn.suffix(5).enumerated()), id: \.offset) { i, c in
                    VStack {
                        HStack { Text(c.0).font(.title2.bold()); Spacer() }
                        Spacer()
                        Text(c.1).font(.system(size: 50))
                        Spacer()
                    }
                    .padding(10)
                    .foregroundStyle(c.2 ? Color.red : Color.black)
                    .frame(width: 110, height: 160)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white).shadow(radius: 3))
                    .rotationEffect(.degrees(Double(i - 2) * 4))
                }
            }
            .frame(height: 180)
            HStack {
                Button("Draw") { draw() }.buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.space, modifiers: []).disabled(deck.isEmpty)
                Button("Shuffle a New Deck") { shuffle() }
            }
            Text("\(deck.count) cards left").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .onAppear { if deck.isEmpty && drawn.isEmpty { shuffle() } }
    }

    private func shuffle() {
        deck = Self.suits.flatMap { s in Self.ranks.map { ($0, s.0, s.1) } }.shuffled()
        drawn = []
    }

    private func draw() { if let c = deck.popLast() { drawn.append(c); ToolSound.play("Pop") } }
}

// MARK: - Bingo caller

struct BingoView: View {
    @State private var called: [Int] = []
    @AppStorage("toolbox.bingo.max") private var top = 75

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 20) {
                Text(called.last.map(String.init) ?? "–").font(.system(size: 80, weight: .heavy, design: .rounded)).monospacedDigit()
                    .frame(width: 160)
                VStack(alignment: .leading) {
                    Button("Call a Number") { call() }.buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.space, modifiers: [])
                        .disabled(called.count >= top)
                    Text("\(called.count) of \(top) called").foregroundStyle(.secondary)
                    HStack {
                        Button("New Game") { called = [] }
                        Picker("", selection: $top) { Text("75 balls").tag(75); Text("90 balls").tag(90) }.labelsHidden().frame(width: 110)
                            .onChange(of: top) { _, _ in called = [] }
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 15), spacing: 4) {
                ForEach(1...top, id: \.self) { n in
                    Text("\(n)").font(.callout.monospacedDigit().weight(called.contains(n) ? .bold : .regular))
                        .frame(width: 34, height: 28)
                        .background(RoundedRectangle(cornerRadius: 5).fill(called.contains(n) ? Theme.accent.opacity(n == called.last ? 0.8 : 0.35) : Color.primary.opacity(0.05)))
                }
            }
        }
    }

    private func call() {
        let left = (1...top).filter { !called.contains($0) }
        if let n = left.randomElement() { called.append(n); ToolSound.play("Tink") }
    }
}

// MARK: - Secret Santa

struct SecretSantaView: View {
    @AppStorage("toolbox.santa.names") private var raw = ""
    @State private var pairs: [(String, String)] = []
    @State private var revealed: Set<String> = []

    private var names: [String] { raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Panel("Who's in") {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $raw).frame(minHeight: 200).scrollContentBackground(.hidden)
                        .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    Text("One name per line · \(names.count) people").font(.caption).foregroundStyle(.secondary)
                    Button("Draw Names") { draw() }.buttonStyle(.borderedProminent).tint(Theme.accent).disabled(names.count < 3)
                }
            }
            .frame(width: 260)
            Panel("Results") {
                VStack(alignment: .leading, spacing: 8) {
                    if pairs.isEmpty { Text("Nobody draws themselves. Each person clicks their own name to see who they're buying for.").foregroundStyle(.secondary).font(.callout) }
                    ForEach(pairs, id: \.0) { p in
                        HStack {
                            Text(p.0).bold()
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            Text(revealed.contains(p.0) ? p.1 : "••••••").foregroundStyle(revealed.contains(p.0) ? Theme.good : .secondary)
                            Spacer()
                            Button(revealed.contains(p.0) ? "Hide" : "Show") {
                                if revealed.contains(p.0) { revealed.remove(p.0) } else { revealed = [p.0] }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private func draw() {
        let n = names
        // Shuffle into a circle: each gives to the next, so nobody gets themselves.
        let order = n.shuffled()
        pairs = order.indices.map { (order[$0], order[($0 + 1) % order.count]) }.sorted { $0.0 < $1.0 }
        revealed = []
    }
}

// MARK: - A to Z typing speed

struct AtoZView: View {
    @State private var typed = ""
    @State private var started: Date?
    @State private var time: Double?
    @AppStorage("toolbox.atoz.best") private var best = 0.0
    @FocusState private var focused: Bool

    var body: some View {
        let target = "abcdefghijklmnopqrstuvwxyz"
        VStack(spacing: 16) {
            Text("Type the alphabet as fast as you can").font(.title3.weight(.semibold))
            HStack(spacing: 2) {
                ForEach(Array(target.enumerated()), id: \.offset) { i, ch in
                    Text(String(ch).uppercased()).font(.title3.monospaced().bold())
                        .foregroundStyle(i < typed.count ? Theme.good : .secondary)
                }
            }
            TextField("Start with A", text: $typed).textFieldStyle(.roundedBorder).frame(width: 300).focused($focused)
                .onChange(of: typed) { _, new in
                    let lower = new.lowercased()
                    if !target.hasPrefix(lower) { typed = String(lower.dropLast()); ToolSound.play("Funk"); return }
                    if started == nil && !lower.isEmpty { started = Date() }
                    if lower == target, let s = started {
                        let t = Date().timeIntervalSince(s)
                        time = t
                        if best == 0 || t < best { best = t }
                        ToolSound.play("Glass")
                    }
                }
                .disabled(time != nil)
            if let time { Text(String(format: "%.2f seconds", time)).font(.largeTitle.weight(.bold)) }
            HStack {
                Button("Again") { typed = ""; started = nil; time = nil; focused = true }
                if best > 0 { Text(String(format: "Best %.2f s", best)).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { focused = true }
    }
}

// MARK: - Number memory

struct NumberMemoryView: View {
    enum Stage { case ready, showing, answering, wrong }
    @State private var stage: Stage = .ready
    @State private var length = 3
    @State private var number = ""
    @State private var reply = ""
    @AppStorage("toolbox.numberMemory.best") private var best = 0

    var body: some View {
        VStack(spacing: 16) {
            switch stage {
            case .ready:
                Text("Remember the number, then type it.").font(.title3)
                Button("Start") { length = 3; show() }.buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
            case .showing:
                Text(number).font(.system(size: 54, weight: .bold, design: .monospaced))
                Text("Remember it…").foregroundStyle(.secondary)
            case .answering:
                Text("What was it?").font(.title3)
                TextField("", text: $reply).textFieldStyle(.roundedBorder).frame(width: 260).font(.title2.monospaced()).onSubmit(check)
                Button("Check", action: check)
            case .wrong:
                Text("It was \(number)").font(.title2.monospaced())
                Text("You typed \(reply)").foregroundStyle(.secondary)
                Text("You remembered \(length - 1) digits").font(.title3.weight(.semibold))
                Button("Try Again") { stage = .ready }
            }
            Text("Level \(length) · best \(best) digits").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private func show() {
        number = (0..<length).map { _ in String(Int.random(in: 0...9)) }.joined()
        reply = ""
        stage = .showing
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 + Double(length) * 0.6) { stage = .answering }
    }

    private func check() {
        if reply.trimmingCharacters(in: .whitespaces) == number {
            if length > best { best = length }
            length += 1
            ToolSound.play("Tink")
            show()
        } else {
            stage = .wrong
        }
    }
}
