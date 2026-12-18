import SwiftUI
import MapKit

// MARK: - Full-screen Joey: clock standby, edge glow and the map (12 Dec)

/// Three touches for full-screen Joey, after a JARVIS desk video Joey sent on 12 Dec:
///
/// 1. Standby clock: standby shows a big clock with the date under Joey's core, so the
///    screen is a bedside-style clock while he waits. Switch jarvis.standbyClock (on).
/// 2. Edge glow: while Joey listens, thinks or talks, a soft light runs round the edge of the
///    window in his mood colour, so you can tell from across the room that he's on it.
///    Switch jarvis.edgeGlow (on).
/// 3. Maps: "Joey, show me a map of London" (or "where's Byron Bay?") fills the screen with a
///    dark map of the place while Joey's core moves down to the bottom-right corner, like the
///    video. Esc, the Close button or "close the map" puts it away. It's Joey's show_map tool,
///    given to him only while jarvis.maps is on (on). The place name goes to Apple Maps
///    (MKLocalSearch), the same lookup Leave by and Finds already make, and only when he's asked
///    for a map; nothing is stored.
///
/// Nothing here works while Tap In is Away (full-screen Joey doesn't open then).
/// Switches are in full-screen Joey's Settings section and Settings, Joey ("Full-screen Joey look").
enum JarvisStageSettings {
    nonisolated static let clockKey = "jarvis.standbyClock"
    nonisolated static let glowKey = "jarvis.edgeGlow"
    nonisolated static let mapsKey = "jarvis.maps"

    nonisolated static func on(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

// MARK: Standby clock

/// Standby: Joey's core, the time in big thin numbers, the date, and how to wake him.
struct JarvisStandbyClock: View {
    /// Today at a glance under the clock, for a TV (Views/Joey/JarvisTV.swift).
    @AppStorage(JarvisTV.glanceKey) private var glance = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 18) {
                Reactor(mood: .idle, boot: 99, size: 130, quiet: true)
                Text(context.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                    .font(.system(size: 120, weight: .ultraLight, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(JarvisStyle.text)
                    .shadow(color: JarvisStyle.cyan.opacity(0.35), radius: 18)
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(JarvisStyle.label(12))
                    .tracking(6)
                    .foregroundStyle(JarvisStyle.cyan.opacity(0.75))
                // Joey's running timers as chips (Services/JoeyTimersMore.swift; switch joey.timers.standby, on).
                JoeyTimersStandbyChips(now: context.date)
                if glance { JarvisStandbyGlance(now: context.date) }
                Text("Say \u{201C}Hey \(Jarvis.displayName)\u{201D}, click, press a key, or open your palm over the desk.")
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(JarvisStyle.dim)
                    .padding(.top, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
    }
}

// MARK: Edge glow

/// A soft light round the window's edge while Joey listens, thinks or talks. Click-through.
struct JarvisEdgeGlow: View {
    var mood: JarvisMood

    private var active: Bool { mood == .listening || mood == .thinking || mood == .speaking }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let pulse = 0.75 + 0.25 * sin(t * (mood == .thinking ? 5 : 2.4))
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(mood.tint.opacity(0.9 * pulse), lineWidth: 3)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(mood.tint.opacity(0.55 * pulse), lineWidth: 18)
                    .blur(radius: 16)
            }
            .opacity(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.5), value: active)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: Maps

/// The map full-screen Joey is showing, if any.
@MainActor
final class JarvisMap: ObservableObject {
    static let shared = JarvisMap()

    struct Shown: Equatable {
        var title: String
        var subtitle: String
        var coordinate: CLLocationCoordinate2D
        var meters: Double
        static func == (a: Shown, b: Shown) -> Bool {
            a.title == b.title && a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude
        }
    }

    @Published private(set) var shown: Shown?

    nonisolated static let toolName = "show_map"

    /// The tool Joey gets while maps are on.
    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Show a big map of a place on full-screen Joey (the whole screen becomes the map and your core moves to the corner). Use it for \u{201C}show me a map of London\u{201D}, \u{201C}where's Byron Bay?\u{201D}, \u{201C}pull up Tokyo\u{201D}. Use close for \u{201C}close the map\u{201D} or \u{201C}that's enough\u{201D}. Keep your spoken answer to a sentence about the place.", [
            "action": ClaudeAPI.choice("What to do", ["show", "close"]),
            "place": ClaudeAPI.string("For show: the place, as specific as you can (\u{201C}Byron Bay, NSW\u{201D})")
        ], required: ["action"])
    }

    func close() {
        withAnimation(.easeInOut(duration: 0.5)) { shown = nil }
    }

    /// Joey's answer for show_map.
    func joey(action: String, place: String) async -> String {
        guard JarvisStageSettings.on(JarvisStageSettings.mapsKey) else {
            return "Maps in full-screen Joey are switched off (Settings, Joey). Say so in one short sentence."
        }
        guard TapIn.shared.state != .away else {
            return "Tap In is Away, so no map is shown. Say so in one short sentence."
        }
        if action == "close" {
            guard shown != nil else { return "No map is open. Say so briefly." }
            close()
            return "Closed the map. Confirm in a few words."
        }
        let query = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "Which place? Ask the user in a few words." }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            return "Apple Maps couldn't find \u{201C}\(query)\u{201D}. Say so briefly and ask for a more specific place."
        }
        let mark = item.placemark
        // Countries and states come back with a big circular region; a café with none.
        let radius = (mark.region as? CLCircularRegion)?.radius ?? 0
        let meters = max(radius * 2.6, 4_000)
        let subtitle = [mark.locality, mark.administrativeArea, mark.country]
            .compactMap { $0 }.filter { $0 != item.name }.joined(separator: ", ")

        Jarvis.shared.present()
        // A drawn screen and a map don't stack: the newer one wins (Views/Joey/JarvisCards.swift).
        if JarvisCards.shared.shown != nil { JarvisCards.shared.close() }
        withAnimation(.easeInOut(duration: 0.6)) {
            shown = Shown(title: item.name ?? query, subtitle: subtitle, coordinate: mark.coordinate, meters: meters)
        }
        return "Showing a map of \(item.name ?? query)\(subtitle.isEmpty ? "" : " (\(subtitle))") on full-screen Joey. Say one short sentence about it; Esc or \u{201C}close the map\u{201D} puts it away."
    }
}

/// The full-screen map, with Joey's core moving down to the bottom-right corner.
struct JarvisMapOverlay: View {
    var shown: JarvisMap.Shown
    var mood: JarvisMood
    @State private var camera: MapCameraPosition = .automatic
    @State private var docked = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Map(position: $camera) {
                    Marker(shown.title, coordinate: shown.coordinate)
                        .tint(JarvisStyle.cyan)
                }
                .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
                .environment(\.colorScheme, .dark)
                // A blue wash so the map sits in Joey's colours.
                .overlay(JarvisStyle.ink.opacity(0.35).blendMode(.multiply).allowsHitTesting(false))
                .overlay(
                    RadialGradient(colors: [.clear, .black.opacity(0.65)], center: .center,
                                   startRadius: geo.size.height * 0.3, endRadius: geo.size.width * 0.75)
                        .allowsHitTesting(false)
                )

                // The place's name, top left, in Joey's label style.
                VStack(alignment: .leading, spacing: 6) {
                    Text("MAP").font(JarvisStyle.label(10)).tracking(5).foregroundStyle(JarvisStyle.cyan.opacity(0.7))
                    Text(shown.title).font(JarvisStyle.title(30)).foregroundStyle(JarvisStyle.text)
                    if !shown.subtitle.isEmpty {
                        Text(shown.subtitle).font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim)
                    }
                    Button("Close  (Esc)") { JarvisMap.shared.close() }
                        .buttonStyle(.plain)
                        .font(JarvisStyle.label(9))
                        .foregroundStyle(JarvisStyle.cyan)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.5)))
                        .padding(.top, 6)
                }
                .padding(.top, 56).padding(.leading, 40)

                // Joey's core: starts in the middle, then moves to the bottom-right corner.
                let core: CGFloat = docked ? 120 : 260
                Reactor(mood: mood, boot: 99, size: core)
                    .frame(width: core, height: core)
                    .position(docked ? CGPoint(x: geo.size.width - 100, y: geo.size.height - 100)
                                     : CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            camera = .region(MKCoordinateRegion(center: shown.coordinate, latitudinalMeters: shown.meters, longitudinalMeters: shown.meters))
            withAnimation(.spring(duration: 0.9, bounce: 0.15).delay(0.15)) { docked = true }
        }
        .onChange(of: shown) { _, now in
            withAnimation(.easeInOut(duration: 1.0)) {
                camera = .region(MKCoordinateRegion(center: now.coordinate, latitudinalMeters: now.meters, longitudinalMeters: now.meters))
            }
        }
    }
}

// MARK: Settings

/// The three switches, in Settings, Joey.
struct JarvisStageSettingsView: View {
    @AppStorage(JarvisStageSettings.clockKey) private var clock = true
    @AppStorage(JarvisStageSettings.glowKey) private var glow = true
    @AppStorage(JarvisStageSettings.mapsKey) private var maps = true
    @AppStorage(JarvisDotFaceSettings.key) private var face = false
    @AppStorage(JarvisCardsSettings.key) private var drawScreens = true
    @AppStorage(JarvisDeskSettings.palmKey) private var deskView = true

    var body: some View {
        Toggle("Show Joey's core as a face of glowing dots", isOn: $face)
        Toggle("Show a big clock on standby", isOn: $clock)
        Toggle("Glow round the edge while Joey listens or talks", isOn: $glow)
        Toggle("Joey can show maps (\u{201C}show me a map of London\u{201D})", isOn: $maps)
        Toggle("Joey draws his own screens for answers instead of opening websites", isOn: $drawScreens)
        // The live desk view (Views/Joey/JarvisDesk.swift).
        Toggle("Show the desk camera when I open my palm over the desk", isOn: $deskView)
        // A TV for Life Dashboard (Views/Joey/JarvisTV.swift).
        JarvisTVSettings()
        Text("Maps fill full-screen Joey and his core moves to the corner. Only the place name is looked up, with Apple Maps, when you ask for a map.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
