import UIKit
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import AVFoundation
import CoreMotion

// Flick in the Share menu: Photos (or Files, Safari, anywhere) → Share → Flick. What you picked
// shows up as a stack of papers; flick it up (or tap Send) and it goes straight to your Mac over
// the paired, sealed link on your Wi-Fi, where it lands as floating papers. Uses the same link
// code as the app (Shared/), with the pairing the app shares through its App Group.

final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        // The sheet mustn't treat a flick as a swipe to close or resize it.
        isModalInPresentation = true
        model.context = extensionContext
        let host = UIHostingController(rootView: FlickShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

struct SharePick: Identifiable {
    enum Kind: String { case photo, video, link, file }
    let id = UUID()
    var name: String
    var kind: Kind
    var size: Int
    var file: URL?
    var link: String?
    var thumb: UIImage?
}

@MainActor
final class ShareModel: ObservableObject {
    enum Stage: Equatable { case loading, ready, sending, sent, failed(String) }

    weak var context: NSExtensionContext?
    @Published var picks: [SharePick] = []
    @Published var stage: Stage = .loading
    @Published var progress: Double = 0
    @Published var macName = "your Mac"

    private let temp: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FlickShare-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    // MARK: What was shared

    func load() async {
        if let pairing = SharedPairing.load() { macName = pairing.endpoint.macName }
        let providers = (context?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for provider in providers.prefix(100) {
            if let pick = await take(provider) { picks.append(pick) }
        }
        stage = picks.isEmpty ? .failed("There's nothing here Flick can send.") : .ready
    }

    private func take(_ provider: NSItemProvider) async -> SharePick? {
        if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier),
           let url = await copyFile(provider, type: .movie) {
            return SharePick(name: url.lastPathComponent, kind: .video, size: size(url), file: url, thumb: await videoThumb(url))
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let url = await copyFile(provider, type: .image) {
            return SharePick(name: url.lastPathComponent, kind: .photo, size: size(url), file: url,
                             thumb: UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 700, height: 700)))
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = await copyFile(provider, type: .item) {
            return SharePick(name: url.lastPathComponent, kind: .file, size: size(url), file: url)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await loadURL(provider) {
            return SharePick(name: url.host ?? url.absoluteString, kind: .link, size: 0, link: url.absoluteString)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier),
           let url = await copyFile(provider, type: .data) {
            return SharePick(name: url.lastPathComponent, kind: .file, size: size(url), file: url)
        }
        return nil
    }

    /// The original file, copied out before the system takes it back.
    private func copyFile(_ provider: NSItemProvider, type: UTType) async -> URL? {
        let folder = temp
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { continuation.resume(returning: nil); return }
                var name = url.lastPathComponent
                if let suggested, !suggested.isEmpty {
                    name = URL(fileURLWithPath: suggested).pathExtension.isEmpty && !url.pathExtension.isEmpty
                        ? "\(suggested).\(url.pathExtension)" : suggested
                }
                var target = folder.appendingPathComponent(name)
                var n = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent("\(URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent) \(n).\(url.pathExtension)")
                    n += 1
                }
                do {
                    try FileManager.default.copyItem(at: url, to: target)
                    continuation.resume(returning: target)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
                continuation.resume(returning: item as? URL ?? (item as? String).flatMap(URL.init(string:)))
            }
        }
    }

    private func size(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private func videoThumb(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 700, height: 700)
        guard let result = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: result.image)
    }

    // MARK: Sending

    func send() async {
        guard stage == .ready || isFailedAfterPicking, !picks.isEmpty else { return }
        guard let pairing = SharedPairing.load() else {
            stage = .failed("Open Life Dashboard once (paired with your Mac), then try again.")
            return
        }
        stage = .sending
        progress = 0
        let session = LinkSession(endpoint: pairing.endpoint, key: pairing.key, transport: URLSessionTransport(), preferredHost: pairing.host)
        let total = max(1, picks.reduce(0) { $0 + max($1.size, 1) })
        var done = 0
        do {
            for pick in picks {
                if pick.kind == .link, let link = pick.link {
                    _ = try await session.call("flick.link", ["url": .string(link), "title": .string(pick.name)])
                    done += 1
                } else if let file = pick.file {
                    try await sendFile(pick, file, session) { sent in
                        self.progress = Double(done + sent) / Double(total)
                    }
                    done += max(pick.size, 1)
                }
                progress = Double(done) / Double(total)
            }
            if let host = await session.workingHost { SharedPairing.remember(host: host) }
            stage = .sent
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            try? await Task.sleep(nanoseconds: 900_000_000)
            finish()
        } catch {
            stage = .failed(Self.explain(error, mac: macName))
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private var isFailedAfterPicking: Bool {
        if case .failed = stage { return !picks.isEmpty }
        return false
    }

    private func sendFile(_ pick: SharePick, _ url: URL, _ session: LinkSession, progress: @escaping (Int) -> Void) async throws {
        let startValue = try await session.call("flick.begin", [
            "name": .string(pick.name), "kind": .string(pick.kind.rawValue), "size": .number(Double(pick.size)),
        ])
        let start = try startValue.decode(FlickStartDTO.self)
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            var index = 0
            var sent = 0
            while let data = try handle.read(upToCount: start.chunk), !data.isEmpty {
                hasher.update(data: data)
                _ = try await session.call("flick.chunk", [
                    "id": .string(start.id), "index": .number(Double(index)), "data": .string(data.base64EncodedString()),
                ], timeout: 60)
                index += 1
                sent += data.count
                progress(sent)
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            _ = try await session.call("flick.end", ["id": .string(start.id), "sha256": .string(digest)], timeout: 60)
        } catch {
            _ = try? await session.call("flick.cancel", ["id": .string(start.id)])
            throw error
        }
    }

    static func explain(_ error: Error, mac: String) -> String {
        switch error as? LinkFailure {
        case .unreachable?:
            return "Can't reach \(mac). Flick works when this iPhone is on the same Wi-Fi as it, with Life Dashboard open there."
        case .refused?:
            return "\(mac) doesn't know this iPhone any more. Pair again in Life Dashboard."
        case .rejected(let message)?:
            return message
        default:
            return error.localizedDescription
        }
    }

    func cancel() {
        try? FileManager.default.removeItem(at: temp)
        context?.cancelRequest(withError: NSError(domain: "Flick", code: 0))
    }

    func finish() {
        try? FileManager.default.removeItem(at: temp)
        context?.completeRequest(returningItems: nil)
    }
}

// MARK: - The sheet

struct FlickShareView: View {
    @ObservedObject var model: ShareModel
    @State private var lift: CGFloat = 0
    @State private var flying = false
    @State private var motion = CMMotionManager()

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button("Cancel") { model.cancel() }
                Spacer()
                VStack(spacing: 1) {
                    Text("Flick").font(.headline)
                    Text("to \(model.macName)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Send") { flick() }
                    .fontWeight(.semibold)
                    .disabled(!canSend)
            }
            .padding(.horizontal)
            .padding(.top, 14)

            Spacer(minLength: 0)
            switch model.stage {
            case .loading:
                ProgressView("Getting the originals…")
            case .sent:
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.green)
                        .symbolEffect(.bounce, value: model.stage)
                    Text("On \(model.macName)").font(.title3.weight(.semibold))
                }
            default:
                stack
                    .frame(maxWidth: .infinity, minHeight: 380)
                    .contentShape(Rectangle())
                    .highPriorityGesture(flickDrag)
            }
            Spacer(minLength: 0)

            VStack(spacing: 8) {
                if model.stage == .sending {
                    ProgressView(value: model.progress).padding(.horizontal, 40)
                    Text("Sending…").font(.subheadline).foregroundStyle(.secondary)
                } else if case .failed(let message) = model.stage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                } else if model.stage == .ready {
                    Label("Flick up, flick your wrist, or tap Send", systemImage: "hand.point.up.left.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if canSend {
                    Button {
                        flick()
                    } label: {
                        Label(model.picks.count > 1 ? "Send all \(model.picks.count)" : "Send", systemImage: "paperplane.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.horizontal, 24)
                }
            }
            .padding(.bottom, 26)
        }
        .onAppear { startWrist() }
        .onDisappear { motion.stopDeviceMotionUpdates() }
        .background(
            LinearGradient(colors: [Color(red: 0.91, green: 0.51, blue: 0.05).opacity(0.18), Color(red: 0.16, green: 0.47, blue: 0.84).opacity(0.18)],
                           startPoint: .top, endPoint: .bottom)
                .background(Color(uiColor: .systemGroupedBackground))
                .ignoresSafeArea()
        )
    }

    /// Drag up and let go (or flick): it goes. Short drags spring back.
    private var flickDrag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                guard canSend else { return }
                lift = min(20, value.translation.height)
            }
            .onEnded { value in
                if canSend, value.translation.height < -90 || value.predictedEndTranslation.height < -260 {
                    flick()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { lift = 0 }
                }
            }
    }

    private var canSend: Bool {
        switch model.stage {
        case .ready: return true
        case .failed: return !model.picks.isEmpty
        default: return false
        }
    }

    private var stack: some View {
        let shown = Array(model.picks.prefix(4).enumerated())
        return ZStack {
            ForEach(shown.reversed(), id: \.element.id) { index, pick in
                paper(pick)
                    .rotationEffect(.degrees(Double(index) * 3.5 - 4))
                    .offset(x: CGFloat(index) * 4, y: CGFloat(index) * 7)
                    .zIndex(Double(10 - index))
            }
            if model.picks.count > 1 {
                Text("\(model.picks.count)")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.accentColor))
                    .offset(x: 118, y: -120)
                    .zIndex(20)
            }
        }
        .offset(y: lift)
        .opacity(flying ? 0 : 1)
        .scaleEffect(flying ? 0.7 : 1)
    }

    /// The paper takes the picture's own shape, no cropping; files and links keep a plain card.
    private func paperSize(_ thumb: UIImage?, wide: CGFloat, tall: CGFloat) -> CGSize {
        guard let thumb, thumb.size.width > 0, thumb.size.height > 0 else { return CGSize(width: wide - 20, height: wide - 40) }
        let ratio = thumb.size.width / thumb.size.height
        var width = wide
        var height = width / ratio
        if height > tall {
            height = tall
            width = height * ratio
        }
        return CGSize(width: max(width, 90).rounded(), height: max(height, 60).rounded())
    }

    private func paper(_ pick: SharePick) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let thumb = pick.thumb {
                    Image(uiImage: thumb).resizable().aspectRatio(contentMode: .fill)
                } else {
                    LinearGradient(colors: [Color(red: 0.16, green: 0.47, blue: 0.84), Color(red: 0.91, green: 0.51, blue: 0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName: pick.kind == .link ? "link" : "doc.fill").font(.system(size: 36, weight: .semibold))
                                Text(pick.link ?? pick.name).font(.caption).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 14)
                            }
                            .foregroundStyle(.white)
                        }
                }
            }
            .frame(width: paperSize(pick.thumb, wide: 280, tall: 330).width, height: paperSize(pick.thumb, wide: 280, tall: 330).height)
            .clipped()
            if pick.kind == .video {
                Image(systemName: "video.fill").font(.caption).foregroundStyle(.white).padding(8)
                    .background(Circle().fill(.black.opacity(0.35))).padding(8)
            }
        }
        .frame(width: paperSize(pick.thumb, wide: 280, tall: 330).width, height: paperSize(pick.thumb, wide: 280, tall: 330).height)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.9), lineWidth: 3))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    /// A quick flick of the wrist (the phone tipped sharply away from you) sends it too.
    private func startWrist() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        var last = Date.distantPast
        motion.startDeviceMotionUpdates(to: .main) { data, _ in
            guard let rate = data?.rotationRate.x, rate < -8.5, Date().timeIntervalSince(last) > 2 else { return }
            last = Date()
            flick()
        }
    }

    private func flick() {
        guard canSend else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.easeIn(duration: 0.28)) {
            lift = -700
            flying = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await model.send()
            if model.stage != .sent {
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) {
                    lift = 0
                    flying = false
                }
            }
        }
    }
}
