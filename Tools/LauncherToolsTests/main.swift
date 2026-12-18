import Foundation

// Tests for the ⌘K box's handy tools (LifeDashboard/Services/Launcher/LauncherToolsCore.swift).
// From LifeDashboard/: swiftc -O Services/Launcher/LauncherToolsCore.swift ../Tools/LauncherToolsTests/main.swift -o /tmp/lt && /tmp/lt

var passed = 0
var failures: [String] = []
let cal = Calendar.current
let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 9))!

func first(_ text: String) -> LauncherToolsCore.Answer? { LauncherToolsCore.answers(text, now: now).first }

func expect(_ text: String, answer: String? = nil, note: String? = nil, copy: String? = nil, none: Bool = false) {
    let a = first(text)
    if none {
        if a == nil { passed += 1 } else { failures.append("\"\(text)\": want nothing, got \(a!.answer)") }
        return
    }
    guard let a else { failures.append("\"\(text)\": got nothing"); return }
    if let answer, a.answer != answer { failures.append("\"\(text)\": answer want \(answer) got \(a.answer)"); return }
    if let note, a.note != note { failures.append("\"\(text)\": note want \(note) got \(a.note)"); return }
    if let copy, a.copy != copy { failures.append("\"\(text)\": copy want \(copy) got \(a.copy)"); return }
    passed += 1
}

func check(_ name: String, _ ok: Bool) { if ok { passed += 1 } else { failures.append(name) } }

// Things it must leave alone (other rows handle them).
for t in ["safari", "today", "12*3", "5 km to miles", "focus essay 45", "timer 10", "hello world", "0412345678", "week ahead", "count", "pick pizza"] {
    expect(t, none: true)
}

expect("uuid", note: "UUID")
check("uuid shape", first("uuid")?.answer.count == 36)
expect("lorem", note: "Placeholder text")
expect("lorem 5 words", answer: "Lorem ipsum dolor sit amet")
check("dice range", (1...6).contains(Int(first("roll")!.answer)!))
check("2d6 range", (2...12).contains(Int(first("roll 2d6")!.answer)!))
check("d20+5 range", (6...25).contains(Int(first("roll d20+5")!.answer)!))
expect("roll banana", none: true)
check("coin", ["Heads", "Tails"].contains(first("flip")!.answer))
check("random 1-6", (1...6).contains(Int(first("random 1-6")!.answer)!))
check("random 5 to 10", (5...10).contains(Int(first("random 5 to 10")!.answer)!))
check("pick", ["tea", "coffee"].contains(first("choose tea or coffee")!.answer))
check("pick commas", ["a", "b", "c"].contains(first("pick a, b, c")!.answer))
expect("count hello there world", copy: "3")
expect("upper hello", answer: "HELLO")
expect("lower HeLLo", answer: "hello")
expect("title the lord of the rings", answer: "The Lord of the Rings")
expect("sentence HELLO THERE", answer: "Hello there")
expect("camel hello big world", answer: "helloBigWorld")
expect("snake helloBigWorld", answer: "hello_big_world")
expect("kebab Hello Big World", answer: "hello-big-world")
expect("reverse abc", answer: "cba")
expect("slug Joey's Café & Bar!", answer: "joeys-cafe-bar")
expect("base64 hello", answer: "aGVsbG8=")
expect("base64 decode aGVsbG8=", answer: "hello")
expect("base64 decode aGVsbG8", answer: "hello")
expect("unbase64 aGVsbG8=", answer: "hello")
expect("urlencode a b&c", answer: "a%20b%26c")
expect("urldecode a%20b", answer: "a b")
expect("sha256 abc", answer: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
expect("md5 abc", answer: "900150983cd24fb0d6963f7d28e17f72")
expect("unicode é", answer: "U+00E9")
expect("unicode U+1F600", answer: "😀")
expect("#ff8800", answer: "rgb(255, 136, 0)")
expect("#f80", answer: "rgb(255, 136, 0)")
expect("rgb 255 136 0", answer: "#FF8800")
expect("rgb(255, 136, 0)", answer: "#FF8800", note: "hsl(32, 100%, 50%)")
expect("#12345", none: true)
expect("hex 255", answer: "0xFF")
expect("bin 10", answer: "0b1010")
expect("0xff", answer: "255")
expect("0b1010", answer: "10")
expect("roman 2026", answer: "MMXXVI")
expect("roman MMXXVI", answer: "2026")
expect("roman IIII", none: true)
expect("roman 4000", none: true)
expect("week number", answer: "Week 50")
expect("what week is it", answer: "Week 50")
expect("week", none: true)
expect("unix 1700000000", note: "Unix time, in your time zone")
expect("1700000000", note: "Unix time, in your time zone")
expect("1700000000000", note: "Unix time (milliseconds), in your time zone")
expect("unix", copy: String(Int(now.timeIntervalSince1970)))
expect("days until christmas", answer: "12 days")
expect("days until new year", answer: "19 days")
expect("days until 25 dec", answer: "12 days")
expect("days since 1 dec", answer: "12 days")
expect("days between 1 jan 2026 and 1 feb 2026", answer: "31 days")
expect("age 13 dec 2000", copy: "26")
expect("age 14 dec 2000", copy: "25")
check("age next birthday", first("age 14 dec 2000")?.question.contains("in 1 day") == true)
expect("what percent is 30 of 80", answer: "37.50%")
expect("20 is what percent of 80", answer: "25%")
expect("split 120 4", answer: "30.00")
expect("split 100 3", answer: "33.33")
expect("moon", note: "Moon tonight")
// A known full moon: 4 Dec 2025 23:14 UTC; a known new moon: 20 Nov 2025 06:47 UTC.
check("full moon", LauncherToolsCore.moonPhase(Date(timeIntervalSince1970: 1_764_890_040)).name == "Full moon")
check("new moon", LauncherToolsCore.moonPhase(Date(timeIntervalSince1970: 1_763_621_220)).name == "New moon")

if failures.isEmpty {
    print("all \(passed) passed")
} else {
    print("\(failures.count) failed, \(passed) passed:")
    failures.forEach { print("  " + $0) }
    exit(1)
}
