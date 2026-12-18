import SwiftUI

// Toolbox: word and number games, a guided stretch, and a kind word for the day.

private let gameWords = ["garden", "planet", "rocket", "pencil", "window", "dragon", "castle", "jungle", "orange", "silver", "puzzle",
                         "pirate", "spider", "summer", "winter", "candle", "forest", "island", "button", "monkey", "violin", "cookie",
                         "rabbit", "basket", "ladder", "kitten", "mirror", "parrot", "turtle", "wizard", "bridge", "camera", "helmet",
                         "laptop", "anchor", "breeze", "copper", "falcon", "galaxy", "hammer", "lemons", "marble", "nugget", "pepper"]

// MARK: - Guess the word (letters)

struct GuessWordView: View {
    @State private var word = gameWords.randomElement()!
    @State private var guessed: Set<Character> = []
    @State private var wins = 0
    private let lives = 7

    var body: some View {
        let misses = guessed.filter { !word.contains($0) }.count
        let won = word.allSatisfy { guessed.contains($0) }
        let lost = misses >= lives
        VStack(spacing: 18) {
            HStack(spacing: 4) {
                ForEach(0..<lives, id: \.self) { i in
                    Image(systemName: i < lives - misses ? "heart.fill" : "heart").foregroundStyle(Theme.warn)
                }
            }
            Text(word.map { guessed.contains($0) || lost ? String($0).uppercased() : "_" }.joined(separator: " "))
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .foregroundStyle(lost ? Theme.warn : (won ? Theme.good : .primary))
            if won { Text("You got it!").font(.title2.weight(.semibold)).foregroundStyle(Theme.good) }
            if lost { Text("Out of hearts. It was \(word.uppercased()).").font(.title3) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 9), spacing: 6) {
                ForEach(Array("abcdefghijklmnopqrstuvwxyz"), id: \.self) { ch in
                    Button(String(ch).uppercased()) {
                        guessed.insert(ch)
                        if word.allSatisfy({ guessed.contains($0) }) { wins += 1; ToolSound.play("Glass") }
                    }
                    .frame(width: 36)
                    .disabled(guessed.contains(ch) || won || lost)
                    .keyboardShortcut(KeyEquivalent(ch), modifiers: [])
                }
            }
            HStack {
                Button("New Word") { word = gameWords.randomElement()!; guessed = [] }
                Text("Words solved: \(wins)").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Higher or lower

struct HigherLowerView: View {
    @State private var secret = Int.random(in: 1...100)
    @State private var guess = ""
    @State private var tries: [Int] = []
    @State private var hint = "I'm thinking of a number from 1 to 100."
    @AppStorage("toolbox.higherLower.best") private var best = 0

    var body: some View {
        VStack(spacing: 16) {
            Text(hint).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            HStack {
                TextField("Your guess", text: $guess).textFieldStyle(.roundedBorder).frame(width: 120).onSubmit(check)
                Button("Guess", action: check).buttonStyle(.borderedProminent).tint(Theme.accent)
            }
            if !tries.isEmpty {
                Text("Tries: " + tries.map(String.init).joined(separator: ", ")).foregroundStyle(.secondary)
            }
            HStack {
                Button("New Number") { secret = Int.random(in: 1...100); tries = []; hint = "New number from 1 to 100."; guess = "" }
                if best > 0 { Text("Best: \(best) tries").foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func check() {
        guard let g = Int(guess) else { return }
        tries.append(g); guess = ""
        if g == secret {
            hint = "Yes! \(secret) in \(tries.count) \(tries.count == 1 ? "try" : "tries")."
            if best == 0 || tries.count < best { best = tries.count }
            ToolSound.play("Glass")
        } else {
            hint = g < secret ? "Higher than \(g)…" : "Lower than \(g)…"
        }
    }
}

// MARK: - Word scramble

struct WordScrambleView: View {
    @State private var word = gameWords.randomElement()!
    @State private var mixed = ""
    @State private var answer = ""
    @State private var score = 0
    @State private var message = ""

    var body: some View {
        VStack(spacing: 16) {
            Text(mixed.uppercased()).font(.system(size: 44, weight: .bold, design: .rounded)).tracking(6)
            TextField("Unscramble it", text: $answer).textFieldStyle(.roundedBorder).frame(width: 220).onSubmit(check)
            Text(message).foregroundStyle(message.hasPrefix("Yes") ? Theme.good : .secondary)
            HStack {
                Button("Check", action: check).buttonStyle(.borderedProminent).tint(Theme.accent)
                Button("Skip") { message = "It was \(word)."; next() }
                Button("Hint") { message = "Starts with \(word.prefix(2).uppercased())" }
            }
            Text("Score \(score)").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .onAppear { next() }
    }

    private func next() {
        word = gameWords.randomElement()!
        var m = String(word.shuffled())
        while m == word { m = String(word.shuffled()) }
        mixed = m; answer = ""
    }

    private func check() {
        if answer.lowercased().trimmingCharacters(in: .whitespaces) == word { score += 1; message = "Yes! \(word)"; ToolSound.play("Tink"); next() }
        else { message = "Not quite, try again." }
    }
}

// MARK: - Guided stretch

struct StretchRoutineView: View {
    static let routines: [(String, [(String, String, Int)])] = [
        ("Desk break (5 min)", [
            ("Neck rolls", "Slowly roll your head in a circle, then the other way.", 40),
            ("Shoulder shrugs", "Lift your shoulders to your ears, hold, then drop them.", 30),
            ("Chest opener", "Clasp your hands behind you and gently lift.", 30),
            ("Seated twist", "Turn to the right, hold the chair; then the left.", 40),
            ("Wrist stretch", "Arm out, gently pull the fingers back; swap.", 30),
            ("Stand and reach", "Stand up, reach high, then fold forward.", 40),
            ("Calf raises", "Up onto your toes and down, slowly.", 30),
            ("Look far away", "Rest your eyes on something far off.", 20),
        ]),
        ("Morning wake-up (4 min)", [
            ("Big stretch", "Reach both arms up and stretch tall.", 30),
            ("Side bends", "Lean right, then left, arms overhead.", 30),
            ("Hip circles", "Hands on hips, circle slowly both ways.", 30),
            ("Forward fold", "Bend at the hips and let your arms hang.", 40),
            ("Lunges", "Step forward into a lunge, swap legs.", 60),
            ("Deep breaths", "Three slow breaths in and out.", 30),
        ]),
        ("Eyes (2 min)", [
            ("Palming", "Cup warm palms over closed eyes.", 30),
            ("Look around", "Up, down, left, right, slowly.", 30),
            ("Near and far", "Focus on your thumb, then something far away.", 30),
            ("Blink", "Blink gently many times.", 20),
        ]),
    ]
    @State private var routine = 0
    @State private var step = 0
    @State private var stepEnds: Date?

    var body: some View {
        let steps = Self.routines[routine].1
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $routine) { ForEach(Self.routines.indices, id: \.self) { Text(Self.routines[$0].0).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().disabled(stepEnds != nil)
            Surface {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let s = steps[min(step, steps.count - 1)]
                    let left = stepEnds.map { $0.timeIntervalSince(ctx.date) } ?? Double(s.2)
                    VStack(spacing: 10) {
                        Text("\(min(step, steps.count - 1) + 1) of \(steps.count)").foregroundStyle(.secondary)
                        Text(s.0).font(.largeTitle.weight(.bold))
                        Text(s.1).font(.title3).multilineTextAlignment(.center).foregroundStyle(.secondary)
                        ZStack {
                            ProgressRing(progress: stepEnds == nil ? 0 : 1 - left / Double(s.2), color: Theme.good, lineWidth: 8).frame(width: 110, height: 110)
                            Text("\(Int(max(0, left).rounded(.up)))").font(.title.weight(.semibold)).monospacedDigit()
                        }
                        .onChange(of: left <= 0) { _, done in if done && stepEnds != nil { advance(steps.count) } }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack {
                Button(stepEnds == nil ? "Start" : "Stop") {
                    if stepEnds == nil { step = 0; stepEnds = Date().addingTimeInterval(Double(steps[0].2)) } else { stepEnds = nil }
                }
                .buttonStyle(.borderedProminent).tint(Theme.good).keyboardShortcut(.space, modifiers: [])
                Button("Skip") { advance(steps.count) }.disabled(stepEnds == nil)
            }
        }
    }

    private func advance(_ count: Int) {
        let steps = Self.routines[routine].1
        if step + 1 >= count { stepEnds = nil; step = 0; ToolSound.play("Glass"); return }
        step += 1
        ToolSound.play("Pop")
        stepEnds = Date().addingTimeInterval(Double(steps[step].2))
    }
}

// MARK: - A kind word

struct KindWordView: View {
    static let words = [
        "Small steps still move you forward.", "You've handled hard days before. You can handle this one.", "Rest is part of the work.",
        "Progress, not perfection.", "Be as kind to yourself as you'd be to a friend.", "One thing at a time is plenty.",
        "You don't have to feel ready to begin.", "Today counts, even if it's quiet.", "Drink some water. Stretch. Breathe.",
        "Done is better than perfect.", "Curiosity beats worry.", "You're allowed to start again at any moment.",
        "Make it easy to do the right thing.", "A good day can start at any time.", "Your future self will thank you for this.",
        "Ask for help; it's a strength.", "Notice one good thing right now.", "Keep promises to yourself, even small ones.",
        "Slow is smooth, and smooth is fast.", "Be proud of how far you've come.", "Focus on what you can control.",
        "Energy goes where attention flows.", "It's okay to say no.", "Every expert was once a beginner.",
        "The best time to start was earlier; the next best is now.", "Laugh at least once today.", "Tidy space, clearer mind.",
        "You're doing better than you think.", "Celebrate the little wins.", "Tomorrow is a fresh page.",
    ]

    var body: some View {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0
        return KindWordCard(start: day)
    }
}

private struct KindWordCard: View {
    let start: Int
    @State private var offset = 0

    var body: some View {
        let w = KindWordView.words[(start + offset) % KindWordView.words.count]
        VStack(spacing: 18) {
            Image(systemName: "quote.opening").font(.largeTitle).foregroundStyle(Theme.accent)
            Text(w).font(.system(size: 30, weight: .semibold, design: .serif)).multilineTextAlignment(.center).frame(maxWidth: 520)
            HStack {
                Button("Another") { offset += 1 }
                Button("Copy") { Paste.copy(w) }
            }
            Text(offset == 0 ? "Today's word" : " ").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }
}
