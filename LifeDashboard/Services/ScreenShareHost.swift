import Foundation
import AppKit
import WebKit
import ScreenCaptureKit
import CoreImage
import CoreMedia
import ImageIO

/// The Mac end of the work-computer picture (see ScreenShare.swift).
///
/// macOS's own web engine does the WebRTC part, so no outside package is needed: a hidden
/// WKWebView runs a tiny page (below) that draws the screen onto a canvas, sends that canvas as
/// hardware-encoded H.264 video, and passes keyboard and mouse messages back here.
/// ScreenCaptureKit supplies the frames: only when something on screen changes, without the
/// pointer (the browser draws its own, so moving feels instant), and never Tap In's lock windows.
@MainActor
final class ScreenShareHost: NSObject {
    var onMessage: (@MainActor (String) -> Void)?
    var onClosed: (@MainActor () -> Void)?
    private(set) var isRunning = false
    private(set) var displayID: CGDirectDisplayID = CGMainDisplayID()

    private var window: NSWindow?
    private var web: WKWebView?
    private let frames = FrameStore()
    private var capture: Capture?
    private var sharp = true
    private var filterTimer: Timer?

    // MARK: Debug log (App Support/LifeDashboard/screenshare-debug.log, 0600, last 400 lines)
    // Connection steps and states only, never the password or anything typed.

    static func debug(_ line: String) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LifeDashboard", isDirectory: true)
        let url = dir.appendingPathComponent("screenshare-debug.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append("\(stamp) \(line.prefix(300))")
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: Start and stop

    /// Starts the screen and the page, and returns the WebRTC offer for the browser.
    func makeOffer(ice: [[String: Any]], sharp: Bool) async throws -> String {
        stop()
        Self.debug("offer: starting picture")
        self.sharp = sharp
        displayID = CGMainDisplayID()
        let size = Self.pictureSize(for: displayID, sharp: sharp)

        let capture = Capture(store: frames)
        try await capture.start(displayID: displayID, size: size, sharp: sharp)
        self.capture = capture

        let web = makeWebView()
        try await load(web)
        isRunning = true
        filterTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshFilter() }
        }
        let result = try await web.callAsyncJavaScript(
            "return await makeOffer(ice, width, height, sharp)",
            arguments: ["ice": ice, "width": Int(size.width), "height": Int(size.height), "sharp": sharp],
            in: nil, contentWorld: .page)
        guard let sdp = result as? String, !sdp.isEmpty else { throw LinkError("No offer.") }
        let routes = sdp.components(separatedBy: "\n").filter { $0.hasPrefix("a=candidate") }.count
        Self.debug("offer: ready, \(routes) routes, picture \(Int(size.width))x\(Int(size.height))")
        return sdp
    }

    func setAnswer(_ sdp: String) async throws {
        guard let web else { Self.debug("answer: no page (already stopped)"); return }
        let routes = sdp.components(separatedBy: "\n").filter { $0.hasPrefix("a=candidate") }.count
        Self.debug("answer: received, \(routes) browser routes")
        _ = try await web.callAsyncJavaScript("await takeAnswer(sdp); return true",
                                              arguments: ["sdp": sdp], in: nil, contentWorld: .page)
    }

    func stop() {
        if isRunning { Self.debug("stop") }
        filterTimer?.invalidate()
        filterTimer = nil
        if let web {
            web.evaluateJavaScript("try { hangUp() } catch (e) {}", completionHandler: nil)
            web.configuration.userContentController.removeScriptMessageHandler(forName: "share")
        }
        web = nil
        window?.orderOut(nil)
        window = nil
        let capture = self.capture
        self.capture = nil
        Task { await capture?.stop() }
        frames.reset()
        isRunning = false
    }

    /// A message to the browser over the data channel.
    func send(_ object: [String: Any]) {
        guard let web, let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        web.callAsyncJavaScript("sendToBrowser(text)", arguments: ["text": text], in: nil, in: .page,
                                completionHandler: nil)
    }

    func setQuality(sharp: Bool) {
        guard isRunning, sharp != self.sharp else { return }
        self.sharp = sharp
        let size = Self.pictureSize(for: displayID, sharp: sharp)
        Task { try? await capture?.update(size: size, sharp: sharp) }
        web?.callAsyncJavaScript("setQuality(sharp, width, height)",
                                 arguments: ["sharp": sharp, "width": Int(size.width), "height": Int(size.height)],
                                 in: nil, in: .page, completionHandler: nil)
    }

    /// Keeps Tap In's lock windows out of the picture (they come and go with Away).
    func refreshFilter() {
        let hidden = Set(AwayLock.shared.remoteWindowIDs)
        Task { await capture?.exclude(hidden) }
    }

    /// Sharp: the display's real pixels up to 2560 wide. Smooth: up to 1920 wide.
    static func pictureSize(for display: CGDirectDisplayID, sharp: Bool) -> CGSize {
        let mode = CGDisplayCopyDisplayMode(display)
        let pixelsWide = Double(mode?.pixelWidth ?? CGDisplayPixelsWide(display))
        let pixelsHigh = Double(mode?.pixelHeight ?? CGDisplayPixelsHigh(display))
        let limit = sharp ? 2560.0 : 1920.0
        let scale = min(1, limit / max(1, pixelsWide))
        // Even sizes keep video encoders happy.
        let w = (Int(pixelsWide * scale) / 2) * 2
        let h = (Int(pixelsHigh * scale) / 2) * 2
        return CGSize(width: max(2, w), height: max(2, h))
    }

    // MARK: The hidden page

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(frames, forURLScheme: "ldscreen")
        config.userContentController.add(WeakHandler(self), name: "share")
        config.mediaTypesRequiringUserActionForPlayback = []
        if #available(macOS 14.0, *) {
            // Keep running at full speed although nobody can see this window.
            config.preferences.inactiveSchedulingPolicy = .none
        }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), configuration: config)
        // A 2-point, nearly see-through window in the screen's corner, so macOS treats the page as
        // visible and never pauses it (an off-screen window let the connection stall).
        let corner = NSScreen.main?.frame.origin ?? .zero
        let window = NSWindow(contentRect: NSRect(x: corner.x, y: corner.y, width: 2, height: 2),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.level = .floating
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        window.isExcludedFromWindowsMenu = true
        window.contentView = web
        window.orderFrontRegardless()
        self.window = window
        self.web = web
        return web
    }

    private func load(_ web: WKWebView) async throws {
        let waiter = LoadWaiter()
        web.navigationDelegate = waiter
        web.load(URLRequest(url: URL(string: "ldscreen://host/index.html")!))
        try await waiter.wait()
        web.navigationDelegate = nil
    }

    fileprivate func fromPage(_ body: Any) {
        guard let dict = body as? [String: Any], let kind = dict["k"] as? String else { return }
        switch kind {
        case "msg":
            if let text = dict["d"] as? String, text.utf8.count < 4096 { onMessage?(text) }
        case "closed":
            Self.debug("page: link closed")
            if isRunning { onClosed?() }
        case "log":
            if let text = dict["d"] as? String { Self.debug("page: " + text) }
        default:
            break
        }
    }

    static let page = """
    <!DOCTYPE html><html><head><meta charset="utf-8"></head><body>
    <canvas id="c" width="16" height="16"></canvas>
    <script>
    "use strict";
    let pc = null, dc = null, canvas = document.getElementById("c"), ctx = canvas.getContext("2d", { alpha: false });
    let track = null, sender = null, seq = 0, running = false, sharpNow = true;
    const tell = (m) => window.webkit.messageHandlers.share.postMessage(m);
    const log = (text) => tell({ k: "log", d: String(text) });
    window.addEventListener("error", (e) => log("error: " + e.message));
    window.addEventListener("unhandledrejection", (e) => log("rejected: " + (e.reason && e.reason.message || e.reason)));
    var pumpErrors = 0, frameCount = 0;

    async function pump() {
      while (running) {
        try {
          const r = await fetch("ldscreen://host/frame?after=" + seq, { cache: "no-store" });
          if (!running) break;
          if (r.status !== 200) { await new Promise((ok) => setTimeout(ok, 20)); continue; }
          seq = Number(r.headers.get("x-seq")) || seq + 1;
          const bitmap = await createImageBitmap(await r.blob());
          if (canvas.width !== bitmap.width || canvas.height !== bitmap.height) {
            canvas.width = bitmap.width; canvas.height = bitmap.height;
          }
          ctx.drawImage(bitmap, 0, 0);
          bitmap.close && bitmap.close();
          if (track && track.requestFrame) track.requestFrame();
          if (++frameCount === 1) log("first frame drawn " + canvas.width + "x" + canvas.height);
        } catch (e) {
          if (pumpErrors++ < 3) log("frame error: " + (e && e.message || e));
          await new Promise((ok) => setTimeout(ok, 50));
        }
      }
    }

    async function tune() {
      if (!sender) return;
      const p = sender.getParameters();
      if (!p.encodings || !p.encodings.length) p.encodings = [{}];
      p.encodings[0].maxBitrate = sharpNow ? 14000000 : 7000000;
      p.encodings[0].maxFramerate = 60;
      p.degradationPreference = sharpNow ? "maintain-resolution" : "balanced";
      try { await sender.setParameters(p); } catch (e) {}
      if (track) track.contentHint = sharpNow ? "detail" : "motion";
    }

    async function makeOffer(ice, width, height, sharp) {
      sharpNow = sharp;
      canvas.width = width; canvas.height = height;
      ctx.fillStyle = "#000"; ctx.fillRect(0, 0, width, height);
      const stream = canvas.captureStream(0);
      track = stream.getVideoTracks()[0];
      if (!track.requestFrame) { track.stop(); const s = canvas.captureStream(60); track = s.getVideoTracks()[0]; }
      pc = new RTCPeerConnection({ iceServers: ice });
      dc = pc.createDataChannel("input", { ordered: true });
      dc.onmessage = (e) => tell({ k: "msg", d: String(e.data) });
      dc.onopen = () => log("link open");
      dc.onerror = (e) => log("link error: " + (e && e.error && e.error.message || "unknown"));
      dc.onclose = () => tell({ k: "closed" });
      pc.oniceconnectionstatechange = () => log("ice: " + (pc && pc.iceConnectionState));
      pc.onicegatheringstatechange = () => log("gathering: " + (pc && pc.iceGatheringState));
      pc.onconnectionstatechange = () => {
        log("connection: " + (pc && pc.connectionState));
        if (pc && (pc.connectionState === "failed" || pc.connectionState === "closed")) tell({ k: "closed" });
      };
      const t = pc.addTransceiver(track, { direction: "sendonly", streams: [new MediaStream([track])] });
      sender = t.sender;
      try {
        const caps = RTCRtpSender.getCapabilities("video");
        const h264 = caps.codecs.filter((c) => /h264/i.test(c.mimeType));
        const rest = caps.codecs.filter((c) => !/h264/i.test(c.mimeType));
        if (h264.length && t.setCodecPreferences) t.setCodecPreferences([...h264, ...rest]);
      } catch (e) {}
      await pc.setLocalDescription(await pc.createOffer());
      await new Promise((done) => {
        if (pc.iceGatheringState === "complete") return done();
        pc.addEventListener("icegatheringstatechange", () => { if (pc.iceGatheringState === "complete") done(); });
        setTimeout(done, 3000);
      });
      running = true;
      pump();
      await tune();
      return pc.localDescription.sdp;
    }

    async function takeAnswer(sdp) {
      if (!pc) { log("answer arrived but the connection is gone"); return; }
      await pc.setRemoteDescription({ type: "answer", sdp });
      log("answer applied");
      await tune();
    }

    function sendToBrowser(text) { if (dc && dc.readyState === "open") dc.send(text); }
    function setQuality(sharp, width, height) { sharpNow = sharp; tune(); }
    function hangUp() {
      running = false;
      try { dc && dc.close(); } catch (e) {}
      try { pc && pc.close(); } catch (e) {}
      try { track && track.stop(); } catch (e) {}
      pc = null; dc = null; track = null; sender = null;
    }
    </script></body></html>
    """
}

/// Avoids the page's message handler keeping the host alive.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var host: ScreenShareHost?
    init(_ host: ScreenShareHost) { self.host = host }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { host?.fromPage(message.body) }
    }
}

private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var finished = false

    func wait() async throws {
        if finished { return }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
        }
    }
    private func finish(_ error: Error?) {
        finished = true
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(error) }
}

// MARK: - Frames for the page (ldscreen://host/frame?after=N waits for a newer one)

/// Holds the newest JPEG and answers the page's requests on the main thread, as WebKit expects.
final class FrameStore: NSObject, WKURLSchemeHandler {
    private var latest: Data?
    private var seq = 0
    private var waiting: [ObjectIdentifier: (task: WKURLSchemeTask, after: Int)] = [:]

    /// Called from the capture queue.
    func put(_ jpeg: Data) {
        DispatchQueue.main.async { [self] in
            seq += 1
            latest = jpeg
            let ready = waiting.filter { $0.value.after < seq }
            for (id, entry) in ready {
                waiting[id] = nil
                answer(entry.task, data: jpeg, seq: seq)
            }
        }
    }

    func reset() {
        latest = nil
        for (_, entry) in waiting { entry.task.didFailWithError(URLError(.cancelled)) }
        waiting.removeAll()
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        if url.path == "/index.html" {
            let data = Data(ScreenShareHost.page.utf8)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/html; charset=utf-8"])!
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
            return
        }
        if url.path == "/frame" {
            let after = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "after" })?.value ?? "") ?? 0
            if let latest, seq > after {
                answer(task, data: latest, seq: seq)
            } else {
                waiting[ObjectIdentifier(task)] = (task, after)
                // Don't hang forever: answer "nothing new" after 2 s so the page asks again.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self, let entry = self.waiting.removeValue(forKey: ObjectIdentifier(task)) else { return }
                    let response = HTTPURLResponse(url: url, statusCode: 204, httpVersion: "HTTP/1.1", headerFields: [:])!
                    entry.task.didReceive(response)
                    entry.task.didFinish()
                }
            }
            return
        }
        task.didFailWithError(URLError(.fileDoesNotExist))
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        waiting[ObjectIdentifier(task)] = nil
    }

    private func answer(_ task: WKURLSchemeTask, data: Data, seq: Int) {
        guard let url = task.request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "image/jpeg", "x-seq": String(seq),
                                                      "Cache-Control": "no-store"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}

// MARK: - The screen (ScreenCaptureKit)

/// Not actor-isolated, like SecurityCamEngine: frames arrive on its own queue.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let store: FrameStore
    private let queue = DispatchQueue(label: "LifeDashboard.screenshare.capture", qos: .userInteractive)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var stream: SCStream?
    private var display: SCDisplay?
    private var excluded = Set<CGWindowID>()
    private var quality: CGFloat = 0.82
    private let colour = CGColorSpace(name: CGColorSpace.sRGB)!

    init(store: FrameStore) { self.store = store }

    func start(displayID: CGDirectDisplayID, size: CGSize, sharp: Bool) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw LinkError("No screen to share.")
        }
        self.display = display
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: Self.config(size: size, sharp: sharp), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        quality = sharp ? 0.82 : 0.6
    }

    func update(size: CGSize, sharp: Bool) async throws {
        quality = sharp ? 0.82 : 0.6
        try await stream?.updateConfiguration(Self.config(size: size, sharp: sharp))
    }

    func exclude(_ ids: Set<CGWindowID>) async {
        guard ids != excluded, let display, let stream else { return }
        excluded = ids
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let windows = content?.windows.filter { ids.contains($0.windowID) } ?? []
        try? await stream.updateContentFilter(SCContentFilter(display: display, excludingWindows: windows))
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    private static func config(size: CGSize, sharp: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: sharp ? 30 : 60)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false           // the browser draws its own pointer, so it never lags
        config.queueDepth = 3
        config.colorSpaceName = CGColorSpace.sRGB
        return config
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality
        ]
        guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colour, options: options) else { return }
        store.put(jpeg)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {}
}
