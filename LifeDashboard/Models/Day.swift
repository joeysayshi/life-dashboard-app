import Foundation

/// Calendar-day helpers. Per-day data is keyed by "yyyy-MM-dd" in the Mac's time zone.
enum Day {
    static var calendar: Calendar { Calendar.current }

    private static let keyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func key(_ date: Date = Date()) -> String {
        keyFormatter.string(from: date)
    }

    static func date(fromKey key: String) -> Date? {
        keyFormatter.date(from: key)
    }

    static func start(_ date: Date = Date()) -> Date {
        calendar.startOfDay(for: date)
    }

    static func adding(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    static func weekday(_ date: Date) -> Int {
        calendar.component(.weekday, from: date)
    }

    static func isSameDay(_ a: Date, _ b: Date) -> Bool {
        calendar.isDate(a, inSameDayAs: b)
    }

    /// The last `count` days in order, oldest first, ending on `ending`.
    static func last(_ count: Int, ending: Date = Date()) -> [Date] {
        let end = start(ending)
        guard count > 0 else { return [] }
        return (0..<count).map { adding($0 - (count - 1), to: end) }
    }

    /// Whole days from `a` to `b` (negative when `b` is earlier).
    static func daysBetween(_ a: Date, _ b: Date) -> Int {
        calendar.dateComponents([.day], from: start(a), to: start(b)).day ?? 0
    }

    /// First day of the week containing `date`, following the system's first weekday.
    static func startOfWeek(_ date: Date = Date()) -> Date {
        let day = start(date)
        let shift = (weekday(day) - calendar.firstWeekday + 7) % 7
        return adding(-shift, to: day)
    }

    /// Fraction of the day elapsed at `date` (0 at midnight, 1 at the next midnight).
    static func fraction(_ date: Date, of day: Date = Date()) -> Double {
        let begin = start(day)
        return date.timeIntervalSince(begin) / 86_400
    }

    /// `relativeLabel` for the middle of a sentence: "today", "yesterday", "Wednesday", "6 Oct".
    static func relativePhrase(_ date: Date) -> String {
        let label = relativeLabel(date)
        return ["Today", "Yesterday", "Tomorrow"].contains(label) ? label.lowercased() : label
    }

    static func relativeLabel(_ date: Date) -> String {
        let delta = daysBetween(Date(), date)
        switch delta {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}

extension Double {
    /// "7", "7.5" — drops a trailing ".0".
    var trimmed: String {
        if self == rounded() && abs(self) < 1e12 { return String(Int(self)) }
        return String(format: "%.1f", self)
    }

    /// Up to two decimals, for metric values.
    var compact: String {
        if self == rounded() && abs(self) < 1e12 { return String(Int(self)) }
        let text = String(format: "%.2f", self)
        return text.hasSuffix("0") ? String(text.dropLast()) : text
    }
}
