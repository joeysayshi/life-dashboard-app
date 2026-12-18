import SwiftUI
import Combine
import MapKit
import UniformTypeIdentifiers

// MARK: - Where your iPhone is

/// Your iPhone's location and battery, sent by the Life Dashboard iPhone app over the encrypted
/// iPhone link (PhoneRPC "findmy.report") when you've switched sharing on there. It stays on this
/// Mac only: the last place, today's trail of places, and the street address and drive time,
/// which come from Apple Maps.
@MainActor
final class FindMyStore: ObservableObject {
    static let shared = FindMyStore()

    struct PhoneFix: Codable, Equatable, Identifiable {
        var latitude: Double
        var longitude: Double
        /// Metres either way.
        var accuracy: Double
        /// 0 to 1, or nil when the phone didn't say.
        var battery: Double?
        var charging: Bool
        var at: Date

        var id: Date { at }
        var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    @Published private(set) var phone: PhoneFix?
    /// Where the phone has been in the last 24 hours, oldest first.
    @Published private(set) var trail: [PhoneFix] = []
    /// "12 Smith Street, Bondi" for the latest place.
    @Published private(set) var address: String?
    @Published private(set) var suburb: String?
    /// How long a drive it is from home, in seconds.
    @Published private(set) var driveTime: TimeInterval?
    @Published private(set) var ringing = false
    @Published var ringNote: String?

    private let key = "findMy.lastPhone"
    private let trailKey = "findMy.trail"
    private var lookedUp: CLLocation?

    private init() {
        if let data = UserDefaults.standard.data(forKey: key) {
            phone = try? JSONDecoder().decode(PhoneFix.self, from: data)
        }
        if let data = UserDefaults.standard.data(forKey: trailKey),
           let saved = try? JSONDecoder().decode([PhoneFix].self, from: data) {
            trail = saved.filter { Date().timeIntervalSince($0.at) < 86_400 }
        }
    }

    func report(_ params: JSONValue) throws {
        guard let latitude = params["latitude"]?.double, let longitude = params["longitude"]?.double,
              abs(latitude) <= 90, abs(longitude) <= 180 else { throw LinkError("No location in that report.") }
        let fix = PhoneFix(
            latitude: latitude, longitude: longitude,
            accuracy: max(5, params["accuracy"]?.double ?? 100),
            battery: params["battery"]?.double.flatMap { $0 >= 0 ? min($0, 1) : nil },
            charging: params["charging"]?.bool ?? false,
            at: params["at"]?.double.map { Date(timeIntervalSince1970: $0) } ?? Date()
        )
        phone = fix
        if let data = try? JSONEncoder().encode(fix) { UserDefaults.standard.set(data, forKey: key) }
        addToTrail(fix)
        Task { await refreshDetails() }
    }

    /// A new dot on the trail when the phone has moved, or every 15 minutes; a day's worth at most.
    private func addToTrail(_ fix: PhoneFix) {
        if let last = trail.last, fix.location.distance(from: last.location) < 40,
           fix.at.timeIntervalSince(last.at) < 900 { return }
        trail.append(fix)
        trail = Array(trail.filter { Date().timeIntervalSince($0.at) < 86_400 }.suffix(300))
        if let data = try? JSONEncoder().encode(trail) { UserDefaults.standard.set(data, forKey: trailKey) }
    }

    func clearTrail() {
        trail = phone.map { [$0] } ?? []
        UserDefaults.standard.removeObject(forKey: trailKey)
    }

    /// The street address and drive time, looked up again only when the phone has moved.
    func refreshDetails() async {
        guard let phone else { return }
        if let lookedUp, lookedUp.distance(from: phone.location) < 30, address != nil { return }
        lookedUp = phone.location
        if let place = try? await CLGeocoder().reverseGeocodeLocation(phone.location).first {
            let street = [place.subThoroughfare, place.thoroughfare].compactMap { $0 }.joined(separator: " ")
            address = street.isEmpty ? (place.name ?? place.locality) : street
            suburb = [place.locality, place.administrativeArea].compactMap { $0 }.joined(separator: ", ")
        }
        driveTime = nil
        if let home, (distanceFromHome ?? 0) > 300 {
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: home))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: phone.coordinate))
            request.transportType = .automobile
            driveTime = try? await MKDirections(request: request).calculateETA().expectedTravelTime
        }
    }

    /// Home, from the weather settings: where this Mac is.
    var home: CLLocationCoordinate2D? {
        let settings = AppStore.shared.data.settings
        guard let lat = settings.latitude, let lon = settings.longitude else { return nil }
        return .init(latitude: lat, longitude: lon)
    }

    /// Metres between your iPhone and this Mac, if both are known.
    var distanceFromHome: Double? {
        guard let phone, let home else { return nil }
        return phone.location.distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude))
    }

    var isHome: Bool { (distanceFromHome ?? .infinity) < 150 }

    var whereLine: String {
        guard phone != nil else { return "Not shared yet" }
        if RoomPresence.shared.isReady, RoomPresence.shared.isInsideNow() == true { return "In your room" }
        guard let metres = distanceFromHome else { return "Location known" }
        if metres < 150 { return "At home" }
        return Self.distance(metres) + " from home"
    }

    var homeDetail: String {
        guard let phone else { return "Your iPhone, live" }
        return "\(whereLine), \(phone.at.formatted(.relative(presentation: .named)))"
    }

    static func distance(_ metres: Double) -> String {
        metres < 1000 ? "\(Int(metres.rounded())) m" : String(format: metres < 10_000 ? "%.1f km" : "%.0f km", metres / 1000)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "\(max(1, minutes)) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// A loud alert on your iPhone, through the same private ntfy topic Tap In alerts use.
    func ringPhone() {
        let topic = TapIn.shared.alertTopic
        guard !topic.isEmpty else {
            ringNote = "Set up Tap In alerts first (Tap In, Alerts): ringing goes through the ntfy app on your iPhone."
            return
        }
        ringing = true
        ringNote = nil
        Task { @MainActor in
            let problem = await PushAlert.send(topic: topic, title: "Find my iPhone",
                                               message: "Life Dashboard is looking for this iPhone.", jpeg: nil, style: .alarm)
            ringing = false
            ringNote = problem ?? "Ringing your iPhone. It plays the ntfy alarm sound."
        }
    }

    func directions() {
        guard let phone else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: phone.coordinate))
        item.name = "My iPhone"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    func copyLink() {
        guard let phone else { return }
        MacActions.copyToClipboard("https://maps.apple.com/?ll=\(phone.latitude),\(phone.longitude)&q=My%20iPhone")
        ringNote = "A map link to your iPhone's spot is on the clipboard."
    }
}

// MARK: - The screen

/// Like Apple's Find My: the map fills the screen, with your devices in a floating panel.
struct FindMyView: View {
    enum Device: String { case phone, mac }

    @ObservedObject private var store = FindMyStore.shared
    @AppStorage("findMy.satellite") private var satellite = false
    @AppStorage("findMy.showTrail") private var showTrail = true
    @State private var selected: Device = .phone
    @State private var camera: MapCameraPosition = .automatic
    @State private var now = Date()
    // Indoors: the floor plan.
    @ObservedObject private var locator = HomeLocator.shared
    @AppStorage("findMy.indoors") private var indoors = false
    @State private var floorID: UUID?
    @State private var editingPlan = false
    @State private var selectedRoom: UUID?
    @State private var placingMac = false

    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .topLeading) {
            if indoors { indoorView } else { map }
            panel
                .padding(16)
        }
        .overlay(alignment: .topTrailing) { if !indoors { mapButtons.padding(16) } }
        .onReceive(clock) { now = $0 }
        .task { await store.refreshDetails() }
        .onAppear { if store.phone == nil { selected = .mac } }
    }

    // MARK: Map

    private var map: some View {
        Map(position: $camera) {
            if showTrail, store.trail.count > 1 {
                MapPolyline(coordinates: store.trail.map(\.coordinate))
                    .stroke(Theme.ember.opacity(0.75),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [2, 7]))
                ForEach(store.trail.dropLast()) { fix in
                    Annotation("", coordinate: fix.coordinate) {
                        Circle()
                            .fill(.white)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Theme.ember, lineWidth: 2))
                            .help(fix.at.formatted(date: .omitted, time: .shortened))
                    }
                }
            }
            if let home = store.home {
                Annotation(Host.current().localizedName ?? "This Mac", coordinate: home, anchor: .bottom) {
                    DevicePin(symbol: "macmini.fill", color: Theme.seriesA, pulsing: false, chosen: selected == .mac)
                        .onTapGesture { choose(.mac) }
                }
            }
            if let phone = store.phone {
                MapCircle(center: phone.coordinate, radius: phone.accuracy)
                    .foregroundStyle(Theme.ember.opacity(0.13))
                    .stroke(Theme.ember.opacity(0.5), lineWidth: 1)
                Annotation("iPhone", coordinate: phone.coordinate, anchor: .bottom) {
                    DevicePin(symbol: "iphone", color: Theme.ember, pulsing: isFresh(phone), chosen: selected == .phone)
                        .onTapGesture { choose(.phone) }
                }
            }
        }
        .mapStyle(satellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
    }

    private var mapButtons: some View {
        VStack(spacing: 8) {
            Picker("", selection: $satellite) {
                Text("Map").tag(false)
                Text("Satellite").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
            .padding(4)
            .glassBackground(Capsule())
            HStack(spacing: 8) {
                Spacer()
                roundButton("scope", "Go to the selected device") { focus(on: selected) }
                roundButton("arrow.up.left.and.arrow.down.right", "Show everything") {
                    withAnimation(.easeInOut(duration: 0.7)) { camera = .automatic }
                }
            }
            .frame(width: 158)
        }
    }

    private func roundButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
                .glassBackground(Circle())
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func choose(_ device: Device) {
        Haptic.tap()
        withAnimation(.snappy) { selected = device }
        focus(on: device)
    }

    private func focus(on device: Device) {
        let target: CLLocationCoordinate2D?
        var span: Double = 900
        switch device {
        case .phone:
            target = store.phone?.coordinate
            span = max(600, (store.phone?.accuracy ?? 100) * 6)
        case .mac:
            target = store.home
        }
        guard let target else { return }
        withAnimation(.easeInOut(duration: 0.8)) {
            camera = .camera(MapCamera(centerCoordinate: target, distance: span * 2.2, heading: 0, pitch: 45))
        }
    }

    private func isFresh(_ phone: FindMyStore.PhoneFix) -> Bool {
        now.timeIntervalSince(phone.at) < 15 * 60
    }

    // MARK: The floating panel

    // MARK: Indoors: the floor plan

    private var currentFloor: UUID? {
        floorID ?? locator.freshGuess?.floorID ?? locator.plan.floors.first?.id
    }

    private var indoorView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker("", selection: Binding(get: { currentFloor ?? UUID() }, set: { floorID = $0 })) {
                    ForEach(locator.plan.floors) { floor in
                        Text(floor.name + (locator.freshGuess?.floorID == floor.id ? " ●" : "")).tag(floor.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
                Spacer()
                if editingPlan {
                    Button { importPlan() } label: { Label("Import plan…", systemImage: "square.and.arrow.down") }
                    Button { addFloor() } label: { Label("Add floor", systemImage: "plus.square.on.square") }
                    Button { placingMac = true } label: { Label(placingMac ? "Click where the Mac is" : "Place this Mac", systemImage: "macmini") }
                }
                Toggle(isOn: $editingPlan) { Label(editingPlan ? "Done" : "Edit plan", systemImage: "pencil.and.ruler") }
                    .toggleStyle(.button)
                    .onChange(of: editingPlan) { _, on in if !on { placingMac = false } }
            }
            if let floor = currentFloor {
                HomePlanCanvas(floorID: floor, editing: editingPlan, selected: $selectedRoom, placingMac: $placingMac)
            }
            Text(editingPlan ? "Drag on the grid to draw a room. Click a room to name it; drag it to move, drag its corner to resize. Each square is about half a metre."
                             : "Rooms light up when your iPhone is in them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 376)
        .padding([.top, .trailing, .bottom], 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.window)
    }

    /// A plan saved as a .json file (the same shape as home-plan.json), e.g. one made from a real estate floor plan.
    private func importPlan() {
        let panel = NSOpenPanel()
        panel.title = "Import a floor plan"
        panel.allowedContentTypes = [.json]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try locator.importPlan(from: url)
            floorID = locator.plan.floors.first?.id
            selectedRoom = nil
            Haptic.done()
        } catch {
            let alert = NSAlert()
            alert.messageText = "That file isn't a floor plan Life Dashboard can read."
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func addFloor() {
        let names = ["Downstairs", "Upstairs", "Top floor", "Basement", "Garage"]
        let name = names.first { name in !locator.plan.floors.contains { $0.name == name } } ?? "Floor \(locator.plan.floors.count + 1)"
        let floor = HomePlan.Floor(name: name)
        locator.plan.floors.append(floor)
        floorID = floor.id
    }

    private func roomName(_ id: UUID) -> Binding<String> {
        Binding(get: { locator.plan.room(id)?.room.name ?? "" }, set: { value in
            for f in locator.plan.floors.indices {
                if let r = locator.plan.floors[f].rooms.firstIndex(where: { $0.id == id }) { locator.plan.floors[f].rooms[r].name = value }
            }
        })
    }

    private func setColor(_ id: UUID, _ color: Int) {
        for f in locator.plan.floors.indices {
            if let r = locator.plan.floors[f].rooms.firstIndex(where: { $0.id == id }) { locator.plan.floors[f].rooms[r].color = color }
        }
    }

    @ViewBuilder
    private var indoorPanel: some View {
        if editingPlan, let id = selectedRoom, let found = locator.plan.room(id) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Room").font(.headline)
                TextField("Name, e.g. Kitchen", text: roomName(id))
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 6) {
                    ForEach(HomePlan.palette.indices, id: \.self) { index in
                        Button { setColor(id, index) } label: {
                            Circle().fill(HomePlan.palette[index]).frame(width: 22, height: 22)
                                .overlay(Circle().stroke(Color.primary.opacity(found.room.color == index ? 0.8 : 0), lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Colour \(index + 1)")
                    }
                }
                LabeledContent("On", value: found.floor.name)
                LabeledContent("Taught", value: "\(locator.samples[id]?.count ?? 0) readings")
                HStack {
                    Button("Forget what it learned") { locator.forget(id) }
                        .disabled((locator.samples[id]?.count ?? 0) == 0)
                    Spacer()
                    Button("Delete room", role: .destructive) {
                        locator.removeRoom(id)
                        selectedRoom = nil
                    }
                }
                .font(.callout)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                if let guess = locator.freshGuess, let found = locator.plan.room(guess.roomID) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your iPhone is in").font(.callout).foregroundStyle(.secondary)
                        Text(found.room.name).font(.display(28))
                        Text(found.floor.name).foregroundStyle(.secondary)
                        ProgressView(value: guess.confidence)
                            .tint(HomePlan.tint(found.room.color))
                        Text("\(Int((guess.confidence * 100).rounded()))% sure · \(guess.at.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if guess.confidence < 0.55 {
                        Text("Two rooms look alike from where the Mac is. Teaching both again, from a few spots each, helps.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(locator.taughtRooms == 0 ? "Not taught yet" : "Not in the house")
                            .font(.title3.weight(.semibold))
                        Text(locator.taughtRooms == 0 ? "Draw your rooms, then teach them from your iPhone."
                                                     : "No signal from your iPhone in the last minute and a half.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Text("Setting up").font(.headline)
                step(1, "Edit plan, then drag on the grid to draw each room and name it. Add floors for upstairs.")
                step(2, "Place this Mac where it really sits.")
                step(3, "On your iPhone: More, Rooms. Stand in each room and tap Teach. Do each room twice, from different spots.")
                Divider()
                ForEach(locator.plan.floors) { floor in
                    if !floor.rooms.isEmpty {
                        Text(floor.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(floor.rooms) { room in
                            HStack {
                                Circle().fill(HomePlan.tint(room.color)).frame(width: 10, height: 10)
                                Text(room.name)
                                Spacer()
                                let count = locator.samples[room.id]?.count ?? 0
                                Text(count >= 3 ? "Taught" : "Not taught")
                                    .font(.caption)
                                    .foregroundStyle(count >= 3 ? Theme.good : .secondary)
                            }
                            .font(.callout)
                        }
                    }
                }
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Find My")
                    .font(.display(26))
                Text(store.phone == nil ? "Your iPhone and this Mac" : "Your devices, live")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Picker("", selection: $indoors) {
                Text("Outdoors").tag(false)
                Text("Indoors").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if indoors {
                ScrollView {
                    indoorPanel
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            } else {
                VStack(spacing: 6) {
                    deviceRow(.phone)
                    deviceRow(.mac)
                }

                Divider()

                ScrollView {
                    Group {
                        switch selected {
                        case .phone:
                            if let phone = store.phone { phoneDetail(phone) } else { setup }
                        case .mac:
                            macDetail
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(18)
        .frame(width: 340)
        .frame(maxHeight: 640, alignment: .top)
        .glassBackground(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.18), radius: 22, y: 8)
    }

    private func deviceRow(_ device: Device) -> some View {
        let isPhone = device == .phone
        let on = selected == device
        let color = isPhone ? Theme.ember : Theme.seriesA
        return Button {
            choose(device)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isPhone ? "iphone" : "macmini.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(color.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(isPhone ? "iPhone" : (Host.current().localizedName ?? "This Mac"))
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text(rowLine(device))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isPhone, let phone = store.phone {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(store.isHome ? "Home" : (store.distanceFromHome.map(FindMyStore.distance) ?? ""))
                            .font(.caption.weight(.semibold))
                        if let battery = phone.battery {
                            BatteryGlyph(level: battery, charging: phone.charging, compact: true)
                        }
                    }
                } else if !isPhone {
                    Text("Here").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(on ? color.opacity(0.14) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rowLine(_ device: Device) -> String {
        switch device {
        case .phone:
            guard let phone = store.phone else { return "Not sharing yet" }
            let place = (store.isHome ? locator.guessLine : nil) ?? store.suburb ?? store.whereLine
            return "\(place) · \(phone.at.formatted(.relative(presentation: .named)))"
        case .mac:
            return store.home == nil ? "Set your city in Settings to place it" : "Online · with you now"
        }
    }

    // MARK: Device pages

    private func phoneDetail(_ phone: FindMyStore.PhoneFix) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.address ?? store.whereLine)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let suburb = store.suburb, !suburb.isEmpty {
                    Text(suburb).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(isFresh(phone) ? Theme.good : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text("Updated \(phone.at.formatted(.relative(presentation: .named)))" +
                         (phone.accuracy > 100 ? " · within \(FindMyStore.distance(phone.accuracy))" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                stat(phone.battery.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                     phone.charging ? "Charging" : "Battery",
                     phone.charging ? "battery.100percent.bolt" : "battery.75percent",
                     (phone.battery ?? 1) < 0.2 && !phone.charging ? Theme.warn : Theme.good)
                stat(store.isHome ? "Home" : (store.distanceFromHome.map(FindMyStore.distance) ?? "–"),
                     "From home", "house.fill", Theme.seriesA)
                stat(store.driveTime.map(FindMyStore.duration) ?? (store.isHome ? "–" : "…"),
                     "Drive", "car.fill", Theme.ember)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                action(store.ringing ? "Ringing…" : "Play Sound", "speaker.wave.3.fill", Theme.ember) { store.ringPhone() }
                    .disabled(store.ringing)
                action("Directions", "arrow.triangle.turn.up.right.diamond.fill", Theme.seriesA) { store.directions() }
                action("Centre map", "scope", Theme.good) { focus(on: .phone) }
                action("Copy link", "link", .gray) { store.copyLink() }
            }

            if let note = store.ringNote {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Today").font(.headline)
                    Spacer()
                    Toggle("Trail", isOn: $showTrail)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                if store.trail.count > 1 {
                    ForEach(store.trail.suffix(6).reversed()) { fix in
                        HStack(spacing: 10) {
                            Circle().stroke(Theme.ember, lineWidth: 2).frame(width: 9, height: 9)
                            Text(fix.at.formatted(date: .omitted, time: .shortened))
                                .font(.callout.monospacedDigit())
                            Spacer()
                            if let home = store.home {
                                let metres = fix.location.distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude))
                                Text(metres < 150 ? "Home" : FindMyStore.distance(metres) + " away")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.7)) {
                                camera = .camera(MapCamera(centerCoordinate: fix.coordinate, distance: 1500, heading: 0, pitch: 40))
                            }
                        }
                    }
                    Button("Clear today's trail") { store.clearTrail() }
                        .buttonStyle(.link)
                        .font(.caption)
                } else {
                    Text("Places your iPhone goes today show here and as a dotted trail on the map.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                Task { _ = await MacActions.openApp("Find My") }
            } label: {
                Label("AirTags and people: open Apple's Find My", systemImage: "arrow.up.forward.app")
                    .font(.caption)
            }
            .buttonStyle(.link)
        }
    }

    private var macDetail: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Host.current().localizedName ?? "This Mac")
                    .font(.title2.weight(.semibold))
                Text(store.home == nil ? "Its place comes from your city in Settings, Weather." : "At home, where Life Dashboard is running.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                stat("Online", "Status", "checkmark.circle.fill", Theme.good)
                stat(TapIn.shared.state == .away ? "Away" : "Home", "Tap In", "sensor.tag.radiowaves.forward.fill", Theme.seriesA)
            }
            action("Centre map", "scope", Theme.seriesA) { focus(on: .mac) }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Put your iPhone on the map")
                .font(.title3.weight(.semibold))
            step(1, "Open Life Dashboard on your iPhone.")
            step(2, "More, Find My: Share this iPhone's location with your Mac.")
            step(3, "Allow location Always, so it keeps up when the app is closed.")
            Text("Your location goes only to this Mac, sealed with your pairing key.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.ember.opacity(0.15)))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stat(_ value: String, _ label: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.stat(17))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func action(_ title: String, _ symbol: String, _ color: Color, run: @escaping () -> Void) -> some View {
        ActionTile(title: title, symbol: symbol, color: color, run: run)
    }
}

// MARK: - Pieces

private struct ActionTile: View {
    let title: String
    let symbol: String
    let color: Color
    let run: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button {
            Haptic.tap()
            run()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color.gradient, in: Circle())
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.09 : 0.05)))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct DevicePin: View {
    let symbol: String
    let color: Color
    let pulsing: Bool
    let chosen: Bool
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if pulsing {
                    Circle()
                        .fill(color.opacity(0.3))
                        .frame(width: 64, height: 64)
                        .scaleEffect(pulse ? 1.3 : 0.7)
                        .opacity(pulse ? 0 : 1)
                }
                Circle()
                    .fill(.white)
                    .frame(width: chosen ? 50 : 44, height: chosen ? 50 : 44)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                Circle()
                    .fill(color.gradient)
                    .frame(width: chosen ? 42 : 36, height: chosen ? 42 : 36)
                Image(systemName: symbol)
                    .font(.system(size: chosen ? 19 : 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Triangle()
                .fill(.white)
                .frame(width: 12, height: 8)
                .offset(y: -2)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: chosen)
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct BatteryGlyph: View {
    let level: Double
    let charging: Bool
    var compact = false

    private var color: Color { charging ? Theme.good : (level < 0.2 ? Theme.warn : .primary) }

    var body: some View {
        HStack(spacing: 3) {
            if compact {
                Text("\(Int((level * 100).rounded()))%")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .strokeBorder(Color.primary.opacity(0.45), lineWidth: 1)
                        .frame(width: 22, height: 11)
                    RoundedRectangle(cornerRadius: 1.2)
                        .fill(color)
                        .frame(width: max(2, 18 * level), height: 7)
                        .padding(.leading, 2)
                    if charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 7, weight: .bold))
                            .frame(width: 22)
                    }
                }
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.primary.opacity(0.45))
                    .frame(width: 1.5, height: 4)
            }
        }
    }
}
