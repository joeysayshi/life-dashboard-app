import SwiftUI
import MapKit

/// More, Parcels: your deliveries, kept and checked by the Mac (Services/Parcels.swift there).
/// Laid out like the Parcel app: a Deliveries list, and a page per parcel with its steps and a map.
struct ParcelsScreen: View {
    @State private var data: ParcelsDTO?
    @State private var problem: String?
    @State private var adding = false
    @State private var search = ""
    @State private var showDelivered = false

    private func matches(_ p: ParcelDTO) -> Bool {
        search.isEmpty || p.title.localizedCaseInsensitiveContains(search) || p.number.localizedCaseInsensitiveContains(search)
            || p.carrier.localizedCaseInsensitiveContains(search)
    }
    private var active: [ParcelDTO] { data?.parcels.filter { !$0.archived && matches($0) } ?? [] }
    private var delivered: [ParcelDTO] { data?.parcels.filter { $0.archived && matches($0) } ?? [] }

    var body: some View {
        List {
            ConnectionStrip()
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if let data, !data.online {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Check deliveries online?").font(.headline)
                    Text("The Mac opens each carrier's tracking page in the background and reads where your parcel is up to. That sends the tracking number to the carrier.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Turn on") { Task { await call("parcels.online", ["on": .bool(true)]) } }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 6)
            }
            if let problem {
                Text(problem).font(.subheadline).foregroundStyle(Palette.warn)
            }
            if data == nil && problem == nil {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if active.isEmpty && delivered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "shippingbox").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("No deliveries yet").font(.headline)
                    Text("Tap + to add a tracking number.").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .listRowSeparator(.hidden)
            }
            ForEach(active) { parcel in
                NavigationLink {
                    detail(parcel)
                } label: { ParcelRow(parcel: parcel) }
            }
            if !delivered.isEmpty {
                Section {
                    if showDelivered {
                        ForEach(delivered) { parcel in
                            NavigationLink {
                                detail(parcel)
                            } label: { ParcelRow(parcel: parcel) }
                        }
                    }
                } header: {
                    Button {
                        withAnimation { showDelivered.toggle() }
                    } label: {
                        HStack {
                            Text("Delivered (\(delivered.count))")
                            Spacer()
                            Image(systemName: showDelivered ? "chevron.up" : "chevron.down")
                        }
                    }
                }
            }
            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .pageWash()
        .navigationTitle("Deliveries")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: "Search deliveries")
        .refreshable { await call("parcels.refresh", [:], timeout: 180) }
        .task { await call("parcels.get", [:]) }
        .overlay(alignment: .bottomTrailing) {
            Button {
                Haptics.tap()
                adding = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 62, height: 62)
                    .background(Circle().fill(Palette.ember))
                    .shadow(color: Palette.ember.opacity(0.4), radius: 10, y: 4)
            }
            .padding(24)
            .accessibilityLabel("Add a delivery")
        }
        .sheet(isPresented: $adding) {
            AddParcelSheet { number, title, carrier in
                await call("parcels.add", ["number": .string(number), "title": .string(title), "carrier": .string(carrier)], timeout: 60)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func detail(_ parcel: ParcelDTO) -> some View {
        ParcelDetail(parcel: parcel, online: data?.online ?? false,
                     run: { method, params in await call(method, params, timeout: method == "parcels.refresh" ? 120 : 30) },
                     current: { id in data?.parcels.first { $0.id == id } })
    }

    @discardableResult
    private func call(_ method: String, _ params: [String: JSONValue], timeout: TimeInterval = 30) async -> Bool {
        do {
            data = try await LinkClient.shared.call(method, params, as: ParcelsDTO.self, timeout: method == "parcels.get" ? 12 : timeout)
            problem = nil
            return true
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach the Mac."
            return false
        }
    }
}

// MARK: - Row

private struct ParcelRow: View {
    var parcel: ParcelDTO

    var body: some View {
        let info = CarrierGuess.carrier(ParcelLook.carrierID(parcel.carrier))
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: ParcelLook.symbol(parcel.status))
                .font(.system(size: 30))
                .foregroundStyle(parcel.status == "delivered" ? Palette.good : Color(rgb: info.color))
                .frame(width: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(parcel.title).font(.headline).lineLimit(1)
                Text(parcel.events.first?.text ?? parcel.statusText ?? parcel.statusTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(ParcelLook.deliveryLine(parcel))
                    .font(.subheadline)
                    .foregroundStyle(parcel.status == "delivered" ? Palette.good : .secondary)
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Detail

private struct ParcelDetail: View {
    var parcel: ParcelDTO
    var online: Bool
    var run: (String, [String: JSONValue]) async -> Bool
    var current: (String) -> ParcelDTO?

    @State private var shown: ParcelDTO?
    @State private var renaming = false
    @State private var newName = ""
    @State private var busy = false
    @State private var copied = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    private var p: ParcelDTO { shown ?? parcel }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(p.title)
                    .font(.system(size: 34, weight: .bold))
                    .padding(.bottom, 6)
                HStack(alignment: .firstTextBaseline) {
                    Button {
                        UIPasteboard.general.string = p.number
                        Haptics.tap()
                        copied = true
                    } label: {
                        Text(copied ? "Copied" : p.number)
                            .font(.system(.body, design: .monospaced).weight(.medium))
                            .foregroundStyle(Palette.warn)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    Spacer(minLength: 8)
                    Text(p.carrier).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.bottom, 14)
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: ParcelLook.symbol(p.status))
                        .foregroundStyle(p.status == "delivered" ? Palette.good : Palette.ember)
                    Text(ParcelLook.deliveryLine(p))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if busy { ProgressView() }
                }
                .padding(.vertical, 12)
                Divider()
                if let problem = p.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Palette.warn)
                        .padding(.vertical, 12)
                    Divider()
                }
                if p.events.isEmpty {
                    Text(online ? "No steps yet. Pull down to check now." : "Turn on online checking on the Deliveries list to see each step.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 16)
                }
                ForEach(Array(p.events.enumerated()), id: \.offset) { _, event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ParcelLook.when(event.when)).font(.subheadline)
                        if let place = event.place, !place.isEmpty {
                            Text(place.uppercased()).font(.title3).foregroundStyle(.secondary)
                        }
                        Text(event.text).font(.title3.weight(.semibold))
                    }
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                }
                if online && p.events.contains(where: { !($0.place ?? "").isEmpty }) {
                    ParcelMap(parcel: p)
                        .frame(height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .padding(.top, 24)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let link = p.link, let url = URL(string: link) {
                    Button { openURL(url) } label: { Image(systemName: "safari") }
                        .accessibilityLabel("Open on \(p.carrier)")
                }
                Menu {
                    if online {
                        Button { Task { await refresh() } } label: { Label("Check now", systemImage: "arrow.clockwise") }
                    }
                    Button {
                        UIPasteboard.general.string = p.number
                    } label: { Label("Copy number", systemImage: "doc.on.doc") }
                    Button {
                        newName = p.title
                        renaming = true
                    } label: { Label("Rename", systemImage: "pencil") }
                    Button {
                        Task { busy = true; _ = await run("parcels.archive", ["id": .string(p.id)]); shown = current(p.id); busy = false }
                    } label: { Label(p.archived ? "Move back to Deliveries" : "Mark as delivered", systemImage: "checkmark.seal") }
                    Button(role: .destructive) {
                        Task { _ = await run("parcels.remove", ["id": .string(p.id)]); dismiss() }
                    } label: { Label("Delete", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis") }
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                Task { _ = await run("parcels.rename", ["id": .string(p.id), "title": .string(newName)]); shown = current(p.id) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { shown = current(parcel.id) ?? parcel }
    }

    private func refresh() async {
        busy = true
        _ = await run("parcels.refresh", ["id": .string(p.id)])
        shown = current(p.id)
        busy = false
    }
}

// MARK: - Map

/// Where each step happened (looked up by place name with Apple Maps), joined by a dashed line,
/// with the truck at the latest one.
private struct ParcelMap: View {
    var parcel: ParcelDTO
    @State private var points: [CLLocationCoordinate2D] = []
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            if points.count > 1 {
                MapPolyline(coordinates: points)
                    .stroke(Palette.warn, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [10, 10]))
            }
            if let last = points.last {
                Annotation("", coordinate: last) {
                    Image(systemName: parcel.status == "delivered" ? "checkmark" : "box.truck.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(parcel.status == "delivered" ? Palette.good : Palette.warn))
                        .shadow(radius: 4)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .task(id: parcel.events.map(\.text).joined()) { await locate() }
    }

    private func locate() async {
        // Oldest step first, one point per place.
        var names: [String] = []
        for event in parcel.events.reversed() {
            if let place = event.place?.trimmingCharacters(in: .whitespaces), !place.isEmpty, names.last != place { names.append(place) }
        }
        var found: [CLLocationCoordinate2D] = []
        for name in names.suffix(8) {
            if let point = await ParcelPlaces.shared.coordinate(for: name) { found.append(point) }
        }
        points = found
        guard let last = found.last else { return }
        let lats = found.map(\.latitude), lons = found.map(\.longitude)
        let span = MKCoordinateSpan(latitudeDelta: max((lats.max()! - lats.min()!) * 1.6, 2.5),
                                    longitudeDelta: max((lons.max()! - lons.min()!) * 1.6, 2.5))
        let center = found.count > 1
            ? CLLocationCoordinate2D(latitude: (lats.max()! + lats.min()!) / 2, longitude: (lons.max()! + lons.min()!) / 2)
            : last
        position = .region(MKCoordinateRegion(center: center, span: span))
    }
}

/// Place names to map points, remembered so each town is only looked up once.
@MainActor
final class ParcelPlaces {
    static let shared = ParcelPlaces()
    private var cache: [String: CLLocationCoordinate2D] = [:]
    private var misses = Set<String>()

    func coordinate(for name: String) async -> CLLocationCoordinate2D? {
        let key = name.uppercased()
        if let hit = cache[key] { return hit }
        if misses.contains(key) { return nil }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = name
        request.resultTypes = .address
        if let response = try? await MKLocalSearch(request: request).start(),
           let item = response.mapItems.first {
            let point = item.placemark.coordinate
            cache[key] = point
            return point
        }
        misses.insert(key)
        return nil
    }
}

// MARK: - Add

private struct AddParcelSheet: View {
    var add: (String, String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    @State private var title = ""
    @State private var picked: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Tracking number", text: $number)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                            .focused($focused)
                        Button {
                            if let text = UIPasteboard.general.string { number = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                        } label: { Image(systemName: "doc.on.clipboard") }
                    }
                    TextField("Name (optional)", text: $title)
                }
                if CarrierGuess.clean(number).count >= 6 {
                    Section { detected }
                }
            }
            .navigationTitle("Add Delivery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Add") {
                            busy = true
                            Task {
                                let ok = await add(number, title, picked ?? CarrierGuess.best(number).id)
                                busy = false
                                if ok { dismiss() }
                            }
                        }
                        .disabled(CarrierGuess.clean(number).count < 6)
                    }
                }
            }
            .onAppear { focused = true }
            .onChange(of: number) { _, _ in picked = nil }
        }
    }

    private var detected: some View {
        let options = CarrierGuess.candidates(number)
        let chosen = picked.map(CarrierGuess.carrier) ?? CarrierGuess.best(number)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text(chosen.mark)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(Color(rgb: chosen.color).gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(picked == nil ? (options.isEmpty ? "COULDN'T TELL" : "DETECTED") : "YOU PICKED")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(chosen.name).font(.title2.weight(.bold))
                    if let origin = CarrierGuess.origin(number) {
                        Text(origin).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options.filter { $0.id != chosen.id }.prefix(4)) { other in
                        Button(other.name) { picked = other.id }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Menu("Other…") {
                        ForEach(CarrierGuess.all) { option in Button(option.name) { picked = option.id } }
                    }
                    .controlSize(.small)
                }
            }
        }
        .animation(.snappy, value: chosen.id)
    }
}

// MARK: - Words and pictures

enum ParcelLook {
    static func carrierID(_ name: String) -> String {
        CarrierGuess.all.first { $0.name == name }?.id ?? "other"
    }

    static func symbol(_ status: String) -> String {
        switch status {
        case "ordered": return "tag.fill"
        case "transit", "out": return "box.truck.fill"
        case "ready": return "building.2.fill"
        case "delivered": return "checkmark.seal.fill"
        case "problem": return "exclamationmark.triangle.fill"
        default: return "shippingbox.fill"
        }
    }

    /// "Delivery by: Tomorrow", "Delivered", "Out for delivery".
    static func deliveryLine(_ p: ParcelDTO) -> String {
        switch p.status {
        case "delivered": return "Delivered"
        case "ready": return "Ready to collect"
        case "out": return "Out for delivery"
        default:
            if let expected = p.expected, !expected.isEmpty { return "Delivery by: \(friendlyDay(expected))" }
            return p.statusTitle
        }
    }

    private static let au = Locale(identifier: "en_AU")

    /// "Monday 16 November" → "Tomorrow" (or a weekday this week, or "16 Nov").
    static func friendlyDay(_ text: String) -> String {
        guard let date = parseDay(text) else { return text }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: date).day ?? 99
        let formatter = DateFormatter()
        formatter.locale = au
        formatter.dateFormat = (0..<7).contains(days) ? "EEEE" : "d MMM"
        return formatter.string(from: date)
    }

    private static func parseDay(_ text: String) -> Date? {
        let cleaned = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date())
        for format in ["EEEE d MMMM yyyy", "EEEE d MMMM", "EEE d MMM", "d MMMM", "d MMM", "EEEE MMMM d", "MMMM d", "d/M/yyyy"] {
            formatter.dateFormat = format
            guard var date = formatter.date(from: cleaned) else { continue }
            if !format.contains("yyyy") {
                var parts = calendar.dateComponents([.month, .day], from: date)
                parts.year = year
                date = calendar.date(from: parts) ?? date
                if date < Date().addingTimeInterval(-60 * 86_400) {
                    parts.year = year + 1
                    date = calendar.date(from: parts) ?? date
                }
            }
            return date
        }
        return nil
    }

    /// "Sun 15 Nov, 9.40am" → "Today, 09:40"; "Fri 13 Nov, 3.38pm" → "Friday 15:38".
    static func when(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: ":")
            .replacingOccurrences(of: "am", with: " AM").replacingOccurrences(of: "pm", with: " PM")
            .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date())
        for format in ["EEE d MMM h:mm a", "EEEE d MMMM h:mm a", "EEE d MMM yyyy h:mm a", "d MMM yyyy h:mm a", "d/M/yyyy h:mm a", "EEE d MMM HH:mm"] {
            formatter.dateFormat = format
            guard var date = formatter.date(from: cleaned) else { continue }
            if !format.contains("yyyy") {
                var parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
                parts.year = year
                date = calendar.date(from: parts) ?? date
                if date > Date().addingTimeInterval(30 * 86_400) {
                    parts.year = year - 1
                    date = calendar.date(from: parts) ?? date
                }
            }
            let out = DateFormatter()
            out.locale = au
            if calendar.isDateInToday(date) { out.dateFormat = "'Today,' HH:mm" }
            else if calendar.isDateInYesterday(date) { out.dateFormat = "'Yesterday,' HH:mm" }
            else if abs(date.timeIntervalSinceNow) < 6 * 86_400 { out.dateFormat = "EEEE HH:mm" }
            else { out.dateFormat = "d MMM, HH:mm" }
            return out.string(from: date)
        }
        return text
    }
}

extension Color {
    /// A colour from 0xRRGGBB.
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}
