import SwiftUI

/// More, Rooms: teach the Mac your rooms, and see which room it thinks you're in.
/// Stand in a room and tap Teach: the phone takes a dozen quick readings of its Bluetooth link
/// to the Mac and sends them over ("home.learn"). Rooms are drawn on the Mac, in Find My, Indoors.
struct RoomsScreen: View {
    @StateObject private var feed = Feed<HomePlanDTO>("home.plan", every: 5)
    @ObservedObject private var reporter = RoomReporter.shared
    @State private var teaching: String?
    @State private var taught: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                if let plan = feed.value {
                    here(plan)
                    if plan.floors.allSatisfy({ $0.rooms.isEmpty }) {
                        Card {
                            Hint(symbol: "square.split.2x2", title: "No rooms yet",
                                 message: "Draw your rooms on the \(Words.computer): Find My, Indoors, Edit plan. They show up here to teach.")
                        }
                    }
                    ForEach(plan.floors) { floor in
                        if !floor.rooms.isEmpty {
                            Card(title: floor.name) {
                                VStack(spacing: 10) {
                                    ForEach(floor.rooms) { room in row(room, current: plan.roomID == room.id) }
                                }
                            }
                        }
                    }
                    Text("Stand in the middle of the room and tap Teach. Do each room twice, from different spots, so it learns the whole room. Bluetooth: \(reporter.status.lowercased()).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Loading(problem: feed.problem)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Rooms")
        .polling(feed)
        .onAppear { reporter.start() }
    }

    private func here(_ plan: HomePlanDTO) -> some View {
        let room = plan.floors.flatMap(\.rooms).first { $0.id == plan.roomID }
        let tint = DeckColors.color(room?.color ?? 7)
        return VStack(spacing: 10) {
            Image(systemName: room == nil ? "location.slash" : "location.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(Circle().fill(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .top, endPoint: .bottom)))
                .shadow(color: tint.opacity(0.4), radius: 12, y: 5)
            Text(plan.line ?? "Not sure yet")
                .font(.display(28))
                .multilineTextAlignment(.center)
            if let confidence = plan.confidence {
                Text("\(Int((confidence * 100).rounded()))% sure")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Teach a few rooms and it starts guessing.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(24)
    }

    private func row(_ room: HomeRoomDTO, current: Bool) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(DeckColors.color(room.color))
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(room.name).font(.body.weight(current ? .semibold : .regular))
                Text(room.samples >= 3 ? "Taught · \(room.samples) readings" : "Not taught yet")
                    .font(.caption)
                    .foregroundStyle(room.samples >= 3 ? Palette.good : .secondary)
            }
            Spacer()
            if current {
                Text("Here").font(.caption.weight(.semibold)).foregroundStyle(Palette.ember)
            }
            Button {
                teach(room)
            } label: {
                if teaching == room.id {
                    ProgressView().frame(width: 60)
                } else {
                    Text(taught == room.id ? "Done" : "Teach")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 60)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(taught == room.id ? Palette.good : Color.accentColor)
            .disabled(teaching != nil)
        }
    }

    private func teach(_ room: HomeRoomDTO) {
        Haptics.tap()
        teaching = room.id
        Task {
            let levels = await reporter.sampleBurst(count: 12)
            if levels.count < 3 {
                feed.notice = "Couldn't hear the \(Words.computer) over Bluetooth. Keep this app open, with Bluetooth on, in range of the \(Words.computer), and try again."
                Haptics.warning()
            } else {
                let ok = await feed.send("home.learn", ["room": .string(room.id),
                                                        "samples": .array(levels.map { .number(Double($0)) })])
                if ok {
                    Haptics.success()
                    taught = room.id
                }
            }
            teaching = nil
        }
    }
}
