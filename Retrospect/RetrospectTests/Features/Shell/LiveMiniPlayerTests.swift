import Foundation
import Observation
@testable import Retrospect
import Testing

@MainActor
@Observable
private final class WellPlayback: Flows.Playback {
    var item: Flows.PlaybackItem?
    var state: Flows.PlaybackState
    var position: Double = 0
    var duration: Double?
    var buffered: Double?
    var currentPart: Int?
    var rate: Double = 1
    @ObservationIgnored private(set) var plays = 0
    @ObservationIgnored private(set) var pauses = 0

    init(state: Flows.PlaybackState) {
        self.state = state
    }

    func load(_ item: Flows.PlaybackItem) async { self.item = item }
    func play() { plays += 1 }
    func pause() { pauses += 1 }
    func seek(to seconds: Double) { position = seconds }
    func skip(by seconds: Double) { position += seconds }
}

/// PC.live.mini: the mini-player's words, when the shell shows it, and what its well does.
@MainActor
struct LiveMiniPlayerTests {
    private func weekly() -> SamplePlayback {
        SamplePlayback(scenario: .weeklyEpisodeStill, clock: ContinuousClock())
    }

    private func content(_ playback: SamplePlayback) -> MiniPlayerContent? {
        MiniPlayerContent.make(
            item: playback.item, state: playback.state, position: playback.position,
            duration: playback.duration, currentPart: playback.currentPart
        )
    }

    @Test("an episode at 4:12 in chapter 2 of the weekly reads 'chapter 2 · the river · 8 min left', playing, progress about a third")
    func asDrawn() throws {
        let made = try #require(content(weekly()))
        #expect(made.title == "the week you kept choosing the river")
        #expect(made.subline == "chapter 2 · the river · 8 min left")
        #expect(made.phase == .playing)
        // the sample is 11:30 long (252 / 690); the scope's 0.35 is the same third
        #expect(abs(made.progress - 0.35) < 0.02)
    }

    @Test("nothing for no item or an idle player; a brief says its time left (F274); failed and ended have their own words")
    func whenItShows() throws {
        let brief = Flows.PlaybackItem(id: "b", kind: .brief, title: "today's brief", parts: [], durationSeconds: 120)
        let episode = try #require(weekly().item)
        #expect(MiniPlayerContent.make(item: nil, state: .playing, position: 0, duration: nil, currentPart: nil) == nil)
        #expect(MiniPlayerContent.make(item: brief, state: .playing, position: 5, duration: 120, currentPart: 0)?.subline == "2 min left")
        #expect(MiniPlayerContent.make(item: episode, state: .idle, position: 0, duration: 690, currentPart: nil) == nil)

        let failed = MiniPlayerContent.make(item: episode, state: .failed(Flows.Failure(.network)), position: 0, duration: 690, currentPart: nil)
        #expect(failed?.phase == .failed)
        #expect(failed?.subline == "couldn't play")
        let offline = MiniPlayerContent.make(item: episode, state: .offline, position: 0, duration: nil, currentPart: nil)
        #expect(offline?.phase == .failed)
        #expect(offline?.subline == "offline")
        let ended = MiniPlayerContent.make(item: episode, state: .ended, position: 690, duration: 690, currentPart: 3)
        #expect(ended?.phase == .paused)
        #expect(ended?.progress == 1)
        let buffering = MiniPlayerContent.make(item: episode, state: .buffering, position: 0, duration: nil, currentPart: nil)
        #expect(buffering?.phase == .buffering)
        #expect(buffering?.progress == 0)
    }

    @Test("no chapter title leaves the time left alone")
    func noChapterTitle() {
        let item = Flows.PlaybackItem(id: "e", kind: .episode, title: "t", parts: [.init(id: 0, title: nil, text: "", startSeconds: 0)], durationSeconds: 600)
        let made = MiniPlayerContent.make(item: item, state: .paused, position: 0, duration: nil, currentPart: 0)
        #expect(made?.subline == "10 min left")
        #expect(made?.phase == .paused)
    }

    @Test("chapter IDs identify parts rather than array positions")
    func chapterIDsAreNotPositions() {
        let item = Flows.PlaybackItem(
            id: "e", kind: .episode, title: "episode",
            parts: [
                .init(id: 1, title: "first", text: "", startSeconds: 0),
                .init(id: 5, title: "second", text: "", startSeconds: 30),
            ], durationSeconds: 120
        )
        for (id, expected) in [(1, "chapter 1 · first · 2 min left"), (5, "chapter 2 · second · 2 min left"), (9, "2 min left")] {
            let made = MiniPlayerContent.make(item: item, state: .playing, position: 0, duration: nil, currentPart: id)
            #expect(made?.subline == expected)
        }
    }

    @Test("the shell shows it for what the one player holds, an episode or a brief (F274), never for nothing")
    func shellTag() throws {
        let episode = try #require(weekly().item)
        let brief = Flows.PlaybackItem(id: "b", kind: .brief, title: "", parts: [], durationSeconds: nil)
        #expect(LiveShellRoot.showsMiniPlayer(item: episode, state: .paused))
        #expect(LiveShellRoot.showsMiniPlayer(item: brief, state: .paused))
        #expect(!LiveShellRoot.showsMiniPlayer(item: nil, state: .paused))
        #expect(!LiveShellRoot.showsMiniPlayer(item: episode, state: .idle))
    }

    @Test("the well: playing pauses once, paused plays once, failed retries with play")
    func well() {
        let playing = WellPlayback(state: .playing)
        MiniPlayerContent.tapWell(on: playing)
        #expect(playing.pauses == 1 && playing.plays == 0)
        let paused = WellPlayback(state: .paused)
        MiniPlayerContent.tapWell(on: paused)
        #expect(paused.plays == 1 && paused.pauses == 0)
        let failed = WellPlayback(state: .failed(Flows.Failure(.network)))
        MiniPlayerContent.tapWell(on: failed)
        #expect(failed.plays == 1 && failed.pauses == 0)
    }
}
