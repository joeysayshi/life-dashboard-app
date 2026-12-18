import Foundation

/// Text to speech through Fish Audio, in a voice picked from fish.audio.
/// The API key is pasted once in Settings and kept with the app's other keys.
enum FishAudio {
    struct Problem: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static let freeModel = "s2.1-pro-free"
    /// Longer replies are cut here before being spoken, to keep the wait and the cost down.
    static let longestText = 1800

    static var hasKey: Bool {
        Secrets.shared.has(.fishAudioKey)
    }

    /// MP3 audio of `text` in the chosen voice.
    @MainActor
    static func speech(for text: String) async throws -> Data {
        guard let key = Secrets.shared.get(.fishAudioKey) else {
            throw Problem(message: "There's no Fish Audio API key yet. Paste one in Settings, under Joey, Voice.")
        }
        let settings = AppStore.shared.data.settings
        let voice = FishVoice.id(from: settings.fishVoiceID) ?? FishVoice.defaultID
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem(message: "There was nothing to say.") }
        let spoken = trimmed.count > longestText ? String(trimmed.prefix(longestText)) : trimmed

        let first = try await request(text: spoken, voice: voice, key: key, model: settings.fishModel)
        if first.status == 402, settings.fishModel.isEmpty {
            // No credit on the account: the free tier may still work.
            let second = try await request(text: spoken, voice: voice, key: key, model: freeModel)
            return try audio(from: second)
        }
        return try audio(from: first)
    }

    private struct Reply {
        var status: Int
        var body: Data
    }

    private static func request(text: String, voice: String, key: String, model: String) async throws -> Reply {
        var request = URLRequest(url: URL(string: "https://api.fish.audio/v1/tts")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !model.isEmpty {
            request.setValue(model, forHTTPHeaderField: "model")
        }
        let body: [String: Any] = [
            "text": text,
            "reference_id": voice,
            "format": "mp3",
            "mp3_bitrate": 128,
            "latency": "balanced"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return Reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
        } catch {
            throw Problem(message: "Couldn't reach Fish Audio: \(error.localizedDescription)")
        }
    }

    private static func audio(from reply: Reply) throws -> Data {
        if reply.status == 200, reply.body.count > 200 {
            return reply.body
        }
        let json = (try? JSONSerialization.jsonObject(with: reply.body)) as? [String: Any]
        let detail = (json?["message"] as? String) ?? (json?["detail"] as? String) ?? ""
        switch reply.status {
        case 401, 403:
            throw Problem(message: "Fish Audio didn't accept the API key. Check it in Settings, under Joey, Voice.")
        case 402:
            throw Problem(message: "Fish Audio needs credit on your account before it will speak.")
        case 404:
            throw Problem(message: "Fish Audio couldn't find that voice. Check the voice link in Settings.")
        case 429:
            throw Problem(message: "Fish Audio is rate-limiting requests. Try again in a moment.")
        case 200:
            throw Problem(message: "Fish Audio sent back no audio.")
        default:
            throw Problem(message: detail.isEmpty ? "Fish Audio returned an error (\(reply.status))." : "Fish Audio: \(detail)")
        }
    }
}
