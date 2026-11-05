import Foundation
import Observation
@testable import Retrospect
import Testing

private typealias Podcasts = Flows.Podcasts

/// PC.live.player: a tap on an episode opens the sheet on its words and plays it.
@MainActor
@Observable
private final class ScriptedPodcasts: Flows.PodcastsData {
    var state: Podcasts.LibraryState = .loading
    var answer: Result<Podcasts.Episode, Flows.Failure>
    var waitForAnswer: (() async -> Void)?
    private(set) var asked: [String] = []

    init(_ answer: Result<Podcasts.Episode, Flows.Failure>) {
        self.answer = answer
    }

    func library() async -> Podcasts.LibraryState { state }
    func refresh() async {}
    func episode(id: String) async -> Result<Podcasts.Episode, Flows.Failure> {
        asked.append(id)
        await waitForAnswer?()
        return answer
    }
}

@MainActor
@Observable
private final class RecordingPlayback: Flows.Playback {
    private(set) var item: Flows.PlaybackItem?
    private(set) var state: Flows.PlaybackState = .idle
    var position: Double = 0
    var duration: Double?
    var buffered: Double?
    var currentPart: Int?
    var rate: Double = 1
    @ObservationIgnored private(set) var plays = 0
    @ObservationIgnored private(set) var pauses = 0
    @ObservationIgnored private(set) var loads = 0
    /// What `load` ends in for an item with no parts (the resolve path's answer).
    var failLoadWithoutParts = false
    var loadFailureState: Flows.PlaybackState = .offline
    var waitForLoad: (() async -> Void)?

    func load(_ item: Flows.PlaybackItem) async {
        loads += 1
        self.item = item
        position = 0
        state = failLoadWithoutParts && item.parts.isEmpty ? loadFailureState : .paused
        await waitForLoad?()
    }

    func play() { plays += 1; state = .playing }
    func pause() { pauses += 1; state = .paused }
    func seek(to seconds: Double) { position = seconds }
    func skip(by seconds: Double) { position += seconds }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EpisodeSheetModelTests {
    private func model(
        _ answer: Result<Podcasts.Episode, Flows.Failure>,
        playback: RecordingPlayback,
        title: String? = "the week",
        onCollapse: @escaping () -> Void = {}
    ) -> EpisodeSheetModel {
        EpisodeSheetModel(episodeID: "ep", title: title, podcasts: ScriptedPodcasts(answer), playback: playback, onCollapse: onCollapse)
    }

    @Test("a tap on an episode opens the sheet on its words and plays it")
    func opensAndPlays() async throws {
        for name in ["episode.v2", "episode.timed", "episode.legacy"] {
            let episode = try EpisodePlayableTests.episode(name)
            let playback = RecordingPlayback()
            let sheet = model(.success(episode), playback: playback)
            await sheet.load()
            let words = try #require(sheet.sheet).transcript
            #expect(words.lines.count == max(episode.lines.count, 1))
            #expect(playback.item?.id == episode.id)
            #expect(playback.item?.kind == .episode)
            #expect(playback.plays == 1)
            #expect(playback.state == .playing)
            if name == "episode.timed" {
                #expect(words.isTimed)
                let model = try #require(sheet.sheet)
                playback.position = 4
                let lit = try #require(model.currentLine)
                #expect(lit == words.lineIndex(at: 4))
            }
            if name == "episode.legacy" {
                // F56: no measured times, so the lines follow an estimate and the first is lit at the start
                #expect(words.isTimed)
                #expect(try #require(sheet.sheet).currentLine == 0)
            }
        }
    }

    @Test("PC.feedback: the live sheet's verdict taps reach the closure the host gave; without one the menu is as it was")
    func feedbackReachesTheHost() async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        var given: [Backend.Podcasts.FeedbackVerdict] = []
        let wired = EpisodeSheetModel(
            episodeID: "ep", title: nil, podcasts: ScriptedPodcasts(.success(episode)), playback: RecordingPlayback(), onCollapse: {},
            feedback: { given.append($0) }
        )
        await wired.load()
        let sheet = try #require(wired.sheet)
        #expect(sheet.menuItems.count == 4)
        sheet.give(.less)
        #expect(given == [.less])

        let plain = model(.success(episode), playback: RecordingPlayback())
        await plain.load()
        #expect(try #require(plain.sheet).menuItems.count == 2)
    }

    @Test("a second load of the same rise does nothing")
    func loadsOnce() async throws {
        let playback = RecordingPlayback()
        let sheet = try model(.success(EpisodePlayableTests.episode("episode.v2")), playback: playback)
        await sheet.load()
        await sheet.load()
        #expect(playback.plays == 1)
    }

    @Test("a refused episode still rises with its title and no lines; the player ends offline")
    func networkFailure() async {
        let playback = RecordingPlayback()
        playback.failLoadWithoutParts = true
        let sheet = model(.failure(Flows.Failure(.network)), playback: playback)
        await sheet.load()
        #expect(sheet.sheet?.transcript.lines.isEmpty == true)
        #expect(playback.item?.title == "the week")
        #expect(playback.item?.parts.isEmpty == true)
        #expect(playback.state == .offline)
        #expect(playback.plays == 0)
    }

    @Test("signed out collapses the sheet once and loads nothing")
    func signedOut() async {
        let playback = RecordingPlayback()
        var collapses = 0
        let sheet = model(.failure(Flows.Failure(.signedOut)), playback: playback, onCollapse: { collapses += 1 })
        await sheet.load()
        #expect(collapses == 1)
        #expect(sheet.sheet == nil)
        #expect(playback.item == nil)
        #expect(playback.pauses == 0)
    }

    @Test("collapse hands on once and the audio goes on playing (the mini-player controls it)")
    func collapseKeepsPlaying() async throws {
        let playback = RecordingPlayback()
        var collapses = 0
        let sheet = try model(.success(EpisodePlayableTests.episode("episode.v2")), playback: playback, onCollapse: { collapses += 1 })
        await sheet.load()
        sheet.collapse()
        sheet.collapse()
        try #require(sheet.sheet).collapse()
        #expect(collapses == 1)
        #expect(playback.pauses == 0)
        #expect(playback.state == .playing)
    }

    @Test("opening the episode that is already loaded attaches: no request, no reload, no restart")
    func attachesToTheLoadedItem() async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        let playback = RecordingPlayback()
        // the first rise loads and plays
        let first = model(.success(episode), playback: playback)
        await first.load()
        first.collapse()
        #expect(playback.plays == 1)
        playback.position = 30

        let podcasts = ScriptedPodcasts(.success(episode))
        let again = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: podcasts, playback: playback, onCollapse: {})
        #expect(again.alreadyLoaded)
        await again.load()
        #expect(podcasts.asked.isEmpty)
        #expect(playback.plays == 1)
        #expect(playback.position == 30)
        #expect(playback.state == .playing)
        // the words come back with the sheet
        #expect(try #require(again.sheet).transcript.lines.count == max(episode.lines.count, 1))
    }

    @Test("the live episode with empty chapters reopens without a request, reload or restart, online or offline", arguments: [false, true])
    func attachesWithoutChapters(offline: Bool) async throws {
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "episode.v2")) as? [String: Any])
        let data = try #require(envelope["data"] as? [String: Any])
        var raw = try #require(data["episode"] as? [String: Any])
        raw["chapters"] = []
        let payload = try JSONSerialization.data(withJSONObject: raw)
        let episode = try Backend.Coding.decoder.decode(Backend.Podcasts.Episode.self, from: payload)
        #expect(episode.playbackItem.parts.isEmpty)

        let playback = RecordingPlayback()
        let first = EpisodeSheetModel(
            episodeID: episode.id, title: nil, podcasts: ScriptedPodcasts(.success(episode)), playback: playback, onCollapse: {}
        )
        await first.load()
        first.collapse()
        playback.position = 30

        // Offline, resolving the expired audio link again would stop the current audio.
        playback.failLoadWithoutParts = offline
        let answer: Result<Podcasts.Episode, Flows.Failure> = offline ? .failure(Flows.Failure(.network)) : .success(episode)
        let podcasts = ScriptedPodcasts(answer)
        let again = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: podcasts, playback: playback, onCollapse: {})
        #expect(again.alreadyLoaded)
        await again.load()
        #expect(podcasts.asked.isEmpty)
        #expect(playback.loads == 1)
        #expect(playback.plays == 1)
        #expect(playback.pauses == 0)
        #expect(playback.position == 30)
        #expect(playback.state == .playing)
        #expect(playback.item?.id == episode.id)
        #expect(try #require(again.sheet).transcript == episode.transcript)
    }

    @Test("reopening a failed open requests the episode again and plays it", arguments: [Flows.PlaybackState.offline, .failed(Flows.Failure(.network))])
    func retriesFailedOpen(failureState: Flows.PlaybackState) async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        let playback = RecordingPlayback()
        playback.failLoadWithoutParts = true
        playback.loadFailureState = failureState
        let refused = ScriptedPodcasts(.failure(Flows.Failure(.network)))
        let first = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: refused, playback: playback, onCollapse: {})
        await first.load()
        first.collapse()
        #expect(refused.asked == [episode.id])
        #expect(playback.item?.id == episode.id)
        #expect(playback.state == failureState)
        #expect(playback.plays == 0)

        let recovered = ScriptedPodcasts(.success(episode))
        let again = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: recovered, playback: playback, onCollapse: {})
        #expect(!again.alreadyLoaded)
        await again.load()
        #expect(recovered.asked == [episode.id])
        #expect(playback.loads == 2)
        #expect(playback.plays == 1)
        #expect(playback.state == .playing)
        #expect(try #require(again.sheet).transcript == episode.transcript)
    }

    @Test("a dismissed or cancelled request never replaces the episode already playing", arguments: [false, true])
    func lateOpenCannotReplacePlayback(cancelled: Bool) async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        let playback = RecordingPlayback()
        await playback.load(Flows.PlaybackItem(id: "current", kind: .episode, title: "current", parts: [], durationSeconds: 90))
        playback.play()
        playback.position = 30
        let podcasts = ScriptedPodcasts(.success(episode))
        var resume: CheckedContinuation<Void, Never>?
        podcasts.waitForAnswer = { await withCheckedContinuation { resume = $0 } }
        let model = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: podcasts, playback: playback, onCollapse: {})
        let task = Task { await model.load() }
        while resume == nil {
            await Task.yield()
        }
        if cancelled {
            task.cancel()
        } else {
            model.collapse()
        }
        resume?.resume()
        await task.value
        #expect(playback.item?.id == "current")
        #expect(playback.position == 30)
        #expect(playback.loads == 1)
        #expect(playback.plays == 1)
        #expect(model.sheet == nil)
    }

    @Test("closing or cancelling during audio resolution does not start playback", arguments: [false, true])
    func lateResolutionCannotPlay(cancelled: Bool) async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        let playback = RecordingPlayback()
        var resume: CheckedContinuation<Void, Never>?
        playback.waitForLoad = { await withCheckedContinuation { resume = $0 } }
        let sheet = model(.success(episode), playback: playback)
        let task = Task { await sheet.load() }
        while resume == nil {
            await Task.yield()
        }
        if cancelled {
            task.cancel()
        } else {
            sheet.collapse()
        }
        resume?.resume()
        await task.value
        #expect(playback.plays == 0)
    }

    @Test("retry restores the open sheet's words without reloading or restarting playback")
    func retryRestoresWords() async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        let playback = RecordingPlayback()
        playback.failLoadWithoutParts = true
        let podcasts = ScriptedPodcasts(.failure(Flows.Failure(.network)))
        let model = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: podcasts, playback: playback, onCollapse: {})
        await model.load()
        let sheet = try #require(model.sheet)
        #expect(sheet.transcript.lines.isEmpty)
        podcasts.answer = .success(episode)
        playback.play()
        playback.position = 30
        for _ in 0 ..< 200 where sheet.transcript.lines.isEmpty {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(sheet.transcript == episode.transcript)
        #expect(playback.loads == 1)
        #expect(playback.plays == 1)
        #expect(playback.position == 30)
    }

    @Test("another episode still asks and loads")
    func otherEpisodeLoads() async throws {
        let episode = try EpisodePlayableTests.episode("episode.v2")
        let playback = RecordingPlayback()
        await playback.load(Flows.PlaybackItem(
            id: "other",
            kind: .episode,
            title: "x",
            parts: [.init(id: 0, title: nil, text: "", startSeconds: 0)],
            durationSeconds: 60
        ))
        let podcasts = ScriptedPodcasts(.success(episode))
        let sheet = EpisodeSheetModel(episodeID: episode.id, title: nil, podcasts: podcasts, playback: playback, onCollapse: {})
        #expect(!sheet.alreadyLoaded)
        await sheet.load()
        #expect(podcasts.asked == [episode.id])
        #expect(playback.item?.id == episode.id)
    }
}
