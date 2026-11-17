import Foundation

extension Backend.Endpoints {
    /// `POST /v2/voice/speak` (F338, contract 01): Retro's short lines in a real voice. One clip per line, in order;
    /// a line the server could not voice comes back without audio and the app shows it silently. Stores nothing.
    /// Never retried: a late line is worse than a silent one.
    struct VoiceSpeak: Backend.Endpoint {
        struct Body: Codable, Sendable, Equatable {
            let lines: [String]
            /// The lines are the same for everyone (questions, Retro's stock lines): the server may keep their audio.
            let fixed: Bool
        }

        struct Spoken: Decodable, Sendable, Equatable {
            struct Clip: Decodable, Sendable, Equatable {
                /// Base64 MP3, or nil when this line has no audio.
                let audio: String?
            }

            let format: String
            let clips: [Clip]

            /// The clips as audio, one per line asked for; nil where there is none or it isn't MP3 base64.
            var audio: [Data?] {
                guard format == "mp3" else { return clips.map { _ in nil } }
                return clips.map { clip in clip.audio.flatMap { Data(base64Encoded: $0) }.flatMap { $0.isEmpty ? nil : $0 } }
            }
        }

        typealias Response = Spoken

        /// The door's limits (voice/lines.ts): 16 lines, 300 units each.
        static let mostLines = 16
        static let longestLine = 300

        let content: Body

        init(lines: [String], fixed: Bool) {
            content = Body(lines: lines, fixed: fixed)
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .voiceSpeak
        }

        var body: Body? {
            content
        }

        /// One line is waited for while the person waits; the fixed lines are fetched ahead and may take longer.
        var timeout: Duration {
            content.fixed ? VoiceTiming.voicePrepareTimeout : VoiceTiming.voiceFetchTimeout
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }
}

extension Platform.Speech.ServerVoice {
    /// The voice on the live door. A line over the door's limit is never sent (it is shown silently), and more
    /// lines than one request takes go in several.
    static func live(client: Backend.Client) -> Platform.Speech.ServerVoice {
        Platform.Speech.ServerVoice(
            fetch: { lines, fixed in await fetch(lines, fixed: fixed) { try? await client.send($0).audio } },
            player: Platform.Speech.AVClipPlayer(),
            keeper: Platform.Speech.DiskClips()
        )
    }

    /// One clip per line, in order, through `send` (one request per 16 lines). Empty when every request failed.
    nonisolated static func fetch(
        _ lines: [String], fixed: Bool, send: @Sendable (Backend.Endpoints.VoiceSpeak) async -> [Data?]?
    ) async -> [Data?] {
        typealias Door = Backend.Endpoints.VoiceSpeak
        var clips = [Data?](repeating: nil, count: lines.count)
        let sendable = lines.indices.filter { !lines[$0].isEmpty && lines[$0].utf16.count <= Door.longestLine }
        var answered = false
        var start = 0
        while start < sendable.count {
            let chunk = Array(sendable[start ..< min(start + Door.mostLines, sendable.count)])
            start += chunk.count
            guard let audio = await send(Door(lines: chunk.map { lines[$0] }, fixed: fixed)), audio.count == chunk.count else { continue }
            answered = true
            for (offset, index) in chunk.enumerated() {
                clips[index] = audio[offset]
            }
        }
        return answered ? clips : []
    }
}
