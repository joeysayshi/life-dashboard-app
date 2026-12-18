import Foundation

/// The search box's calculator, like Raycast's: sums ("12*(3+4)", "20% of 150", "150 + 10%",
/// "sqrt 2"), units ("5 km to miles", "180 cm in feet", "30 c to f", "2 cups in ml") and the time
/// somewhere else ("time in London"). Everything is worked out on this Mac.
enum Calculator {
    struct Answer {
        var question: String
        var answer: String
        /// What kind of answer, under the card: "Sum", "Length", "Time in Tokyo".
        var note: String
        /// What Return copies: the plain number, without grouping.
        var copyText: String
    }

    static func answer(_ input: String) -> Answer? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count < 200 else { return nil }
        if let time = timeIn(text) { return time }
        if let converted = convert(text) { return converted }
        return sum(text)
    }

    // MARK: Sums

    private static func sum(_ text: String) -> Answer? {
        // A lone number isn't a sum.
        let hasWork = text.rangeOfCharacter(from: CharacterSet(charactersIn: "+-*/×÷^%()!")) != nil
            || Parser.functionNames.contains(where: { text.lowercased().contains($0) })
            || text.lowercased().contains(" of ") || text.lowercased().contains(" x ")
            || text.lowercased().contains("pi")
        guard hasWork else { return nil }
        var parser = Parser(text)
        guard let value = parser.parse(), value.isFinite else { return nil }
        // "-5" on its own isn't worth a card.
        if let plain = Double(text.replacingOccurrences(of: ",", with: "")), plain == value { return nil }
        return Answer(question: text, answer: format(value), note: "Sum", copyText: plainNumber(value))
    }

    static func format(_ value: Double) -> String {
        if abs(value) >= 1e15 || (abs(value) < 1e-6 && value != 0) {
            return String(format: "%.6g", value)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = abs(value) < 1 ? 8 : 6
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func plainNumber(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 10
        formatter.decimalSeparator = "."
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// A small, safe maths reader: numbers, + - * / ^, %, !, brackets, and a few functions.
    private struct Parser {
        static let functionNames = ["sqrt", "cbrt", "sin", "cos", "tan", "asin", "acos", "atan", "log", "ln", "abs", "round", "floor", "ceil", "exp"]

        enum Token: Equatable {
            case number(Double)
            case word(String)
            case symbol(Character)
        }

        var tokens: [Token] = []
        var position = 0
        var failed = false

        init(_ text: String) {
            tokens = Parser.tokenize(text) ?? []
            failed = tokens.isEmpty
        }

        static func tokenize(_ text: String) -> [Token]? {
            var result: [Token] = []
            let characters = Array(text.lowercased())
            var index = 0
            while index < characters.count {
                let character = characters[index]
                if character == " " { index += 1; continue }
                if character.isNumber || character == "." {
                    var digits = ""
                    while index < characters.count {
                        let next = characters[index]
                        if next.isNumber || next == "." {
                            digits.append(next)
                        } else if next == ",", index + 1 < characters.count, characters[index + 1].isNumber {
                            // 1,000 is a thousand.
                        } else {
                            break
                        }
                        index += 1
                    }
                    guard let value = Double(digits) else { return nil }
                    result.append(.number(value))
                    continue
                }
                if character.isLetter {
                    var word = ""
                    while index < characters.count, characters[index].isLetter {
                        word.append(characters[index])
                        index += 1
                    }
                    result.append(.word(word))
                    continue
                }
                switch character {
                case "×": result.append(.symbol("*"))
                case "÷": result.append(.symbol("/"))
                case "+", "-", "*", "/", "^", "%", "(", ")", "!": result.append(.symbol(character))
                default: return nil
                }
                index += 1
            }
            return result
        }

        mutating func parse() -> Double? {
            guard !failed else { return nil }
            let value = expression()
            guard !failed, position == tokens.count else { return nil }
            return value.number
        }

        /// A value, and whether it was written as a percentage (so "+ 10%" adds ten percent).
        struct Value {
            var number: Double
            var isPercent = false
        }

        private var current: Token? { position < tokens.count ? tokens[position] : nil }

        private mutating func take(_ symbol: Character) -> Bool {
            if current == .symbol(symbol) { position += 1; return true }
            return false
        }

        private mutating func takeWord(_ word: String) -> Bool {
            if current == .word(word) { position += 1; return true }
            return false
        }

        private mutating func expression() -> Value {
            var left = term()
            while !failed {
                if take("+") {
                    let right = term()
                    left = Value(number: right.isPercent ? left.number * (1 + right.number) : left.number + right.number)
                } else if take("-") {
                    let right = term()
                    left = Value(number: right.isPercent ? left.number * (1 - right.number) : left.number - right.number)
                } else {
                    break
                }
            }
            return left
        }

        private mutating func term() -> Value {
            var left = power()
            while !failed {
                if take("*") || takeWord("x") || takeWord("of") || takeWord("times") {
                    left = Value(number: left.number * power().number)
                } else if take("/") {
                    let right = power()
                    if right.number == 0 { failed = true; return left }
                    left = Value(number: left.number / right.number)
                } else if takeWord("mod") {
                    let right = power()
                    if right.number == 0 { failed = true; return left }
                    left = Value(number: left.number.truncatingRemainder(dividingBy: right.number))
                } else {
                    break
                }
            }
            return left
        }

        private mutating func power() -> Value {
            let base = unary()
            if take("^") {
                let exponent = power()
                return Value(number: pow(base.number, exponent.number))
            }
            return base
        }

        private mutating func unary() -> Value {
            if take("-") { return Value(number: -unary().number) }
            if take("+") { return unary() }
            return postfix()
        }

        private mutating func postfix() -> Value {
            var value = primary()
            while !failed {
                if take("%") {
                    value = Value(number: value.number / 100, isPercent: true)
                } else if take("!") {
                    guard value.number >= 0, value.number <= 170, value.number == value.number.rounded() else { failed = true; return value }
                    var product = 1.0
                    var n = value.number
                    while n > 1 { product *= n; n -= 1 }
                    value = Value(number: product)
                } else {
                    break
                }
            }
            return value
        }

        private mutating func primary() -> Value {
            guard let token = current else { failed = true; return Value(number: 0) }
            switch token {
            case .number(let number):
                position += 1
                return Value(number: number)
            case .symbol("("):
                position += 1
                let inside = expression()
                if !take(")") { failed = true }
                return Value(number: inside.number)
            case .word(let word):
                position += 1
                switch word {
                case "pi", "π": return Value(number: Double.pi)
                case "e": return Value(number: M_E)
                default: break
                }
                guard Parser.functionNames.contains(word) else { failed = true; return Value(number: 0) }
                let argument: Double
                if take("(") {
                    let inside = expression()
                    if !take(")") { failed = true }
                    argument = inside.number
                } else {
                    argument = unary().number
                }
                switch word {
                case "sqrt": return Value(number: argument.squareRoot())
                case "cbrt": return Value(number: cbrt(argument))
                case "sin": return Value(number: sin(argument * .pi / 180))
                case "cos": return Value(number: cos(argument * .pi / 180))
                case "tan": return Value(number: tan(argument * .pi / 180))
                case "asin": return Value(number: asin(argument) * 180 / .pi)
                case "acos": return Value(number: acos(argument) * 180 / .pi)
                case "atan": return Value(number: atan(argument) * 180 / .pi)
                case "log": return Value(number: log10(argument))
                case "ln": return Value(number: log(argument))
                case "abs": return Value(number: abs(argument))
                case "round": return Value(number: argument.rounded())
                case "floor": return Value(number: argument.rounded(.down))
                case "ceil": return Value(number: argument.rounded(.up))
                case "exp": return Value(number: exp(argument))
                default: failed = true; return Value(number: 0)
                }
            default:
                failed = true
                return Value(number: 0)
            }
        }
    }

    // MARK: Units

    private struct Unit {
        var family: String
        var name: String
        /// How many of the family's base unit one of these is.
        var factor: Double
    }

    private static let units: [String: Unit] = {
        var table: [String: Unit] = [:]
        func add(_ family: String, _ name: String, _ factor: Double, _ spellings: [String]) {
            for spelling in spellings { table[spelling] = Unit(family: family, name: name, factor: factor) }
        }
        // Length, in metres.
        add("Length", "mm", 0.001, ["mm", "millimetre", "millimetres", "millimeter", "millimeters"])
        add("Length", "cm", 0.01, ["cm", "centimetre", "centimetres", "centimeter", "centimeters"])
        add("Length", "m", 1, ["m", "metre", "metres", "meter", "meters"])
        add("Length", "km", 1000, ["km", "kilometre", "kilometres", "kilometer", "kilometers", "k"])
        add("Length", "in", 0.0254, ["in", "inch", "inches", "\""])
        add("Length", "ft", 0.3048, ["ft", "foot", "feet", "'"])
        add("Length", "yd", 0.9144, ["yd", "yard", "yards"])
        add("Length", "mi", 1609.344, ["mi", "mile", "miles"])
        add("Length", "nmi", 1852, ["nmi", "nautical mile", "nautical miles"])
        // Mass, in kilograms.
        add("Mass", "mg", 1e-6, ["mg", "milligram", "milligrams"])
        add("Mass", "g", 0.001, ["g", "gram", "grams"])
        add("Mass", "kg", 1, ["kg", "kilo", "kilos", "kilogram", "kilograms"])
        add("Mass", "t", 1000, ["t", "tonne", "tonnes", "ton", "tons"])
        add("Mass", "oz", 0.028349523125, ["oz", "ounce", "ounces"])
        add("Mass", "lb", 0.45359237, ["lb", "lbs", "pound", "pounds"])
        add("Mass", "st", 6.35029318, ["st", "stone", "stones"])
        // Volume, in litres.
        add("Volume", "ml", 0.001, ["ml", "millilitre", "millilitres", "milliliter", "milliliters"])
        add("Volume", "L", 1, ["l", "litre", "litres", "liter", "liters"])
        add("Volume", "tsp", 0.005, ["tsp", "teaspoon", "teaspoons"])
        add("Volume", "tbsp", 0.02, ["tbsp", "tablespoon", "tablespoons"])
        add("Volume", "cups", 0.25, ["cup", "cups"])
        add("Volume", "fl oz", 0.0295735, ["floz", "fl oz", "fluid ounce", "fluid ounces"])
        add("Volume", "pints", 0.473176, ["pint", "pints", "pt"])
        add("Volume", "gallons", 3.785411784, ["gal", "gallon", "gallons"])
        // Speed, in metres a second.
        add("Speed", "km/h", 1 / 3.6, ["kmh", "km/h", "kph", "kmph"])
        add("Speed", "mph", 0.44704, ["mph"])
        add("Speed", "m/s", 1, ["m/s", "mps"])
        add("Speed", "knots", 0.514444, ["knot", "knots", "kn", "kt"])
        // Area, in square metres.
        add("Area", "m²", 1, ["m2", "m²", "sqm", "square metres", "square meters"])
        add("Area", "km²", 1e6, ["km2", "km²", "square kilometres", "square kilometers"])
        add("Area", "ft²", 0.09290304, ["ft2", "ft²", "sqft", "square feet"])
        add("Area", "acres", 4046.8564224, ["acre", "acres"])
        add("Area", "ha", 10_000, ["ha", "hectare", "hectares"])
        // Time, in seconds.
        add("Time", "ms", 0.001, ["ms", "millisecond", "milliseconds"])
        add("Time", "s", 1, ["s", "sec", "secs", "second", "seconds"])
        add("Time", "min", 60, ["min", "mins", "minute", "minutes"])
        add("Time", "h", 3600, ["h", "hr", "hrs", "hour", "hours"])
        add("Time", "days", 86_400, ["d", "day", "days"])
        add("Time", "weeks", 604_800, ["w", "wk", "week", "weeks"])
        add("Time", "years", 31_557_600, ["y", "yr", "yrs", "year", "years"])
        // Data, in bytes.
        add("Data", "bits", 0.125, ["bit", "bits"])
        add("Data", "B", 1, ["b", "byte", "bytes"])
        add("Data", "KB", 1e3, ["kb", "kilobyte", "kilobytes"])
        add("Data", "MB", 1e6, ["mb", "megabyte", "megabytes"])
        add("Data", "GB", 1e9, ["gb", "gigabyte", "gigabytes"])
        add("Data", "TB", 1e12, ["tb", "terabyte", "terabytes"])
        // Energy, in joules.
        add("Energy", "J", 1, ["j", "joule", "joules"])
        add("Energy", "kJ", 1000, ["kj", "kilojoule", "kilojoules"])
        add("Energy", "cal", 4.184, ["cal", "calorie", "calories"])
        add("Energy", "kcal", 4184, ["kcal", "kilocalorie", "kilocalories", "cals"])
        add("Energy", "kWh", 3.6e6, ["kwh"])
        // Pressure, in pascals.
        add("Pressure", "kPa", 1000, ["kpa"])
        add("Pressure", "psi", 6894.757, ["psi"])
        add("Pressure", "bar", 100_000, ["bar"])
        add("Pressure", "atm", 101_325, ["atm"])
        return table
    }()

    private static let temperatures: [String: String] = [
        "c": "°C", "°c": "°C", "celsius": "°C", "centigrade": "°C",
        "f": "°F", "°f": "°F", "fahrenheit": "°F",
        "k": "K", "kelvin": "K"
    ]

    private static func convert(_ text: String) -> Answer? {
        let lower = text.lowercased()
        // "<amount> <unit> to|in|as|= <unit>"
        let pattern = #"^\s*([-+]?[0-9.,]+(?:\s*[-+*/x×]\s*[0-9.,]+)*)\s*([a-z°'"²/ ]+?)\s+(?:to|in|as|into|=)\s+([a-z°'"²/ ]+?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let amountRange = Range(match.range(at: 1), in: lower),
              let fromRange = Range(match.range(at: 2), in: lower),
              let toRange = Range(match.range(at: 3), in: lower) else { return nil }
        var parser = Parser(String(lower[amountRange]))
        guard let amount = parser.parse() else { return nil }
        let from = String(lower[fromRange]).trimmingCharacters(in: .whitespaces)
        let to = String(lower[toRange]).trimmingCharacters(in: .whitespaces)

        if let fromTemp = temperatures[from], let toTemp = temperatures[to] {
            let celsius: Double
            switch fromTemp {
            case "°F": celsius = (amount - 32) * 5 / 9
            case "K": celsius = amount - 273.15
            default: celsius = amount
            }
            let result: Double
            switch toTemp {
            case "°F": result = celsius * 9 / 5 + 32
            case "K": result = celsius + 273.15
            default: result = celsius
            }
            return Answer(question: "\(format(amount)) \(fromTemp)", answer: "\(format(result)) \(toTemp)",
                          note: "Temperature", copyText: plainNumber(result))
        }

        guard let fromUnit = units[from], let toUnit = units[to], fromUnit.family == toUnit.family else { return nil }
        let result = amount * fromUnit.factor / toUnit.factor
        var answer = "\(format(result)) \(toUnit.name)"
        // Feet come with inches, the way people say heights.
        if toUnit.name == "ft", result > 0, result < 10 {
            let feet = Int(result)
            let inches = (result - Double(feet)) * 12
            answer = "\(format(result)) ft (\(feet)′ \(format(inches.rounded()))″)"
        }
        return Answer(question: "\(format(amount)) \(fromUnit.name)", answer: answer,
                      note: fromUnit.family, copyText: plainNumber(result))
    }

    // MARK: Time somewhere else

    private static let placeAliases: [String: String] = [
        "nyc": "America/New_York", "new york": "America/New_York", "sf": "America/Los_Angeles",
        "san francisco": "America/Los_Angeles", "la": "America/Los_Angeles", "california": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "texas": "America/Chicago", "uk": "Europe/London", "england": "Europe/London",
        "japan": "Asia/Tokyo", "china": "Asia/Shanghai", "beijing": "Asia/Shanghai", "india": "Asia/Kolkata",
        "delhi": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "germany": "Europe/Berlin", "france": "Europe/Paris",
        "italy": "Europe/Rome", "spain": "Europe/Madrid", "nz": "Pacific/Auckland", "new zealand": "Pacific/Auckland",
        "canberra": "Australia/Sydney", "gold coast": "Australia/Brisbane", "bali": "Asia/Makassar",
        "korea": "Asia/Seoul", "thailand": "Asia/Bangkok", "vietnam": "Asia/Ho_Chi_Minh", "hawaii": "Pacific/Honolulu",
        "dubai": "Asia/Dubai", "singapore": "Asia/Singapore", "hong kong": "Asia/Hong_Kong", "brazil": "America/Sao_Paulo",
        "mexico": "America/Mexico_City", "canada": "America/Toronto", "toronto": "America/Toronto", "vancouver": "America/Vancouver"
    ]

    private static func timeIn(_ text: String) -> Answer? {
        let lower = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?"))
        var place: String? = nil
        for prefix in ["what time is it in ", "what's the time in ", "time in ", "time at "] where lower.hasPrefix(prefix) {
            place = String(lower.dropFirst(prefix.count))
        }
        if place == nil, lower.hasSuffix(" time"), lower.count > 6 {
            place = String(lower.dropLast(5))
        }
        guard let place = place?.trimmingCharacters(in: .whitespaces), !place.isEmpty else { return nil }
        guard let zone = zone(for: place) else { return nil }

        let now = Date()
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.dateFormat = "h:mm a, EEE d MMM"
        let difference = Double(zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)) / 3600
        let gap: String
        if difference == 0 {
            gap = "same time as here"
        } else {
            let hours = format(abs(difference))
            gap = "\(hours) h \(difference > 0 ? "ahead" : "behind")"
        }
        let city = zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? place.capitalized
        return Answer(question: "Time in \(city)", answer: formatter.string(from: now),
                      note: gap, copyText: formatter.string(from: now))
    }

    private static func zone(for place: String) -> TimeZone? {
        if let alias = placeAliases[place] { return TimeZone(identifier: alias) }
        if place.count <= 4, let byAbbreviation = TimeZone(abbreviation: place.uppercased()) { return byAbbreviation }
        let wanted = place.replacingOccurrences(of: " ", with: "_")
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            if let city = identifier.split(separator: "/").last, city.lowercased() == wanted {
                return TimeZone(identifier: identifier)
            }
        }
        return nil
    }
}
