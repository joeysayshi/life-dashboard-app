import SwiftUI

// Toolbox: random and games. Dice, coin, decision wheel, team picker, random number,
// tally counters, scoreboard, reaction test, typing speed and memory match.

// MARK: - Dice

struct DiceView: View {
    @AppStorage("toolbox.dice.count") private var count = 2
    @AppStorage("toolbox.dice.sides") private var sides = 6
    @State private var values: [Int] = [6, 6]
    @State private var rolling = false
    @State private var history: [String] = []
    @State private var held: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 16) {
                    HStack(spacing: 14) {
                        ForEach(0..<values.count, id: \.self) { i in
                            DieFace(value: values[i], sides: sides, held: held.contains(i))
                                .rotationEffect(.degrees(rolling && !held.contains(i) ? Double.random(in: -25...25) : 0))
                                .onTapGesture { if held.contains(i) { held.remove(i) } else { held.insert(i) } }
                        }
                    }
                    Text("Total \(values.reduce(0, +))").font(.title2.weight(.semibold)).monospacedDigit()
                    Button {
                        roll()
                    } label: { Label("Roll", systemImage: "dice.fill").frame(minWidth: 90) }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .keyboardShortcut(.space, modifiers: [])
                    Text("Click a die to keep it for the next roll.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            Panel("Dice") {
                HStack {
                    Stepper("\(count) \(count == 1 ? "die" : "dice")", value: $count, in: 1...6)
                    Picker("Sides", selection: $sides) {
                        ForEach([4, 6, 8, 10, 12, 20, 100], id: \.self) { Text("d\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            if !history.isEmpty {
                Panel("Earlier rolls") {
                    Text(history.joined(separator: "   ")).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { resize() }
        .onChange(of: count) { _, _ in resize() }
        .onChange(of: sides) { _, _ in held = []; resize() }
    }

    private func resize() {
        if values.count != count { values = (0..<count).map { i in i < values.count ? min(values[i], sides) : sides }; held = held.filter { $0 < count } }
    }

    private func roll() {
        rolling = true
        var steps = 0
        Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { timer in
            Task { @MainActor in
                steps += 1
                values = values.enumerated().map { held.contains($0.offset) ? $0.element : Int.random(in: 1...sides) }
                if steps >= 8 {
                    timer.invalidate()
                    rolling = false
                    history.insert(values.map(String.init).joined(separator: "+") + (values.count > 1 ? "=\(values.reduce(0, +))" : ""), at: 0)
                    if history.count > 12 { history.removeLast() }
                }
            }
        }
        ToolSound.play("Pop")
    }
}

private struct DieFace: View {
    var value: Int
    var sides: Int
    var held: Bool

    private static let pips: [Int: [(CGFloat, CGFloat)]] = [
        1: [(0.5, 0.5)], 2: [(0.25, 0.25), (0.75, 0.75)], 3: [(0.25, 0.25), (0.5, 0.5), (0.75, 0.75)],
        4: [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)],
        5: [(0.25, 0.25), (0.75, 0.25), (0.5, 0.5), (0.25, 0.75), (0.75, 0.75)],
        6: [(0.25, 0.22), (0.75, 0.22), (0.25, 0.5), (0.75, 0.5), (0.25, 0.78), (0.75, 0.78)],
    ]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(held ? Theme.ember : Theme.hairline, lineWidth: held ? 3 : 1)
            if sides == 6, let spots = Self.pips[value] {
                GeometryReader { geo in
                    ForEach(0..<spots.count, id: \.self) { i in
                        Circle().fill(Color.primary)
                            .frame(width: geo.size.width * 0.17, height: geo.size.width * 0.17)
                            .position(x: geo.size.width * spots[i].0, y: geo.size.height * spots[i].1)
                    }
                }
            } else {
                Text("\(value)").font(.system(size: 30, weight: .bold, design: .rounded))
            }
        }
        .frame(width: 70, height: 70)
    }
}

// MARK: - Coin

struct CoinView: View {
    @State private var heads = true
    @State private var spin = 0.0
    @State private var counts = [0, 0]
    @State private var streak = 0

    var body: some View {
        Surface {
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color(light: 0xF2C14E, dark: 0xD9A931), Color(light: 0xC9952B, dark: 0xA67C1F)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().stroke(Color.black.opacity(0.15), lineWidth: 4).padding(8)
                    Text(heads ? "H" : "T").font(.system(size: 60, weight: .heavy, design: .serif)).foregroundStyle(.black.opacity(0.6))
                }
                .frame(width: 150, height: 150)
                .rotation3DEffect(.degrees(spin), axis: (x: 1, y: 0, z: 0))
                Text(heads ? "Heads" : "Tails").font(.title.weight(.semibold))
                Button {
                    flip()
                } label: { Label("Flip", systemImage: "arrow.triangle.2.circlepath").frame(minWidth: 90) }
                .buttonStyle(.borderedProminent).tint(Theme.accent)
                .keyboardShortcut(.space, modifiers: [])
                Text("Heads \(counts[0]) · Tails \(counts[1])\(streak > 1 ? " · \(streak) in a row" : "")")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                if counts[0] + counts[1] > 0 {
                    Button("Reset count") { counts = [0, 0]; streak = 0 }.buttonStyle(.link).font(.caption)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func flip() {
        let result = Bool.random()
        withAnimation(.easeOut(duration: 0.7)) { spin += 1800 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            streak = result == heads ? streak + 1 : 1
            heads = result
            counts[result ? 0 : 1] += 1
        }
        ToolSound.play("Tink")
    }
}

// MARK: - Decision wheel

struct WheelView: View {
    @AppStorage("toolbox.wheel.options") private var raw = "Pizza\nSushi\nTacos\nBurgers\nThai\nPasta"
    @AppStorage("toolbox.wheel.removeWinner") private var removeWinner = false
    @State private var angle = 0.0
    @State private var winner: String?
    @State private var spinning = false

    private var options: [String] {
        raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static let colours: [Color] = [Theme.seriesA, Theme.seriesB, Theme.good, Theme.ember, .purple, .pink, .teal, .indigo, .mint, .orange]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Surface {
                VStack(spacing: 14) {
                    ZStack(alignment: .top) {
                        Canvas { ctx, size in
                            let opts = options
                            guard !opts.isEmpty else { return }
                            let r = min(size.width, size.height) / 2
                            let c = CGPoint(x: size.width / 2, y: size.height / 2)
                            let slice = 360.0 / Double(opts.count)
                            for (i, name) in opts.enumerated() {
                                var p = Path()
                                p.move(to: c)
                                p.addArc(center: c, radius: r, startAngle: .degrees(Double(i) * slice - 90), endAngle: .degrees(Double(i + 1) * slice - 90), clockwise: false)
                                ctx.fill(p, with: .color(Self.colours[i % Self.colours.count]))
                                let mid = (Double(i) + 0.5) * slice - 90
                                let tp = CGPoint(x: c.x + cos(mid * .pi / 180) * r * 0.62, y: c.y + sin(mid * .pi / 180) * r * 0.62)
                                ctx.draw(Text(name).font(.callout.weight(.semibold)).foregroundColor(.white), at: tp)
                            }
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 14, y: c.y - 14, width: 28, height: 28)), with: .color(.white))
                        }
                        .rotationEffect(.degrees(angle))
                        Image(systemName: "arrowtriangle.down.fill").font(.title).foregroundStyle(.primary).offset(y: -12)
                    }
                    .frame(width: 280, height: 280)
                    if let winner {
                        Text(winner).font(.title.weight(.bold)).foregroundStyle(Theme.accent)
                    }
                    Button {
                        spin()
                    } label: { Label("Spin", systemImage: "arrow.clockwise").frame(minWidth: 90) }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(options.count < 2 || spinning)
                }
                .frame(maxWidth: .infinity)
            }
            Panel("Choices") {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $raw).font(.body).frame(minHeight: 200).scrollContentBackground(.hidden)
                        .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    Text("One per line · \(options.count) choices").font(.caption).foregroundStyle(.secondary)
                    Toggle("Take the winner off after each spin", isOn: $removeWinner).font(.callout)
                    HStack {
                        Button("Yes / No") { raw = "Yes\nNo" }
                        Button("Shuffle") { raw = options.shuffled().joined(separator: "\n") }
                    }
                    .controlSize(.small)
                }
            }
            .frame(width: 260)
        }
    }

    private func spin() {
        let opts = options
        guard opts.count >= 2 else { return }
        spinning = true
        winner = nil
        let extra = Double.random(in: 0..<360)
        withAnimation(.timingCurve(0.15, 0.9, 0.3, 1, duration: 3.2)) { angle += 360 * 5 + extra }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.25) {
            let slice = 360.0 / Double(opts.count)
            let pointer = (360 - angle.truncatingRemainder(dividingBy: 360)).truncatingRemainder(dividingBy: 360)
            let index = Int(pointer / slice) % opts.count
            winner = opts[index]
            spinning = false
            ToolSound.play("Glass")
            if removeWinner {
                var rest = opts; rest.remove(at: index)
                raw = rest.joined(separator: "\n")
            }
        }
    }
}

// MARK: - Teams

struct TeamsView: View {
    @AppStorage("toolbox.teams.names") private var raw = ""
    @AppStorage("toolbox.teams.count") private var teamCount = 2
    @State private var teams: [[String]] = []

    private var names: [String] { raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Panel("Names") {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $raw).frame(minHeight: 220).scrollContentBackground(.hidden)
                        .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    Text("One per line · \(names.count) people").font(.caption).foregroundStyle(.secondary)
                    Stepper("\(teamCount) teams", value: $teamCount, in: 2...10)
                    Button("Make Teams") { make() }.buttonStyle(.borderedProminent).tint(Theme.accent).disabled(names.count < 2)
                    Button("Pick One Person") {
                        if let one = names.randomElement() { teams = [[one]] }
                    }
                    .disabled(names.isEmpty)
                }
            }
            .frame(width: 260)
            VStack(alignment: .leading, spacing: 12) {
                if teams.isEmpty {
                    Surface { EmptyHint(symbol: "person.3", title: "No teams yet", message: "Type the names, then Make Teams.") }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                        ForEach(Array(teams.enumerated()), id: \.offset) { i, team in
                            Panel(teams.count == 1 ? "Picked" : "Team \(i + 1)") {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(team, id: \.self) { Text($0) }
                                }
                            }
                        }
                    }
                    Button("Copy Teams") {
                        Paste.copy(teams.enumerated().map { "Team \($0.offset + 1): " + $0.element.joined(separator: ", ") }.joined(separator: "\n"))
                    }
                }
            }
        }
    }

    private func make() {
        var out = Array(repeating: [String](), count: teamCount)
        for (i, n) in names.shuffled().enumerated() { out[i % teamCount].append(n) }
        teams = out
    }
}

// MARK: - Random number

struct RandomNumberView: View {
    @AppStorage("toolbox.number.low") private var low = 1
    @AppStorage("toolbox.number.high") private var high = 100
    @AppStorage("toolbox.number.howMany") private var howMany = 1
    @AppStorage("toolbox.number.unique") private var unique = true
    @State private var result: [Int] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 14) {
                    ToolBigReadout(value: result.isEmpty ? "?" : result.map(String.init).joined(separator: "  "),
                                   caption: "between \(min(low, high)) and \(max(low, high))", size: result.count > 3 ? 36 : 64)
                    HStack {
                        Button {
                            generate()
                        } label: { Label("Pick", systemImage: "shuffle").frame(minWidth: 90) }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .keyboardShortcut(.space, modifiers: [])
                        if !result.isEmpty { Button("Copy") { Paste.copy(result.map(String.init).joined(separator: ", ")) } }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Panel("Range") {
                HStack {
                    TextField("From", value: $low, format: .number).textFieldStyle(.roundedBorder).frame(width: 90)
                    Text("to")
                    TextField("To", value: $high, format: .number).textFieldStyle(.roundedBorder).frame(width: 90)
                    Stepper("\(howMany) at once", value: $howMany, in: 1...20)
                    Toggle("No repeats", isOn: $unique)
                }
                HStack(spacing: 6) {
                    ForEach([(1, 10), (1, 100), (1, 1000), (0, 9)], id: \.0.description) { r in
                        Button("\(r.0)–\(r.1)") { low = r.0; high = r.1 }.controlSize(.small)
                    }
                }
            }
        }
    }

    private func generate() {
        let a = min(low, high), b = max(low, high)
        if unique {
            let span = b - a + 1
            result = span <= 10_000 ? Array(Array(a...b).shuffled().prefix(min(howMany, span))) : (0..<howMany).map { _ in Int.random(in: a...b) }
        } else {
            result = (0..<howMany).map { _ in Int.random(in: a...b) }
        }
        ToolSound.play("Tink")
    }
}

// MARK: - Tally counters

@MainActor
final class Tallies: ObservableObject {
    static let shared = Tallies()
    struct Counter: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        var count = 0
        var step = 1
        var goal = 0
    }
    @Published var counters: [Counter] = ToolSaved.load("toolbox.tallies", as: [Counter].self) ?? [Counter(name: "Count")] {
        didSet { ToolSaved.save(counters, "toolbox.tallies") }
    }
}

struct TallyView: View {
    @ObservedObject private var t = Tallies.shared
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach($t.counters) { $c in
                    Surface(padding: 14) {
                        VStack(spacing: 8) {
                            HStack {
                                TextField("Name", text: $c.name).textFieldStyle(.plain).font(.headline)
                                Menu {
                                    Picker("Step", selection: $c.step) { ForEach([1, 2, 5, 10], id: \.self) { Text("Count by \($0)").tag($0) } }
                                    Picker("Goal", selection: $c.goal) { ForEach([0, 10, 20, 50, 100, 500, 1000], id: \.self) { Text($0 == 0 ? "No goal" : "Goal \($0)").tag($0) } }
                                    Button("Reset to 0") { c.count = 0 }
                                    Button("Delete", role: .destructive) { t.counters.removeAll { $0.id == c.id } }
                                } label: { Image(systemName: "ellipsis.circle") }
                                .menuStyle(.borderlessButton).fixedSize()
                            }
                            Text("\(c.count)").font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(c.goal > 0 && c.count >= c.goal ? Theme.good : .primary)
                            if c.goal > 0 { ProgressBar(progress: Double(c.count) / Double(c.goal), color: Theme.good) }
                            HStack {
                                Button { c.count -= c.step } label: { Image(systemName: "minus").frame(width: 40, height: 28) }
                                Button { c.count += c.step; ToolSound.play("Tink") } label: { Image(systemName: "plus").frame(width: 70, height: 28) }
                                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                            }
                        }
                    }
                }
            }
            HStack {
                TextField("New counter", text: $newName).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    .onSubmit(add)
                Button("Add Counter", action: add)
            }
        }
    }

    private func add() {
        t.counters.append(.init(name: newName.isEmpty ? "Counter \(t.counters.count + 1)" : newName))
        newName = ""
    }
}

// MARK: - Scoreboard

@MainActor
final class Scoreboard: ObservableObject {
    static let shared = Scoreboard()
    struct Player: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        var score = 0
    }
    @Published var players: [Player] = ToolSaved.load("toolbox.scoreboard", as: [Player].self) ?? [Player(name: "Player 1"), Player(name: "Player 2")] {
        didSet { ToolSaved.save(players, "toolbox.scoreboard") }
    }
    @Published var target = UserDefaults.standard.integer(forKey: "toolbox.scoreboard.target") {
        didSet { UserDefaults.standard.set(target, forKey: "toolbox.scoreboard.target") }
    }
}

struct ScoreboardView: View {
    @ObservedObject private var s = Scoreboard.shared
    private let colours: [Color] = [Theme.seriesA, Theme.seriesB, Theme.good, .purple, .pink, .teal]

    var body: some View {
        let top = s.players.map(\.score).max() ?? 0
        let winner = s.target > 0 ? s.players.first { $0.score >= s.target } : nil
        VStack(alignment: .leading, spacing: 16) {
            if let winner {
                Surface { Label("\(winner.name) wins!", systemImage: "trophy.fill").font(.title2.weight(.bold)).foregroundStyle(Theme.ember) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                ForEach(Array($s.players.enumerated()), id: \.element.id) { i, $p in
                    Surface(padding: 14) {
                        VStack(spacing: 8) {
                            HStack {
                                Circle().fill(colours[i % colours.count]).frame(width: 10, height: 10)
                                TextField("Name", text: $p.name).textFieldStyle(.plain).font(.headline)
                                if p.score == top && top > 0 { Image(systemName: "crown.fill").foregroundStyle(Theme.ember) }
                            }
                            Text("\(p.score)").font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                            HStack(spacing: 4) {
                                Button("−1") { p.score -= 1 }
                                Button("+1") { p.score += 1 }.buttonStyle(.borderedProminent).tint(colours[i % colours.count])
                                Button("+5") { p.score += 5 }
                                Button("+10") { p.score += 10 }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            HStack {
                Button("Add Player") { if s.players.count < 6 { s.players.append(.init(name: "Player \(s.players.count + 1)")) } }
                    .disabled(s.players.count >= 6)
                Button("Remove Last") { if s.players.count > 1 { s.players.removeLast() } }
                Button("New Game") { for i in s.players.indices { s.players[i].score = 0 } }
                Spacer()
                Picker("Play to", selection: $s.target) {
                    Text("No target").tag(0)
                    ForEach([10, 11, 21, 50, 100, 500], id: \.self) { Text("\($0)").tag($0) }
                }
                .frame(width: 170)
            }
        }
    }
}

// MARK: - Reaction test

struct ReactionView: View {
    enum Stage { case idle, waiting, go, result, early }
    @State private var stage: Stage = .idle
    @State private var goAt = Date()
    @State private var last: Int = 0
    @State private var tries: [Int] = []
    @AppStorage("toolbox.reaction.best") private var best = 0
    @State private var pending: DispatchWorkItem?

    var body: some View {
        VStack(spacing: 12) {
            Button {
                tapped()
            } label: {
                VStack(spacing: 8) {
                    Image(systemName: icon).font(.system(size: 44))
                    Text(title).font(.title.weight(.bold))
                    Text(subtitle).font(.callout)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 260)
                .background(RoundedRectangle(cornerRadius: 18).fill(colour))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            HStack {
                Text("Best \(best == 0 ? "–" : "\(best) ms")")
                if !tries.isEmpty { Text("· Average of last \(tries.count): \(tries.reduce(0, +) / tries.count) ms") }
                Spacer()
                if best > 0 { Button("Reset best") { best = 0; tries = [] }.buttonStyle(.link) }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var colour: Color {
        switch stage {
        case .idle, .result: return Theme.seriesA
        case .waiting: return Theme.warn
        case .go: return Theme.good
        case .early: return Theme.ember
        }
    }
    private var icon: String {
        switch stage {
        case .idle: return "bolt.fill"
        case .waiting: return "ellipsis"
        case .go: return "hand.tap.fill"
        case .result: return "clock.fill"
        case .early: return "exclamationmark.triangle.fill"
        }
    }
    private var title: String {
        switch stage {
        case .idle: return "Click to start"
        case .waiting: return "Wait for green…"
        case .go: return "Click!"
        case .result: return "\(last) ms"
        case .early: return "Too soon!"
        }
    }
    private var subtitle: String {
        switch stage {
        case .result: return last <= best ? "New best! Click to go again." : "Click to go again."
        case .early: return "Click to try again."
        default: return ""
        }
    }

    private func tapped() {
        switch stage {
        case .idle, .result, .early:
            stage = .waiting
            let work = DispatchWorkItem { stage = .go; goAt = Date() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Double.random(in: 1.5...4.5), execute: work)
        case .waiting:
            pending?.cancel()
            stage = .early
        case .go:
            last = Int(Date().timeIntervalSince(goAt) * 1000)
            tries = Array((tries + [last]).suffix(5))
            if best == 0 || last < best { best = last }
            stage = .result
        }
    }
}

// MARK: - Typing test

struct TypingTestView: View {
    static let sentences = [
        "The quick brown fox jumps over the lazy dog while the sun sets behind the hills.",
        "Good habits are built one small step at a time, and every day is a fresh start.",
        "A warm cup of tea and a quiet room make the perfect place to think clearly.",
        "The best way to get something done is to begin, even if the first try is messy.",
        "Bright stars filled the night sky as we walked home along the empty beach.",
        "Practice makes progress, so keep typing a little faster and a little cleaner.",
    ]
    @State private var target = TypingTestView.sentences[0]
    @State private var typed = ""
    @State private var started: Date?
    @State private var finished: (wpm: Int, accuracy: Int)?
    @AppStorage("toolbox.typing.best") private var best = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(alignment: .leading, spacing: 12) {
                    highlighted.font(.title3).lineSpacing(4)
                    TextField("Start typing…", text: $typed, axis: .vertical)
                        .textFieldStyle(.roundedBorder).font(.title3)
                        .disabled(finished != nil)
                        .onChange(of: typed) { _, new in
                            if started == nil && !new.isEmpty { started = Date() }
                            if new.count >= target.count { finish() }
                        }
                    if let f = finished {
                        HStack(spacing: 20) {
                            StatTile(value: "\(f.wpm)", label: "Words a minute", color: Theme.accent)
                            StatTile(value: "\(f.accuracy)%", label: "Accuracy")
                            StatTile(value: "\(best)", label: "Your best")
                        }
                    }
                    HStack {
                        Button("New Sentence") { reset(next: true) }
                        Button("Try Again") { reset(next: false) }
                    }
                }
            }
        }
    }

    private var highlighted: Text {
        var out = Text("")
        let t = Array(target), y = Array(typed)
        for (i, ch) in t.enumerated() {
            let piece = Text(String(ch))
            if i < y.count {
                out = out + piece.foregroundColor(y[i] == ch ? Theme.good : Theme.warn)
            } else {
                out = out + piece.foregroundColor(.secondary)
            }
        }
        return out
    }

    private func finish() {
        guard let started else { return }
        let minutes = max(Date().timeIntervalSince(started), 1) / 60
        let correct = zip(typed, target).filter { $0 == $1 }.count
        let wpm = Int(Double(correct) / 5 / minutes)
        finished = (wpm, Int(Double(correct) / Double(target.count) * 100))
        if wpm > best { best = wpm }
        ToolSound.play("Glass")
    }

    private func reset(next: Bool) {
        if next { target = Self.sentences.filter { $0 != target }.randomElement() ?? target }
        typed = ""; started = nil; finished = nil
    }
}

// MARK: - Memory match

struct MemoryMatchView: View {
    struct Card: Identifiable { let id: Int; let symbol: String; var up = false; var matched = false }
    static let symbols = ["star.fill", "heart.fill", "moon.fill", "sun.max.fill", "leaf.fill", "bolt.fill", "flame.fill", "drop.fill", "cloud.fill", "bell.fill", "gift.fill", "music.note"]
    @AppStorage("toolbox.memory.pairs") private var pairs = 8
    @AppStorage("toolbox.memory.best") private var best = 0
    @State private var cards: [Card] = []
    @State private var turns = 0
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Turns: \(turns)").monospacedDigit()
                if best > 0 { Text("· Best \(best)").foregroundStyle(.secondary) }
                Spacer()
                Picker("Pairs", selection: $pairs) { ForEach([6, 8, 10, 12], id: \.self) { Text("\($0) pairs").tag($0) } }
                    .frame(width: 140)
                Button("New Game") { deal() }
            }
            let done = !cards.isEmpty && cards.allSatisfy(\.matched)
            if done {
                Label("All matched in \(turns) turns!", systemImage: "party.popper.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.good)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: pairs > 8 ? 6 : 4), spacing: 10) {
                ForEach(cards) { card in
                    Button {
                        flip(card)
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(card.up || card.matched ? Color(nsColor: .textBackgroundColor) : Theme.accent)
                            if card.up || card.matched {
                                Image(systemName: card.symbol).font(.system(size: 28)).foregroundStyle(card.matched ? Theme.good : Theme.accent)
                            }
                        }
                        .frame(height: 80)
                        .rotation3DEffect(.degrees(card.up || card.matched ? 0 : 180), axis: (x: 0, y: 1, z: 0))
                        .animation(.easeOut(duration: 0.25), value: card.up)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { if cards.isEmpty { deal() } }
        .onChange(of: pairs) { _, _ in deal() }
    }

    private func deal() {
        let chosen = Array(Self.symbols.shuffled().prefix(pairs))
        cards = (chosen + chosen).shuffled().enumerated().map { Card(id: $0.offset, symbol: $0.element) }
        turns = 0
    }

    private func flip(_ card: Card) {
        guard !busy, let i = cards.firstIndex(where: { $0.id == card.id }), !cards[i].up, !cards[i].matched else { return }
        cards[i].up = true
        let open = cards.indices.filter { cards[$0].up && !cards[$0].matched }
        guard open.count == 2 else { return }
        turns += 1
        if cards[open[0]].symbol == cards[open[1]].symbol {
            cards[open[0]].matched = true; cards[open[1]].matched = true
            ToolSound.play("Pop")
            if cards.allSatisfy(\.matched) && (best == 0 || turns < best) { best = turns }
        } else {
            busy = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                for j in open { cards[j].up = false }
                busy = false
            }
        }
    }
}
