import SwiftUI

// MARK: - Your house, drawn

/// Your house as rooms on floors, drawn on a grid in Find My (Indoors). Kept in
/// ~/Library/Application Support/LifeDashboard/home-plan.json on this Mac only.
struct HomePlan: Codable, Equatable {
    struct Room: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var color: Int
        /// Grid cells (about half a metre each).
        var x: Double, y: Double, w: Double, h: Double

        var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
        var centre: CGPoint { CGPoint(x: x + w / 2, y: y + h / 2) }
    }

    struct Floor: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var rooms: [Room] = []
    }

    static let columns: Double = 32
    static let rows: Double = 20

    var floors: [Floor] = [Floor(name: "Downstairs"), Floor(name: "Upstairs")]
    /// Where this Mac sits: which floor, and the spot on it.
    var macFloor: UUID?
    var macX: Double?
    var macY: Double?

    var macSpot: CGPoint? {
        guard let macX, let macY else { return nil }
        return CGPoint(x: macX, y: macY)
    }

    func room(_ id: UUID) -> (room: Room, floor: Floor)? {
        for floor in floors {
            if let room = floor.rooms.first(where: { $0.id == id }) { return (room, floor) }
        }
        return nil
    }

    static let palette: [Color] = [
        Color(light: 0xE8830C, dark: 0xF09A2E), Color(light: 0x2A78D6, dark: 0x3987E5),
        Color(light: 0x16996A, dark: 0x2DB884), Color(light: 0x7B4FD6, dark: 0x9A74EB),
        Color(light: 0xD1408F, dark: 0xE868A9), Color(light: 0x1E9AAE, dark: 0x3BB7CB),
        Color(light: 0xC9A100, dark: 0xF2C94C), Color(light: 0x4A4F5A, dark: 0x8E94A0),
    ]
    static func tint(_ index: Int) -> Color { palette[abs(index) % palette.count] }
}

// MARK: - Which room the phone is in

/// Works out which room your iPhone is in from how strong its Bluetooth link to this Mac is.
///
/// You teach it: stand in each room with the iPhone app open (More, Rooms) and tap Teach;
/// the phone takes a quick burst of signal readings there. After that, every reading the phone
/// sends (about every 8 seconds, the same ones Tap In's "My room" uses) is matched against what
/// each room looked like. One beacon measures distance from the Mac, so rooms at different
/// distances are told apart well; two rooms the same distance away can be confused.
/// The spot inside the room follows the signal too: stronger means the side nearer the Mac.
@MainActor
final class HomeLocator: ObservableObject {
    static let shared = HomeLocator()

    struct Guess: Equatable {
        var roomID: UUID
        var floorID: UUID
        var confidence: Double
        /// Where in the room, in grid cells.
        var spot: CGPoint
        var at: Date
    }

    @Published var plan: HomePlan { didSet { savePlan() } }
    @Published private(set) var samples: [UUID: [Int]] = [:]
    @Published private(set) var guess: Guess?

    private var recent: [(level: Int, at: Date)] = []
    private let folder = AppStore.shared.folderURL
    private var planURL: URL { folder.appendingPathComponent("home-plan.json") }
    private var samplesURL: URL { folder.appendingPathComponent("home-rooms.json") }

    private init() {
        if let data = try? Data(contentsOf: folder.appendingPathComponent("home-plan.json")),
           let saved = try? JSONDecoder().decode(HomePlan.self, from: data) {
            plan = saved
        } else {
            plan = HomePlan()
        }
        if let data = try? Data(contentsOf: folder.appendingPathComponent("home-rooms.json")),
           let saved = try? JSONDecoder().decode([String: [Int]].self, from: data) {
            samples = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
        }
    }

    private func savePlan() {
        if let data = try? JSONEncoder().encode(plan) { try? data.write(to: planURL, options: .atomic) }
    }

    private func saveSamples() {
        let plain = Dictionary(uniqueKeysWithValues: samples.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(plain) { try? data.write(to: samplesURL, options: .atomic) }
    }

    var taughtRooms: Int { samples.values.filter { $0.count >= 3 }.count }

    /// Is the guess recent enough to show? Readings stop when the phone leaves Bluetooth range.
    var freshGuess: Guess? {
        guard let guess, Date().timeIntervalSince(guess.at) < 90 else { return nil }
        return guess
    }

    var guessLine: String? {
        guard let guess = freshGuess, let found = plan.room(guess.roomID) else { return nil }
        return plan.floors.count > 1 ? "\(found.room.name), \(found.floor.name.lowercased())" : found.room.name
    }

    // MARK: Teaching

    func learn(_ roomID: UUID, levels: [Int]) throws {
        guard plan.room(roomID) != nil else { throw LinkError("That room isn't on the plan any more.") }
        let good = levels.filter { $0 < 0 && $0 > -127 }
        guard good.count >= 3 else {
            throw LinkError("Not enough signal readings. Make sure Bluetooth is on and the app is open, then try again.")
        }
        samples[roomID, default: []].append(contentsOf: good)
        samples[roomID] = Array(samples[roomID]!.suffix(90))
        saveSamples()
        Haptic.done()
    }

    /// Replaces the plan with one saved as a file (Find My, Indoors, Edit plan, Import plan).
    /// What was taught for rooms that are in the new plan is kept; the rest is dropped.
    func importPlan(from url: URL) throws {
        let loaded = try JSONDecoder().decode(HomePlan.self, from: Data(contentsOf: url))
        guard !loaded.floors.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let keep = Set(loaded.floors.flatMap { $0.rooms.map(\.id) })
        plan = loaded
        samples = samples.filter { keep.contains($0.key) }
        saveSamples()
        guess = nil
    }

    func forget(_ roomID: UUID) {
        samples[roomID] = nil
        saveSamples()
    }

    func removeRoom(_ roomID: UUID) {
        for index in plan.floors.indices { plan.floors[index].rooms.removeAll { $0.id == roomID } }
        forget(roomID)
        if guess?.roomID == roomID { guess = nil }
    }

    // MARK: Guessing

    /// Each signal report from the phone (RoomBeacon.report).
    func observe(_ level: Int) {
        let now = Date()
        recent.append((level, now))
        recent = Array(recent.filter { now.timeIntervalSince($0.at) < 40 }.suffix(4))
        let sorted = recent.map(\.level).sorted()
        let median = Double(sorted[sorted.count / 2])

        // Each taught room: how likely this reading is, given what the room looked like.
        var scores: [(room: HomePlan.Room, floor: HomePlan.Floor, score: Double, low: Double, high: Double)] = []
        for floor in plan.floors {
            for room in floor.rooms {
                guard let values = samples[room.id], values.count >= 3 else { continue }
                let numbers = values.map(Double.init)
                let mean = numbers.reduce(0, +) / Double(numbers.count)
                let spread = max(3, (numbers.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(numbers.count)).squareRoot())
                let z = (median - mean) / spread
                scores.append((room, floor, exp(-0.5 * z * z) / spread, numbers.min() ?? mean, numbers.max() ?? mean))
            }
        }
        let total = scores.map(\.score).reduce(0, +)
        guard let best = scores.max(by: { $0.score < $1.score }), total > 0 else {
            guess = nil
            return
        }
        let confidence = best.score / total
        let spot = place(in: best.room, floor: best.floor, level: median, low: best.low, high: best.high)
        let changed = guess?.roomID != best.room.id
        guess = Guess(roomID: best.room.id, floorID: best.floor.id, confidence: confidence, spot: spot, at: now)
        if changed { Haptic.tap() }
    }

    /// Stronger than this room usually is: the side nearest the Mac; weaker: the far side.
    private func place(in room: HomePlan.Room, floor: HomePlan.Floor, level: Double, low: Double, high: Double) -> CGPoint {
        let rect = room.rect.insetBy(dx: min(0.6, room.w / 4), dy: min(0.6, room.h / 4))
        guard let mac = plan.macSpot, plan.macFloor == floor.id, high > low else { return room.centre }
        let near = CGPoint(x: min(max(mac.x, rect.minX), rect.maxX), y: min(max(mac.y, rect.minY), rect.maxY))
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
        let far = corners.max { hypot($0.x - mac.x, $0.y - mac.y) < hypot($1.x - mac.x, $1.y - mac.y) } ?? room.centre
        let t = min(1, max(0, (level - low) / (high - low)))
        // Pulled toward the middle so it never sits on a wall.
        let raw = CGPoint(x: far.x + (near.x - far.x) * t, y: far.y + (near.y - far.y) * t)
        return CGPoint(x: raw.x * 0.7 + room.centre.x * 0.3, y: raw.y * 0.7 + room.centre.y * 0.3)
    }

    // MARK: For the iPhone

    func dto() -> HomePlanDTO {
        let fresh = freshGuess
        return HomePlanDTO(
            floors: plan.floors.map { floor in
                HomeFloorDTO(id: floor.id.uuidString, name: floor.name, rooms: floor.rooms.map { room in
                    HomeRoomDTO(id: room.id.uuidString, name: room.name, color: room.color,
                                samples: samples[room.id]?.count ?? 0)
                })
            },
            roomID: fresh?.roomID.uuidString,
            confidence: fresh?.confidence,
            line: guessLine
        )
    }
}

// MARK: - The plan on screen

/// The floor plan: rooms on a grid, this Mac, and the iPhone's dot. In editing, drag on empty
/// grid to draw a room, drag a room to move it, drag its corner to resize, click to select.
struct HomePlanCanvas: View {
    @ObservedObject var locator = HomeLocator.shared
    let floorID: UUID
    let editing: Bool
    @Binding var selected: UUID?
    @Binding var placingMac: Bool

    @State private var drawStart: CGPoint?
    @State private var drawNow: CGPoint?
    @State private var moving: (id: UUID, start: CGRect)?
    @State private var pulse = false

    private var floorIndex: Int? { locator.plan.floors.firstIndex { $0.id == floorID } }

    var body: some View {
        GeometryReader { geo in
            let cell = min(geo.size.width / HomePlan.columns, geo.size.height / HomePlan.rows)
            let width = cell * HomePlan.columns
            let height = cell * HomePlan.rows
            ZStack(alignment: .topLeading) {
                grid(cell: cell, width: width, height: height)
                    .contentShape(Rectangle())
                    .gesture(drawGesture(cell: cell), including: editing ? .all : .subviews)
                    .onTapGesture { location in
                        if placingMac { placeMac(at: location, cell: cell) } else { selected = nil }
                    }

                if let index = floorIndex {
                    ForEach(locator.plan.floors[index].rooms) { room in
                        roomView(room, cell: cell)
                    }
                }

                if let start = drawStart, let now = drawNow {
                    let rect = snapped(start, now, cell: cell)
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.accent.opacity(0.1)))
                        .frame(width: rect.width * cell, height: rect.height * cell)
                        .offset(x: rect.minX * cell, y: rect.minY * cell)
                        .allowsHitTesting(false)
                }

                if let mac = locator.plan.macSpot, locator.plan.macFloor == floorID {
                    Image(systemName: "macmini.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Theme.seriesA.gradient, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .position(x: mac.x * cell, y: mac.y * cell)
                        .allowsHitTesting(false)
                        .help("This Mac")
                }

                if let guess = locator.freshGuess, guess.floorID == floorID {
                    ZStack {
                        Circle()
                            .fill(Theme.ember.opacity(0.25))
                            .frame(width: 70, height: 70)
                            .scaleEffect(pulse ? 1.2 : 0.6)
                            .opacity(pulse ? 0 : 1)
                        Image(systemName: "iphone")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.ember.gradient, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 2.5))
                            .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                    }
                    .position(x: guess.spot.x * cell, y: guess.spot.y * cell)
                    .animation(.spring(response: 0.6, dampingFraction: 0.8), value: guess.spot)
                    .allowsHitTesting(false)
                    .onAppear {
                        withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulse = true }
                    }
                }
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func grid(cell: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        Canvas { context, size in
            var path = Path()
            for column in 0...Int(HomePlan.columns) {
                let x = CGFloat(column) * cell
                path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for row in 0...Int(HomePlan.rows) {
                let y = CGFloat(row) * cell
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(.primary.opacity(editing ? 0.10 : 0.05)), lineWidth: 1)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.03)))
    }

    private func roomView(_ room: HomePlan.Room, cell: CGFloat) -> some View {
        let tint = HomePlan.tint(room.color)
        let isSelected = selected == room.id
        let isHere = locator.freshGuess?.roomID == room.id
        let taught = (locator.samples[room.id]?.count ?? 0) >= 3
        return ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(isHere ? 0.32 : 0.16))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(isSelected ? 1 : 0.7), lineWidth: isSelected ? 3 : 1.5)
            VStack(spacing: 2) {
                Text(room.name)
                    .font(.system(size: max(10, min(15, cell * 0.55)), weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                if editing {
                    Label(taught ? "Taught" : "Not taught", systemImage: taught ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 10))
                        .foregroundStyle(taught ? Theme.good : .secondary)
                } else if isHere {
                    Text("iPhone is here").font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if editing && isSelected {
                Image(systemName: "arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(tint, in: Circle())
                    .padding(3)
                    .gesture(resizeGesture(room, cell: cell))
            }
        }
        .frame(width: room.w * cell, height: room.h * cell)
        .contentShape(Rectangle())
        .onTapGesture {
            if placingMac {
                placeMac(at: CGPoint(x: room.centre.x * cell, y: room.centre.y * cell), cell: cell)
            } else {
                selected = room.id
                Haptic.tap()
            }
        }
        .gesture(moveGesture(room, cell: cell), including: editing && isSelected ? .all : .subviews)
        .offset(x: room.x * cell, y: room.y * cell)
    }

    // MARK: Gestures

    private func snapped(_ a: CGPoint, _ b: CGPoint, cell: CGFloat) -> CGRect {
        let x0 = (min(a.x, b.x) / cell).rounded(.down), y0 = (min(a.y, b.y) / cell).rounded(.down)
        let x1 = (max(a.x, b.x) / cell).rounded(.up), y1 = (max(a.y, b.y) / cell).rounded(.up)
        return CGRect(x: max(0, x0), y: max(0, y0),
                      width: max(2, min(HomePlan.columns, x1) - max(0, x0)),
                      height: max(2, min(HomePlan.rows, y1) - max(0, y0)))
    }

    private func drawGesture(cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                drawStart = value.startLocation
                drawNow = value.location
            }
            .onEnded { value in
                defer { drawStart = nil; drawNow = nil }
                guard let index = floorIndex else { return }
                let rect = snapped(value.startLocation, value.location, cell: cell)
                let room = HomePlan.Room(name: "Room \(locator.plan.floors.flatMap(\.rooms).count + 1)",
                                         color: locator.plan.floors.flatMap(\.rooms).count,
                                         x: rect.minX, y: rect.minY, w: rect.width, h: rect.height)
                locator.plan.floors[index].rooms.append(room)
                selected = room.id
                Haptic.snap()
            }
    }

    private func moveGesture(_ room: HomePlan.Room, cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if moving?.id != room.id { moving = (room.id, room.rect) }
                guard let start = moving?.start else { return }
                update(room.id) {
                    $0.x = min(max(0, (start.minX + value.translation.width / cell).rounded()), HomePlan.columns - $0.w)
                    $0.y = min(max(0, (start.minY + value.translation.height / cell).rounded()), HomePlan.rows - $0.h)
                }
            }
            .onEnded { _ in moving = nil; Haptic.snap() }
    }

    private func resizeGesture(_ room: HomePlan.Room, cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if moving?.id != room.id { moving = (room.id, room.rect) }
                guard let start = moving?.start else { return }
                update(room.id) {
                    $0.w = min(max(2, (start.width + value.translation.width / cell).rounded()), HomePlan.columns - $0.x)
                    $0.h = min(max(2, (start.height + value.translation.height / cell).rounded()), HomePlan.rows - $0.y)
                }
            }
            .onEnded { _ in moving = nil; Haptic.snap() }
    }

    private func update(_ id: UUID, _ change: (inout HomePlan.Room) -> Void) {
        guard let floor = floorIndex, let index = locator.plan.floors[floor].rooms.firstIndex(where: { $0.id == id }) else { return }
        change(&locator.plan.floors[floor].rooms[index])
    }

    private func placeMac(at point: CGPoint, cell: CGFloat) {
        locator.plan.macFloor = floorID
        locator.plan.macX = Double(point.x / cell)
        locator.plan.macY = Double(point.y / cell)
        placingMac = false
        Haptic.snap()
    }
}
