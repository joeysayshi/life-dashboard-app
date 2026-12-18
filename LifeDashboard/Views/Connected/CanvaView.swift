import SwiftUI
import WebKit

/// Canva's own website, inside Life Dashboard. It shares the Browser's sign-ins (one website
/// data store), so you sign in to Canva once. Pop-up windows (signing in with Google or Apple,
/// connecting apps) open in a sheet and close by themselves when the site is done with them.
/// Exports land in your Downloads folder like any download.
@MainActor
final class CanvaStore: ObservableObject {
    static let shared = CanvaStore()
    static let home = URL(string: "https://www.canva.com/")!

    @Published var popup: BrowserTab?

    private(set) lazy var tab: BrowserTab = {
        let tab = BrowserTab(configuration: BrowserStore.shared.configuration)
        tab.keepsHistory = false
        tab.onPopup = { [weak self] popup in
            popup.onClose = { self?.popup = nil }
            self?.popup = popup
        }
        tab.load(UserDefaults.standard.url(forKey: "canva.lastPage") ?? Self.home)
        return tab
    }()

    func go(_ path: String) {
        if let url = URL(string: path, relativeTo: Self.home) { tab.load(url) }
    }

    /// Reopens where you were last time.
    func rememberPage() {
        if let url = tab.webView.url, url.host?.hasSuffix("canva.com") == true {
            UserDefaults.standard.set(url, forKey: "canva.lastPage")
        }
    }
}

struct CanvaView: View {
    @ObservedObject private var canva = CanvaStore.shared

    var body: some View {
        CanvaPage(tab: canva.tab)
            .pageBackground()
            .sheet(item: $canva.popup) { popup in
                CanvaPopup(tab: popup)
            }
            .onDisappear { canva.rememberPage() }
            // Designs opened here show up on the Designs screen (switch: designs.canvaRecent).
            .onReceive(canva.tab.$title) { title in
                DesignFiles.shared.noteCanvaPage(url: canva.tab.webView.url, title: title)
            }
    }
}

private struct CanvaPage: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var browser = BrowserStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { tab.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!tab.canGoBack)
                    .help("Back")
                Button { tab.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!tab.canGoForward)
                    .help("Forward")
                Button {
                    if tab.isLoading { tab.webView.stopLoading() } else { tab.webView.reload() }
                } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                }
                .help(tab.isLoading ? "Stop" : "Reload")

                Divider().frame(height: 18)

                Button { CanvaStore.shared.go("/") } label: { Label("Home", systemImage: "house") }
                Button { CanvaStore.shared.go("/projects") } label: { Label("Projects", systemImage: "folder") }
                Button { CanvaStore.shared.go("/templates/") } label: { Label("Templates", systemImage: "square.grid.2x2") }

                Spacer(minLength: 8)

                Text(tab.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if browser.downloading > 0 {
                    ProgressView().controlSize(.small).help("Saving your export to Downloads")
                } else if let file = browser.lastDownload {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    } label: {
                        Label(file.lastPathComponent, systemImage: "arrow.down.circle")
                            .lineLimit(1)
                    }
                    .help("Show your last export in Finder")
                }
                Button {
                    if let url = tab.webView.url { BrowserStore.shared.newTab(url); Router.shared.pane = .browser }
                } label: {
                    Image(systemName: "globe")
                }
                .help("Open this page in the Browser")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            ZStack(alignment: .top) {
                WebViewHost(webView: tab.webView)
                if tab.isLoading {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color(light: 0x7D2AE8, dark: 0x9B5CF0))
                            .frame(width: geo.size.width * max(0.08, tab.progress), height: 2)
                    }
                    .frame(height: 2)
                }
            }
        }
        .background(Theme.window)
    }
}

/// A sign-in or other window Canva opened.
private struct CanvaPopup: View {
    @ObservedObject var tab: BrowserTab
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tab.title).font(.headline).lineLimit(1)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            WebViewHost(webView: tab.webView)
        }
        .frame(width: 560, height: 720)
    }
}
