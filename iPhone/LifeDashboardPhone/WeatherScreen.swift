import SwiftUI

/// More, Weather: the full forecast for home and your other places, worked out on the Mac.
struct WeatherScreen: View {
    @AppStorage("weather.place") private var placeIndex = 0
    @State private var data: ForecastDTO?
    @State private var problem: String?
    @State private var tomorrow = false
    @AppStorage("weather.threshold") private var threshold = 2.0
    @AppStorage("weather.feels") private var useFeels = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                if let data {
                    if data.places.count > 1 {
                        Picker("Place", selection: $placeIndex) {
                            ForEach(Array(data.places.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                        }
                        .pickerStyle(.segmented)
                    }
                    lazy(data)
                    hero(data)
                    if let rain = data.rainSoon {
                        Label(rain, systemImage: "cloud.rain.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .glassCard(16)
                    }
                    hours(data)
                    days(data)
                    details(data)
                } else if let problem {
                    Text(problem).font(.subheadline).foregroundStyle(Palette.warn).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }.buttonStyle(.bordered)
                } else {
                    ProgressView().padding(40)
                }
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Weather")
        .refreshable { await load() }
        .task(id: placeIndex) { await load() }
    }

    private func load() async {
        do {
            data = try await LinkClient.shared.call("weather.get", ["place": .number(Double(placeIndex))], as: ForecastDTO.self, timeout: 100)
            problem = nil
        } catch LinkFailure.alreadyDone {
            // The Mac finished after this phone stopped waiting: ask again, it has the answer ready now.
            if let again = try? await LinkClient.shared.call("weather.get", ["place": .number(Double(placeIndex))], as: ForecastDTO.self, timeout: 30) {
                data = again
                problem = nil
            } else {
                problem = "The Mac is still getting the weather. Try again in a moment."
            }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach the Mac."
        }
    }

    private func lazy(_ w: ForecastDTO) -> some View {
        let today = w.days.first
        let next = w.days.dropFirst().first
        let todayHigh = (useFeels ? today?.feelsHigh : today?.high) ?? w.temp
        let before = tomorrow ? todayHigh : ((useFeels ? w.yesterdayFeelsHigh : w.yesterdayHigh) ?? todayHigh)
        let day = tomorrow ? ((useFeels ? next?.feelsHigh : next?.high) ?? todayHigh) : todayHigh
        let way = TempCompare.way(day, than: before, threshold: threshold)
        let tint: Color = way == .warmer ? Palette.ember : (way == .colder ? Palette.water : .secondary)
        let shown = tomorrow ? next : today
        let change = Int((day - before).rounded())
        return VStack(spacing: 10) {
            Image(systemName: way == .warmer ? "arrow.up.circle.fill" : (way == .colder ? "arrow.down.circle.fill" : "equal.circle.fill"))
                .font(.system(size: 54))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
            Text(TempCompare.headline(way, than: tomorrow ? "today" : "yesterday"))
                .font(.display(34, weight: .bold))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
            Text("\(change > 0 ? "+" : "")\(change)° · \(t(day)) vs \(t(before))\(useFeels ? " feels like" : "")")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(TempCompare.nudge(way, high: day, rain: shown?.rainChance, uv: shown?.uv, fahrenheit: w.fahrenheit))
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Picker("", selection: $tomorrow) {
                Text("Today").tag(false)
                Text("Tomorrow").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.top, 4)
            Toggle("Use feels like", isOn: $useFeels).font(.footnote)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(tint.opacity(0.12)))
        // Swipe left for tomorrow, right for today, like Lazy Weather.
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            if value.translation.width < -40 { withAnimation(.snappy) { tomorrow = true } }
            if value.translation.width > 40 { withAnimation(.snappy) { tomorrow = false } }
        })
        .animation(.snappy, value: tomorrow)
        .sensoryFeedback(.selection, trigger: tomorrow)
    }

    private func t(_ value: Double) -> String { "\(Int(value.rounded()))°" }

    private func hero(_ w: ForecastDTO) -> some View {
        let today = w.days.first
        return VStack(spacing: 6) {
            Text(w.place).font(.title3.weight(.semibold))
            Image(systemName: Wx.symbol(w.code, day: w.isDay))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 50))
                .padding(.top, 4)
            Text(t(w.temp)).font(.stat(64, weight: .medium))
            Text("\(Wx.text(w.code)) · feels like \(t(w.feelsLike))").font(.headline)
            if let today { Text("H \(t(today.high))  L \(t(today.low))").font(.subheadline).opacity(0.85) }
            if !w.summary.isEmpty {
                Text(w.summary)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
                    .padding(.top, 6)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: Wx.colors(w.code, day: w.isDay), startPoint: .top, endPoint: .bottom)))
    }

    private func hours(_ w: ForecastDTO) -> some View {
        Card(title: "Next 48 hours") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(w.hours.enumerated()), id: \.offset) { index, hour in
                        VStack(spacing: 6) {
                            Text(index == 0 ? "Now" : Date(timeIntervalSince1970: hour.time).formatted(.dateTime.hour()))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: Wx.symbol(hour.code, day: hour.isDay))
                                .symbolRenderingMode(.multicolor)
                                .frame(height: 22)
                            Text(t(hour.temp)).font(.stat(15))
                            Text((hour.rainChance ?? 0) >= 20 ? "\(hour.rainChance ?? 0)%" : " ")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.water)
                        }
                        .frame(width: 46)
                    }
                }
            }
        }
    }

    private func days(_ w: ForecastDTO) -> some View {
        let lowest = w.days.map(\.low).min() ?? 0
        let span = max((w.days.map(\.high).max() ?? 1) - lowest, 1)
        return Card(title: "10 days") {
            VStack(spacing: 10) {
                ForEach(Array(w.days.enumerated()), id: \.offset) { index, day in
                    HStack(spacing: 10) {
                        Text(index == 0 ? "Today" : Date(timeIntervalSince1970: day.time).formatted(.dateTime.weekday(.abbreviated)))
                            .font(.subheadline.weight(index == 0 ? .semibold : .regular))
                            .frame(width: 48, alignment: .leading)
                        Image(systemName: Wx.symbol(day.code, day: true))
                            .symbolRenderingMode(.multicolor)
                            .frame(width: 24)
                        Text((day.rainChance ?? 0) >= 20 ? "\(day.rainChance ?? 0)%" : "")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Palette.water)
                            .frame(width: 30, alignment: .leading)
                        Text(t(day.low)).font(.stat(14)).foregroundStyle(.secondary).frame(width: 32, alignment: .trailing)
                        GeometryReader { geo in
                            let start = (day.low - lowest) / span * geo.size.width
                            let end = (day.high - lowest) / span * geo.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(Palette.track)
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(light: 0x1E9AAE, dark: 0x3BB7CB), Palette.ember], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(end - start, 6))
                                    .offset(x: start)
                            }
                        }
                        .frame(height: 5)
                        Text(t(day.high)).font(.stat(14)).frame(width: 32, alignment: .leading)
                    }
                }
            }
        }
    }

    private func details(_ w: ForecastDTO) -> some View {
        let today = w.days.first
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        func time(_ value: Double?) -> String {
            value.map { Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) } ?? "–"
        }
        return LazyVGrid(columns: columns, spacing: 12) {
            tile("UV index", "sun.max", w.uv.map { "\(Int($0.rounded()))" } ?? "–", Wx.uv(w.uv))
            tile("Air quality", "aqi.medium", w.airQuality.map(String.init) ?? "–", w.airText ?? "")
            tile("Wind", "wind", w.wind.map { "\(Int($0.rounded())) km/h" } ?? "–", w.gusts.map { "Gusts \(Int($0.rounded()))" } ?? "")
            tile("Humidity", "humidity", w.humidity.map { "\($0)%" } ?? "–", w.dewPoint.map { "Dew point \(t($0))" } ?? "")
            tile("Rain today", "drop", today?.rain.map { String(format: "%.1f mm", $0) } ?? "–", today?.rainChance.map { "\($0)% chance" } ?? "")
            tile("Visibility", "eye", w.visibility.map { $0 >= 1000 ? "\(Int($0 / 1000)) km" : "\(Int($0)) m" } ?? "–", "")
            tile("Sunrise", "sunrise", time(today?.sunrise), "")
            tile("Sunset", "sunset", time(today?.sunset), "")
        }
    }

    private func tile(_ title: String, _ symbol: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title.uppercased(), systemImage: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value).font(.stat(20))
            Text(note.isEmpty ? " " : note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
    }
}

/// Weather codes (WMO, as Open-Meteo gives them) to symbols, words and colours.
enum Wx {
    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 80...82: return "cloud.heavyrain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61, 63: return "Rain"
        case 65...67: return "Heavy rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorm"
        default: return "Cloudy"
        }
    }

    static func colors(_ code: Int, day: Bool) -> [Color] {
        if !day { return [Color(red: 0.10, green: 0.15, blue: 0.29), Color(red: 0.22, green: 0.24, blue: 0.47)] }
        switch code {
        case 0, 1: return [Color(red: 0.16, green: 0.47, blue: 0.84), Color(red: 0.36, green: 0.69, blue: 0.94)]
        case 2, 3, 45, 48: return [Color(red: 0.37, green: 0.43, blue: 0.51), Color(red: 0.56, green: 0.61, blue: 0.68)]
        case 95...99: return [Color(red: 0.23, green: 0.21, blue: 0.31), Color(red: 0.37, green: 0.35, blue: 0.47)]
        default: return [Color(red: 0.25, green: 0.38, blue: 0.54), Color(red: 0.43, green: 0.55, blue: 0.70)]
        }
    }

    static func uv(_ value: Double?) -> String {
        guard let value else { return "" }
        switch value {
        case ..<3: return "Low"
        case ..<6: return "Moderate"
        case ..<8: return "High"
        case ..<11: return "Very high"
        default: return "Extreme"
        }
    }
}
