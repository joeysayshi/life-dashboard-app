import Foundation

// MARK: - Joey's memory

/// One thing Joey was told to remember, carried over from joey-server's facts table.
struct MemoryFact: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var key: String
    var value: String
    var updatedAt: Date
}

// MARK: - Conversation

struct ChatLine: Identifiable, Codable, Hashable {
    enum Role: String, Codable {
        case user, joey, note
    }

    var id: UUID = UUID()
    var role: Role
    var text: String
    /// Names of the tools used to produce this reply.
    var tools: [String] = []
    var date: Date = Date()
}

// MARK: - Listening history

struct TrackPlay: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var trackID: String
    var name: String
    var artist: String
    var album: String
    var artworkURL: String
    var seconds: Int
    var date: Date
}

// MARK: - Modes (from Jarvis)

/// A one-tap setup: open these apps, close those, set the volume, start or stop music.
struct WorkMode: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var symbol: String
    var launch: [String]
    var close: [String]
    /// 0...100, or nil to leave the volume alone.
    var volume: Int?
    /// "play", "pause" or "" to leave Spotify alone.
    var music: String
    var startFocus: Bool

    static let builtIn: [WorkMode] = [
        WorkMode(name: "Work", symbol: "hammer.fill", launch: ["Xcode", "Visual Studio Code", "Google Chrome"],
                 close: [], volume: 30, music: "", startFocus: true),
        WorkMode(name: "Study", symbol: "book.fill", launch: ["Notes", "Safari"],
                 close: ["Telegram", "WhatsApp", "Messages"], volume: 20, music: "", startFocus: true),
        WorkMode(name: "Gaming", symbol: "gamecontroller.fill", launch: ["Spotify"],
                 close: ["Xcode", "Visual Studio Code"], volume: 60, music: "play", startFocus: false)
    ]
}

// MARK: - Projects

struct ProjectLink: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var path: String
    /// "xcode", "swift", "node", "python" or "folder"
    var kind: String
    var note: String
    var pinned: Bool
}
