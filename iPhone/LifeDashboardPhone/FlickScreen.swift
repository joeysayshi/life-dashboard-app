import SwiftUI
import PhotosUI
import Photos
import UniformTypeIdentifiers
import CryptoKit
import CoreMotion
import AVFoundation

// More, Flick (like the Flik app): pick original photos, videos, files or a link, then flick the
// paper stack up (or flick your wrist) and they land on the Mac as floating papers. Whatever the Mac
// offers shows up here to accept, and saves to Photos (pictures and videos) or the Flick library.
// Straight across the paired link on your Wi-Fi; the Mac refuses it through the away relay.

struct FlickPick: Identifiable, Equatable {
    enum Kind: String { case photo, video, link, file }
    let id = UUID()
    var name: String
    var kind: Kind
    var size: Int
    var file: URL?
    var link: String?
    var thumb: UIImage?
    var progress: Double = 0

    static func == (a: FlickPick, b: FlickPick) -> Bool { a.id == b.id && a.progress == b.progress }
}

/// A video from the photo library, copied out as the original file.
struct FlickMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FlickSender.temp.appendingPathComponent(received.file.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return FlickMovie(url: copy)
        }
    }
}

@MainActor
final class FlickSender: ObservableObject {
    static let shared = FlickSender()

    @Published var picks: [FlickPick] = []
    @Published private(set) var sending = false
    @Published private(set) var loading = false
    @Published var status: String?

    nonisolated static var temp: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Flick", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Picking

    func add(_ items: [PhotosPickerItem]) async {
        loading = true
        defer { loading = false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let stamp = formatter.string(from: Date())
        for (n, item) in items.prefix(100 - picks.count).enumerated() {
            let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            if isMovie {
                if let movie = try? await item.loadTransferable(type: FlickMovie.self) {
                    let ext = movie.url.pathExtension.isEmpty ? "mov" : movie.url.pathExtension
                    let named = Self.temp.appendingPathComponent(unique("Video \(stamp) \(n + 1).\(ext)"))
                    try? FileManager.default.moveItem(at: movie.url, to: named)
                    picks.append(FlickPick(name: named.lastPathComponent, kind: .video, size: size(named), file: named,
                                           thumb: await videoThumb(named)))
                }
            } else if let data = try? await item.loadTransferable(type: Data.self) {
                let ext = item.supportedContentTypes.first { $0.conforms(to: .image) }?.preferredFilenameExtension ?? "jpg"
                let named = Self.temp.appendingPathComponent(unique("Photo \(stamp) \(n + 1).\(ext)"))
                try? data.write(to: named)
                picks.append(FlickPick(name: named.lastPathComponent, kind: .photo, size: data.count, file: named,
                                       thumb: UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 600, height: 600))))
            }
        }
        if !items.isEmpty { Haptics.select() }
    }

    func add(files urls: [URL]) {
        for url in urls.prefix(100 - picks.count) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let copy = Self.temp.appendingPathComponent(unique(url.lastPathComponent))
            guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { continue }
            let type = UTType(filenameExtension: url.pathExtension)
            let kind: FlickPick.Kind = type?.conforms(to: .image) == true ? .photo : type?.conforms(to: .movie) == true ? .video : .file
            picks.append(FlickPick(name: copy.lastPathComponent, kind: kind, size: size(copy), file: copy,
                                   thumb: kind == .photo ? UIImage(contentsOfFile: copy.path)?.preparingThumbnail(of: CGSize(width: 600, height: 600)) : nil))
        }
        Haptics.select()
    }

    func addLink(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else {
            status = "That isn't a link."
            return
        }
        picks.append(FlickPick(name: url.host ?? trimmed, kind: .link, size: 0, link: trimmed))
        Haptics.select()
    }

    func remove(_ pick: FlickPick) {
        if let file = pick.file { try? FileManager.default.removeItem(at: file) }
        picks.removeAll { $0.id == pick.id }
    }

    func clear() {
        for pick in picks { if let file = pick.file { try? FileManager.default.removeItem(at: file) } }
        picks = []
    }

    private func unique(_ name: String) -> String {
        var candidate = name
        var n = 2
        let url = URL(fileURLWithPath: name)
        while FileManager.default.fileExists(atPath: Self.temp.appendingPathComponent(candidate).path) {
            candidate = "\(url.deletingPathExtension().lastPathComponent) \(n).\(url.pathExtension)"
            n += 1
        }
        return candidate
    }

    private func size(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private func videoThumb(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
        guard let result = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: result.image)
    }

    // MARK: Sending

    func send() async {
        guard !sending, !picks.isEmpty else { return }
        sending = true
        status = nil
        defer { sending = false }
        var done = 0
        for pick in picks {
            do {
                if pick.kind == .link, let link = pick.link {
                    _ = try await LinkClient.shared.run("flick.link", ["url": .string(link), "title": .string(pick.name)])
                } else {
                    try await sendFile(pick)
                }
                remove(pick)
                done += 1
            } catch {
                status = error.localizedDescription
                Haptics.warning()
                return
            }
        }
        status = done == 1 ? "On your \(Words.computer)." : "All \(done) are on your \(Words.computer)."
        Haptics.success()
    }

    private func sendFile(_ pick: FlickPick) async throws {
        guard let url = pick.file else { return }
        let start: FlickStartDTO = try await LinkClient.shared.call("flick.begin", [
            "name": .string(pick.name), "kind": .string(pick.kind.rawValue), "size": .number(Double(pick.size)),
        ])
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            var index = 0
            var sent = 0
            while let data = try handle.read(upToCount: start.chunk), !data.isEmpty {
                hasher.update(data: data)
                _ = try await LinkClient.shared.run("flick.chunk", [
                    "id": .string(start.id), "index": .number(Double(index)), "data": .string(data.base64EncodedString()),
                ], timeout: 60)
                index += 1
                sent += data.count
                if let i = picks.firstIndex(where: { $0.id == pick.id }), pick.size > 0 {
                    picks[i].progress = Double(sent) / Double(pick.size)
                }
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            _ = try await LinkClient.shared.run("flick.end", ["id": .string(start.id), "sha256": .string(digest)], timeout: 60)
        } catch {
            _ = try? await LinkClient.shared.run("flick.cancel", ["id": .string(start.id)])
            throw error
        }
    }
}

// MARK: - Receiving

@MainActor
final class FlickReceiver: ObservableObject {
    static let shared = FlickReceiver()

    @Published private(set) var taking: [String: Double] = [:]
    @Published private(set) var library: [URL] = []
    @Published var notice: String?

    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Flick", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init() { reload() }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        library = files.filter { !$0.lastPathComponent.hasPrefix(".") && $0.pathExtension != "part" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
    }

    func accept(_ offer: FlickOfferDTO) async {
        guard taking[offer.id] == nil else { return }
        if offer.kind == "link", let link = offer.link, let url = URL(string: link) {
            _ = try? await LinkClient.shared.run("flick.taken", ["id": .string(offer.id)])
            _ = await UIApplication.shared.open(url)
            Haptics.success()
            return
        }
        taking[offer.id] = 0
        defer { taking[offer.id] = nil }
        let target = unique(Self.folder.appendingPathComponent((offer.name as NSString).lastPathComponent))
        let part = target.appendingPathExtension("part")
        FileManager.default.createFile(atPath: part.path, contents: nil)
        do {
            let handle = try FileHandle(forWritingTo: part)
            var hasher = SHA256()
            var index = 0
            var got = 0
            while true {
                let chunk: FlickChunkDTO = try await LinkClient.shared.call("flick.fetch", ["id": .string(offer.id), "index": .number(Double(index))], timeout: 60)
                guard let data = Data(base64Encoded: chunk.data) else { throw LinkFailure.garbled }
                try handle.write(contentsOf: data)
                hasher.update(data: data)
                got += data.count
                index += 1
                taking[offer.id] = offer.size > 0 ? Double(got) / Double(offer.size) : 1
                if chunk.last || data.isEmpty { break }
            }
            try handle.close()
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            if let expected = offer.sha256, expected.lowercased() != digest {
                try? FileManager.default.removeItem(at: part)
                notice = "\(offer.name) didn't arrive whole. Try again."
                Haptics.warning()
                return
            }
            try FileManager.default.moveItem(at: part, to: target)
            _ = try? await LinkClient.shared.run("flick.taken", ["id": .string(offer.id)])
            if offer.kind == "photo" || offer.kind == "video" {
                notice = await saveToPhotos(target, video: offer.kind == "video")
            } else {
                notice = "\(offer.name) is in your Flick library below. Tap Share to save it to Files."
            }
            reload()
            Haptics.success()
        } catch {
            try? FileManager.default.removeItem(at: part)
            notice = error.localizedDescription
            Haptics.warning()
        }
    }

    func decline(_ offer: FlickOfferDTO) async {
        _ = try? await LinkClient.shared.run("flick.decline", ["id": .string(offer.id)])
        Haptics.tap()
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }

    private func saveToPhotos(_ url: URL, video: Bool) async -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "Saved in your Flick library. To put photos straight into Photos, allow it in Settings, Life Dashboard, Photos."
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: video ? .video : .photo, fileURL: url, options: nil)
            }
            return "Saved to Photos."
        } catch {
            return "Saved in your Flick library (Photos said no: \(error.localizedDescription))."
        }
    }

    private func unique(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let ext = url.pathExtension
            let stem = url.deletingPathExtension().lastPathComponent
            candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

/// A quick flick of the wrist (the phone tipped sharply away from you) sends the stack.
@MainActor
final class FlickMotion {
    private let manager = CMMotionManager()
    private var last = Date.distantPast

    func start(_ onFlick: @escaping () -> Void) {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            // A sharp tip forward about the phone's side-to-side axis, well beyond ordinary handling.
            guard let rate = motion?.rotationRate.x, rate < -8.5 else { return }
            MainActor.assumeIsolated {
                guard let self, Date().timeIntervalSince(self.last) > 2 else { return }
                self.last = Date()
                onFlick()
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}

// MARK: - The screen

struct FlickScreen: View {
    @ObservedObject private var sender = FlickSender.shared
    @ObservedObject private var receiver = FlickReceiver.shared
    @StateObject private var inbox = Feed<FlickInboxDTO>("flick.inbox", every: 3)
    @AppStorage("flick.wrist") private var wristFlick = true
    @State private var photoPicks: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var lift: CGFloat = 0
    @State private var flying = false
    @State private var motion = FlickMotion()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ConnectionStrip()
                sendCard
                receiveCard
                if !receiver.library.isEmpty { libraryCard }
                Text("Flick goes straight from this iPhone to \(LinkClient.shared.macName) over your Wi-Fi, originals and all. It doesn't work away from home or while Tap In is Away.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
        }
        .pageWash()
        .navigationTitle("Flick")
        .polling(inbox)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { sender.add(files: urls) }
        }
        .onChange(of: photoPicks) { _, picks in
            guard !picks.isEmpty else { return }
            Task {
                await sender.add(picks)
                photoPicks = []
            }
        }
        .onAppear {
            receiver.reload()
            if wristFlick { motion.start { flick() } }
        }
        .onDisappear { motion.stop() }
        .onChange(of: wristFlick) { _, on in
            if on { motion.start { flick() } } else { motion.stop() }
        }
    }

    // MARK: Sending

    private var sendCard: some View {
        VStack(spacing: 14) {
            HStack {
                Label("To \(LinkClient.shared.macName)", systemImage: "desktopcomputer")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !sender.picks.isEmpty && !sender.sending {
                    Button("Clear") { sender.clear() }.font(.subheadline)
                }
            }
            if sender.picks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left.and.text")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Palette.ember)
                    Text("Pick something to send")
                        .font(.headline)
                    Text("Then flick the paper up, or give your wrist a quick flick.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
            } else {
                stack
                    .frame(height: 260)
            }
            if sender.loading { ProgressView("Getting the originals…").font(.caption) }
            HStack(spacing: 10) {
                PhotosPicker(selection: $photoPicks, maxSelectionCount: max(1, 100 - sender.picks.count),
                             matching: .any(of: [.images, .videos]), preferredItemEncoding: .current, photoLibrary: .shared()) {
                    source("Photos", "photo.on.rectangle.angled")
                }
                Button { importing = true } label: { source("Files", "folder") }
                Button {
                    if let text = UIPasteboard.general.url?.absoluteString ?? UIPasteboard.general.string { sender.addLink(text) }
                    else { sender.status = "There's no link on your clipboard." }
                } label: { source("Link", "link") }
            }
            .buttonStyle(.plain)
            .disabled(sender.sending)
            if !sender.picks.isEmpty {
                Button {
                    flick()
                } label: {
                    Label(sender.sending ? "Sending…" : "Send \(sender.picks.count == 1 ? "it" : "all \(sender.picks.count)")",
                          systemImage: "paperplane.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(sender.sending)
            }
            Toggle("Wrist flick sends", isOn: $wristFlick)
                .font(.subheadline)
            if let status = sender.status {
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .glassCard(22)
    }

    private func source(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            Text(title).font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
        .contentShape(Rectangle())
    }

    /// The picks as a stack of papers: drag (or flick) it up and it flies to the Mac.
    private var stack: some View {
        let shown = Array(sender.picks.prefix(4).enumerated())
        return ZStack {
            ForEach(shown.reversed(), id: \.element.id) { index, pick in
                paper(pick)
                    .rotationEffect(.degrees(Double(index) * 3.5 - 4))
                    .offset(x: CGFloat(index) * 4, y: CGFloat(index) * 6)
                    .zIndex(Double(10 - index))
            }
            if sender.picks.count > 1 {
                Text("\(sender.picks.count)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor))
                    .offset(x: 104, y: -100)
                    .zIndex(20)
            }
        }
        .offset(y: lift)
        .opacity(flying ? 0 : 1)
        .scaleEffect(flying ? 0.7 : 1 - min(0.08, abs(lift) / 2500))
        .gesture(
            DragGesture()
                .onChanged { value in
                    guard !sender.sending else { return }
                    lift = min(20, value.translation.height)
                }
                .onEnded { value in
                    if value.translation.height < -110 || value.predictedEndTranslation.height < -320 {
                        flick()
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { lift = 0 }
                    }
                }
        )
        .overlay(alignment: .bottom) {
            Text(sender.sending ? "Sending…" : "Flick up to send")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .offset(y: 26)
        }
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

    private func paper(_ pick: FlickPick) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let thumb = pick.thumb {
                    Image(uiImage: thumb).resizable().aspectRatio(contentMode: .fill)
                } else {
                    LinearGradient(colors: [Palette.water.opacity(0.75), Palette.ember.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName: pick.kind == .link ? "link" : "doc.fill").font(.system(size: 34, weight: .semibold))
                                Text(pick.link ?? pick.name).font(.caption).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 14)
                            }
                            .foregroundStyle(.white)
                        }
                }
            }
            .frame(width: paperSize(pick.thumb, wide: 250, tall: 290).width, height: paperSize(pick.thumb, wide: 250, tall: 290).height)
            .clipped()
            if pick.kind == .video {
                Image(systemName: "video.fill").font(.caption).foregroundStyle(.white).padding(8)
                    .background(Circle().fill(.black.opacity(0.35))).padding(8)
            }
            if pick.progress > 0 {
                ProgressView(value: pick.progress).tint(.white).padding(10)
            }
        }
        .frame(width: paperSize(pick.thumb, wide: 250, tall: 290).width, height: paperSize(pick.thumb, wide: 250, tall: 290).height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.85), lineWidth: 3))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
    }

    private func flick() {
        guard !sender.picks.isEmpty, !sender.sending else { return }
        Haptics.success()
        withAnimation(.easeIn(duration: 0.28)) {
            lift = -700
            flying = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) {
                lift = 0
                flying = false
            }
            await sender.send()
        }
    }

    // MARK: Receiving

    private var receiveCard: some View {
        Card(title: "From \(LinkClient.shared.macName)") {
            if let box = inbox.value {
                if box.offers.isEmpty {
                    Text("Nothing waiting. Drop files on the Flick screen on the \(Words.computer) and they show up here to accept. Keep this screen open.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 10) {
                        ForEach(box.offers) { offer in offerRow(offer) }
                    }
                }
            } else {
                Loading(problem: inbox.problem)
            }
            if let notice = receiver.notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func offerRow(_ offer: FlickOfferDTO) -> some View {
        HStack(spacing: 12) {
            Image(systemName: offer.kind == "photo" ? "photo" : offer.kind == "video" ? "video" : offer.kind == "link" ? "link" : "doc")
                .font(.title3)
                .frame(width: 30)
                .foregroundStyle(Palette.water)
            VStack(alignment: .leading, spacing: 2) {
                Text(offer.name).lineLimit(1).truncationMode(.middle)
                if let progress = receiver.taking[offer.id] {
                    ProgressView(value: progress)
                } else if offer.size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(offer.size), countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if receiver.taking[offer.id] == nil {
                Button("Decline") { Task { await receiver.decline(offer); await inbox.refresh() } }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                Button("Accept") { Task { await receiver.accept(offer); await inbox.refresh() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private var libraryCard: some View {
        Card(title: "Flick library", trailing: "\(receiver.library.count)") {
            VStack(spacing: 10) {
                ForEach(receiver.library.prefix(30), id: \.self) { url in
                    HStack(spacing: 10) {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        Button(role: .destructive) { receiver.delete(url) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}
