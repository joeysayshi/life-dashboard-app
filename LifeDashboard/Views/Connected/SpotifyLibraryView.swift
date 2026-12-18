import SwiftUI
import AppKit
import CryptoKit
import ImageIO

// MARK: - Spotify Web API

/// Your Spotify account through Spotify's own Web API: playlists, liked songs, recently played,
/// top tracks, search, devices and playback. Off until you sign in on the Music screen.
///
/// Sign-in uses PKCE (no client secret): you make a free app at developer.spotify.com, paste its
/// Client ID here, and give it the redirect address lifedashboard://spotify. The Client ID is kept
/// in UserDefaults (it isn't secret); the refresh token is kept in Secrets and never logged.
/// Everything goes only between this Mac and api.spotify.com / accounts.spotify.com.
@MainActor
final class SpotifyWeb: ObservableObject {
    static let shared = SpotifyWeb()
    static let redirect = "lifedashboard://spotify"
    private static let scopes = [
        "user-read-private", "user-library-read", "user-library-modify",
        "playlist-read-private", "playlist-read-collaborative",
        "user-read-recently-played", "user-top-read",
        "user-read-playback-state", "user-modify-playback-state",
    ].joined(separator: " ")

    struct Song: Identifiable, Hashable {
        var id: String { uri }
        let uri: String
        let name: String
        let artist: String
        let album: String
        let image: URL?
        let seconds: Int
    }

    struct Playlist: Identifiable, Hashable {
        let id: String
        let uri: String
        let name: String
        let owner: String
        let image: URL?
        let count: Int
    }

    struct Device: Identifiable, Hashable {
        let id: String
        let name: String
        let type: String
        let isActive: Bool
    }

    enum Shelf: String, CaseIterable, Identifiable {
        case home = "Home", playlists = "Playlists", liked = "Liked songs", recent = "Recent", top = "Top songs"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .home: return "house.fill"
            case .playlists: return "music.note.list"
            case .liked: return "heart.fill"
            case .recent: return "clock.fill"
            case .top: return "chart.line.uptrend.xyaxis"
            }
        }
    }

    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespaces), forKey: "spotifyWeb.clientID") }
    }
    @Published private(set) var userName: String?
    @Published private(set) var isPremium = false
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var songs: [Song] = []
    @Published private(set) var openPlaylist: Playlist?
    @Published private(set) var results: [Song] = []
    @Published private(set) var resultPlaylists: [Playlist] = []
    @Published private(set) var devices: [Device] = []
    @Published private(set) var isLoading = false
    @Published var problem: String?
    @Published var shelf: Shelf = .home
    @Published private(set) var recent: [Song] = []
    @Published private(set) var top: [Song] = []
    /// Songs saved to Liked Songs (as far as this Mac has seen), to fill in the hearts.
    @Published private(set) var liked: Set<String> = []
    /// A short note at the bottom of the library ("Added to queue").
    @Published private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    private var accessToken: String?
    private var expiresAt = Date.distantPast
    private var verifier: String?
    private var expectedState: String?

    var isSignedIn: Bool { Secrets.shared.has(.spotifyRefreshToken) }

    private init() {
        clientID = UserDefaults.standard.string(forKey: "spotifyWeb.clientID") ?? ""
    }

    // MARK: Signing in (PKCE)

    func signIn() {
        let id = clientID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { problem = "Paste your Spotify app's Client ID first."; return }
        let verifier = Self.randomString(64)
        let state = Self.randomString(16)
        self.verifier = verifier
        expectedState = state
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
        ]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    /// lifedashboard://spotify?code=...&state=... arrives here from the browser.
    func handleCallback(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            problem = error == "access_denied" ? "Spotify sign-in was cancelled." : "Spotify said: \(error)"
            return
        }
        guard let code = value("code"), let verifier, value("state") == expectedState else {
            problem = "That Spotify sign-in didn't match. Try Sign in again."
            return
        }
        self.verifier = nil
        expectedState = nil
        Task {
            do {
                try await tokenRequest([
                    "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
                    "client_id": clientID.trimmingCharacters(in: .whitespaces), "code_verifier": verifier,
                ])
                problem = nil
                await loadAll()
            } catch {
                problem = "Couldn't finish signing in to Spotify: \(error.localizedDescription)"
            }
        }
    }

    func signOut() {
        Secrets.shared.set(.spotifyRefreshToken, nil)
        accessToken = nil
        userName = nil
        playlists = []
        songs = []
        results = []
        devices = []
        openPlaylist = nil
        objectWillChange.send()
    }

    private struct TokenReply: Decodable {
        let access_token: String
        let expires_in: Double
        let refresh_token: String?
    }

    private func tokenRequest(_ form: [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = (body.percentEncodedQuery ?? "")
            .replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            if form["grant_type"] == "refresh_token" { Secrets.shared.set(.spotifyRefreshToken, nil) }
            throw SpotifyError("Spotify didn't accept the sign-in (check the Client ID and that the redirect address is \(Self.redirect)).")
        }
        let reply = try JSONDecoder().decode(TokenReply.self, from: data)
        accessToken = reply.access_token
        expiresAt = Date().addingTimeInterval(reply.expires_in - 60)
        if let refresh = reply.refresh_token { Secrets.shared.set(.spotifyRefreshToken, refresh) }
        objectWillChange.send()
    }

    private func token() async throws -> String {
        if let accessToken, Date() < expiresAt { return accessToken }
        guard let refresh = Secrets.shared.get(.spotifyRefreshToken) else { throw SpotifyError("Not signed in to Spotify.") }
        try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh,
                                "client_id": clientID.trimmingCharacters(in: .whitespaces)])
        guard let accessToken else { throw SpotifyError("Not signed in to Spotify.") }
        return accessToken
    }

    // MARK: Calls

    struct SpotifyError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    @discardableResult
    private func call(_ method: String, _ path: String, query: [String: String] = [:],
                      body: [String: Any]? = nil, retry: Bool = true) async throws -> Data {
        var components = URLComponents(string: "https://api.spotify.com/v1" + path)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else if method != "GET" {
            request.httpBody = Data()
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return data
        case 401 where retry:
            accessToken = nil
            return try await call(method, path, query: query, body: body, retry: false)
        case 403:
            throw SpotifyError("Spotify won't allow that for this account (playback control needs Premium).")
        case 404 where path.hasPrefix("/me/player"):
            throw SpotifyError("No Spotify device is active. Open Spotify on this Mac or your phone first.")
        case 429:
            throw SpotifyError("Spotify asked us to slow down. Try again in a moment.")
        default:
            throw SpotifyError("Spotify replied with an error (\(status)).")
        }
    }

    private func json(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: Reading

    func loadAll() async {
        guard isSignedIn else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let me = json(try await call("GET", "/me"))
            userName = (me["display_name"] as? String) ?? (me["id"] as? String)
            isPremium = (me["product"] as? String) == "premium"
            try await loadPlaylists()
            await loadShelf()
            await loadDevices()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func loadPlaylists() async throws {
        var found: [Playlist] = []
        var offset = 0
        repeat {
            let page = json(try await call("GET", "/me/playlists", query: ["limit": "50", "offset": "\(offset)"]))
            let items = page["items"] as? [[String: Any]] ?? []
            found += items.compactMap(Self.playlist)
            offset += 50
            if page["next"] is NSNull || page["next"] == nil || offset >= 300 { break }
        } while true
        playlists = found
    }

    func loadShelf() async {
        openPlaylist = nil
        do {
            switch shelf {
            case .home:
                songs = []
                recent = try await loadRecent()
                top = try await loadTop()
            case .playlists:
                songs = []
            case .liked:
                let page = json(try await call("GET", "/me/tracks", query: ["limit": "50"]))
                songs = (page["items"] as? [[String: Any]] ?? []).compactMap { Self.song($0["track"]) }
                liked.formUnion(songs.map(\.uri))
            case .recent:
                recent = try await loadRecent()
                songs = recent
            case .top:
                top = try await loadTop()
                songs = top
            }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func loadRecent() async throws -> [Song] {
        let page = json(try await call("GET", "/me/player/recently-played", query: ["limit": "50"]))
        var seen = Set<String>()
        return (page["items"] as? [[String: Any]] ?? []).compactMap { Self.song($0["track"]) }
            .filter { seen.insert($0.uri).inserted }
    }

    private func loadTop() async throws -> [Song] {
        let page = json(try await call("GET", "/me/top/tracks", query: ["limit": "50", "time_range": "short_term"]))
        return (page["items"] as? [[String: Any]] ?? []).compactMap { Self.song($0) }
    }

    func show(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { toast = nil }
        }
    }

    func open(_ playlist: Playlist) async {
        openPlaylist = playlist
        songs = []
        do {
            // Spotify renamed a playlist's "tracks" to "items" in 2026; read either.
            let page = json(try await call("GET", "/playlists/\(playlist.id)/items", query: ["limit": "100"]))
            songs = (page["items"] as? [[String: Any]] ?? []).compactMap { Self.song($0["item"] ?? $0["track"]) }
            problem = nil
        } catch {
            problem = "Spotify only shares songs from playlists you made or collaborate on."
        }
    }

    func search(_ text: String) async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { results = []; resultPlaylists = []; return }
        do {
            let page = json(try await call("GET", "/search", query: ["q": query, "type": "track,playlist", "limit": "10"]))
            results = ((page["tracks"] as? [String: Any])?["items"] as? [Any] ?? []).compactMap { Self.song($0) }
            resultPlaylists = ((page["playlists"] as? [String: Any])?["items"] as? [Any] ?? [])
                .compactMap { $0 as? [String: Any] }.compactMap(Self.playlist)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Playlists on Spotify for some words, without changing the Music screen's search results.
    /// Used by Joey's set_area_music ("use lo-fi for Work", Services/FocusMusicAreasJoey.swift).
    func findPlaylists(_ text: String) async -> [Playlist] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard isSignedIn, !query.isEmpty else { return [] }
        guard let data = try? await call("GET", "/search", query: ["q": query, "type": "playlist", "limit": "5"]) else { return [] }
        return ((json(data)["playlists"] as? [String: Any])?["items"] as? [Any] ?? [])
            .compactMap { $0 as? [String: Any] }.compactMap(Self.playlist)
    }

    func loadDevices() async {
        guard let data = try? await call("GET", "/me/player/devices") else { return }
        devices = (json(data)["devices"] as? [[String: Any]] ?? []).compactMap { d in
            guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
            return Device(id: id, name: name, type: (d["type"] as? String) ?? "", isActive: (d["is_active"] as? Bool) ?? false)
        }
    }

    // MARK: Playing

    /// Plays a song, optionally inside a playlist so the next songs follow. Uses Spotify Connect
    /// when it can (Premium), and the Spotify app on this Mac otherwise.
    func play(_ song: Song?, in playlist: Playlist? = nil, from list: [Song]? = nil) async {
        Haptic.tap()
        var body: [String: Any] = [:]
        if let playlist {
            body["context_uri"] = playlist.uri
            if let song { body["offset"] = ["uri": song.uri] }
        } else if let song {
            // A list of songs plays on through the list you're looking at.
            let queue = (list ?? (songs.contains(song) ? songs : results)).map(\.uri)
            body["uris"] = Array(queue.drop { $0 != song.uri }.prefix(50))
            if (body["uris"] as? [String])?.isEmpty != false { body["uris"] = [song.uri] }
        }
        do {
            if isPremium {
                try await call("PUT", "/me/player/play", body: body)
                problem = nil
                return
            }
        } catch {
            // Falls through to the Mac's Spotify app below.
        }
        let script: String
        if let playlist, let song {
            script = "tell application \"Spotify\" to play track \(Shell.quoted(song.uri)) in context \(Shell.quoted(playlist.uri))"
        } else if let playlist {
            script = "tell application \"Spotify\" to play track \(Shell.quoted(playlist.uri))"
        } else if let song {
            script = "tell application \"Spotify\" to play track \(Shell.quoted(song.uri))"
        } else { return }
        if !MacActions.isRunning("Spotify") { _ = await MacActions.openApp("Spotify"); try? await Task.sleep(for: .seconds(2)) }
        let result = await Shell.appleScript(script)
        problem = result.ok ? nil : "Couldn't start that in Spotify."
        await SpotifyService.shared.refresh()
    }

    func addToQueue(_ song: Song) async {
        do {
            try await call("POST", "/me/player/queue", query: ["uri": song.uri])
            problem = nil
            show("Added to queue")
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Saves to Liked Songs, or takes it out again.
    func toggleLike(_ song: Song) async {
        let isLiked = liked.contains(song.uri)
        do {
            try await call(isLiked ? "DELETE" : "PUT", "/me/library", query: ["uris": song.uri])
            if isLiked { liked.remove(song.uri) } else { liked.insert(song.uri) }
            problem = nil
            show(isLiked ? "Removed from Liked Songs" : "Saved to Liked Songs")
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Plays a playlist (or the list on screen) in shuffle.
    func shuffle(_ playlist: Playlist?, songs list: [Song]) async {
        if isPremium {
            _ = try? await call("PUT", "/me/player/shuffle", query: ["state": "true"])
        } else {
            await SpotifyService.shared.setShuffling(true)
        }
        if let playlist {
            await play(nil, in: playlist)
        } else if let first = list.randomElement() {
            await play(first, in: nil)
        }
        show("Shuffling")
    }

    /// Moves playback to another speaker or device (Spotify Connect).
    func transfer(to device: Device) async {
        do {
            try await call("PUT", "/me/player", body: ["device_ids": [device.id], "play": true])
            try? await Task.sleep(for: .milliseconds(600))
            await loadDevices()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Parsing

    private static func imageURL(_ images: Any?) -> URL? {
        let list = images as? [[String: Any]] ?? []
        // The smallest image that's still at least 160 pixels, or the first.
        let sorted = list.sorted { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
        let pick = sorted.first { ($0["width"] as? Int ?? 640) >= 160 } ?? list.first
        return (pick?["url"] as? String).flatMap(URL.init(string:))
    }

    private static func song(_ raw: Any?) -> Song? {
        guard let track = raw as? [String: Any], let uri = track["uri"] as? String, uri.hasPrefix("spotify:track:"),
              let name = track["name"] as? String else { return nil }
        let artists = (track["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let album = track["album"] as? [String: Any]
        return Song(uri: uri, name: name, artist: artists.joined(separator: ", "),
                    album: (album?["name"] as? String) ?? "", image: imageURL(album?["images"]),
                    seconds: ((track["duration_ms"] as? Int) ?? 0) / 1000)
    }

    private static func playlist(_ raw: [String: Any]) -> Playlist? {
        guard let id = raw["id"] as? String, let uri = raw["uri"] as? String, let name = raw["name"] as? String else { return nil }
        let owner = (raw["owner"] as? [String: Any])?["display_name"] as? String ?? ""
        let count = ((raw["items"] as? [String: Any])?["total"] as? Int)
            ?? ((raw["tracks"] as? [String: Any])?["total"] as? Int) ?? 0
        return Playlist(id: id, uri: uri, name: name, owner: owner, image: imageURL(raw["images"]), count: count)
    }

    private static func randomString(_ length: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in letters[Int(generator.next() % UInt64(letters.count))] })
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Look and feel

private enum SpotifyLook {
    static let green = Color(light: 0x1AA34A, dark: 0x1ED760)
    static let card = Color.primary.opacity(0.05)
    static let cardHover = Color.primary.opacity(0.09)
}

/// The main colour of a piece of artwork, for the glow behind a playlist or song.
/// Read once per image from Spotify's image server and kept for the session.
@MainActor
final class ArtworkTint: ObservableObject {
    static let shared = ArtworkTint()
    @Published private(set) var colors: [URL: Color] = [:]
    private var asked: Set<URL> = []

    func color(for url: URL?) -> Color? {
        guard let url else { return nil }
        if let known = colors[url] { return known }
        if !asked.contains(url) {
            asked.insert(url)
            Task {
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let rgb = await Task.detached(operation: { ArtworkTint.average(data) }).value else { return }
                colors[url] = Color(red: rgb.0, green: rgb.1, blue: rgb.2)
            }
        }
        return nil
    }

    /// Shrinks the picture to one pixel, then lifts dull colours so the glow has some life.
    nonisolated private static func average(_ data: Data) -> (Double, Double, Double)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        var r = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, b = Double(pixel[2]) / 255
        let top = max(r, g, b), bottom = min(r, g, b)
        if top - bottom < 0.25, top > 0.05 {
            // Push away from grey a little.
            let boost = 1.35
            r = min(1, bottom + (r - bottom) * boost); g = min(1, bottom + (g - bottom) * boost); b = min(1, bottom + (b - bottom) * boost)
        }
        // Keep it deep enough for white text.
        let scale = top > 0.62 ? 0.62 / top : 1
        return (r * scale, g * scale, b * scale)
    }
}

/// Square artwork that fades in, with a soft placeholder.
private struct Cover: View {
    let url: URL?
    var symbol = "music.note"
    var corner: CGFloat = 8

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill().transition(.opacity)
            default:
                ZStack {
                    LinearGradient(colors: [Color.primary.opacity(0.12), Color.primary.opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// The round green play button.
private struct PlayBubble: View {
    var size: CGFloat = 46
    var symbol = "play.fill"
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(.black)
                .offset(x: symbol == "play.fill" ? size * 0.03 : 0)
                .frame(width: size, height: size)
                .background(Circle().fill(SpotifyLook.green))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .scaleEffect(hovering ? 1.07 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - The Music screen's library section

struct SpotifyLibrarySection: View {
    @ObservedObject private var web = SpotifyWeb.shared

    var body: some View {
        if web.isSignedIn {
            SpotifyHome()
                .task { if web.userName == nil { await web.loadAll() } }
        } else {
            SpotifySetupCard()
        }
    }
}

// MARK: Sign-in card

private struct SpotifySetupCard: View {
    @ObservedObject private var web = SpotifyWeb.shared

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    Circle().fill(SpotifyLook.green).frame(width: 58, height: 58)
                    Image(systemName: "music.note.list")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.black)
                }
                Text("Bring your whole Spotify here")
                    .font(.display(28))
                Text("Playlists, liked songs, what you've been playing and your top songs, with search and every speaker you own. Play anything without leaving Life Dashboard.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TextField("Paste your Client ID", text: $web.clientID)
                        .textFieldStyle(.plain)
                        .font(.body.monospaced())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .frame(maxWidth: 320)
                    Button {
                        web.signIn()
                    } label: {
                        Text("Sign in to Spotify")
                            .font(.body.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(SpotifyLook.green))
                    }
                    .buttonStyle(.plain)
                    .disabled(web.clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(web.clientID.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                }
                if let problem = web.problem {
                    Text(problem).font(.callout).foregroundStyle(Theme.warn)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 12) {
                Text("One-time setup").font(.headline)
                step(1, "Open the Spotify developer dashboard and sign in.") {
                    Button("Open dashboard") {
                        NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!)
                    }
                    .buttonStyle(.link)
                }
                step(2, "Create app with any name. Redirect URI:") {
                    HStack(spacing: 6) {
                        Text(SpotifyWeb.redirect).font(.callout.monospaced())
                        Button {
                            MacActions.copyToClipboard(SpotifyWeb.redirect)
                            web.show("Copied")
                        } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .help("Copy")
                    }
                }
                step(3, "Tick Web API, save, then copy the Client ID from Settings.") { EmptyView() }
                Text("Spotify asks for Premium on the account that makes the app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(width: 330, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
        .padding(26)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.panel)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [SpotifyLook.green.opacity(0.28), .clear],
                                         startPoint: .topLeading, endPoint: .center))
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline))
    }

    private func step<Extra: View>(_ number: Int, _ text: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .frame(width: 20, height: 20)
                .background(Circle().fill(SpotifyLook.green))
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                extra()
            }
        }
    }
}

// MARK: Signed in

private struct SpotifyHome: View {
    @ObservedObject private var web = SpotifyWeb.shared
    @ObservedObject private var tint = ArtworkTint.shared
    @ObservedObject private var player = SpotifyService.shared
    @State private var query = ""

    private var searching: Bool { !query.isEmpty && (!web.results.isEmpty || !web.resultPlaylists.isEmpty) }

    /// The glow at the top follows what you're looking at, or what's playing.
    private var glow: Color {
        let url = web.openPlaylist?.image ?? web.recent.first?.image ?? web.playlists.first?.image
        return tint.color(for: url) ?? SpotifyLook.green.opacity(0.6)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 5 ? "Good night" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        if let name = web.userName?.split(separator: " ").first { return "\(part), \(name)" }
        return part
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            topBar
            tabs
            if let problem = web.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.warn)
            }
            Group {
                if searching {
                    SearchResults(query: query)
                } else if let playlist = web.openPlaylist {
                    PlaylistPage(playlist: playlist)
                } else {
                    switch web.shelf {
                    case .home: HomeShelf()
                    case .playlists: PlaylistGrid(playlists: web.playlists)
                    case .liked: CollectionPage(title: "Liked Songs", symbol: "heart.fill",
                                                colors: [Color(light: 0x4B2BD1, dark: 0x5B3BE3), Color(light: 0x8DA8D8, dark: 0x9DB8E8)])
                    case .recent: CollectionPage(title: "Recently played", symbol: "clock.fill",
                                                 colors: [Color(light: 0x0F7A6B, dark: 0x14917F), Color(light: 0x6FD3B3, dark: 0x7FE3C3)])
                    case .top: CollectionPage(title: "Your top songs", symbol: "chart.line.uptrend.xyaxis",
                                              colors: [Color(light: 0xC2410C, dark: 0xD9531A), Color(light: 0xF6B04A, dark: 0xF8C06A)])
                    }
                }
            }
            .transition(.opacity)
            .animation(.easeOut(duration: 0.2), value: web.openPlaylist?.id)
            .animation(.easeOut(duration: 0.2), value: web.shelf)
        }
        .padding(24)
        .background(
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.panel)
                LinearGradient(colors: [glow.opacity(0.55), glow.opacity(0.12), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .animation(.easeInOut(duration: 0.6), value: glow)
            }
            .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline))
        .overlay(alignment: .bottom) {
            if let toast = web.toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .glassBackground(Capsule())
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: web.toast)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting).font(.display(28))
                Text(web.isPremium ? "Spotify Premium" : "Spotify")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("What do you want to play?", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit { Task { await web.search(query) } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        Task { await web.search("") }
                    } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(width: 300)
            .glassBackground(Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))

            devicesMenu

            Menu {
                if let name = web.userName { Text("Signed in as \(name)") }
                Button("Refresh") { Task { await web.loadAll() } }
                Divider()
                Button("Sign out of Spotify", role: .destructive) { web.signOut() }
            } label: {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    @ViewBuilder
    private var devicesMenu: some View {
        if !web.devices.isEmpty {
            let active = web.devices.first { $0.isActive }
            Menu {
                Section("Play on") {
                    ForEach(web.devices) { device in
                        Button {
                            Task { await web.transfer(to: device) }
                        } label: {
                            Label(device.name, systemImage: device.isActive ? "checkmark" : deviceSymbol(device.type))
                        }
                    }
                }
                Button("Look again") { Task { await web.loadDevices() } }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: active.map { deviceSymbol($0.type) } ?? "hifispeaker.2")
                    Text(active?.name ?? "Devices").lineLimit(1)
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(active == nil ? Color.primary : SpotifyLook.green)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassBackground(Capsule())
            .help("Choose which speaker or device Spotify plays on")
        }
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            ForEach(SpotifyWeb.Shelf.allCases) { shelf in
                let on = web.shelf == shelf && web.openPlaylist == nil && !searching
                Button {
                    query = ""
                    web.shelf = shelf
                    Task { await web.loadShelf() }
                } label: {
                    Label(shelf.rawValue, systemImage: shelf.symbol)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(on ? Color.black : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(on ? SpotifyLook.green : Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if web.isLoading { ProgressView().controlSize(.small) }
        }
    }
}

private func deviceSymbol(_ type: String) -> String {
    switch type.lowercased() {
    case "computer": return "laptopcomputer"
    case "smartphone": return "iphone"
    case "speaker": return "hifispeaker.fill"
    case "tv": return "tv"
    case "castaudio", "castvideo": return "airplayaudio"
    default: return "speaker.wave.2.fill"
    }
}

// MARK: Home

private struct HomeShelf: View {
    @ObservedObject private var web = SpotifyWeb.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            // Quick picks: the first few playlists as wide tiles, like the top of Spotify's home.
            if !web.playlists.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                    ForEach(web.playlists.prefix(8)) { playlist in
                        QuickTile(playlist: playlist)
                    }
                }
            }

            if !web.recent.isEmpty {
                shelfRow("Jump back in", see: .recent) {
                    ForEach(web.recent.prefix(14)) { song in
                        SongCard(song: song, list: web.recent)
                    }
                }
            }

            if !web.playlists.isEmpty {
                shelfRow("Your playlists", see: .playlists) {
                    ForEach(web.playlists.prefix(14)) { playlist in
                        PlaylistCard(playlist: playlist).frame(width: 168)
                    }
                }
            }

            if !web.top.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    header("On repeat", see: .top)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 6) {
                        ForEach(web.top.prefix(10)) { song in
                            CompactSong(song: song, list: web.top)
                        }
                    }
                }
            }

            if web.playlists.isEmpty && web.recent.isEmpty && !web.isLoading {
                EmptyHint(symbol: "music.note", title: "Nothing to show yet",
                          message: "Play something in Spotify and it'll appear here.")
            }
        }
    }

    private func header(_ title: String, see shelf: SpotifyWeb.Shelf) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.weight(.bold))
            Spacer()
            Button("Show all") {
                web.shelf = shelf
                Task { await web.loadShelf() }
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
        }
    }

    private func shelfRow<Content: View>(_ title: String, see shelf: SpotifyWeb.Shelf,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(title, see: shelf)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content() }
                    .padding(.bottom, 6)
            }
        }
    }
}

/// A wide playlist tile with its cover on the left.
private struct QuickTile: View {
    let playlist: SpotifyWeb.Playlist
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var hovering = false

    var body: some View {
        Button {
            Task { await web.open(playlist) }
        } label: {
            HStack(spacing: 12) {
                Cover(url: playlist.image, symbol: "music.note.list", corner: 6)
                    .frame(width: 56, height: 56)
                    .shadow(color: .black.opacity(0.25), radius: 6, x: 2)
                Text(playlist.name)
                    .font(.callout.weight(.bold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                if hovering {
                    PlayBubble(size: 34) { Task { await web.play(nil, in: playlist) } }
                        .transition(.scale.combined(with: .opacity))
                        .padding(.trailing, 10)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? SpotifyLook.cardHover : SpotifyLook.card))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in withAnimation(.easeOut(duration: 0.15)) { hovering = over } }
    }
}

/// A playlist as a cover card with a play button that rises on hover.
private struct PlaylistCard: View {
    let playlist: SpotifyWeb.Playlist
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var hovering = false

    var body: some View {
        Button {
            Task { await web.open(playlist) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Cover(url: playlist.image, symbol: "music.note.list")
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
                    .overlay(alignment: .bottomTrailing) {
                        PlayBubble(size: 44) { Task { await web.play(nil, in: playlist) } }
                            .padding(8)
                            .opacity(hovering ? 1 : 0)
                            .offset(y: hovering ? 0 : 8)
                    }
                Text(playlist.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(playlist.count > 0 ? "\(playlist.count) songs\(playlist.owner.isEmpty ? "" : " · \(playlist.owner)")" : playlist.owner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? SpotifyLook.cardHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in withAnimation(.easeOut(duration: 0.18)) { hovering = over } }
        .contextMenu {
            Button("Play") { Task { await web.play(nil, in: playlist) } }
            Button("Shuffle") { Task { await web.shuffle(playlist, songs: []) } }
            Button("Show songs") { Task { await web.open(playlist) } }
        }
    }
}

/// A song as a cover card (for "Jump back in").
private struct SongCard: View {
    let song: SpotifyWeb.Song
    let list: [SpotifyWeb.Song]
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Cover(url: song.image)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    PlayBubble(size: 42) { Task { await web.play(song, from: list) } }
                        .padding(8)
                        .opacity(hovering ? 1 : 0)
                        .offset(y: hovering ? 0 : 8)
                }
            Text(song.name).font(.callout.weight(.semibold)).lineLimit(1)
            Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 150)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(hovering ? SpotifyLook.cardHover : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { Task { await web.play(song, from: list) } }
        .onHover { over in withAnimation(.easeOut(duration: 0.18)) { hovering = over } }
        .contextMenu { SongMenu(song: song) }
    }
}

/// A small song tile, two per row (for "On repeat").
private struct CompactSong: View {
    let song: SpotifyWeb.Song
    let list: [SpotifyWeb.Song]
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Cover(url: song.image, corner: 5)
                .frame(width: 46, height: 46)
                .overlay {
                    if hovering {
                        ZStack {
                            Color.black.opacity(0.45)
                            Image(systemName: "play.fill").foregroundStyle(.white)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            HeartButton(song: song).opacity(hovering || web.liked.contains(song.uri) ? 1 : 0)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(hovering ? SpotifyLook.cardHover : SpotifyLook.card))
        .contentShape(Rectangle())
        .onTapGesture { Task { await web.play(song, from: list) } }
        .onHover { hovering = $0 }
        .contextMenu { SongMenu(song: song) }
    }
}

private struct HeartButton: View {
    let song: SpotifyWeb.Song
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var pop = false

    var body: some View {
        let on = web.liked.contains(song.uri)
        Button {
            pop = true
            Task {
                await web.toggleLike(song)
                pop = false
            }
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .foregroundStyle(on ? SpotifyLook.green : Color.secondary)
                .scaleEffect(pop ? 1.3 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.5), value: pop)
        }
        .buttonStyle(.plain)
        .help(on ? "Remove from Liked Songs" : "Save to Liked Songs")
    }
}

private struct SongMenu: View {
    let song: SpotifyWeb.Song
    @ObservedObject private var web = SpotifyWeb.shared

    var body: some View {
        Button("Play") { Task { await web.play(song) } }
        Button("Add to queue") { Task { await web.addToQueue(song) } }
        Button(web.liked.contains(song.uri) ? "Remove from Liked Songs" : "Save to Liked Songs") {
            Task { await web.toggleLike(song) }
        }
        Divider()
        Button("Copy song link") {
            MacActions.copyToClipboard("https://open.spotify.com/track/" + song.uri.replacingOccurrences(of: "spotify:track:", with: ""))
            web.show("Link copied")
        }
    }
}

// MARK: Lists of songs

private struct PlaylistGrid: View {
    let playlists: [SpotifyWeb.Playlist]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
            ForEach(playlists) { PlaylistCard(playlist: $0) }
        }
    }
}

/// The big header above a list: artwork (or a gradient tile), title, details and the play button.
private struct ListHero<Art: View>: View {
    let kind: String
    let title: String
    let detail: String
    let play: () -> Void
    let shuffle: () -> Void
    @ViewBuilder let art: () -> Art

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            art()
                .frame(width: 190, height: 190)
                .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
            VStack(alignment: .leading, spacing: 10) {
                Text(kind.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.2)
                Text(title)
                    .font(.system(size: title.count > 22 ? 34 : 50, weight: .heavy, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    PlayBubble(size: 54, action: play)
                    Button(action: shuffle) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Shuffle")
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct PlaylistPage: View {
    let playlist: SpotifyWeb.Playlist
    @ObservedObject private var web = SpotifyWeb.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Button {
                Task { await web.loadShelf() }
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassBackground(Capsule())
            }
            .buttonStyle(.plain)

            ListHero(kind: "Playlist", title: playlist.name,
                     detail: [playlist.owner, playlist.count > 0 ? "\(playlist.count) songs" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                     play: { Task { await web.play(nil, in: playlist) } },
                     shuffle: { Task { await web.shuffle(playlist, songs: web.songs) } }) {
                Cover(url: playlist.image, symbol: "music.note.list", corner: 10)
            }

            SongTable(songs: web.songs, playlist: playlist)
        }
    }
}

private struct CollectionPage: View {
    let title: String
    let symbol: String
    let colors: [Color]
    @ObservedObject private var web = SpotifyWeb.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ListHero(kind: "Collection", title: title,
                     detail: web.songs.isEmpty ? "" : "\(web.songs.count) songs",
                     play: { if let first = web.songs.first { Task { await web.play(first, from: web.songs) } } },
                     shuffle: { Task { await web.shuffle(nil, songs: web.songs) } }) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Image(systemName: symbol).font(.system(size: 64, weight: .bold)).foregroundStyle(.white))
            }
            SongTable(songs: web.songs, playlist: nil)
        }
    }
}

private struct SongTable: View {
    let songs: [SpotifyWeb.Song]
    let playlist: SpotifyWeb.Playlist?
    @ObservedObject private var web = SpotifyWeb.shared
    @ObservedObject private var player = SpotifyService.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("#").frame(width: 28)
                Text("Title").frame(maxWidth: .infinity, alignment: .leading)
                Text("Album").frame(width: 220, alignment: .leading)
                Spacer().frame(width: 24)
                Image(systemName: "clock").frame(width: 44, alignment: .trailing)
                Spacer().frame(width: 24)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            Divider().padding(.bottom, 6)

            if songs.isEmpty {
                if web.isLoading {
                    ProgressView().padding(30)
                } else {
                    EmptyHint(symbol: "music.note", title: "No songs here",
                              message: "Spotify only shares songs from playlists you made or collaborate on.")
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    SongRow(song: song, number: index + 1,
                            playing: player.now?.name == song.name && player.now?.artist.contains(song.artist.components(separatedBy: ",").first ?? "") == true,
                            play: { Task { await web.play(song, in: playlist, from: songs) } })
                }
            }
        }
    }
}

private struct SongRow: View {
    let song: SpotifyWeb.Song
    let number: Int
    let playing: Bool
    let play: () -> Void
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                if playing && !hovering {
                    Image(systemName: "waveform")
                        .foregroundStyle(SpotifyLook.green)
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                } else if hovering {
                    Image(systemName: "play.fill")
                } else {
                    Text("\(number)")
                        .font(.stat(13, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 28)

            HStack(spacing: 12) {
                Cover(url: song.image, corner: 4)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(playing ? SpotifyLook.green : Color.primary)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(song.album)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 220, alignment: .leading)

            HeartButton(song: song)
                .frame(width: 24)
                .opacity(hovering || web.liked.contains(song.uri) ? 1 : 0)

            Text(String(format: "%d:%02d", song.seconds / 60, song.seconds % 60))
                .font(.stat(13, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            Menu {
                SongMenu(song: song)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24)
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(hovering ? SpotifyLook.cardHover : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: play)
        .onHover { hovering = $0 }
        .contextMenu { SongMenu(song: song) }
    }
}

// MARK: Search

private struct SearchResults: View {
    let query: String
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var hoveringTop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .top, spacing: 22) {
                if let best = web.results.first {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Top result").font(.title2.weight(.bold))
                        VStack(alignment: .leading, spacing: 14) {
                            Cover(url: best.image, corner: 8)
                                .frame(width: 104, height: 104)
                                .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
                            Text(best.name)
                                .font(.system(size: 28, weight: .heavy, design: .rounded))
                                .lineLimit(2)
                            HStack(spacing: 8) {
                                Text(best.artist).foregroundStyle(.secondary).lineLimit(1)
                                Text("SONG")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.primary.opacity(0.12)))
                            }
                        }
                        .padding(20)
                        .frame(width: 330, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(hoveringTop ? SpotifyLook.cardHover : SpotifyLook.card))
                        .overlay(alignment: .bottomTrailing) {
                            PlayBubble(size: 50) { Task { await web.play(best, from: web.results) } }
                                .padding(16)
                                .opacity(hoveringTop ? 1 : 0)
                                .offset(y: hoveringTop ? 0 : 8)
                        }
                        .onHover { over in withAnimation(.easeOut(duration: 0.18)) { hoveringTop = over } }
                        .onTapGesture { Task { await web.play(best, from: web.results) } }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Songs").font(.title2.weight(.bold))
                    VStack(spacing: 4) {
                        ForEach(web.results.dropFirst().prefix(5)) { song in
                            CompactSong(song: song, list: web.results)
                        }
                    }
                }
            }

            if !web.resultPlaylists.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Playlists").font(.title2.weight(.bold))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(web.resultPlaylists) { PlaylistCard(playlist: $0).frame(width: 168) }
                        }
                    }
                }
            }
        }
    }
}
