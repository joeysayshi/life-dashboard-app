import Foundation

/// What a Bambu Lab printer last said about itself. The printer sends a full report when asked
/// ("pushall") and then only what changed, so each report is merged into what came before.
/// Field names follow the P2S's own messages.
struct PrinterStatus {
    private(set) var report: [String: Any] = [:]
    private(set) var updatedAt: Date? = nil

    // MARK: Merging

    /// Folds one message from the printer into the status. Returns false for messages that
    /// carry no print report.
    @discardableResult
    mutating func merge(_ message: [String: Any], at date: Date = Date()) -> Bool {
        guard let print = message["print"] as? [String: Any] else { return false }
        report = Self.deepMerge(report, print)
        updatedAt = date
        return true
    }

    mutating func merge(json data: Data, at date: Date = Date()) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return merge(object, at: date)
    }

    static func deepMerge(_ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        var result = old
        for (key, value) in new {
            if let newDict = value as? [String: Any], let oldDict = old[key] as? [String: Any] {
                result[key] = deepMerge(oldDict, newDict)
            } else {
                result[key] = value
            }
        }
        return result
    }

    // MARK: Reading

    private func value(_ path: String...) -> Any? {
        var current: Any? = report
        for key in path {
            current = (current as? [String: Any])?[key]
        }
        return current
    }

    private func number(_ path: String...) -> Double? {
        var current: Any? = report
        for key in path { current = (current as? [String: Any])?[key] }
        return Self.double(current)
    }

    static func double(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    private func text(_ key: String) -> String? {
        let s = report[key] as? String
        return (s?.isEmpty ?? true) ? nil : s
    }

    // MARK: State

    enum State: String {
        case idle, preparing, printing, paused, finished, failed, offline

        var label: String {
            switch self {
            case .idle: return "Ready"
            case .preparing: return "Getting ready"
            case .printing: return "Printing"
            case .paused: return "Paused"
            case .finished: return "Finished"
            case .failed: return "Failed"
            case .offline: return "Offline"
            }
        }

        /// A job is on the plate and the printer is busy with it.
        var isBusy: Bool { self == .preparing || self == .printing || self == .paused }
    }

    var hasReport: Bool { !report.isEmpty }

    var state: State {
        guard hasReport else { return .offline }
        switch (report["gcode_state"] as? String ?? "").uppercased() {
        case "PREPARE", "SLICING", "INIT": return .preparing
        case "RUNNING": return .printing
        case "PAUSE": return .paused
        case "FINISH": return .finished
        case "FAILED": return .failed
        default: return .idle
        }
    }

    /// 0 to 100.
    var percent: Int { Int(number("mc_percent") ?? 0) }
    var remainingMinutes: Int? {
        guard state.isBusy, let m = number("mc_remaining_time") else { return nil }
        return Int(m)
    }
    var layer: Int { Int(number("layer_num") ?? number("3D", "layer_num") ?? 0) }
    var totalLayers: Int { Int(number("total_layer_num") ?? number("3D", "total_layer_num") ?? 0) }

    var jobName: String? {
        guard let name = text("subtask_name") ?? text("gcode_file") else { return nil }
        let base = (name as NSString).lastPathComponent
        return base.replacingOccurrences(of: ".gcode.3mf", with: "")
            .replacingOccurrences(of: ".3mf", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// What the printer is doing within a job, e.g. "Heating the bed".
    var stageText: String? {
        guard state.isBusy else { return nil }
        let id = Int(number("stg_cur") ?? number("mc_print_stage") ?? -1)
        if state == .printing && (id == 0 || id == -1 || id == 255) { return nil }
        return Self.stageNames[id]
    }

    // MARK: Temperatures

    var nozzle: Double? { number("nozzle_temper") }
    var nozzleTarget: Double? { number("nozzle_target_temper") }
    var bed: Double? { number("bed_temper") }
    var bedTarget: Double? { number("bed_target_temper") }
    /// The P2S reports its chamber under device.ctc; older printers as chamber_temper.
    var chamber: Double? { number("device", "ctc", "info", "temp") ?? number("chamber_temper") }

    // MARK: Fans, speed, light

    /// 0 to 100. The printer counts fan speed in fifteenths.
    var partFan: Int? { number("cooling_fan_speed").map { Int(($0 / 15 * 100).rounded()) } }
    var auxFan: Int? { number("big_fan1_speed").map { Int(($0 / 15 * 100).rounded()) } }
    var chamberFan: Int? { number("big_fan2_speed").map { Int(($0 / 15 * 100).rounded()) } }

    enum Speed: Int, CaseIterable, Identifiable {
        case silent = 1, standard = 2, sport = 3, ludicrous = 4
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .silent: return "Silent"
            case .standard: return "Standard"
            case .sport: return "Sport"
            case .ludicrous: return "Ludicrous"
            }
        }
        var percent: Int {
            switch self {
            case .silent: return 50
            case .standard: return 100
            case .sport: return 124
            case .ludicrous: return 166
            }
        }
    }

    var speed: Speed { Speed(rawValue: Int(number("spd_lvl") ?? 2)) ?? .standard }

    var chamberLightOn: Bool? {
        guard let lights = report["lights_report"] as? [[String: Any]] else { return nil }
        guard let light = lights.first(where: { ($0["node"] as? String) == "chamber_light" }) else { return nil }
        return (light["mode"] as? String) == "on"
    }

    // MARK: Filament

    struct Tray: Identifiable, Equatable {
        /// The index the printer uses for this tray in AMS mappings: AMS × 4 + slot, or 254/255 for the spool holder.
        let id: Int
        let unit: Int
        let slot: Int
        let material: String
        let name: String
        /// RRGGBBAA, as the printer sends it.
        let colorHex: String
        /// 0 to 100, or nil when unknown (non-Bambu spools).
        let remain: Int?
        let isExternal: Bool
        var isEmpty: Bool { material.isEmpty }
        var label: String { isExternal ? "Ext" : "\(["A", "B", "C", "D"][min(unit, 3)])\(slot + 1)" }
    }

    struct AMSUnit: Identifiable, Equatable {
        let id: Int
        let humidity: Int?
        let temperature: Double?
        let trays: [Tray]
    }

    var amsUnits: [AMSUnit] {
        guard let units = value("ams", "ams") as? [[String: Any]] else { return [] }
        return units.enumerated().map { offset, unit in
            let unitID = Int(Self.double(unit["id"]) ?? Double(offset))
            let trays = (unit["tray"] as? [[String: Any]] ?? []).enumerated().map { slotOffset, tray in
                let slot = Int(Self.double(tray["id"]) ?? Double(slotOffset))
                return Self.tray(tray, id: unitID * 4 + slot, unit: unitID, slot: slot, external: false)
            }
            let humidity = Self.double(unit["humidity_raw"]).map { Int($0) }
            return AMSUnit(id: unitID, humidity: humidity, temperature: Self.double(unit["temp"]), trays: trays)
        }
    }

    var externalSpool: Tray? {
        if let slots = report["vir_slot"] as? [[String: Any]], let slot = slots.first {
            return Self.tray(slot, id: 255, unit: 0, slot: 0, external: true)
        }
        if let tray = report["vt_tray"] as? [String: Any] {
            return Self.tray(tray, id: 255, unit: 0, slot: 0, external: true)
        }
        return nil
    }

    /// The tray feeding the nozzle right now, if the printer says.
    var activeTrayID: Int? {
        guard let now = value("ams", "tray_now").flatMap(Self.double) else { return nil }
        let id = Int(now)
        return id == 255 && externalSpool == nil ? nil : id
    }

    private static func tray(_ tray: [String: Any], id: Int, unit: Int, slot: Int, external: Bool) -> Tray {
        let remain = Self.double(tray["remain"]).map { Int($0) }
        return Tray(
            id: id, unit: unit, slot: slot,
            material: tray["tray_type"] as? String ?? "",
            name: tray["tray_sub_brands"] as? String ?? "",
            colorHex: (tray["tray_color"] as? String ?? "").uppercased(),
            remain: (remain ?? -1) >= 0 ? remain : nil,
            isExternal: external
        )
    }

    // MARK: Problems

    struct Problem: Identifiable, Equatable {
        let id: String
        let code: String
        let text: String
    }

    var problems: [Problem] {
        var list: [Problem] = []
        if let error = number("print_error"), error != 0 {
            let value = UInt32(truncatingIfNeeded: Int64(error))
            let code = String(format: "%04X_%04X", value >> 16, value & 0xFFFF)
            list.append(Problem(id: "print-\(code)", code: code, text: "The printer stopped with error \(code)."))
        }
        for item in report["hms"] as? [[String: Any]] ?? [] {
            guard let attr = Self.double(item["attr"]), let code = Self.double(item["code"]) else { continue }
            let a = UInt32(truncatingIfNeeded: Int64(attr)), c = UInt32(truncatingIfNeeded: Int64(code))
            let text = String(format: "%04X_%04X_%04X_%04X", a >> 16, a & 0xFFFF, c >> 16, c & 0xFFFF)
            list.append(Problem(id: "hms-\(text)", code: text, text: "Printer message \(text)."))
        }
        return list
    }

    // MARK: Other

    var wifiSignal: String? { text("wifi_signal") }
    /// Whether a USB drive or SD card is in. Newer printers (P2S, H2) say so in bits of
    /// home_flag (0x100 present, 0x200 faulty); their "sdcard" field isn't reliable.
    var hasStorage: Bool {
        if let flag = Self.double(report["home_flag"]) {
            let bits = UInt32(truncatingIfNeeded: Int64(flag))
            return bits & 0x100 != 0 && bits & 0x200 == 0
        }
        return (report["sdcard"] as? Bool) ?? true
    }

    /// Storage is in but the printer says something's wrong with it.
    var storageFaulty: Bool {
        guard let flag = Self.double(report["home_flag"]) else { return false }
        return UInt32(truncatingIfNeeded: Int64(flag)) & 0x200 != 0
    }

    /// The camera's address when "LAN Only Liveview" is on, e.g. rtsps://192.168.1.20/streaming/live/1.
    var cameraURL: String? {
        guard let url = value("ipcam", "rtsp_url") as? String, url.hasPrefix("rtsp") else { return nil }
        return url
    }

    var nozzleSize: String? { text("nozzle_diameter") }

    static let stageNames: [Int: String] = [
        1: "Levelling the bed", 2: "Heating the bed", 3: "Vibration compensation",
        4: "Changing filament", 5: "Pausing", 6: "Out of filament", 7: "Heating the nozzle",
        8: "Calibrating extrusion", 9: "Scanning the bed", 10: "Checking the first layer",
        11: "Identifying the plate", 12: "Calibrating the lidar", 13: "Homing",
        14: "Cleaning the nozzle", 15: "Checking nozzle temperature", 16: "Paused",
        17: "Front cover fell off", 19: "Calibrating flow", 20: "Nozzle temperature problem",
        21: "Bed temperature problem", 22: "Unloading filament", 23: "Skipped steps",
        24: "Loading filament", 25: "Calibrating motor noise", 26: "AMS lost",
        27: "Heatbreak fan too slow", 28: "Chamber temperature problem", 29: "Cooling the chamber",
        30: "Paused by G-code", 32: "Filament on the nozzle", 33: "Cutter problem",
        34: "First layer problem", 35: "Nozzle clogged", 40: "Levelling at temperature",
        42: "Checking door and cover", 47: "Levelling the bed", 48: "Levelling the bed",
        49: "Heating the chamber", 50: "Cooling the bed", 51: "Printing calibration lines",
        52: "Checking material", 54: "Waiting for the bed", 55: "Checking material position",
        58: "Preheating", 63: "Evening out chamber temperature", 64: "Preparing the hotend",
        69: "Cooling the nozzle", 76: "Purging before printing", 77: "Preparing the AMS",
    ]
}
