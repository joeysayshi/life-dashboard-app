import Foundation

/// Getting a file onto the printer and starting it. Bambu printers take files over FTPS
/// (TLS from the first byte, port 990, user "bblp", the LAN access code as password), and
/// then a "project_file" command over MQTT starts the print. The upload uses the curl that
/// comes with macOS, which handles FTPS's second TLS connection for the data.
enum PrinterTransfer {
    struct Failure: Error, LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    static var curlPath = "/usr/bin/curl"

    /// curl's arguments for an upload. The password goes in through stdin (see `credentials`)
    /// so it never appears in the list of running programs.
    static func uploadArguments(file: String, host: String, remoteName: String, port: Int = 990) -> [String] {
        [
            "--silent", "--show-error", "--progress-bar",
            "--config", "-",
            "--insecure",               // the printer's certificate is its own, not a public one
            "--tls-max", "1.2",         // P2S firmware doesn't answer a TLS 1.3 hello
            "--ftp-pasv", "--disable-epsv", "--ftp-skip-pasv-ip",
            "--connect-timeout", "10",
            "--speed-limit", "1024", "--speed-time", "30",
            "--upload-file", file,
            "ftps://\(host):\(port)/\(remoteName)",
        ]
    }

    static func listArguments(host: String, port: Int = 990) -> [String] {
        [
            "--silent", "--show-error",
            "--config", "-",
            "--insecure", "--tls-max", "1.2",
            "--ftp-pasv", "--disable-epsv", "--ftp-skip-pasv-ip",
            "--connect-timeout", "10", "--max-time", "30",
            "--list-only",
            "ftps://\(host):\(port)/",
        ]
    }

    /// curl's config file format, given on stdin.
    static func credentials(accessCode: String) -> String {
        let escaped = accessCode.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "user = \"bblp:\(escaped)\"\n"
    }

    /// Reads the last percentage out of curl's progress bar ("####   42.5%").
    static func progress(in text: String) -> Double? {
        let pieces = text.split(whereSeparator: { $0 == "\r" || $0 == "\n" })
        for piece in pieces.reversed() {
            guard let percentSign = piece.lastIndex(of: "%") else { continue }
            let before = piece[..<percentSign]
            let number = before.split(separator: " ").last.map(String.init) ?? ""
            if let value = Double(number) { return min(max(value / 100, 0), 1) }
        }
        return nil
    }

    static func friendly(curlExit code: Int32, stderr: String) -> String {
        let detail = stderr.split(separator: "\n").last.map { String($0).replacingOccurrences(of: "curl: ", with: "") } ?? ""
        switch code {
        case 6, 7: return "Couldn't reach the printer. Check it's on and the address is right."
        case 28: return "The printer stopped answering while the file was being sent."
        case 35: return "The secure connection to the printer failed. Make sure LAN Only mode and Developer Mode are on."
        case 67: return "The printer didn't accept the access code. Check it on the printer's screen (it changes when LAN mode is switched)."
        case 9, 25: return "The printer wouldn't store the file. Check a USB drive or SD card is in it and has room."
        default: return detail.isEmpty ? "Sending the file failed (curl \(code))." : "Sending the file failed: \(detail)"
        }
    }

    /// Runs curl, feeding the credentials on stdin and reporting progress from its stderr.
    static func run(_ arguments: [String], accessCode: String, progress: (@Sendable (Double) -> Void)? = nil) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: curlPath)
            process.arguments = arguments
            let input = Pipe(), output = Pipe(), errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors

            let collected = Collected()
            output.fileHandleForReading.readabilityHandler = { handle in
                collected.appendOutput(handle.availableData)
            }
            errors.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                collected.appendError(data)
                if let progress, let value = Self.progress(in: String(decoding: data, as: UTF8.self)) {
                    progress(value)
                }
            }
            process.terminationHandler = { finished in
                output.fileHandleForReading.readabilityHandler = nil
                errors.fileHandleForReading.readabilityHandler = nil
                collected.appendOutput(output.fileHandleForReading.readDataToEndOfFile())
                collected.appendError(errors.fileHandleForReading.readDataToEndOfFile())
                let out = collected.outputText, err = collected.errorText
                if finished.terminationStatus == 0 {
                    continuation.resume(returning: out)
                } else {
                    continuation.resume(throwing: Failure(message: friendly(curlExit: finished.terminationStatus, stderr: err)))
                }
            }
            do {
                try process.run()
                input.fileHandleForWriting.write(Data(credentials(accessCode: accessCode).utf8))
                try? input.fileHandleForWriting.close()
            } catch {
                continuation.resume(throwing: Failure(message: "Couldn't run curl: \(error.localizedDescription)"))
            }
        }
    }

    static func upload(file: URL, host: String, accessCode: String, remoteName: String, port: Int = 990,
                       progress: (@Sendable (Double) -> Void)? = nil) async throws {
        _ = try await run(uploadArguments(file: file.path, host: host, remoteName: remoteName, port: port),
                          accessCode: accessCode, progress: progress)
    }

    static func listFiles(host: String, accessCode: String, port: Int = 990) async throws -> [String] {
        let text = try await run(listArguments(host: host, port: port), accessCode: accessCode)
        return text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The MQTT command that starts a file already on the printer.
    static func startCommand(job: PrintJob, remoteName: String, sequence: Int, hasAMS: Bool) -> [String: Any] {
        let useAMS = job.useAMS && hasAMS && !job.trayMapping.isEmpty
        return ["print": [
            "sequence_id": String(sequence),
            "command": "project_file",
            "param": "Metadata/plate_\(job.plate).gcode",
            "url": "file:///sdcard/\(remoteName)",
            "subtask_name": job.name,
            "project_id": "0",
            "profile_id": "0",
            "task_id": "0",
            "subtask_id": "0",
            "bed_type": "auto",
            "timelapse": job.timelapse,
            "bed_leveling": job.levelBed,
            "flow_cali": job.flowCalibration,
            "vibration_cali": true,
            "layer_inspect": true,
            "use_ams": useAMS,
            "ams_mapping": useAMS ? job.trayMapping : [0],
        ] as [String: Any]]
    }
}

extension ThreeMF {
    /// One file out of a .3mf, using the unzip that comes with macOS. Nil if it isn't there.
    static func readEntry(_ file: URL, _ name: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", file.path, name]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 && !data.isEmpty ? data : nil
    }
}

/// curl's output, gathered from two pipes that may report on different threads.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var output = Data()
    private var errors = Data()

    func appendOutput(_ data: Data) { lock.lock(); output += data; lock.unlock() }
    func appendError(_ data: Data) { lock.lock(); errors += data; lock.unlock() }
    var outputText: String { lock.lock(); defer { lock.unlock() }; return String(decoding: output, as: UTF8.self) }
    var errorText: String { lock.lock(); defer { lock.unlock() }; return String(decoding: errors, as: UTF8.self) }
}

/// The P2S camera is an RTSPS stream (port 322, user "bblp", the access code), which macOS
/// can't play by itself. If ffmpeg is installed (Homebrew: `brew install ffmpeg`), it turns
/// the stream into JPEG pictures a few times a second.
enum CameraStream {
    static let ffmpegCandidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]

    static var ffmpegPath: String? {
        ffmpegCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The camera address with the login put in, e.g. rtsps://bblp:CODE@192.168.1.20:322/streaming/live/1.
    static func url(from reported: String?, host: String, accessCode: String) -> String {
        var components = URLComponents(string: reported ?? "") ?? URLComponents()
        if components.scheme == nil { components.scheme = "rtsps" }
        if components.host == nil || components.host?.isEmpty == true { components.host = host }
        if components.port == nil { components.port = 322 }
        if components.path.isEmpty { components.path = "/streaming/live/1" }
        components.user = "bblp"
        components.password = accessCode
        return components.string ?? "rtsps://bblp:\(accessCode)@\(host):322/streaming/live/1"
    }

    /// The plain local address of the camera relay (see CameraRelay), with the login in it.
    static func localURL(port: UInt16, accessCode: String) -> String {
        let code = accessCode.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? accessCode
        return "rtsp://bblp:\(code)@127.0.0.1:\(port)/streaming/live/1"
    }

    /// The P2S camera server redirects any request addressed rtsp:// to rtsps://, which would
    /// send ffmpeg around the relay. So the relay rewrites just the request line of each RTSP
    /// request ("DESCRIBE rtsp://127.0.0.1:PORT/... RTSP/1.0") to the printer's rtsps:// address.
    /// The Authorization header is left alone: the printer checks the login against the
    /// address written there, which is what ffmpeg signed. Interleaved video ($ frames) passes
    /// through untouched.
    static func rewriteRequestLines(_ data: Data, localPort: UInt16, host: String) -> Data {
        guard let first = data.first, first >= 0x41, first <= 0x5A else { return data }
        let local = " rtsp://127.0.0.1:\(localPort)"
        let text = String(decoding: data, as: UTF8.self)
        guard text.contains(local), Data(text.utf8) == data else { return data }
        let lines = text.components(separatedBy: "\r\n").map { line -> String in
            guard let space = line.firstIndex(of: " ") else { return line }
            let method = line[..<space]
            guard !method.isEmpty, method.allSatisfy({ ($0 >= "A" && $0 <= "Z") || $0 == "_" }),
                  line[space...].hasPrefix(local) else { return line }
            return String(method) + " rtsps://\(host)" + line[line.index(space, offsetBy: local.count)...]
        }
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    /// What to tell the user when ffmpeg stops. The access code is never shown.
    static func explain(_ stderr: String, accessCode: String, relayProblem: String?) -> String {
        if let relayProblem { return relayProblem }
        let text = accessCode.isEmpty ? stderr : stderr.replacingOccurrences(of: accessCode, with: "••••")
        if text.contains("401") { return "The camera didn't accept the access code." }
        if text.contains("404") { return "The printer has no camera stream at that address. Is LAN Only Liveview on?" }
        if text.contains("Connection refused") { return "The printer refused the camera connection. Is LAN Only Liveview on?" }
        let line = text.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? "The camera stream ended." : line
    }

    static func arguments(url: String, framesPerSecond: Int = 3) -> [String] {
        ["-nostdin", "-hide_banner", "-loglevel", "error",
         "-rtsp_transport", "tcp", "-i", url,
         "-an", "-vf", "fps=\(framesPerSecond),scale=1280:-2",
         "-q:v", "5", "-f", "image2pipe", "-vcodec", "mjpeg", "-"]
    }

    /// Takes whole JPEG pictures off the front of `buffer`.
    static func takeFrames(from buffer: inout Data) -> [Data] {
        var frames: [Data] = []
        let bytes = [UInt8](buffer)
        var start: Int? = nil
        var consumed = 0
        var i = 0
        while i + 1 < bytes.count {
            if bytes[i] == 0xFF && bytes[i + 1] == 0xD8 && start == nil {
                start = i
                i += 2
                continue
            }
            if bytes[i] == 0xFF && bytes[i + 1] == 0xD9, let s = start {
                frames.append(Data(bytes[s...(i + 1)]))
                start = nil
                consumed = i + 2
                i += 2
                continue
            }
            i += 1
        }
        if let s = start {
            consumed = s
        } else if consumed == 0 && bytes.count > 4_000_000 {
            consumed = bytes.count   // junk with no picture in it
        }
        buffer = consumed > 0 ? Data(bytes[consumed...]) : buffer
        return frames
    }
}
