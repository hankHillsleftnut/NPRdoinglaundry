import Foundation
@testable import Retrospect
import Testing

/// PC.live.lit: the live chain end to end on the contract fixtures, the door's answer through the mapping to the
/// line the player sheet lights. W2 is stamped (BE.episode-times deployed: `GET /v2/episodes/:id` carries
/// `lines[].startSeconds` when the brain stored timings); these tests pin the app's half on the backend's fixtures.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LitLinesTests {
    /// The fixture as the door answers (`EpisodeByID.Found`), with `edit` applied to the raw episode first.
    private static func found(_ name: String, edit: (inout [String: Any]) -> Void = { _ in }) throws -> Backend.Endpoints.EpisodeByID.Found {
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", name)) as? [String: Any])
        var data = try #require(envelope["data"] as? [String: Any])
        var episode = try #require(data["episode"] as? [String: Any])
        edit(&episode)
        data["episode"] = episode
        return try Backend.Coding.decoder.decode(Backend.Endpoints.EpisodeByID.Found.self, from: JSONSerialization.data(withJSONObject: data))
    }

    /// A player holding `episode`'s item, and the sheet over its words.
    private static func sheet(for episode: Backend.Podcasts.Episode) async -> PlayerSheetModel {
        let playback = SamplePlayback(scenario: .teasePaused, clock: TestClock())
        await playback.load(episode.playbackItem)
        return PlayerSheetModel(playback: playback, transcript: episode.transcript, onCollapse: {})
    }

    @Test("with the W2 door, the words of a real episode light as they are spoken")
    func timedEpisodeLights() async throws {
        let episode = try Self.found("episode.timed").episode
        let sheet = await Self.sheet(for: episode)
        let lines = sheet.transcript.lines
        #expect(sheet.transcript.isTimed)
        #expect(lines.count == episode.lines.count)
        #expect(lines.count >= 3)
        let starts = lines.compactMap(\.startSeconds)
        #expect(starts == episode.lines.compactMap(\.startSeconds))
        #expect(sheet.currentLine == 0)
        sheet.playback.seek(to: starts[2] + 0.1)
        #expect(sheet.currentLine == 2)
        sheet.playback.seek(to: starts[2])
        #expect(sheet.currentLine == 2)
        sheet.playback.seek(to: starts[2] - 0.001)
        #expect(sheet.currentLine == 1)
        sheet.playback.seek(to: sheet.playback.duration ?? starts.last! + 1)
        #expect(sheet.currentLine == lines.count - 1)
    }

    @Test("F56: an episode made before the timings follows an estimate: the first line first, the last at the end, in order")
    func legacyFollowsAnEstimate() async throws {
        let episode = try Self.found("episode.legacy").episode
        #expect(episode.lines.allSatisfy { $0.startSeconds == nil })
        let sheet = await Self.sheet(for: episode)
        #expect(sheet.transcript.isTimed)
        sheet.playback.seek(to: 0)
        #expect(sheet.currentLine == 0)
        var last = 0
        for step in 0 ... 20 {
            sheet.playback.seek(to: episode.durationSeconds * Double(step) / 20)
            let line = try #require(sheet.currentLine)
            #expect(line >= last, "the lit line never goes back while the audio plays forward")
            last = line
        }
        #expect(last == sheet.transcript.lines.count - 1)
    }

    @Test("the v2 fixture lights by what it carries: timed lights, untimed stays dark")
    func v2ByIsTimed() async throws {
        let episode = try Self.found("episode.v2").episode
        let sheet = await Self.sheet(for: episode)
        sheet.playback.seek(to: 1)
        #expect((sheet.currentLine != nil) == sheet.transcript.isTimed)
    }

    @Test("one line without its time: the measured times are kept, the episode stays unlit, never a wrong line")
    func partlyTimedStaysUnlit() async throws {
        let episode = try Self.found("episode.timed") { raw in
            var lines = raw["lines"] as? [[String: Any]] ?? []
            lines[1]["startSeconds"] = nil
            raw["lines"] = lines
        }.episode
        let sheet = await Self.sheet(for: episode)
        #expect(!sheet.transcript.isTimed)
        for seconds in [0, 3, 6, 20] as [Double] {
            sheet.playback.seek(to: seconds)
            #expect(sheet.currentLine == nil)
        }
    }

    @Test("the mapping keeps the door's order when times rise, and sorts by time when they do not")
    func order() throws {
        let timed = try Self.found("episode.timed").episode
        #expect(timed.transcript.lines.map(\.id) == timed.lines.map(\.index))
        let shuffled = try Self.found("episode.timed") { raw in
            raw["lines"] = Array(((raw["lines"] as? [[String: Any]]) ?? []).reversed())
        }.episode
        let starts = shuffled.transcript.lines.compactMap(\.startSeconds)
        #expect(starts == starts.sorted())
        #expect(shuffled.transcript.lines.count == timed.lines.count)
    }
}
