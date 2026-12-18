import SwiftUI
import CryptoKit
import CoreImage.CIFilterBuiltins

// Toolbox: code and data tools. JSON, regex, encode/decode, compare text, timestamps,
// Markdown preview and QR codes. All on this Mac.

private func box(_ text: Binding<String>, height: CGFloat = 180, mono: Bool = true) -> some View {
    TextEditor(text: text).font(mono ? .body.monospaced() : .body).frame(minHeight: height).scrollContentBackground(.hidden)
        .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
}

// MARK: - JSON

struct JSONToolView: View {
    @State private var text = "{\"name\":\"Joey\",\"tools\":[\"timer\",\"dice\"],\"ok\":true}"
    @State private var message = ""
    @State private var good = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            box($text, height: 300)
            HStack {
                Button("Tidy") { run(pretty: true) }
                Button("Squash") { run(pretty: false) }
                Button("Sort Keys") { run(pretty: true, sorted: true) }
                Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Button("Copy") { Paste.copy(text) }
                Spacer()
                if !message.isEmpty {
                    Label(message, systemImage: good ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(good ? Theme.good : Theme.warn).font(.callout)
                }
            }
        }
    }

    private func run(pretty: Bool, sorted: Bool = false) {
        do {
            let obj = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
            var opts: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
            if pretty { opts.insert(.prettyPrinted) }
            if sorted { opts.insert(.sortedKeys) }
            let data = try JSONSerialization.data(withJSONObject: obj, options: opts)
            text = String(data: data, encoding: .utf8) ?? text
            good = true; message = "Valid JSON"
        } catch {
            good = false
            message = "Not valid JSON: " + ((error as NSError).userInfo["NSDebugDescription"] as? String ?? error.localizedDescription)
        }
    }
}

// MARK: - Regex

struct RegexToolView: View {
    @AppStorage("toolbox.regex.pattern") private var pattern = "\\b\\w+@\\w+\\.\\w+\\b"
    @State private var text = "Write to hello@example.com or help@site.org any time."
    @State private var ignoreCase = true
    @State private var replace = ""

    var body: some View {
        let regex = try? NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
        let ns = text as NSString
        let matches = regex?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Pattern", text: $pattern).textFieldStyle(.roundedBorder).font(.body.monospaced())
                Toggle("Ignore case", isOn: $ignoreCase)
            }
            if regex == nil { Text("That pattern isn't valid yet.").foregroundStyle(Theme.warn).font(.callout) }
            box($text, height: 140, mono: false)
            Panel("\(matches.count) \(matches.count == 1 ? "match" : "matches")") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(matches.prefix(50).enumerated()), id: \.offset) { i, m in
                        HStack(alignment: .top) {
                            Text("\(i + 1)").foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
                            Text(ns.substring(with: m.range)).font(.body.monospaced()).textSelection(.enabled)
                            if m.numberOfRanges > 1 {
                                Text((1..<m.numberOfRanges).compactMap { m.range(at: $0).location == NSNotFound ? nil : "$\($0)=" + ns.substring(with: m.range(at: $0)) }.joined(separator: "  "))
                                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            HStack {
                TextField("Replace with ($1 for groups)", text: $replace).textFieldStyle(.roundedBorder)
                Button("Replace All") {
                    if let regex { text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: replace) }
                }
                Button("Copy Matches") { Paste.copy(matches.map { ns.substring(with: $0.range) }.joined(separator: "\n")) }
            }
            HStack(spacing: 6) {
                Text("Handy:").font(.caption).foregroundStyle(.secondary)
                ForEach([("Email", "\\b[\\w.+-]+@[\\w-]+\\.[\\w.]+\\b"), ("Number", "-?\\d+(\\.\\d+)?"), ("Link", "https?://\\S+"), ("Phone", "\\+?\\d[\\d ]{7,}\\d"), ("Hashtag", "#\\w+")], id: \.0) { h in
                    Button(h.0) { pattern = h.1 }.controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Encode and decode

struct EncodeToolView: View {
    @State private var input = "Hello, Joey!"

    var body: some View {
        let data = Data(input.utf8)
        VStack(alignment: .leading, spacing: 12) {
            box($input, height: 110, mono: false)
            Panel("Encoded") {
                VStack(spacing: 6) {
                    ToolCopyRow(label: "Base64", value: data.base64EncodedString())
                    ToolCopyRow(label: "URL", value: input.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
                    ToolCopyRow(label: "Hex", value: data.map { String(format: "%02x", $0) }.joined())
                    ToolCopyRow(label: "Binary", value: data.prefix(16).map { String($0, radix: 2).leftPad(8) }.joined(separator: " ") + (data.count > 16 ? " …" : ""))
                    ToolCopyRow(label: "HTML", value: input.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;"))
                }
            }
            Panel("Decoded (if it is one)") {
                VStack(spacing: 6) {
                    if let d = Data(base64Encoded: input.trimmingCharacters(in: .whitespacesAndNewlines)), let s = String(data: d, encoding: .utf8) {
                        ToolCopyRow(label: "From Base64", value: s)
                    }
                    if let s = input.removingPercentEncoding, s != input { ToolCopyRow(label: "From URL", value: s) }
                    if input.count % 2 == 0, input.allSatisfy(\.isHexDigit), !input.isEmpty {
                        let bytes = stride(from: 0, to: input.count, by: 2).compactMap { i -> UInt8? in
                            let a = input.index(input.startIndex, offsetBy: i); return UInt8(input[a...input.index(after: a)], radix: 16)
                        }
                        if let s = String(bytes: bytes, encoding: .utf8) { ToolCopyRow(label: "From hex", value: s) }
                    }
                }
            }
            Panel("Fingerprints") {
                VStack(spacing: 6) {
                    ToolCopyRow(label: "SHA-256", value: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
                    ToolCopyRow(label: "SHA-1", value: Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined())
                    ToolCopyRow(label: "MD5", value: Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined())
                }
                .font(.caption.monospaced())
            }
        }
    }
}

private extension String {
    func leftPad(_ n: Int) -> String { count >= n ? self : String(repeating: "0", count: n - count) + self }
}

// MARK: - Compare text

struct DiffToolView: View {
    @State private var left = "apples\nbread\nmilk\neggs"
    @State private var right = "apples\nbutter\nmilk\neggs\ncoffee"

    var body: some View {
        let a = left.components(separatedBy: "\n"), b = right.components(separatedBy: "\n")
        let diff = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading) { Text("Before").font(.headline); box($left, height: 160) }
                VStack(alignment: .leading) { Text("After").font(.headline); box($right, height: 160) }
            }
            Panel("Changes: \(removed.count) taken out, \(inserted.count) added") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(a.enumerated()), id: \.offset) { i, line in
                        if removed.contains(i) { diffLine("−", line, Theme.warn) }
                    }
                    ForEach(Array(b.enumerated()), id: \.offset) { i, line in
                        if inserted.contains(i) { diffLine("+", line, Theme.good) }
                    }
                    if removed.isEmpty && inserted.isEmpty { Text("They're the same.").foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func diffLine(_ mark: String, _ line: String, _ c: Color) -> some View {
        HStack { Text(mark).bold(); Text(line).textSelection(.enabled); Spacer() }
            .font(.body.monospaced()).foregroundStyle(c)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(c.opacity(0.1)))
    }
}

// MARK: - Timestamps

struct TimestampToolView: View {
    @State private var unix = String(Int(Date().timeIntervalSince1970))
    @State private var date = Date()

    var body: some View {
        let parsed: Date? = Double(unix.trimmingCharacters(in: .whitespaces)).map { $0 > 1e12 ? Date(timeIntervalSince1970: $0 / 1000) : Date(timeIntervalSince1970: $0) }
        VStack(alignment: .leading, spacing: 16) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Surface {
                    VStack(spacing: 6) {
                        ToolCopyRow(label: "Now (seconds)", value: String(Int(ctx.date.timeIntervalSince1970)))
                        ToolCopyRow(label: "Now (milliseconds)", value: String(Int(ctx.date.timeIntervalSince1970 * 1000)))
                        ToolCopyRow(label: "ISO 8601", value: ISO8601DateFormatter().string(from: ctx.date))
                    }
                }
            }
            Panel("Number to date") {
                TextField("1700000000", text: $unix).textFieldStyle(.roundedBorder).font(.body.monospaced())
                if let parsed {
                    ToolCopyRow(label: "Here", value: parsed.formatted(date: .complete, time: .standard))
                    ToolCopyRow(label: "UTC", value: ISO8601DateFormatter().string(from: parsed))
                    ToolCopyRow(label: "From now", value: RelativeDateTimeFormatter().localizedString(for: parsed, relativeTo: Date()))
                } else {
                    Text("Type a Unix time in seconds or milliseconds.").foregroundStyle(.secondary).font(.callout)
                }
            }
            Panel("Date to number") {
                DatePicker("Date", selection: $date)
                ToolCopyRow(label: "Seconds", value: String(Int(date.timeIntervalSince1970)))
                ToolCopyRow(label: "Milliseconds", value: String(Int(date.timeIntervalSince1970 * 1000)))
            }
        }
    }
}

// MARK: - Markdown preview

struct MarkdownToolView: View {
    @AppStorage("toolbox.markdown.text") private var text = "# Hello\n\nThis is **bold**, this is *italic* and this is `code`.\n\n- One\n- Two\n\n[A link](https://example.com)"

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            box($text, height: 380)
            Surface {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                            Self.render(line)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .frame(minHeight: 360)
            }
        }
    }

    @ViewBuilder static func render(_ line: String) -> some View {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("### ") { inline(String(t.dropFirst(4))).font(.title3.weight(.semibold)) }
        else if t.hasPrefix("## ") { inline(String(t.dropFirst(3))).font(.title2.weight(.semibold)) }
        else if t.hasPrefix("# ") { inline(String(t.dropFirst(2))).font(.title.weight(.bold)) }
        else if t.hasPrefix("- ") || t.hasPrefix("* ") { HStack(alignment: .top) { Text("•"); inline(String(t.dropFirst(2))) } }
        else if t.hasPrefix("> ") { inline(String(t.dropFirst(2))).italic().foregroundStyle(.secondary).padding(.leading, 10)
            .overlay(Rectangle().fill(Theme.accent).frame(width: 3), alignment: .leading) }
        else if t == "---" { Divider() }
        else if t.isEmpty { Spacer().frame(height: 4) }
        else { inline(t) }
    }

    static func inline(_ s: String) -> Text {
        if let a = try? AttributedString(markdown: s) { return Text(a) }
        return Text(s)
    }
}

// MARK: - QR codes

struct QRToolView: View {
    @State private var text = "https://example.com"
    @State private var image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Text or link", text: $text, axis: .vertical).textFieldStyle(.roundedBorder)
            HStack(spacing: 6) {
                Button("Wi-Fi network…") { text = "WIFI:T:WPA;S:NetworkName;P:password;;" }
                Button("Email") { text = "mailto:someone@example.com" }
                Button("Phone") { text = "tel:+61400000000" }
            }
            .controlSize(.small)
            if let image {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 240, height: 240)
                    .padding(12).background(RoundedRectangle(cornerRadius: 12).fill(.white))
                HStack {
                    Button("Copy Image") { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image]) }
                    Button("Save…") { save(image) }
                }
            }
            Text("Made on this Mac. For Wi-Fi, put your network's name and password in place of the examples; the code is never saved.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { make() }
        .onChange(of: text) { _, _ in make() }
    }

    private func make() {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { image = nil; return }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        image = img
    }

    private func save(_ img: NSImage) {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "QR code.png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let url = panel.url { try? png.write(to: url) }
    }
}
