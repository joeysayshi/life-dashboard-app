import Foundation

// Tests for SyncMerge. From LifeDashboard/:
//   swiftc -O Services/SyncMerge.swift ../Tools/SyncMergeTests/main.swift -o /tmp/s && /tmp/s

var failures = 0
func check(_ name: String, _ got: Any?, _ want: Any?) {
    // Compare as JSON so dictionary order doesn't matter.
    func norm(_ v: Any?) -> String {
        guard let v else { return "nil" }
        guard JSONSerialization.isValidJSONObject([v]),
              let d = try? JSONSerialization.data(withJSONObject: [v], options: [.sortedKeys]) else { return "\(v)" }
        return String(data: d, encoding: .utf8)!
    }
    if norm(got) != norm(want) {
        failures += 1
        print("FAIL \(name)\n  got  \(norm(got))\n  want \(norm(want))")
    }
}
func json(_ s: String) -> Any { try! JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed]) }

let base = json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#)

// Only one side changed: that side wins.
check("only local", SyncMerge.merge(base: base, local: json(#"{"tasks":[],"days":{},"chat":[1,2]}"#), remote: base),
      json(#"{"tasks":[],"days":{},"chat":[1,2]}"#))

// Phone adds a task, Mac adds a task: both kept, local order first.
check("both add",
      SyncMerge.merge(base: base,
                      local: json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"},{"id":"c","title":"Eggs"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#),
                      remote: json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"},{"id":"d","title":"Jam"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2,3]}"#)),
      json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"},{"id":"c","title":"Eggs"},{"id":"d","title":"Jam"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2,3]}"#))

// One side deletes "a", the other ticks "b": a gone, b ticked.
check("delete and edit different items",
      SyncMerge.merge(base: base,
                      local: json(#"{"tasks":[{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#),
                      remote: json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread","completedAt":"2026-12-18T01:00:00Z"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#)),
      json(#"{"tasks":[{"id":"b","title":"Bread","completedAt":"2026-12-18T01:00:00Z"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#))

// Deleted on one side, edited on the other: the edit is kept.
check("edit beats delete",
      SyncMerge.merge(base: base,
                      local: json(#"{"tasks":[{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#),
                      remote: json(#"{"tasks":[{"id":"a","title":"Oat milk"},{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#)),
      json(#"{"tasks":[{"id":"b","title":"Bread"},{"id":"a","title":"Oat milk"}],"days":{"2026-12-18":{"water":1,"coffee":0}},"chat":[1,2]}"#))

// Same day: water on one side, coffee on the other.
check("day fields",
      SyncMerge.merge(base: base,
                      local: json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":3,"coffee":0}},"chat":[1,2]}"#),
                      remote: json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":1,"coffee":2,"mood":4}},"chat":[1,2]}"#)),
      json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"}],"days":{"2026-12-18":{"water":3,"coffee":2,"mood":4}},"chat":[1,2]}"#))

// Same value changed both sides: local wins.
check("conflict local wins",
      SyncMerge.merge(base: json(#"{"t":{"id":"x","title":"A"}}"#), local: json(#"{"t":{"id":"x","title":"B"}}"#), remote: json(#"{"t":{"id":"x","title":"C"}}"#)),
      json(#"{"t":{"id":"x","title":"B"}}"#))

// Habit ticks on different days from each side.
let hb = json(#"{"habits":[{"id":"h","completions":["2026-12-16"],"weekdays":[1,2,3]}]}"#)
check("habit ticks join",
      SyncMerge.merge(base: hb,
                      local: json(#"{"habits":[{"id":"h","completions":["2026-12-16","2026-12-18"],"weekdays":[1,2,3]}]}"#),
                      remote: json(#"{"habits":[{"id":"h","completions":["2026-12-17"],"weekdays":[1,2,3]}]}"#)),
      json(#"{"habits":[{"id":"h","completions":["2026-12-18","2026-12-17"],"weekdays":[1,2,3]}]}"#))

// No base yet (first sync): nothing is lost.
check("first sync joins",
      SyncMerge.merge(base: nil, local: json(#"{"tasks":[{"id":"a","title":"Milk"}],"name":"Joey"}"#),
                      remote: json(#"{"tasks":[{"id":"b","title":"Bread"}],"name":"J"}"#)),
      json(#"{"tasks":[{"id":"a","title":"Milk"},{"id":"b","title":"Bread"}],"name":"Joey"}"#))

// A cleared value (key removed) on one side only.
check("key removed",
      SyncMerge.merge(base: json(#"{"t":{"id":"x","completedAt":"z"}}"#), local: json(#"{"t":{"id":"x"}}"#), remote: json(#"{"t":{"id":"x","completedAt":"z"}}"#)),
      json(#"{"t":{"id":"x"}}"#))

// Set-like lists are sorted, so a Swift Set's changing order doesn't look like a change.
check("normalized sets", SyncMerge.normalized(json(#"{"habits":[{"id":"h","completions":["b","a"],"weekdays":[3,1]}],"chat":[2,1]}"#)),
      json(#"{"habits":[{"id":"h","completions":["a","b"],"weekdays":[1,3]}],"chat":[2,1]}"#))

if failures == 0 { print("SyncMerge: all passed") } else { print("SyncMerge: \(failures) failed"); exit(1) }
