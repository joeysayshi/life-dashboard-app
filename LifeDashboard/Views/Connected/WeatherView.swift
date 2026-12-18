import SwiftUI

/// Weather (sidebar, Today): the whole forecast, like a weather app. Now, rain in the next two
/// hours, 48 hours, 10 days, UV, wind, air quality and sunrise, for home and any places you add.
struct WeatherView: View {
    @ObservedObject private var weather = WeatherDetail.shared
    @State private var placeID: String?
    @State private var search = ""
    @State private var results: [PlaceResult] = []
    @State private var adding = false
    @State private var tomorrow = false
    @AppStorage("weather.threshold") private var threshold = 2.0
    @AppStorage("weather.feels") private var useFeels = false

    private var places: [WeatherPlace] { weather.allPlaces }
    private var place: WeatherPlace? { places.first { $0.id == placeID } ?? places.first }
    private var full: WeatherFull? { place.flatMap { weather.forecasts[$0.id] } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                PageHeader("Weather", subtitle: place?.name ?? "Choose your city in Settings") {
                    HStack(spacing: 8) {
                        if places.count > 1 {
                            Picker("", selection: Binding(get: { place?.id ?? "" }, set: { placeID = $0 })) {
                                ForEach(places) { Text($0.name).tag($0.id) }
                            }
                            .labelsHidden()
                            .frame(width: 180)
                        }
                        Button { adding.toggle() } label: { Label("Add place", systemImage: "plus") }
                            .popover(isPresented: $adding) { addPopover }
                        Button {
                            Task { if let place { await weather.load(place, force: true) } }
                        } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh")
                    }
                }
                if places.isEmpty {
                    Surface { Text("Set your city in Settings, under Weather, and the full forecast shows here.").foregroundStyle(.secondary) }
                } else if let full {
                    lazy(full)
                    hero(full)
                    if let rain = full.rainSoon { banner(rain) }
                    hourly(full)
                    HStack(alignment: .top, spacing: Theme.gap) {
                        tenDays(full)
                        details(full)
                            .frame(width: 330)
                    }
                    if places.count > 1 { otherPlaces }
                } else {
                    Surface {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(place.flatMap { weather.problems[$0.id] } ?? "Getting the forecast…").foregroundStyle(.secondary)
                            if place.flatMap({ weather.problems[$0.id] }) != nil {
                                Button("Try again") { Task { if let place { await weather.load(place, force: true) } } }
                            }
                        }
                    }
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1080, alignment: .topLeading)
        }
        .pageBackground()
        .task(id: place?.id) { if let place { await weather.load(place) } }
        .task {
            // Keep it fresh while open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
                if let place { await weather.load(place, force: true) }
            }
        }
    }

    /// Colder or warmer than yesterday (or tomorrow than today), big, like Lazy Weather.
    private func lazy(_ w: WeatherFull) -> some View {
        let today = w.days.first
        let next = w.days.dropFirst().first
        let todayHigh = (useFeels ? today?.feelsHigh : today?.high) ?? w.temp
        let before = tomorrow ? todayHigh : ((useFeels ? w.yesterdayFeelsHigh : w.yesterdayHigh) ?? todayHigh)
        let day = tomorrow ? ((useFeels ? next?.feelsHigh : next?.high) ?? todayHigh) : todayHigh
        let way = TempCompare.way(day, than: before, threshold: threshold)
        let tint: Color = way == .warmer ? Theme.ember : (way == .colder ? Color(light: 0x2A78D6, dark: 0x4C9BF0) : .secondary)
        let shown = tomorrow ? next : today
        let change = Int((day - before).rounded())
        return VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $tomorrow) {
                Text("Today").tag(false)
                Text("Tomorrow").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Image(systemName: way == .warmer ? "arrow.up.circle.fill" : (way == .colder ? "arrow.down.circle.fill" : "equal.circle.fill"))
                    .font(.system(size: 44))
                    .foregroundStyle(tint)
                Text(TempCompare.headline(way, than: tomorrow ? "today" : "yesterday"))
                    .font(.display(44, weight: .bold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            Text("\(change > 0 ? "+" : "")\(change)° · \(unit(day)) \(tomorrow ? "tomorrow" : "today"), \(unit(before)) \(tomorrow ? "today" : "yesterday")\(useFeels ? " (feels like)" : "")")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(TempCompare.nudge(way, high: day, rain: shown?.rainChance, uv: shown?.uv, fahrenheit: w.fahrenheit))
                .font(.title3.weight(.semibold))
            HStack(spacing: 14) {
                Toggle("Use feels like", isOn: $useFeels)
                Stepper("Counts as a change from \(Int(threshold))°", value: $threshold, in: 1...6)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .controlSize(.small)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(tint.opacity(0.10)))
        .animation(.snappy, value: tomorrow)
    }

    private func unit(_ value: Double) -> String { "\(Int(value.rounded()))°" }

    private var heroColors: [Color] {
        guard let full else { return [Theme.seriesA, Theme.seriesA] }
        if !full.isDay { return [Color(light: 0x1B2A4A, dark: 0x101A30), Color(light: 0x3A3F7A, dark: 0x262A55)] }
        switch full.code {
        case 0, 1: return [Color(light: 0x2A78D6, dark: 0x1F5FAE), Color(light: 0x5BB0F0, dark: 0x3B86C9)]
        case 2, 3, 45, 48: return [Color(light: 0x5F6E82, dark: 0x3C4656), Color(light: 0x8E9BAD, dark: 0x5B6677)]
        case 95...99: return [Color(light: 0x3A3550, dark: 0x262236), Color(light: 0x5E5878, dark: 0x403B57)]
        default: return [Color(light: 0x41618A, dark: 0x2A4262), Color(light: 0x6E8DB3, dark: 0x4A6688)]
        }
    }

    private func hero(_ w: WeatherFull) -> some View {
        HStack(alignment: .center, spacing: 24) {
            Image(systemName: WeatherCode.symbol(w.code, isDay: w.isDay))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 64))
            VStack(alignment: .leading, spacing: 4) {
                Text(unit(w.temp)).font(.stat(64, weight: .medium))
                Text("\(WeatherCode.text(w.code)) · feels like \(unit(w.feelsLike))")
                    .font(.title3)
                if let today = w.days.first {
                    Text("High \(unit(today.high))  Low \(unit(today.low))").font(.callout).opacity(0.85)
                }
            }
            Spacer()
            Text(w.summary)
                .font(.callout)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 340, alignment: .trailing)
                .opacity(0.9)
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(LinearGradient(colors: heroColors, startPoint: .topLeading, endPoint: .bottomTrailing)))
    }

    private func banner(_ text: String) -> some View {
        Label(text, systemImage: "cloud.rain.fill")
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassBackground(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func hourly(_ w: WeatherFull) -> some View {
        Panel("Next 48 hours") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(w.hours.enumerated()), id: \.element.id) { index, hour in
                        VStack(spacing: 6) {
                            Text(index == 0 ? "Now" : hour.time.formatted(.dateTime.hour()))
                                .font(.caption.weight(index == 0 ? .bold : .regular))
                                .foregroundStyle(.secondary)
                            Image(systemName: WeatherCode.symbol(hour.code, isDay: hour.isDay))
                                .symbolRenderingMode(.multicolor)
                                .font(.title3)
                                .frame(height: 24)
                            Text(unit(hour.temp)).font(.stat(15))
                            Text((hour.rainChance ?? 0) >= 20 ? "\(hour.rainChance!)%" : " ")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.seriesA)
                        }
                        .frame(width: 50)
                        .padding(.vertical, 6)
                        .background(index == 0 ? RoundedRectangle(cornerRadius: 10).fill(Theme.track.opacity(0.5)) : nil)
                    }
                }
            }
        }
    }

    private func tenDays(_ w: WeatherFull) -> some View {
        let lowest = w.days.map(\.low).min() ?? 0
        let highest = w.days.map(\.high).max() ?? 1
        return Panel("10 days") {
            VStack(spacing: 8) {
                ForEach(Array(w.days.enumerated()), id: \.element.id) { index, day in
                    HStack(spacing: 12) {
                        Text(index == 0 ? "Today" : day.time.formatted(.dateTime.weekday(.abbreviated)))
                            .frame(width: 52, alignment: .leading)
                            .font(.callout.weight(index == 0 ? .semibold : .regular))
                        Image(systemName: WeatherCode.symbol(day.code))
                            .symbolRenderingMode(.multicolor)
                            .frame(width: 26)
                        Text((day.rainChance ?? 0) >= 20 ? "\(day.rainChance!)%" : "")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.seriesA)
                            .frame(width: 36, alignment: .leading)
                        Text(unit(day.low)).font(.stat(14)).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        TempRange(low: day.low, high: day.high, lowest: lowest, highest: highest,
                                  now: index == 0 ? w.temp : nil)
                            .frame(height: 6)
                        Text(unit(day.high)).font(.stat(14)).frame(width: 36, alignment: .leading)
                    }
                }
            }
        }
    }

    private func details(_ w: WeatherFull) -> some View {
        let today = w.days.first
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            tile("UV index", "sun.max", w.uv.map { "\(Int($0.rounded()))" } ?? "–", uvText(w.uv))
            tile("Air quality", "aqi.medium", w.airQuality.map(String.init) ?? "–", w.airText ?? "")
            tile("Wind", "wind", w.wind.map { "\(Int($0.rounded())) km/h" } ?? "–",
                 [w.windText, w.gusts.map { "gusts \(Int($0.rounded()))" }].compactMap { $0 }.joined(separator: ", "))
            tile("Humidity", "humidity", w.humidity.map { "\($0)%" } ?? "–", w.dewPoint.map { "Dew point \(unit($0))" } ?? "")
            tile("Rain today", "drop", today?.rain.map { String(format: "%.1f mm", $0) } ?? "–",
                 today?.rainChance.map { "\($0)% chance" } ?? "")
            tile("Feels like", "thermometer.medium", unit(w.feelsLike),
                 abs(w.feelsLike - w.temp) < 2 ? "Same as it is" : (w.feelsLike < w.temp ? "Wind makes it cooler" : "Humidity makes it warmer"))
            tile("Visibility", "eye", w.visibility.map { $0 >= 1000 ? "\(Int($0 / 1000)) km" : "\(Int($0)) m" } ?? "–", "")
            tile("Pressure", "gauge.with.dots.needle.50percent", w.pressure.map { "\(Int($0.rounded())) hPa" } ?? "–",
                 w.cloud.map { "\($0)% cloud" } ?? "")
            tile("Sunrise", "sunrise", today?.sunrise?.formatted(date: .omitted, time: .shortened) ?? "–", "")
            tile("Sunset", "sunset", today?.sunset?.formatted(date: .omitted, time: .shortened) ?? "–",
                 daylight(today))
        }
    }

    private func uvText(_ uv: Double?) -> String {
        guard let uv else { return "" }
        switch uv {
        case ..<3: return "Low"
        case ..<6: return "Moderate"
        case ..<8: return "High"
        case ..<11: return "Very high"
        default: return "Extreme"
        }
    }

    private func daylight(_ day: WeatherDay?) -> String {
        guard let rise = day?.sunrise, let set = day?.sunset else { return "" }
        let minutes = Int(set.timeIntervalSince(rise) / 60)
        return "\(minutes / 60)h \(minutes % 60)m of daylight"
    }

    private func tile(_ title: String, _ symbol: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title.uppercased(), systemImage: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value).font(.stat(20))
            Text(note.isEmpty ? " " : note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .cardBackground()
    }

    private var otherPlaces: some View {
        Panel("Your places") {
            VStack(spacing: 6) {
                ForEach(places) { p in
                    HStack {
                        Button { placeID = p.id } label: {
                            HStack {
                                Text(p.name).font(.callout.weight(p.id == place?.id ? .semibold : .regular))
                                Spacer()
                                if let f = weather.forecasts[p.id] {
                                    Image(systemName: WeatherCode.symbol(f.code, isDay: f.isDay)).symbolRenderingMode(.multicolor)
                                    Text(unit(f.temp)).font(.stat(15))
                                    if let today = f.days.first {
                                        Text("\(unit(today.high)) / \(unit(today.low))").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if weather.places.contains(p) {
                            Button { weather.remove(p) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help("Remove \(p.name)")
                        }
                    }
                }
            }
        }
        .task { for p in places { await weather.load(p) } }
    }

    private var addPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("City", text: $search)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { results = (try? await WeatherService.shared.lookUp(search)) ?? [] } }
            ForEach(results) { result in
                Button(result.label) {
                    weather.add(result)
                    placeID = WeatherPlace(name: result.name, latitude: result.latitude, longitude: result.longitude).id
                    adding = false
                    search = ""
                    results = []
                }
                .buttonStyle(.borderless)
            }
            if results.isEmpty {
                Text("Type a city and press Return.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// The low-to-high bar on each day, against the whole week's range, with a dot for now.
private struct TempRange: View {
    var low: Double
    var high: Double
    var lowest: Double
    var highest: Double
    var now: Double?

    var body: some View {
        GeometryReader { geo in
            let span = max(highest - lowest, 1)
            let start = (low - lowest) / span * geo.size.width
            let end = (high - lowest) / span * geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(LinearGradient(colors: [Color(light: 0x3BB7CB, dark: 0x4CC6D9), Theme.ember], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(end - start, 6))
                    .offset(x: start)
                if let now {
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 1))
                        .frame(width: 8, height: 8)
                        .offset(x: min(max((now - lowest) / span * geo.size.width - 4, 0), geo.size.width - 8))
                }
            }
        }
    }
}
