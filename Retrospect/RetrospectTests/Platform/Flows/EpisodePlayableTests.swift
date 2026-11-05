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

    @Test("a measured episode's transcript is timed as measured; a legacy one's words are given estimated starts (F56)")
    func timing() throws {
        #expect(try Self.episode("episode.timed").transcript.isTimed)
        let episode = try Self.episode("episode.legacy")
        #expect(episode.lines.allSatisfy { $0.startSeconds == nil })
        let legacy = episode.transcript
        #expect(legacy.isTimed, "untimed lines are placed by their share of the length, so the reading can be followed")
        #expect(legacy.lines.map(\.text) == episode.lines.map(\.text))
        let starts = legacy.lines.compactMap(\.startSeconds)
        #expect(starts.first == 0)
        #expect(starts == starts.sorted())
        #expect(starts.allSatisfy { $0 < episode.durationSeconds })
    }

    @Test("an estimate follows the characters: a long line holds the reading longer than a short one")
    func estimate() {
        let untimed = Flows.Transcript(itemID: "e", lines: [
            .init(id: 0, text: String(repeating: "a", count: 30), startSeconds: nil),
            .init(id: 1, text: String(repeating: "b", count: 10), startSeconds: nil),
            .init(id: 2, text: String(repeating: "c", count: 10), startSeconds: nil),
        ])
        let estimated = untimed.estimatingStarts(duration: 100)
        #expect(estimated.lines.map(\.startSeconds) == [0, 60, 80])
        #expect(estimated.lineIndex(at: 59) == 0)
        #expect(estimated.lineIndex(at: 60) == 1)
        #expect(estimated.lineIndex(at: 99) == 2)
        // nothing to estimate against: left alone, so nothing lights rather than a wrong line
        #expect(!untimed.estimatingStarts(duration: nil).isTimed)
        #expect(!untimed.estimatingStarts(duration: 0).isTimed)
        // measured lines are never replaced
        let measured = Flows.Transcript(itemID: "e", lines: [.init(id: 0, text: "x", startSeconds: 1), .init(id: 1, text: "y", startSeconds: 2)])
        #expect(measured.estimatingStarts(duration: 100) == measured)
    }

    @Test("performance tags never reach the shown words: lines, a line that is only a tag, the title and the chapters (F62)")
    func tagsStripped() throws {
        let raw = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "episode.timed")) as? [String: Any])
        var episode = try #require((raw["data"] as? [String: Any])?["episode"] as? [String: Any])
        episode["title"] = "[excited] the week you stopped rushing"
        episode["lines"] = [
            ["index": 0, "text": "[excited] So this week, [pause] you slowed down.", "chapterIndex": -1, "startSeconds": 0, "register": "craft"],
            ["index": 1, "text": "[sighs]", "chapterIndex": -1, "startSeconds": 3, "register": "craft"],
            ["index": 2, "text": "Then [laughs softly] it rained.", "chapterIndex": -1, "startSeconds": 6, "register": "craft"],
        ]
        let payload = try JSONSerialization.data(withJSONObject: episode)
        let decoded = try Backend.Coding.decoder.decode(Backend.Podcasts.Episode.self, from: payload)
        #expect(decoded.title == "the week you stopped rushing")
        #expect(decoded.playbackItem.title == "the week you stopped rushing")
        #expect(decoded.transcript.lines.map(\.text) == ["So this week, you slowed down.", "Then it rained."])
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
