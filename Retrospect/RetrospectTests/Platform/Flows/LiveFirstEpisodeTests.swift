import Foundation
@testable import Retrospect
import Testing

/// FR.b4.ready: the first run's episode seam over the live podcast library. Fixtures 03 through the real
/// repository and client (stubbed network), as LivePodcastsDataTests does.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveFirstEpisodeTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    /// The hero in `podcasts.library`.
    private let heroID = "0b6f3a52-6c1e-4d0a-9b1e-2f7c0d4e9a01"
    private let session = URLSession.stubbed()
    private let network = ManualReachability()
    private let log = Platform.Log.Recorder()
    private let data: LivePodcastsData
    private let clock = WallClock()

    /// A hand-set wall clock.
    @MainActor
    private final class WallClock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    init() {
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: Tokens(), reachability: network, clock: TestClock(), log: log
        )
        data = LivePodcastsData(repository: Platform.Repositories.Podcasts(client: client))
    }

    private func seam() -> LiveFirstEpisode {
        let clock = clock
        return LiveFirstEpisode(podcasts: data, now: { clock.now })
    }

    /// A seam on its own library data (the stub answers whatever is registered at the time).
    private func freshSeam() -> LiveFirstEpisode {
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: Tokens(), reachability: network, clock: TestClock(), log: log
        )
        let clock = clock
        return LiveFirstEpisode(podcasts: LivePodcastsData(repository: Platform.Repositories.Podcasts(client: client)), now: { clock.now })
    }

    private func serve(_ fixture: String) {
        StubProtocol.register(on: session) { request in
            (HTTPURLResponse.stub(request), try Fixtures.data("03", fixture))
        }
    }

    /// `podcasts.library` with the hero's audio taken away.
    private func serveHeroWithoutAudio() throws {
        var envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "podcasts.library")) as? [String: Any])
        var payload = try #require(envelope["data"] as? [String: Any])
        var hero = try #require(payload["hero"] as? [String: Any])
        hero["hasAudio"] = false
        payload["hero"] = hero
        envelope["data"] = payload
        let body = try JSONSerialization.data(withJSONObject: envelope)
        StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
    }

    private var requestCount: Int {
        StubProtocol.requests(on: session).count
    }

    @Test("the first run's episode seam reads the library: making waits, quiet carries the server's line, a hero is ready")
    func readsTheLibrary() async throws {
        let start = clock.now

        serve("podcasts.library.making")
        let making = freshSeam()
        await making.refresh()
        #expect(making.state == .waiting(since: start))

        serve("podcasts.library.quiet")
        let quiet = freshSeam()
        await quiet.refresh()
        #expect(quiet.state == .quiet(line: "a quiet week. nothing new cleared the bar to be said."))

        serve("podcasts.library.empty")
        let empty = freshSeam()
        await empty.refresh()
        #expect(empty.state == .waiting(since: start))

        serve("podcasts.library")
        let ready = freshSeam()
        await ready.refresh()
        guard case let .ready(item, title, seconds) = ready.state else {
            Issue.record("the library's hero is ready, got \(ready.state)")
            return
        }
        #expect(item.id == heroID)
        #expect(item.kind == .episode)
        #expect(item.title == title)
        #expect(seconds != nil)

        try serveHeroWithoutAudio()
        let silent = freshSeam()
        await silent.refresh()
        guard case let .unavailable(silentTitle) = silent.state else {
            Issue.record("a hero without audio is unavailable, got \(silent.state)")
            return
        }
        #expect(!silentTitle.isEmpty)
    }

    @Test("a quiet week with no hero carries the server's line")
    func quietCarriesTheLine() throws {
        let line = "a quiet week. nothing new cleared the bar to be said."
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "podcasts.library.quiet")) as? [String: Any])
        let payload = try JSONSerialization.data(withJSONObject: #require(envelope["data"]))
        var library = try Backend.Coding.decoder.decode(Flows.Podcasts.Library.self, from: payload)
        guard case let .quietWeek(fixtureLine, _) = library.upcoming else {
            Issue.record("the quiet fixture is a quiet week")
            return
        }
        #expect(fixtureLine == line)
        let since = clock.now
        // the fixture's hero is gone: nothing made, the week was quiet
        library = Flows.Podcasts.Library(hero: nil, upcoming: library.upcoming, items: [], nextCursor: nil)
        #expect(LiveFirstEpisode.state(for: .content(library), since: since) == .quiet(line: line))
        // offline keeps what was shown
        #expect(LiveFirstEpisode.state(for: .offline(library), since: since) == .quiet(line: line))
    }

    @Test("a brief leading the library never makes the first episode ready: it keys off the hero only (Founder, 5 Nov)")
    func briefLeadIsNotTheFirstEpisode() throws {
        let brief = Backend.Podcasts.BriefSummary(id: "b", date: "2026-10-20", title: "t", durationSeconds: 248, hasAudio: true)
        let since = clock.now
        // a brief alone: no hero, so the seam still waits and `upcoming` still speaks first
        let alone = Flows.Podcasts.Library(hero: nil, lead: .brief(brief), upcoming: .making(readyAt: nil), items: [], nextCursor: nil)
        #expect(LiveFirstEpisode.state(for: .content(alone), since: since) == .waiting(since: since))
        let none = Flows.Podcasts.Library(hero: nil, lead: .brief(brief), upcoming: .nothing, items: [], nextCursor: nil)
        #expect(LiveFirstEpisode.state(for: .content(none), since: since) == .waiting(since: since))
        // the fixture's library has a brief lead and a hero with audio: the hero is the first episode
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "podcasts.library")) as? [String: Any])
        let fixture = try Backend.Coding.decoder.decode(Flows.Podcasts.Library.self, from: JSONSerialization.data(withJSONObject: #require(envelope["data"])))
        guard case .brief = fixture.lead, case .ready = LiveFirstEpisode.state(for: .content(fixture), since: since) else {
            Issue.record("the fixture leads with a brief and its hero is ready")
            return
        }
    }

    @Test("offline keeps waiting, never unavailable")
    func offlineWaits() async {
        let start = clock.now
        network.set(online: false)
        StubProtocol.register(on: session) { _ in throw URLError(.notConnectedToInternet) }
        let seam = seam()
        await seam.refresh()
        #expect(seam.state == .waiting(since: start))
        for shown in [Flows.Podcasts.LibraryState.loading, .offline(nil), .failed(.unknown)] {
            #expect(LiveFirstEpisode.state(for: shown, since: start) == .waiting(since: start))
        }
    }

    @Test("since is the first look's time and does not move on later refreshes")
    func sinceDoesNotMove() async {
        serve("podcasts.library.making")
        let seam = seam()
        let first = clock.now.addingTimeInterval(30)
        clock.now = first
        await seam.refresh()
        #expect(seam.state == .waiting(since: first))
        clock.now = first.addingTimeInterval(600)
        await seam.refresh()
        #expect(seam.state == .waiting(since: first))
    }

    @Test("the wait starts when getting ready opens, not when the stack was built, and the first look does not reset it")
    func waitStartsWhenGettingReadyOpens() async {
        serve("podcasts.library.making")
        let seam = seam()
        let built = clock.now
        #expect(seam.state == .waiting(since: built))
        // twenty minutes of questions and privacy go by
        let opened = built.addingTimeInterval(20 * 60)
        clock.now = opened
        seam.beginWaiting()
        #expect(seam.state == .waiting(since: opened), "the first frame draws from the moment getting ready opened")
        clock.now = opened.addingTimeInterval(5)
        await seam.refresh()
        #expect(seam.state == .waiting(since: opened), "the first look keeps that time, so the line does not jump back")
        // asking again changes nothing
        clock.now = opened.addingTimeInterval(60)
        seam.beginWaiting()
        #expect(seam.state == .waiting(since: opened))
    }

    @Test("after stop() a refresh makes no request and the state is frozen")
    func stopFreezes() async {
        serve("podcasts.library")
        let seam = seam()
        seam.stop()
        let before = requestCount
        let frozen = seam.state
        await seam.refresh()
        #expect(requestCount == before)
        #expect(seam.state == frozen)
    }

    @Test("no title or line reaches the log, and the state never prints one")
    func nothingLogged() async {
        serve("podcasts.library")
        let seam = seam()
        await seam.refresh()
        #expect(ContentCheck.values(in: log.events).isEmpty)
        #expect("\(seam.state)" == "ready")
        #expect("\(Flows.FirstEpisodeState.quiet(line: "private words"))" == "quiet")
    }
}
