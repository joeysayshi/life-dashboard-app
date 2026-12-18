import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers

// MARK: - A tab

/// One open page. Keeps its own web view, so switching tabs or screens never reloads it.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let webView: WKWebView
    @Published private(set) var title = "New tab"
    @Published private(set) var url: URL?
    @Published private(set) var isLoading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var favicon: NSImage?

    private var watchers: [NSKeyValueObservation] = []

    /// Set by screens that host their own page (Canva): where pop-up windows go, what closing
    /// one does, and whether pages count toward the Browser's history.
    var onPopup: ((BrowserTab) -> Void)?
    var onClose: (() -> Void)?
    var keepsHistory = true

    /// Safari's identity, so sites (and Google sign-in) treat this as a normal browser.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.customUserAgent = BrowserTab.userAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        watchers = [
            webView.observe(\.title) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.titleChanged(web.title) }
            },
            webView.observe(\.url) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    self?.url = web.url
                    BrowserStore.shared.saveOpenTabs()
                }
            },
            webView.observe(\.isLoading) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.isLoading = web.isLoading }
            },
            webView.observe(\.estimatedProgress) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.progress = web.estimatedProgress }
            },
            webView.observe(\.canGoBack) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.canGoBack = web.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.canGoForward = web.canGoForward }
            },
        ]
    }

    func load(_ url: URL) {
        self.url = url
        webView.load(URLRequest(url: url))
    }

    private func titleChanged(_ newTitle: String?) {
        if let newTitle, !newTitle.isEmpty {
            title = newTitle
        } else {
            title = webView.url?.host ?? "New tab"
        }
    }

    /// The site's icon, fetched once per site straight from the site you're already visiting.
    private func loadFavicon() {
        guard let host = webView.url?.host, let scheme = webView.url?.scheme,
              let iconURL = URL(string: "\(scheme)://\(host)/favicon.ico") else { return }
        if let cached = BrowserStore.shared.favicons[host] { favicon = cached; return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: iconURL),
                  let image = NSImage(data: data) else { return }
            BrowserStore.shared.favicons[host] = image
            if webView.url?.host == host { favicon = image }
        }
    }

    fileprivate func finished() {
        loadFavicon()
        if keepsHistory, let url = webView.url {
            BrowserStore.shared.remember(title: title, url: url)
        }
    }
}

extension BrowserTab: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // ⌘-click opens in a new tab, like any browser.
        if navigationAction.modifierFlags.contains(.command), let url = navigationAction.request.url,
           navigationAction.navigationType == .linkActivated {
            BrowserStore.shared.newTab(url, select: false)
            decisionHandler(.cancel)
            return
        }
        // Links to other apps (mailto:, facetime:, zoom...) go to those apps.
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "data", "blob", "file"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    /// Downloads go to your Downloads folder, never over an existing file.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var target = folder.appendingPathComponent(suggestedFilename)
        let base = target.deletingPathExtension().lastPathComponent
        let ext = target.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        BrowserStore.shared.downloadStarted(target)
        completionHandler(target)
    }

    func downloadDidFinish(_ download: WKDownload) {
        BrowserStore.shared.downloadFinished()
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        BrowserStore.shared.downloadFinished(failed: true)
    }

    /// Pages that open a new window (target="_blank", pop-up sign-ins) get a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let tab = BrowserTab(configuration: configuration)
        if let onPopup {
            tab.keepsHistory = keepsHistory
            onPopup(tab)
        } else {
            BrowserStore.shared.adopt(tab)
        }
        return tab.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let onClose { onClose(); return }
        BrowserStore.shared.close(self)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "This page says"
        alert.informativeText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "This page asks"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    /// File pickers on pages (uploading a photo, attaching a file).
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }
}

// MARK: - The browser

struct SavedLink: Identifiable, Codable, Hashable {
    var id: String { url }
    var title: String
    var url: String
    var date: Date = Date()
}

@MainActor
final class BrowserStore: ObservableObject {
    static let shared = BrowserStore()

    @Published private(set) var tabs: [BrowserTab] = []
    @Published var selection: UUID?
    @Published private(set) var bookmarks: [SavedLink] = []
    @Published private(set) var history: [SavedLink] = []
    @Published private(set) var downloading = 0
    @Published private(set) var lastDownload: URL?
    var favicons: [String: NSImage] = [:]

    /// One shared, persistent website data store, so you stay signed in to sites.
    let configuration: WKWebViewConfiguration = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        return config
    }()
    private var restored = false

    private init() {
        bookmarks = Self.load("browser.bookmarks")
        history = Self.load("browser.history")
    }

    var current: BrowserTab? { tabs.first { $0.id == selection } ?? tabs.first }

    /// Reopens the tabs you had last time, the first time the screen is shown.
    func restoreIfNeeded() {
        guard !restored else { return }
        restored = true
        let saved = UserDefaults.standard.stringArray(forKey: "browser.openTabs") ?? []
        for text in saved {
            if let url = URL(string: text) { newTab(url, select: false) }
        }
        selection = tabs.first?.id
    }

    @discardableResult
    func newTab(_ url: URL? = nil, select: Bool = true) -> BrowserTab {
        let tab = BrowserTab(configuration: configuration)
        tabs.append(tab)
        if let url { tab.load(url) }
        if select { selection = tab.id }
        saveOpenTabs()
        return tab
    }

    func adopt(_ tab: BrowserTab) {
        tabs.append(tab)
        selection = tab.id
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.webView.stopLoading()
        tabs.remove(at: index)
        if selection == tab.id {
            selection = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
        saveOpenTabs()
    }

    /// What you typed in the address bar: a web address, or a search.
    func go(_ text: String) {
        guard let url = Self.url(from: text) else { return }
        if let tab = current { tab.load(url) } else { newTab(url) }
    }

    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme, ["http", "https", "file", "about"].contains(scheme) {
            return url
        }
        let looksLikeAddress = !trimmed.contains(" ") &&
            (trimmed.contains(".") || trimmed.hasPrefix("localhost")) && !trimmed.hasSuffix(".")
        if looksLikeAddress, let url = URL(string: "https://" + trimmed) { return url }
        var search = URLComponents(string: "https://www.google.com/search")!
        search.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        return search.url
    }

    func saveOpenTabs() {
        let urls = tabs.compactMap { $0.webView.url?.absoluteString ?? $0.url?.absoluteString }
            .filter { !$0.hasPrefix("about:") }
        UserDefaults.standard.set(urls, forKey: "browser.openTabs")
    }

    // MARK: Bookmarks and history

    func isBookmarked(_ url: URL?) -> Bool {
        guard let url else { return false }
        return bookmarks.contains { $0.url == url.absoluteString }
    }

    func toggleBookmark(_ tab: BrowserTab) {
        guard let url = tab.webView.url?.absoluteString else { return }
        if let index = bookmarks.firstIndex(where: { $0.url == url }) {
            bookmarks.remove(at: index)
        } else {
            bookmarks.append(SavedLink(title: tab.title, url: url))
        }
        Self.save(bookmarks, "browser.bookmarks")
    }

    func removeBookmark(_ link: SavedLink) {
        bookmarks.removeAll { $0.url == link.url }
        Self.save(bookmarks, "browser.bookmarks")
    }

    func remember(title: String, url: URL) {
        guard url.scheme == "https" || url.scheme == "http" else { return }
        history.removeAll { $0.url == url.absoluteString }
        history.insert(SavedLink(title: title, url: url.absoluteString), at: 0)
        if history.count > 500 { history.removeLast(history.count - 500) }
        Self.save(history, "browser.history")
    }

    func clearHistory() {
        history = []
        Self.save(history, "browser.history")
    }

    func downloadStarted(_ target: URL) {
        downloading += 1
        lastDownload = target
    }

    func downloadFinished(failed: Bool = false) {
        downloading = max(0, downloading - 1)
        if failed { lastDownload = nil }
    }

    private static func load(_ key: String) -> [SavedLink] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SavedLink].self, from: data)) ?? []
    }

    private static func save(_ links: [SavedLink], _ key: String) {
        if let data = try? JSONEncoder().encode(links) { UserDefaults.standard.set(data, forKey: key) }
    }
}

// MARK: - Screen

/// Hosts the selected tab's web view. The same web view moves in and out, so pages keep their place.
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ container: NSView, context: Context) {
        guard webView.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}

struct BrowserView: View {
    @ObservedObject private var store = BrowserStore.shared
    @ObservedObject private var shelf = AppShelf.shared

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            if let tab = store.current {
                BrowserTabView(tab: tab)
                    .id(tab.id)
            } else {
                startPage(nil)
            }
        }
        .pageBackground()
        .onAppear {
            store.restoreIfNeeded()
            shelf.loadBookmarks()
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(store.tabs) { tab in
                        TabChip(tab: tab, isOn: tab.id == store.current?.id) {
                            store.selection = tab.id
                        } close: {
                            store.close(tab)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            Button {
                store.newTab()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("t", modifiers: .command)
            .help("New tab (⌘T)")
        }
        .padding(.horizontal, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Shown in an empty tab: search, your bookmarks, Chrome's bookmarks and recent pages.
    fileprivate func startPage(_ tab: BrowserTab?) -> some View {
        StartPage(tab: tab)
    }
}

private struct TabChip: View {
    @ObservedObject var tab: BrowserTab
    let isOn: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if tab.isLoading {
                    ProgressView().controlSize(.mini)
                } else if let icon = tab.favicon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                }
            }
            .frame(width: 14, height: 14)
            Text(tab.title)
                .lineLimit(1)
                .font(.callout)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering || isOn ? 1 : 0)
            .help("Close tab")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(width: 190, height: 28, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isOn ? Theme.panel : (hovering ? Theme.track.opacity(0.5) : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(isOn ? Theme.hairline : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
    }
}

private struct BrowserTabView: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var store = BrowserStore.shared
    @State private var address = ""
    @State private var finding = ""
    @State private var showFind = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ZStack(alignment: .top) {
                if tab.url == nil {
                    StartPage(tab: tab)
                } else {
                    WebViewHost(webView: tab.webView)
                }
                if tab.isLoading {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Theme.accent)
                            .frame(width: geo.size.width * max(0.08, tab.progress), height: 2)
                            .animation(.easeOut(duration: 0.2), value: tab.progress)
                    }
                    .frame(height: 2)
                }
            }
        }
        .onAppear {
            address = tab.url?.absoluteString ?? ""
            if tab.url == nil { addressFocused = true }
        }
        .onChange(of: tab.url) { _, url in
            if !addressFocused { address = url?.absoluteString ?? "" }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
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
            .keyboardShortcut("r", modifiers: .command)
            .help(tab.isLoading ? "Stop" : "Reload (⌘R)")

            HStack(spacing: 6) {
                Image(systemName: tab.url?.scheme == "https" ? "lock.fill" : "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search Google or type a web address", text: $address)
                    .textFieldStyle(.plain)
                    .focused($addressFocused)
                    .onSubmit {
                        store.go(address)
                        addressFocused = false
                    }
                Button {
                    store.toggleBookmark(tab)
                } label: {
                    Image(systemName: store.isBookmarked(tab.webView.url) ? "star.fill" : "star")
                        .foregroundStyle(store.isBookmarked(tab.webView.url) ? Theme.ember : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(tab.url == nil)
                .help("Bookmark this page")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))

            // ⌘L jumps to the address bar.
            Button("") { addressFocused = true }
                .keyboardShortcut("l", modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)

            if showFind {
                TextField("Find on page", text: $finding)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                    .onSubmit { find() }
                Button { showFind = false } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }

            if store.downloading > 0 {
                ProgressView().controlSize(.small).help("Downloading to your Downloads folder")
            } else if let file = store.lastDownload {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .help("Show \(file.lastPathComponent) in Finder")
            }

            Menu {
                Button("Find on page") { showFind = true }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Zoom in") { tab.webView.pageZoom += 0.1 }
                    .keyboardShortcut("=", modifiers: .command)
                Button("Zoom out") { tab.webView.pageZoom = max(0.3, tab.webView.pageZoom - 0.1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Actual size") { tab.webView.pageZoom = 1 }
                Divider()
                if !store.bookmarks.isEmpty {
                    Menu("Bookmarks") {
                        ForEach(store.bookmarks) { link in
                            Button(link.title) { open(link.url) }
                        }
                    }
                }
                if !AppShelf.shared.bookmarks.isEmpty {
                    Menu("Chrome bookmarks") {
                        ForEach(AppShelf.shared.bookmarks.prefix(80)) { mark in
                            Button(mark.title) { open(mark.url) }
                        }
                    }
                }
                Menu("History") {
                    ForEach(store.history.prefix(25)) { link in
                        Button(link.title) { open(link.url) }
                    }
                    Divider()
                    Button("Clear history") { store.clearHistory() }
                }
                Divider()
                Button("Copy link") {
                    if let url = tab.webView.url { MacActions.copyToClipboard(url.absoluteString) }
                }
                Button("Open in Chrome") {
                    if let url = tab.webView.url?.absoluteString { AppShelf.shared.openURLInChrome(url) }
                }
                Button("Close tab") { store.close(tab) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 34)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func open(_ text: String) {
        if let url = URL(string: text) { tab.load(url) }
    }

    private func find() {
        guard !finding.isEmpty else { return }
        let config = WKFindConfiguration()
        config.wraps = true
        tab.webView.find(finding, configuration: config) { _ in }
    }
}

/// The new-tab page.
private struct StartPage: View {
    let tab: BrowserTab?
    @ObservedObject private var store = BrowserStore.shared
    @ObservedObject private var shelf = AppShelf.shared
    @State private var query = ""

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Text("Where to?")
                    .font(.display(34))
                    .padding(.top, 40)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search Google or type a web address", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .onSubmit { go(query) }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
                .frame(maxWidth: 620)

                if !store.bookmarks.isEmpty {
                    section("Bookmarks", store.bookmarks, removable: true)
                }
                if !shelf.bookmarks.isEmpty {
                    section("From Chrome", shelf.bookmarks.prefix(16).map { SavedLink(title: $0.title, url: $0.url) }, removable: false)
                }
                if !store.history.isEmpty {
                    section("Recently visited", Array(store.history.prefix(8)), removable: false)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.window)
    }

    private func section(_ title: String, _ links: [SavedLink], removable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(links) { link in
                    Button {
                        go(link.url)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(link.title.isEmpty ? link.url : link.title)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(URL(string: link.url)?.host ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if removable {
                            Button("Remove bookmark") {
                                store.removeBookmark(link)
                            }
                        }
                        Button("Open in new tab") {
                            if let url = URL(string: link.url) { store.newTab(url) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func go(_ text: String) {
        guard let url = BrowserStore.url(from: text) else { return }
        if let tab { tab.load(url) } else { store.newTab(url) }
    }
}
