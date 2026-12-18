import SwiftUI
import AppKit
import Vision
import CoreImage.CIFilterBuiltins

// MARK: - Handy tools in the search box: the rows (overnight, 12–13 Dec)

/// The ⌘K rows for the handy tools. The word tools ("uuid", "roll 2d6", "#ff8800", "days until
/// christmas"…) are worked out in LauncherToolsCore.swift; this file turns them into rows with a
/// card, and adds the tools that need the Mac itself:
/// - "ip" (this Mac's addresses on the network, read from the Mac, nothing looked up online),
///   "uptime", "disk" (free space) and "mac info".
/// - Clipboard commands: Count, Clean Link (drops utm_ and other tracking bits), Paste as Plain Text,
///   Format JSON, Sort Lines, Remove Duplicate Lines, Trim, and UPPER / lower / Title Case.
/// - "Pick a Colour from the Screen" (the Mac's own colour picker loupe; copies the hex).
/// - "Copy Text from Screen": drag over any part of the screen and its words are read on this Mac
///   (Vision) and copied.
/// - "qr <text>" or "QR Code from Clipboard": copies a QR code picture to paste anywhere.
/// One switch, Settings, Search, "Handy tools" (UserDefaults launcher.tools, on). Nothing goes online.
@MainActor
enum LauncherTools {
    static let key = "launcher.tools"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    // MARK: Rows from the words typed

    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard isOn else { return [] }
        var rows = LauncherToolsCore.answers(text).enumerated().map { index, answer in row(answer, id: "tools.\(index)") }
        rows += macRows(text)
        if let qr = qrRow(text) { rows.append(qr) }
        return rows
    }

    /// A card like the calculator's; Return copies, extra forms in the actions.
    static func row(_ answer: LauncherToolsCore.Answer, id: String) -> PaletteCommand {
        PaletteCommand(id: id, title: answer.answer.count > 80 ? String(answer.answer.prefix(80)) + "…" : answer.answer,
                       subtitle: answer.question, symbol: answer.symbol, group: answer.note,
                       accessory: "Tool", verb: "Copy",
                       actions: [PaletteAction(title: "Paste", symbol: "doc.on.clipboard") { Paste.text(answer.copy) }]
                        + answer.extras.map { extra in PaletteAction(title: extra.0, symbol: "doc.on.doc") { Paste.copy(extra.1, message: "Copied") } },
                       card: .calculation(question: answer.question, answer: answer.answer.count > 160 ? String(answer.answer.prefix(160)) + "…" : answer.answer, note: answer.note),
                       remember: false) {
            Paste.copy(answer.copy, message: "Copied \(answer.copy.count > 30 ? answer.note : answer.copy)")
        }
    }

    // MARK: The Mac itself

    private static func macRows(_ text: String) -> [PaletteCommand] {
        let word = text.lowercased().trimmingCharacters(in: .whitespaces)
        var answer: LauncherToolsCore.Answer?
        switch word {
        case "ip", "ip address", "my ip", "local ip":
            let found = addresses()
            guard !found.isEmpty else { return [] }
            let main = found.first { !$0.address.contains(":") } ?? found[0]
            answer = .init(question: found.map { "\($0.name): \($0.address)" }.joined(separator: " · "), answer: main.address,
                           note: "This Mac on your network", copy: main.address, symbol: "network",
                           extras: found.map { ("Copy \($0.address)", $0.address) })
        case "uptime":
            let up = ProcessInfo.processInfo.systemUptime
            let since = Date().addingTimeInterval(-up)
            answer = .init(question: "Started \(since.formatted(date: .abbreviated, time: .shortened))", answer: duration(up),
                           note: "Mac uptime", copy: duration(up), symbol: "power")
        case "disk space", "storage", "free space":
            let home = URL(fileURLWithPath: NSHomeDirectory())
            if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
               let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity, total > 0 {
                let f = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
                let t = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
                let pct = Int((Double(free) / Double(total) * 100).rounded())
                answer = .init(question: "\(pct)% of \(t) free", answer: "\(f) free", note: "Disk space", copy: f, symbol: "internaldrive.fill")
            }
        case "mac info", "about this mac", "system info":
            let info = ProcessInfo.processInfo
            let memory = ByteCountFormatter.string(fromByteCount: Int64(info.physicalMemory), countStyle: .memory)
            let model = sysctl("hw.model") ?? "Mac"
            let chip = sysctl("machdep.cpu.brand_string") ?? "\(info.processorCount) cores"
            let os = info.operatingSystemVersion
            let summary = "\(model) · \(chip) · \(info.processorCount) cores · \(memory) memory · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
            answer = .init(question: summary, answer: "\(chip), \(memory)", note: "This Mac", copy: summary, symbol: "desktopcomputer")
        default:
            return []
        }
        return answer.map { [row($0, id: "tools.mac")] } ?? []
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds), days = total / 86_400, hours = (total % 86_400) / 3600, minutes = (total % 3600) / 60
        if days > 0 { return "\(days) day\(days == 1 ? "" : "s"), \(hours) h" }
        if hours > 0 { return "\(hours) h \(minutes) min" }
        return "\(minutes) min"
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// This Mac's own addresses (Wi-Fi, Ethernet), read from the network interfaces.
    static func addresses() -> [(name: String, address: String)] {
        var list: [(String, String)] = []
        var start: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&start) == 0, let first = start else { return [] }
        defer { freeifaddrs(start) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let p = pointer {
            defer { pointer = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            guard let addr = p.pointee.ifa_addr, flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let family = addr.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }
            let name = String(cString: p.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            // Link-local IPv6 addresses aren't useful to copy.
            if address.hasPrefix("fe80") { continue }
            list.append((name == "en0" ? "Wi-Fi or Ethernet (en0)" : name, address))
        }
        return list.sorted { !$0.1.contains(":") && $1.1.contains(":") }
    }

    // MARK: Commands that are always there

    static func commands() -> [PaletteCommand] {
        guard isOn else { return [] }
        func clip(_ id: String, _ title: String, _ subtitle: String, _ symbol: String, _ keywords: String, _ run: @escaping @MainActor (String) -> Void) -> PaletteCommand {
            PaletteCommand(id: "tools.clip.\(id)", title: title, subtitle: subtitle, symbol: symbol, group: "Clipboard",
                           keywords: "clipboard copied " + keywords, accessory: "Tool", verb: "Run") {
                guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
                    LauncherHUD.show("There's no text in the clipboard", symbol: "exclamationmark.triangle")
                    return
                }
                run(text)
            }
        }
        return [
            clip("count", "Count Words in Clipboard", "Words, characters, lines and reading time", "textformat.123", "count words characters length") { text in
                let a = LauncherToolsCore.count(text)
                LauncherHUD.show(a.answer, symbol: "textformat.123")
            },
            clip("cleanlink", "Clean Link in Clipboard", "Takes utm_ and other tracking bits off the link", "link.badge.plus", "url tracking utm clean strip link") { text in
                guard let cleaned = cleanLink(text) else {
                    LauncherHUD.show("The clipboard isn't a link", symbol: "exclamationmark.triangle")
                    return
                }
                Paste.copy(cleaned, message: cleaned == text.trimmingCharacters(in: .whitespacesAndNewlines) ? "Already clean" : "Cleaned the link")
            },
            clip("plain", "Paste as Plain Text", "Pastes the clipboard without its fonts and colours", "doc.plaintext", "plain text formatting paste unformatted") { text in
                Paste.text(text)
            },
            clip("json", "Format JSON in Clipboard", "Lays out the JSON neatly, ready to paste", "curlybraces", "json pretty format indent") { text in
                guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                      let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                      let out = String(data: pretty, encoding: .utf8) else {
                    LauncherHUD.show("The clipboard isn't JSON", symbol: "exclamationmark.triangle")
                    return
                }
                Paste.copy(out, message: "Formatted the JSON")
            },
            clip("sort", "Sort Lines in Clipboard", "A to Z, ready to paste", "arrow.up.arrow.down", "sort lines alphabetical order") { text in
                let lines = text.components(separatedBy: .newlines).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                Paste.copy(lines.joined(separator: "\n"), message: "Sorted \(lines.count) lines")
            },
            clip("dedupe", "Remove Duplicate Lines in Clipboard", "Keeps the first of each line", "line.3.horizontal.decrease", "duplicate dedupe unique lines") { text in
                var seen = Set<String>()
                let lines = text.components(separatedBy: .newlines)
                let kept = lines.filter { seen.insert($0).inserted }
                Paste.copy(kept.joined(separator: "\n"), message: "Removed \(lines.count - kept.count) duplicate\(lines.count - kept.count == 1 ? "" : "s")")
            },
            clip("trim", "Trim Clipboard", "Takes spaces and empty lines off the start and end of every line", "scissors", "trim whitespace spaces tidy") { text in
                let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                let out = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                Paste.copy(out, message: "Trimmed")
            },
            clip("upper", "Clipboard to UPPER CASE", "Ready to paste", "textformat.size.larger", "upper capitals case") { text in
                Paste.copy(text.uppercased(), message: "UPPER CASE")
            },
            clip("lower", "Clipboard to lower case", "Ready to paste", "textformat.size.smaller", "lower case") { text in
                Paste.copy(text.lowercased(), message: "lower case")
            },
            clip("title", "Clipboard to Title Case", "Ready to paste", "textformat", "title case capitalise") { text in
                Paste.copy(LauncherToolsCore.changeCase("title", text)?.answer ?? text, message: "Title Case")
            },
            clip("qr", "QR Code from Clipboard", "Copies a QR code picture of the clipboard, to paste anywhere", "qrcode", "qr code barcode share") { text in
                copyQR(text)
            },
            PaletteCommand(id: "tools.colour", title: "Pick a Colour from the Screen", subtitle: "Click anywhere to copy its colour as #RRGGBB",
                           symbol: "eyedropper", group: "Tools", keywords: "color colour picker eyedropper hex sample",
                           accessory: "Tool", verb: "Pick") {
                pickColour()
            },
            PaletteCommand(id: "tools.ocr", title: "Copy Text from Screen", subtitle: "Drag over any part of the screen; its words are read on this Mac and copied",
                           symbol: "text.viewfinder", group: "Tools", keywords: "ocr text recognise read screenshot capture scan",
                           accessory: "Tool", verb: "Start") {
                copyTextFromScreen()
            }
        ]
    }

    // MARK: Clipboard helpers

    /// Takes tracking bits (utm_*, fbclid, gclid, si…) off a link. Nil when it isn't one.
    static func cleanLink(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), var parts = URLComponents(string: trimmed), let scheme = parts.scheme,
              ["http", "https"].contains(scheme.lowercased()) else { return nil }
        let tracking: Set<String> = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid", "igshid",
                                     "si", "ref_src", "ref_url", "_hsenc", "_hsmi", "mkt_tok", "yclid", "twclid", "s_cid", "spm"]
        if let items = parts.queryItems {
            let kept = items.filter { item in
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_") && !tracking.contains(name)
            }
            parts.queryItems = kept.isEmpty ? nil : kept
        }
        return parts.string ?? trimmed
    }

    // MARK: QR codes

    private static func qrRow(_ text: String) -> PaletteCommand? {
        let (head, rest) = LauncherToolsCore.split(text)
        guard head.lowercased() == "qr", !rest.isEmpty else { return nil }
        return PaletteCommand(id: "tools.qr", title: "QR Code for \u{201C}\(rest.count > 50 ? String(rest.prefix(50)) + "…" : rest)\u{201D}",
                              subtitle: "Copies a QR code picture, to paste anywhere", symbol: "qrcode", group: "QR code",
                              accessory: "Tool", verb: "Copy QR Code", remember: false) {
            copyQR(rest)
        }
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        // Draw it into a plain bitmap so every app can paste it.
        guard let cg = CIContext().createCGImage(output, from: output.extent) else { return image }
        return NSImage(cgImage: cg, size: rep.size)
    }

    static func copyQR(_ text: String) {
        guard text.utf8.count <= 2000, let image = qrImage(text) else {
            LauncherHUD.show("That's too long for a QR code", symbol: "exclamationmark.triangle")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        LauncherHUD.show("Copied a QR code", symbol: "qrcode")
    }

    // MARK: Colour picker

    private static var sampler: NSColorSampler?

    static func pickColour() {
        let s = NSColorSampler()
        sampler = s
        s.show { colour in
            Task { @MainActor in
                LauncherTools.sampler = nil
                guard let rgb = colour?.usingColorSpace(.sRGB) else { return }
                let hex = String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                                 Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
                Paste.copy(hex, message: "Copied \(hex)")
            }
        }
    }

    // MARK: Text from the screen

    /// Lets you drag over part of the screen (the Mac's own screenshot tool, nothing saved), reads the
    /// words with Vision on this Mac, and copies them.
    static func copyTextFromScreen() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ld-ocr-\(UUID().uuidString).png")
        Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-x", file.path]
            do { try process.run() } catch { return }
            process.waitUntilExit()
            defer { try? FileManager.default.removeItem(at: file) }
            guard let image = NSImage(contentsOf: file),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }   // Cancelled with Esc.
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: cg).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let text = lines.joined(separator: "\n")
            await MainActor.run {
                if text.isEmpty {
                    LauncherHUD.show("No words found there", symbol: "text.viewfinder")
                } else {
                    Paste.copy(text, message: "Copied \(lines.count) line\(lines.count == 1 ? "" : "s") of text")
                }
            }
        }
    }
}

// MARK: - Settings

/// Settings, Search, "Handy tools".
struct LauncherToolsSettings: View {
    @AppStorage(LauncherTools.key) private var isOn = true

    var body: some View {
        Toggle("Handy tools in the search box", isOn: $isOn)
        Text("Type \u{201C}uuid\u{201D}, \u{201C}roll 2d6\u{201D}, \u{201C}flip\u{201D}, \u{201C}random 1-10\u{201D}, \u{201C}pick tea or coffee\u{201D}, \u{201C}count …\u{201D}, \u{201C}title …\u{201D}, \u{201C}slug …\u{201D}, \u{201C}base64 …\u{201D}, \u{201C}sha256 …\u{201D}, \u{201C}#ff8800\u{201D}, \u{201C}hex 255\u{201D}, \u{201C}roman 2026\u{201D}, \u{201C}week number\u{201D}, \u{201C}unix\u{201D}, \u{201C}days until christmas\u{201D}, \u{201C}age 14 march 1990\u{201D}, \u{201C}split 120 4\u{201D}, \u{201C}moon\u{201D}, \u{201C}ip\u{201D}, \u{201C}uptime\u{201D}, \u{201C}disk space\u{201D}, \u{201C}qr …\u{201D} or \u{201C}lorem\u{201D}. Plus clipboard tools (clean link, plain text, format JSON, sort lines), a colour picker and Copy Text from Screen. Everything is worked out on this Mac.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
