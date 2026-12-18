import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A file waiting in the print queue, or one that has been printed from it.
struct PrintJob: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        case waiting, sending, starting, printing, done, failed, cancelled

        var label: String {
            switch self {
            case .waiting: return "Waiting"
            case .sending: return "Sending to printer"
            case .starting: return "Starting"
            case .printing: return "Printing"
            case .done: return "Printed"
            case .failed: return "Didn't print"
            case .cancelled: return "Stopped"
            }
        }

        var isFinished: Bool { self == .done || self == .failed || self == .cancelled }
    }

    var id = UUID()
    var name: String
    /// The copy kept in Life Dashboard's folder, so the queue survives the original being moved.
    var storedFile: String
    var plate: Int = 1
    var plates: [ThreeMF.Plate] = []
    var addedAt = Date()
    var status: Status = .waiting
    var message: String? = nil
    var startedAt: Date? = nil
    var finishedAt: Date? = nil
    var copies: Int = 1
    var copiesDone: Int = 0

    // Print options, the same ones Bambu Studio offers when sending.
    var levelBed = true
    var flowCalibration = false
    var timelapse = false
    var useAMS = true
    /// For each filament the file uses (in order), the tray to feed it from. Empty means
    /// "work it out when sending".
    var trayMapping: [Int] = []

    var currentPlate: ThreeMF.Plate? { plates.first { $0.index == plate } ?? plates.first }
}

/// Reading Bambu Studio's sliced project files (.gcode.3mf, made with "Export plate sliced
/// file" or "Send"). An unsliced .3mf has no G-code in it and can't be printed directly.
enum ThreeMF {
    struct Filament: Codable, Equatable, Hashable {
        var id: Int
        var type: String
        /// #RRGGBB
        var color: String
        var grams: Double
    }

    struct Plate: Codable, Equatable, Identifiable {
        var index: Int
        var seconds: Int
        var grams: Double
        var filaments: [Filament]
        var id: Int { index }
    }

    struct Problem: Error, LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    /// The names of the files inside a .3mf (a zip). Reads the zip's own table of contents,
    /// so it needs no unzipping.
    static func entries(of zip: Data) -> [String] {
        // End of central directory: signature 0x06054b50, within the last 64 KB.
        let bytes = [UInt8](zip)
        guard bytes.count >= 22 else { return [] }
        var eocd = -1
        var i = bytes.count - 22
        let floor = max(0, bytes.count - 65_557)
        while i >= floor {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { return [] }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        let count = u16(eocd + 10)
        var at = u32(eocd + 16)
        var names: [String] = []
        for _ in 0..<count {
            guard at + 46 <= bytes.count, u32(at) == 0x02014b50 else { break }
            let nameLength = u16(at + 28), extra = u16(at + 30), comment = u16(at + 32)
            guard at + 46 + nameLength <= bytes.count else { break }
            names.append(String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self))
            at += 46 + nameLength + extra + comment
        }
        return names
    }

    /// The plates that have G-code in the file, with what Bambu Studio predicted for each.
    /// `sliceInfo` is Metadata/slice_info.config, if the file has one.
    static func plates(entries: [String], sliceInfo: Data?) throws -> [Plate] {
        let gcodePlates = entries.compactMap { name -> Int? in
            guard name.hasPrefix("Metadata/plate_"), name.hasSuffix(".gcode") else { return nil }
            return Int(name.dropFirst("Metadata/plate_".count).dropLast(".gcode".count))
        }.sorted()
        guard !gcodePlates.isEmpty else {
            throw Problem(message: "This file hasn't been sliced. In Bambu Studio, slice it, then use File, Export, Export plate sliced file, and add that file instead.")
        }
        let described = sliceInfo.map(SliceInfoReader.read) ?? []
        return gcodePlates.map { index in
            described.first { $0.index == index } ?? Plate(index: index, seconds: 0, grams: 0, filaments: [])
        }
    }

    /// Picks a tray for each filament: the same material and nearest colour, else the tray
    /// in use, else the first loaded one.
    static func autoMapping(for filaments: [Filament], trays: [PrinterStatus.Tray], active: Int?) -> [Int] {
        let loaded = trays.filter { !$0.isEmpty }
        guard !loaded.isEmpty else { return [] }
        func nearest(_ pool: [PrinterStatus.Tray], to colour: String) -> Int {
            pool.min { colourDistance($0.colorHex, colour) < colourDistance($1.colorHex, colour) }!.id
        }
        return filaments.map { filament in
            let sameType = loaded.filter { $0.material.uppercased() == filament.type.uppercased() }
            if !sameType.isEmpty { return nearest(sameType, to: filament.color) }
            if let active, loaded.contains(where: { $0.id == active }) { return active }
            return nearest(loaded, to: filament.color)
        }
    }

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        guard clean.count >= 6, let value = UInt32(clean.prefix(6), radix: 16) else { return nil }
        return (Double(value >> 16 & 0xFF), Double(value >> 8 & 0xFF), Double(value & 0xFF))
    }

    static func colourDistance(_ a: String, _ b: String) -> Double {
        guard let x = rgb(a), let y = rgb(b) else { return .greatestFiniteMagnitude }
        return pow(x.0 - y.0, 2) + pow(x.1 - y.1, 2) + pow(x.2 - y.2, 2)
    }

    /// The name the file is given on the printer: plain letters, digits, dashes and
    /// underscores, ending in .gcode.3mf as Bambu Studio's own uploads do.
    static func printerFileName(for name: String) -> String {
        var base = name
        for suffix in [".gcode.3mf", ".3mf"] where base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            break
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(base.unicodeScalars.map { allowed.contains($0) && $0.isASCII ? Character($0) : "_" })
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return String((trimmed.isEmpty ? "print" : trimmed).prefix(60)) + ".gcode.3mf"
    }
}

/// slice_info.config looks like:
/// <config><plate><metadata key="index" value="1"/><metadata key="prediction" value="3605"/>
///   <metadata key="weight" value="12.34"/><filament id="1" type="PLA" color="#FFFFFF" used_g="12.34"/></plate></config>
private final class SliceInfoReader: NSObject, XMLParserDelegate {
    private var plates: [ThreeMF.Plate] = []
    private var current: ThreeMF.Plate? = nil

    static func read(_ data: Data) -> [ThreeMF.Plate] {
        let reader = SliceInfoReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        return reader.plates
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "plate":
            current = ThreeMF.Plate(index: plates.count + 1, seconds: 0, grams: 0, filaments: [])
        case "metadata":
            guard current != nil, let key = attributes["key"], let value = attributes["value"] else { return }
            switch key {
            case "index": current?.index = Int(value) ?? current!.index
            case "prediction": current?.seconds = Int(Double(value) ?? 0)
            case "weight": current?.grams = Double(value) ?? 0
            default: break
            }
        case "filament":
            guard current != nil else { return }
            let filament = ThreeMF.Filament(
                id: Int(attributes["id"] ?? "") ?? (current!.filaments.count + 1),
                type: attributes["type"] ?? "",
                color: attributes["color"] ?? "",
                grams: Double(attributes["used_g"] ?? "") ?? 0
            )
            current?.filaments.append(filament)
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "plate", let plate = current {
            plates.append(plate)
            current = nil
        }
    }
}
