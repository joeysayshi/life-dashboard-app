import SwiftUI
import UniformTypeIdentifiers

/// Flick (sidebar, Connected): send to the iPhone by dropping things here, see what arrived,
/// and choose where arrivals go. The iPhone side is More, Flick.
struct FlickView: View {
    @ObservedObject private var station = FlickStation.shared
    @ObservedObject private var thumbs = FlickThumbs.shared
    @State private var dropping = false
    @State private var linkText = ""

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                PageHeader("Flick", subtitle: "Originals between your iPhone and this Mac, straight across your Wi-Fi.") {
                    Toggle("On", isOn: $station.isOn)
                        .toggleStyle(.switch)
                        .help("When off, the iPhone can't send to this Mac or pick up offers.")
                }

                sendPanel
                if !station.outgoing.isEmpty { outgoingPanel }
                arrivalsPanel
                settingsPanel
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 980, alignment: .topLeading)
        }
        .pageBackground()
    }

    // MARK: Sending

    private var sendPanel: some View {
        Panel("Send to your iPhone") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 10) {
                    Image(systemName: dropping ? "arrow.up.doc.fill" : "paperplane.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(dropping ? Theme.accent : Theme.ember)
                        .symbolEffect(.bounce, value: dropping)
                    Text(dropping ? "Let go to send" : "Drop photos, videos or files here")
                        .font(.headline)
                    Text("Open Flick on your iPhone (More, Flick) and tap Accept. Up to 100 at a time, originals, nothing in between.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Choose files…") { choose() }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dropping ? Theme.accent : Theme.track, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(dropping ? Theme.accent.opacity(0.08) : .clear))
                )
                .onDrop(of: [.fileURL, .url], isTargeted: $dropping) { providers in
                    take(providers)
                    return true
                }
                HStack {
                    TextField("Or paste a link to send", text: $linkText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(sendLink)
                    Button("Send link", action: sendLink)
                        .disabled(linkText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private var outgoingPanel: some View {
        Panel("Waiting for your iPhone", trailing: {
            Button("Clear finished") { station.clearFinished() }.buttonStyle(.borderless)
        }) {
            VStack(spacing: 8) {
                ForEach(station.outgoing) { offer in
                    HStack(spacing: 10) {
                        Image(systemName: icon(offer.item.kind))
                            .frame(width: 22)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(offer.item.name).lineLimit(1).truncationMode(.middle)
                            Text(status(offer)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if offer.state == .sending, offer.item.size > 0 {
                            ProgressView(value: Double(offer.sentBytes), total: Double(offer.item.size))
                                .frame(width: 120)
                        }
                        if offer.state == .waiting {
                            Button("Cancel") { station.withdraw(offer) }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    // MARK: Arrivals

    private var arrivalsPanel: some View {
        Panel("Arrived", trailing: {
            HStack(spacing: 12) {
                if !station.library.isEmpty {
                    Button("Show papers") {
                        station.papers = Array(station.library.prefix(12).reversed())
                        FlickPapers.shared.show()
                    }
                    Button("Clear list") { station.clearLibrary() }
                }
            }
            .buttonStyle(.borderless)
        }) {
            if station.library.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text("Nothing yet. On your iPhone, open More, Flick, pick photos, and flick them up.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(station.library) { item in
                        arrival(item)
                    }
                }
            }
        }
    }

    private func arrival(_ item: FlickItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                if let image = thumbs.image(for: item) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: item.kind == .file ? .fit : .fill)
                        .padding(item.kind == .file ? 16 : 0)
                } else {
                    LinearGradient(colors: [Theme.seriesA.opacity(0.3), Theme.ember.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: icon(item.kind)).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .frame(height: 110)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(item.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            Text(item.date, format: .relative(presentation: .named))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(item) }
        .onDrag {
            if let url = item.url { return NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            if let link = item.link, let url = URL(string: link) { return NSItemProvider(object: url as NSURL) }
            return NSItemProvider()
        }
        .contextMenu {
            Button("Open") { open(item) }
            if let url = item.url {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Send back to the iPhone") { station.offer([url]) }
            }
            Button("Float it on the screen") {
                station.papers.append(item)
                FlickPapers.shared.show()
            }
            Divider()
            Button("Remove from list") { station.forget(item) }
        }
    }

    // MARK: Settings

    private var settingsPanel: some View {
        Panel("Arrivals") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Put them in", selection: Binding(get: { station.saveMode }, set: { station.saveMode = $0 })) {
                    ForEach(FlickStation.SaveMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .frame(maxWidth: 360)
                if station.saveMode == .folder {
                    HStack {
                        Text(station.folderPath.isEmpty ? "No folder picked yet (Downloads until you do)" : station.folderPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose…") { station.chooseFolder() }
                    }
                }
                if station.saveMode == .clipboard {
                    Text("Each arrival is copied, ready to paste. The file is kept in Life Dashboard's Flick folder too.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Show arrivals as papers floating on the screen", isOn: $station.showPapers)
                Toggle("Open web links as soon as they arrive", isOn: $station.openLinks)
                Text("Flick only works when your iPhone is on the same Wi-Fi as this Mac (never through the away relay), not while Tap In is Away, and only with the iPhone you paired.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Helpers

    private func icon(_ kind: FlickItem.Kind) -> String {
        switch kind {
        case .photo: return "photo"
        case .video: return "video"
        case .link: return "link"
        case .file: return "doc"
        }
    }

    private func status(_ offer: FlickOutgoing) -> String {
        switch offer.state {
        case .waiting: return offer.sha256 == nil && offer.item.kind != .link ? "Getting it ready…" : "Waiting for you to tap Accept on the iPhone"
        case .sending: return "Sending…"
        case .sent: return "On your iPhone"
        case .declined: return "Declined on the iPhone"
        case .failed: return "Didn't send"
        }
    }

    private func open(_ item: FlickItem) {
        if let url = item.url { NSWorkspace.shared.open(url) }
        else if let link = item.link, let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Send"
        if panel.runModal() == .OK { station.offer(panel.urls) }
    }

    private func sendLink() {
        station.offer(link: linkText)
        linkText = ""
    }

    private func take(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in FlickStation.shared.offer([url]) }
                }
            } else if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in FlickStation.shared.offer(link: url.absoluteString) }
                }
            }
        }
    }
}
