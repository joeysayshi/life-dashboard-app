import SwiftUI
import AppKit

// Toolbox: more games and learning. Rock paper scissors, noughts and crosses, the fortune ball,
// a maths quiz, a soundboard of the Mac's own sounds, and flashcards.

// MARK: - Rock paper scissors

struct RPSView: View {
    enum Move: String, CaseIterable { case rock = "Rock", paper = "Paper", scissors = "Scissors"
        var emoji: String { self == .rock ? "✊" : (self == .paper ? "✋" : "✌️") }
        func beats(_ o: Move) -> Bool { (self == .rock && o == .scissors) || (self == .paper && o == .rock) || (self == .scissors && o == .paper) }
    }
    @State private var mine: Move?
    @State private var theirs: Move?
    @State private var score = [0, 0, 0]

    var body: some View {
        Surface {
            VStack(spacing: 16) {
                HStack(spacing: 40) {
                    VStack { Text(mine?.emoji ?? "❔").font(.system(size: 70)); Text("You").foregroundStyle(.secondary) }
                    Text("vs").font(.title2).foregroundStyle(.secondary)
                    VStack { Text(theirs?.emoji ?? "❔").font(.system(size: 70)); Text("Mac").foregroundStyle(.secondary) }
                }
                if let m = mine, let t = theirs {
                    Text(m == t ? "A draw" : (m.beats(t) ? "You win!" : "The Mac wins")).font(.title2.weight(.bold))
                        .foregroundStyle(m == t ? .secondary : (m.beats(t) ? Theme.good : Theme.warn))
                }
                HStack(spacing: 10) {
                    ForEach(Move.allCases, id: \.self) { m in
                        Button { play(m) } label: { Text("\(m.emoji) \(m.rawValue)").frame(minWidth: 90) }
                            .keyboardShortcut(KeyEquivalent(Character(m.rawValue.prefix(1).lowercased())), modifiers: [])
                    }
                }
                Text("You \(score[0]) · Mac \(score[1]) · Draws \(score[2])").monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func play(_ m: Move) {
        let t = Move.allCases.randomElement()!
        mine = m; theirs = t
        score[m == t ? 2 : (m.beats(t) ? 0 : 1)] += 1
    }
}

// MARK: - Noughts and crosses

struct TicTacToeView: View {
    @State private var board = Array(repeating: "", count: 9)
    @State private var score = [0, 0, 0]
    @AppStorage("toolbox.ttt.hard") private var hard = false
    private static let lines = [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]]

    private func winner(_ b: [String]) -> String? {
        for l in Self.lines where !b[l[0]].isEmpty && b[l[0]] == b[l[1]] && b[l[1]] == b[l[2]] { return b[l[0]] }
        return b.contains("") ? nil : "draw"
    }

    var body: some View {
        let w = winner(board)
        VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(90), spacing: 6), count: 3), spacing: 6) {
                ForEach(0..<9, id: \.self) { i in
                    Button { move(i) } label: {
                        Text(board[i]).font(.system(size: 48, weight: .bold, design: .rounded))
                            .foregroundStyle(board[i] == "X" ? Theme.accent : Theme.ember)
                            .frame(width: 90, height: 90)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if let w {
                Text(w == "draw" ? "A draw" : (w == "X" ? "You win!" : "The Mac wins")).font(.title2.weight(.bold))
            }
            HStack {
                Button("New Game") { board = Array(repeating: "", count: 9) }
                Toggle("Hard mode", isOn: $hard)
            }
            Text("You \(score[0]) · Mac \(score[1]) · Draws \(score[2])").foregroundStyle(.secondary).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private func move(_ i: Int) {
        guard board[i].isEmpty, winner(board) == nil else { return }
        board[i] = "X"
        if let w = winner(board) { tally(w); return }
        let free = board.indices.filter { board[$0].isEmpty }
        var pick: Int? = nil
        // Win if it can, block if it must; in hard mode take the middle, then corners.
        for mark in ["O", "X"] where pick == nil {
            pick = free.first { f in var b = board; b[f] = mark; return winner(b) == mark }
        }
        if pick == nil && (hard || Bool.random()) {
            pick = free.contains(4) ? 4 : [0, 2, 6, 8].filter(free.contains).randomElement()
        }
        if let p = pick ?? free.randomElement() { board[p] = "O" }
        if let w = winner(board) { tally(w) }
    }

    private func tally(_ w: String) { score[w == "X" ? 0 : (w == "O" ? 1 : 2)] += 1 }
}

// MARK: - Fortune ball

struct FortuneView: View {
    static let answers = ["Yes, definitely.", "It is certain.", "Without a doubt.", "Most likely.", "Signs point to yes.", "Looks good.",
                          "Ask again later.", "Hard to say right now.", "Better not tell you now.", "Concentrate and ask again.",
                          "Don't count on it.", "My answer is no.", "Very doubtful.", "Unlikely.", "Go for it!", "Sleep on it."]
    @State private var question = ""
    @State private var answer = "Ask me anything"
    @State private var shake = false

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Color.black).frame(width: 220, height: 220).shadow(radius: 8)
                Circle().fill(Color(light: 0x1E2A78, dark: 0x1E2A78)).frame(width: 120, height: 120)
                Text(answer).font(.callout.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center).frame(width: 100)
            }
            .rotationEffect(.degrees(shake ? 8 : 0))
            .animation(.interpolatingSpring(stiffness: 600, damping: 5), value: shake)
            TextField("Type a yes-or-no question", text: $question).textFieldStyle(.roundedBorder).frame(maxWidth: 360)
                .onSubmit(ask)
            Button("Ask", action: ask).buttonStyle(.borderedProminent).tint(Theme.accent)
            Text("Just for fun: the answers are random.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func ask() {
        shake.toggle()
        answer = "…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { answer = Self.answers.randomElement()!; shake.toggle() }
    }
}

// MARK: - Maths quiz

struct MathQuizView: View {
    @AppStorage("toolbox.quiz.level") private var level = 1
    @AppStorage("toolbox.quiz.best") private var best = 0
    @State private var a = 3
    @State private var b = 4
    @State private var op = "+"
    @State private var reply = ""
    @State private var score = 0
    @State private var endsAt: Date?
    @State private var feedback = ""
    @FocusState private var focused: Bool

    private var answer: Int { op == "+" ? a + b : op == "−" ? a - b : op == "×" ? a * b : a / max(b, 1) }

    var body: some View {
        VStack(spacing: 16) {
            Picker("", selection: $level) { Text("Easy").tag(0); Text("Medium").tag(1); Text("Hard").tag(2) }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 300)
            if let endsAt {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let left = endsAt.timeIntervalSince(ctx.date)
                    VStack(spacing: 12) {
                        Text("\(Int(max(0, left).rounded(.up))) s · score \(score)").font(.headline).monospacedDigit()
                        Text("\(a) \(op) \(b) = ?").font(.system(size: 54, weight: .bold, design: .rounded))
                        TextField("Answer", text: $reply).textFieldStyle(.roundedBorder).frame(width: 140).multilineTextAlignment(.center)
                            .font(.title2).focused($focused).onSubmit(check)
                        Text(feedback).foregroundStyle(feedback == "Right!" ? Theme.good : Theme.warn)
                    }
                    .onChange(of: left <= 0) { _, over in if over { finish() } }
                }
            } else {
                VStack(spacing: 10) {
                    if score > 0 { Text("You scored \(score)").font(.title.weight(.bold)) }
                    Text("Best \(best)").foregroundStyle(.secondary)
                    Button("Start 60-second Round") { start() }.buttonStyle(.borderedProminent).tint(Theme.accent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func next() {
        let ops = level == 0 ? ["+", "−"] : ["+", "−", "×", "÷"]
        op = ops.randomElement()!
        let top = [10, 20, 50][level]
        switch op {
        case "×": a = Int.random(in: 2...[5, 12, 20][level]); b = Int.random(in: 2...[5, 12, 15][level])
        case "÷": b = Int.random(in: 2...[5, 12, 15][level]); a = b * Int.random(in: 1...[5, 12, 15][level])
        case "−": a = Int.random(in: 1...top); b = Int.random(in: 0...a)
        default: a = Int.random(in: 1...top); b = Int.random(in: 1...top)
        }
        reply = ""
    }

    private func start() { score = 0; feedback = ""; endsAt = Date().addingTimeInterval(60); next(); focused = true }

    private func check() {
        if Int(reply.trimmingCharacters(in: .whitespaces)) == answer { score += 1; feedback = "Right!"; ToolSound.play("Tink") }
        else { feedback = "It was \(answer)" }
        next()
    }

    private func finish() {
        endsAt = nil
        if score > best { best = score }
        ToolSound.play("Glass")
    }
}

// MARK: - Soundboard

struct SoundboardView: View {
    private var sounds: [String] {
        let dirs = ["/System/Library/Sounds", NSHomeDirectory() + "/Library/Sounds"]
        return dirs.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
            .filter { $0.hasSuffix(".aiff") || $0.hasSuffix(".wav") || $0.hasSuffix(".caf") }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(sounds, id: \.self) { s in
                    Button { ToolSound.play(s) } label: {
                        Label(s, systemImage: "speaker.wave.2.fill").frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                }
            }
            Text("The Mac's own alert sounds, plus any you've added to your Sounds folder.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Flashcards

@MainActor
final class Flashcards: ObservableObject {
    static let shared = Flashcards()
    struct Card: Codable, Identifiable, Hashable { var id = UUID(); var front: String; var back: String; var known = false }
    struct Deck: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var cards: [Card] }
    @Published var decks: [Deck] = ToolSaved.load("toolbox.flashcards", as: [Deck].self)
        ?? [Deck(name: "Capitals", cards: [Card(front: "France", back: "Paris"), Card(front: "Japan", back: "Tokyo"), Card(front: "Canada", back: "Ottawa"), Card(front: "Australia", back: "Canberra")])] {
        didSet { ToolSaved.save(decks, "toolbox.flashcards") }
    }
}

struct FlashcardsView: View {
    @ObservedObject private var f = Flashcards.shared
    @State private var deckID: UUID?
    @State private var index = 0
    @State private var flipped = false
    @State private var front = ""
    @State private var back = ""
    @State private var onlyUnknown = true
    @State private var order: [UUID] = []

    var body: some View {
        let id = deckID ?? f.decks.first?.id
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("Deck", selection: Binding(get: { id }, set: { deckID = $0; reshuffle() })) {
                    ForEach(f.decks) { Text("\($0.name) (\($0.cards.count))").tag(Optional($0.id)) }
                }
                .frame(maxWidth: 260)
                Button("New Deck") { let d = Flashcards.Deck(name: "New deck", cards: []); f.decks.append(d); deckID = d.id }
                Toggle("Only ones I don't know yet", isOn: $onlyUnknown).onChange(of: onlyUnknown) { _, _ in reshuffle() }
            }
            if let di = f.decks.firstIndex(where: { $0.id == id }) {
                let cards = order.compactMap { cid in f.decks[di].cards.first { $0.id == cid } }
                if cards.isEmpty {
                    Surface { EmptyHint(symbol: "rectangle.on.rectangle", title: f.decks[di].cards.isEmpty ? "No cards yet" : "You know them all!", message: f.decks[di].cards.isEmpty ? "Add some below." : "Untick \u{201C}Only ones I don't know\u{201D} to go again.") }
                } else {
                    let card = cards[min(index, cards.count - 1)]
                    Button { withAnimation(.easeInOut(duration: 0.3)) { flipped.toggle() } } label: {
                        Text(flipped ? card.back : card.front)
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 200)
                            .background(RoundedRectangle(cornerRadius: 18).fill(flipped ? Theme.accent.opacity(0.15) : Color.primary.opacity(0.05)))
                            .rotation3DEffect(.degrees(flipped ? 360 : 0), axis: (x: 0, y: 1, z: 0))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.space, modifiers: [])
                    HStack {
                        Text("\(min(index, cards.count - 1) + 1) of \(cards.count)").foregroundStyle(.secondary)
                        Spacer()
                        Button("Still Learning") { advance(cards.count) }
                        Button("Got It") {
                            if let ci = f.decks[di].cards.firstIndex(where: { $0.id == card.id }) { f.decks[di].cards[ci].known = true }
                            advance(cards.count)
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.good)
                        Button("Shuffle") { reshuffle() }
                    }
                }
                Panel("Add a card to \(f.decks[di].name)") {
                    HStack {
                        TextField("Front", text: $front).textFieldStyle(.roundedBorder)
                        TextField("Back", text: $back).textFieldStyle(.roundedBorder).onSubmit(add)
                        Button("Add", action: add).disabled(front.isEmpty || back.isEmpty)
                    }
                    HStack {
                        TextField("Deck name", text: $f.decks[di].name).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                        Button("Forget What I Know") { for j in f.decks[di].cards.indices { f.decks[di].cards[j].known = false }; reshuffle() }
                        Spacer()
                        Button("Delete Deck", role: .destructive) { f.decks.remove(at: di); deckID = nil }
                    }
                }
            }
        }
        .onAppear { reshuffle() }
    }

    private func add() {
        guard let di = f.decks.firstIndex(where: { $0.id == (deckID ?? f.decks.first?.id) }), !front.isEmpty, !back.isEmpty else { return }
        f.decks[di].cards.append(.init(front: front, back: back))
        front = ""; back = ""
        reshuffle()
    }

    private func advance(_ count: Int) {
        flipped = false
        if index + 1 >= count { reshuffle() } else { index += 1 }
    }

    private func reshuffle() {
        flipped = false; index = 0
        guard let d = f.decks.first(where: { $0.id == (deckID ?? f.decks.first?.id) }) else { order = []; return }
        order = d.cards.filter { !onlyUnknown || !$0.known }.map(\.id).shuffled()
    }
}
