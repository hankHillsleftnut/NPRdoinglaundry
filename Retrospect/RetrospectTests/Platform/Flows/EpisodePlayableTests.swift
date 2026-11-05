import Foundation
@testable import Retrospect
import Testing

/// PC.live.player: the one mapping from an episode to what the player takes.
struct EpisodePlayableTests {
    static func episode(_ name: String) throws -> Backend.Podcasts.Episode {
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", name)) as? [String: Any])
        let data = try #require(envelope["data"] as? [String: Any])
        let payload = try JSONSerialization.data(withJSONObject: #require(data["episode"]))
        return try Backend.Coding.decoder.decode(Backend.Podcasts.Episode.self, from: payload)
    }

    @Test("chapters become parts in order, with titles and starts; the duration is carried")
    func parts() throws {
        let episode = try Self.episode("episode.v2")
        let item = episode.playbackItem
        #expect(item.id == episode.id)
        #expect(item.kind == .episode)
        #expect(item.title == episode.title)
        #expect(item.durationSeconds == episode.durationSeconds)
        #expect(item.parts.map(\.title) == episode.chapters.map(\.title))
        #expect(item.parts.map(\.startSeconds) == episode.chapters.map(\.startSeconds))
        #expect(item.parts.map(\.id) == episode.chapters.map(\.index))
        #expect(episode.transcript.itemID == episode.id)
        #expect(episode.transcript.lines.count == episode.lines.count)
    }

    @Test("a measured episode's transcript is timed; a legacy one's words are untimed")
    func timing() throws {
        #expect(try Self.episode("episode.timed").transcript.isTimed)
        let legacy = try Self.episode("episode.legacy").transcript
        #expect(!legacy.isTimed)
        #expect(legacy.lines.map(\.text) == (try Self.episode("episode.legacy").lines.map(\.text)))
    }

    @Test("no lines is one untimed line of the description, else the title")
    func noLines() throws {
        let episode = try Self.episode("episode.legacy")
        let bare = try JSONDecoder.withoutLines(episode)
        let transcript = bare.transcript
        #expect(transcript.lines.count == 1)
        #expect(!transcript.isTimed)
        #expect(transcript.lines.first?.text == (bare.description ?? bare.title))
    }
}

private extension JSONDecoder {
    /// The episode again with `lines` and `transcript` taken out.
    static func withoutLines(_ episode: Backend.Podcasts.Episode) throws -> Backend.Podcasts.Episode {
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "episode.legacy")) as? [String: Any])
        let data = try #require(envelope["data"] as? [String: Any])
        var raw = try #require(data["episode"] as? [String: Any])
        raw["lines"] = []
        raw["transcript"] = nil
        let payload = try JSONSerialization.data(withJSONObject: raw)
        return try Backend.Coding.decoder.decode(Backend.Podcasts.Episode.self, from: payload)
    }
}
