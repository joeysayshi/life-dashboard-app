import Foundation

/// Joins two copies of Life Dashboard's synced data (the Mac's and the iPhone's, or two Macs')
/// that have both changed since the copy they last agreed on. Works on plain JSON (what
/// JSONSerialization gives), so it never needs to know the app's types.
///
/// - Lists of things with an "id" (tasks, habits, chats…) are joined item by item: new items from
///   both sides are kept, an item deleted on one side stays deleted unless the other side changed it.
/// - Dictionaries (days, settings, one task's fields) are joined key by key.
/// - Plain lists under "completions" and "weekdays" are sets: a tick on either side is kept.
/// - When both sides changed the same value, `local` wins: it's the change being saved now.
///
/// An identical copy lives in the iPhone app (Shared/SyncMerge.swift); change both.
/// Tests: Tools/SyncMergeTests (see CLAUDE.md).
enum SyncMerge {
    /// Plain lists treated as sets rather than as one value.
    static let setKeys: Set<String> = ["completions", "weekdays"]

    static func merge(base: Any?, local: Any?, remote: Any?) -> Any? {
        merge(base, local, remote, key: nil)
    }

    private static func merge(_ base: Any?, _ local: Any?, _ remote: Any?, key: String?) -> Any? {
        if same(local, remote) { return local }
        if same(base, local) { return remote }
        if same(base, remote) { return local }
        // Both sides changed it. A deletion on one side loses to a change on the other.
        guard let local else { return remote }
        guard let remote else { return local }

        if let l = local as? [String: Any], let r = remote as? [String: Any] {
            let b = base as? [String: Any] ?? [:]
            var out: [String: Any] = [:]
            for k in Set(l.keys).union(r.keys) {
                if let value = merge(b[k], l[k], r[k], key: k) { out[k] = value }
            }
            return out
        }
        if let l = local as? [Any], let r = remote as? [Any] {
            let b = base as? [Any] ?? []
            if let joined = mergeByID(b, l, r) { return joined }
            if let key, setKeys.contains(key) { return mergeSet(b, l, r) }
        }
        return local
    }

    /// Item by item, for lists whose items are dictionaries with a string "id". Nil when it isn't one.
    private static func mergeByID(_ base: [Any], _ local: [Any], _ remote: [Any]) -> [Any]? {
        guard let l = keyed(local), let r = keyed(remote) else { return nil }
        let b = keyed(base) ?? (order: [], items: [:])
        var out: [Any] = []
        var seen = Set<String>()
        // Local order first, then anything that only the other side has.
        for id in l.order + r.order where !seen.contains(id) {
            seen.insert(id)
            if let value = merge(b.items[id], l.items[id], r.items[id], key: nil) { out.append(value) }
        }
        return out
    }

    private static func keyed(_ list: [Any]) -> (order: [String], items: [String: Any])? {
        var order: [String] = []
        var items: [String: Any] = [:]
        for item in list {
            guard let dict = item as? [String: Any], let id = dict["id"] as? String, items[id] == nil else { return nil }
            order.append(id)
            items[id] = dict
        }
        return (order, items)
    }

    /// Kept if both have it, or if one side added it; dropped if one side removed it.
    private static func mergeSet(_ base: [Any], _ local: [Any], _ remote: [Any]) -> [Any] {
        func has(_ list: [Any], _ value: Any) -> Bool { list.contains { same($0, value) } }
        var out: [Any] = []
        for value in local + remote where !has(out, value) {
            let inLocal = has(local, value), inRemote = has(remote, value), inBase = has(base, value)
            if (inLocal && inRemote) || (!inBase && (inLocal || inRemote)) { out.append(value) }
        }
        return out
    }

    /// Sorts the set-like lists, so a copy saved from a Swift Set (whose order changes from run to
    /// run) doesn't look changed when it isn't.
    static func normalized(_ value: Any, key: String? = nil) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = normalized(v, key: k) }
            return out
        }
        if let list = value as? [Any] {
            if let key, setKeys.contains(key) {
                return list.sorted { "\($0)" < "\($1)" }
            }
            return list.map { normalized($0) }
        }
        return value
    }

    /// Deep equality for JSON values (numbers, strings, null, lists, dictionaries).
    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return (a as AnyObject).isEqual(b as AnyObject)
        default: return false
        }
    }
}
