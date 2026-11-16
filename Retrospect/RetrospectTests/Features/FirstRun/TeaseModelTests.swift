import Foundation
import Observation
@testable import Retrospect
import Testing

/// A player the test drives by hand.
@MainActor @Observable
private final class FakePlayback: Flows.Playback {
    var item: Flows.PlaybackItem?
    var state: Flows.PlaybackState = .idle
    var position: Double = 0
    var duration: Double?
    var buffered: Double?
    var currentPart: Int?
    var rate: Double = 1
    var loadOutcome: Flows.PlaybackState = .paused
    @ObservationIgnored private(set) var pauses = 0
    @ObservationIgnored private(set) var loads = 0

    func load(_ item: Flows.PlaybackItem) async {
        loads += 1
        position = 0
        self.item = item
        state = loadOutcome
    }

    func play() {
        if state == .paused {
            state = .playing
        }
    }

    func pause() {
        pauses += 1
        if state == .playing {
            state = .paused
        }
    }

    func seek(to seconds: Double) {
        position = seconds
    }

    func skip(by seconds: Double) {
        position += seconds
    }
}

/// Podcasts data that answers one episode by id from a fixture, or fails.
@MainActor @Observable
private final class ScriptedPodcasts: Flows.PodcastsData {
    var state: Flows.Podcasts.LibraryState = .loading
    let answer: Result<Flows.Podcasts.Episode, Flows.Failure>

    init(fixture: String) throws {
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", fixture)) as? [String: Any])
        let data = try #require(envelope["data"] as? [String: Any])
        let body = try JSONSerialization.data(withJSONObject: #require(data["episode"]))
        answer = try .success(Backend.Coding.decoder.decode(Backend.Podcasts.Episode.self, from: body))
    }

    init(failure: Flows.Failure) {
        answer = .failure(failure)
    }

    func library() async -> Flows.Podcasts.LibraryState {
        state
    }

    func refresh() async {}

    func episode(id _: String) async -> Result<Flows.Podcasts.Episode, Flows.Failure> {
        answer
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TeaseModelTests {
    private let timedID = "9c4b7e21-3d5f-4a8b-b2e7-6f1a0c8d5e42"
    private let legacyID = "6a2e0c17-94b3-4f8d-a1c6-0d5b8e3f7a13"

    private final class Ends {
        var count = 0
    }

    private func make(
        _ podcasts: ScriptedPodcasts, id: String, playback: FakePlayback, limit: Double? = TeaseModel.teaseLength, ends: Ends
    ) -> TeaseModel {
        TeaseModel(episodeID: id, title: "the hero", podcasts: podcasts, playback: playback, limit: limit) { ends.count += 1 }
    }

    /// Lets the watch's hop run.
    private func settle(_ condition: () -> Bool = { false }) async {
        for _ in 0 ..< 100 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("your episode rises and plays: the lines come from the episode by id, timed lines light, and the tease ends at 10 s once")
    func timedTease() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, ends: ends)
        await tease.load()
        let sheet = try #require(tease.sheet)
        #expect(sheet.transcript.isTimed)
        #expect(playback.item?.id == timedID)
        #expect(playback.state == .playing)
        playback.position = 4
        #expect(sheet.currentLine == 1)
        playback.position = 10
        await settle { ends.count == 1 }
        #expect(playback.state == .paused)
        #expect(ends.count == 1)
        playback.position = 12
        playback.state = .ended
        await settle()
        #expect(ends.count == 1)
    }

    @Test("an episode with untimed lines shows them, lights nothing, still plays and ends at 10 s")
    func legacyTease() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.legacy"), id: legacyID, playback: playback, ends: ends)
        await tease.load()
        let sheet = try #require(tease.sheet)
        #expect(!sheet.transcript.lines.isEmpty)
        #expect(!sheet.transcript.isTimed)
        #expect(sheet.currentLine == nil)
        #expect(playback.state == .playing)
        playback.position = 10
        await settle { ends.count == 1 }
        #expect(ends.count == 1)
    }

    @Test("a failed fetch still rises the sheet with the title; the player is failed, and collapse ends it once")
    func failedFetch() async throws {
        let playback = FakePlayback()
        playback.loadOutcome = .failed(.unknown)
        let ends = Ends()
        let tease = make(ScriptedPodcasts(failure: .network), id: timedID, playback: playback, ends: ends)
        await tease.load()
        let sheet = try #require(tease.sheet)
        #expect(sheet.title == "the hero")
        #expect(sheet.transcript.lines.isEmpty)
        #expect(sheet.state == .failed)
        sheet.collapse()
        sheet.collapse()
        #expect(ends.count == 1)
    }

    @Test("collapse at 3 s pauses and ends once; the 10 s mark then fires nothing")
    func collapseEarly() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, ends: ends)
        await tease.load()
        playback.position = 3
        try #require(tease.sheet).collapse()
        #expect(playback.state == .paused)
        #expect(ends.count == 1)
        playback.position = 11
        await settle()
        #expect(ends.count == 1)
    }

    @Test("the end of the audio before 10 s ends it once")
    func endedEarly() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, ends: ends)
        await tease.load()
        playback.position = 6
        playback.state = .ended
        await settle { ends.count == 1 }
        #expect(ends.count == 1)
    }

    @Test("limit nil plays past 10 s and ends only at the end or collapse")
    func noLimit() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, limit: nil, ends: ends)
        await tease.load()
        playback.position = 30
        await settle()
        #expect(ends.count == 0)
        #expect(playback.state == .playing)
        playback.state = .ended
        await settle { ends.count == 1 }
        #expect(ends.count == 1)
    }

    @Test("item 10 · F274: first home's whole episode keeps playing when its sheet goes down (it docks into the mini player)")
    func noLimitCollapseKeepsPlaying() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, limit: nil, ends: ends)
        await tease.load()
        tease.sheet?.collapse()
        await settle { ends.count == 1 }
        #expect(ends.count == 1)
        #expect(playback.state == .playing)
        #expect(playback.pauses == 0)
        #expect(TeaseModel.pausesAtEnd(limit: TeaseModel.teaseLength))
        #expect(!TeaseModel.pausesAtEnd(limit: nil))
    }

    @Test("first home's card tapped again: the docked episode stays where it is, playing or paused; an ended one starts over")
    func cardAgainKeepsThePlace() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let first = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, limit: nil, ends: ends)
        await first.load()
        first.sheet?.collapse()
        playback.position = 200
        let again = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, limit: nil, ends: ends)
        await again.load()
        #expect(again.sheet != nil)
        #expect(playback.loads == 1)
        #expect(playback.position == 200)
        #expect(playback.state == .playing)
        again.sheet?.collapse()
        playback.pause()
        let paused = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, limit: nil, ends: ends)
        await paused.load()
        #expect(playback.loads == 1)
        #expect(playback.position == 200)
        #expect(playback.state == .paused)
        paused.sheet?.collapse()
        playback.state = .ended
        let over = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, limit: nil, ends: ends)
        await over.load()
        #expect(playback.loads == 2)
        #expect(playback.position == 0)
        #expect(playback.state == .playing)
    }

    @Test("leaving the page pauses without reporting an end")
    func pageLeftPauses() async throws {
        let playback = FakePlayback()
        let ends = Ends()
        let tease = try make(ScriptedPodcasts(fixture: "episode.timed"), id: timedID, playback: playback, ends: ends)
        await tease.load()
        tease.pageLeft()
        #expect(playback.state == .paused)
        playback.position = 11
        await settle()
        #expect(ends.count == 0)
    }
}
