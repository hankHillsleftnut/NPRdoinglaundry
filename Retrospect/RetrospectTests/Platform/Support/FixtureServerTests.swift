import Foundation
import GRDB
@testable import Retrospect
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FixtureServerTests {
    @Test("a fixture answers once, is recorded, and an exhausted script fails")
    func fixtureAndExhaustion() async throws {
        let server = FixtureServer()
        server.script(.get, .meta, [.fixture("00/meta")])
        let client = server.client()
        _ = try await client.send(Backend.Endpoints.Meta())
        #expect(server.requests(for: .get, .meta).count == 1)
        #expect(server.requests.first?.path == "/v2/meta")
        await expectMissing(client)
    }

    @Test("a retry consumes the next step on the same route")
    func retry() async throws {
        let server = FixtureServer()
        server.script(.get, .meta, [.status(503), .fixture("00/meta")])
        _ = try await server.client().send(Backend.Endpoints.Meta())
        #expect(server.requests(for: .get, .meta).count == 2)
    }

    @Test("an unscripted route fails instead of answering 200")
    func unscripted() async {
        let server = FixtureServer()
        await expectMissing(server.client())
        #expect(!server.requests.isEmpty)
    }

    @Test("templates match whole segments and record the parameter separately")
    func parameters() async throws {
        let server = FixtureServer()
        server.script(.get, .episodeByID, [.fixture("03/episode.v2")])
        _ = try await server.client().send(Backend.Endpoints.EpisodeByID(id: "ep_1"))
        let request = try #require(server.requests.first)
        #expect(request.template == .episodeByID)
        #expect(request.path == "/v2/episodes/ep_1")
        #expect(request.parameters == ["id": "ep_1"])
    }

    @Test("status steps carry their fixture and Retry-After header; bytes and transport errors stay distinct")
    func responseSteps() async throws {
        let server = FixtureServer()
        server.script(.get, .meta, [.status(429, fixture: "00/error.rate_limited", retryAfter: 2), .bytes(Data("{not json".utf8))])
        let request = try await server.client().request(for: Backend.Endpoints.Meta(), token: nil)
        let (data, response) = try await server.session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 429)
        #expect(http.value(forHTTPHeaderField: "Retry-After") == "2")
        #expect(try data == Fixtures.data("00", "error.rate_limited"))
        await #expect(throws: Backend.Failure(.decoding)) { _ = try await server.client().send(Backend.Endpoints.Meta()) }
        server.script(.get, .meta, Array(repeating: .urlError(.timedOut), count: 3))
        await #expect(throws: Backend.Failure(.timedOut)) { _ = try await server.client().send(Backend.Endpoints.Meta()) }
    }

    @Test("sessions isolate scripts and logs; query names survive recording")
    func isolationAndQuery() async throws {
        let first = FixtureServer()
        let second = FixtureServer()
        first.script(.get, .podcasts, [.fixture("03/podcasts.library.page2")])
        second.script(.get, .meta, [.fixture("00/meta", status: 201)])
        _ = try await first.client().send(Backend.Endpoints.PodcastLibrary(cursor: "next", limit: 20))
        _ = try await second.client().send(Backend.Endpoints.Meta())
        #expect(first.requests.count == 1 && second.requests.count == 1)
        #expect(first.requests.first?.query == [URLQueryItem(name: "cursor", value: "next"), URLQueryItem(name: "limit", value: "20")])
        #expect(second.requests.first?.template == .meta)
    }

    @Test("a template does not match an extra path segment, and missing scripts preserve noStub")
    func segmentMismatch() async throws {
        let server = FixtureServer()
        server.script(.get, .episodeByID, [.fixture("03/episode.v2")])
        let url = Backend.Configuration.resolve(.local, info: [:]).baseURL.appendingPathComponent("v2/episodes/ep_1/extra")
        do {
            _ = try await server.session.data(for: URLRequest(url: url))
            Issue.record("an extra segment matched :id")
        } catch {
            #expect((error as NSError).domain == StubProtocol.Failure.errorDomain)
        }
        #expect(server.requests.first?.template == nil)
        _ = try await server.client().send(Backend.Endpoints.EpisodeByID(id: "ep_1"))
        #expect(server.requests(for: .get, .episodeByID).count == 1, "the unmatched request consumed no step")
    }

    @MainActor
    @Test("the environment's own client retries an answer, loads today, and refuses a missing brief once")
    func environmentJourney() async throws {
        let server = FixtureServer()
        server.script(.post, .onboardingAnswers, [.status(503), .fixture("01/answer.create.response")])
        server.script(.get, .entriesToday, [.fixture("02/entries.today")])
        server.script(.get, .briefsLatest, [.status(404)])
        server.script(.get, .guesses, [.fixture("02/guesses.silent")])
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(makeClient: { cfg, tokens, reach, log, diag, update in
            Backend.Client(
                configuration: cfg, session: server.session, tokens: tokens, reachability: reach,
                jitter: { _ in .zero }, log: log, diagnostics: diag, onUpdateRequired: update
            )
        }, openDatabase: { _ in database })
        try await environment.session.install(Session.Credentials(
            accessToken: "journey-access", accessTokenExpiresAt: .distantFuture, refreshToken: "journey-refresh",
            userID: "user-a", access: .approved
        ))
        await environment.sessionDidChange(to: "user-a").value
        let firstRun = try #require(environment.firstRun)
        await firstRun.open()
        #expect(await firstRun.answer(.namePlace, text: "fixture answer", given: .typed) == .saved)
        let outbox = try #require(environment.outbox)
        await outbox.drain(reason: .manual)
        // enqueue can start a drain itself; wait for that drain to finish too.
        for _ in 0 ..< 500 {
            let done = try await database.writer.read { try Store.OutboxRow.fetchAll($0).contains { $0.status == .done } }
            if done {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await database.writer.read { try Store.OutboxRow.fetchAll($0).map(\.status) } == [.done])
        let answers = server.requests(for: .post, .onboardingAnswers)
        #expect(answers.count == 2)
        let key = try #require(answers.first?.header("Idempotency-Key"))
        #expect(answers.allSatisfy { $0.header("Idempotency-Key") == key })
        #expect(answers.allSatisfy { $0.header("Authorization") == "Bearer journey-access" })
        #expect(answers.allSatisfy { $0.bodyKeys == ["questionKey", "text", "given", "clientEntryId", "createdAt"] })
        let journal = try #require(environment.journalData)
        await journal.load()
        guard case let .loaded(entries) = journal.today else {
            Issue.record("today did not load")
            await environment.closeStore(erasing: false)
            return
        }
        #expect(entries.count == 3)
        guard case .failed = journal.brief else {
            Issue.record("the missing brief did not fail")
            await environment.closeStore(erasing: false)
            return
        }
        #expect(server.requests(for: .get, .briefsLatest).count == 1)
        await environment.closeStore(erasing: false)
    }

    private func expectMissing(_ client: Backend.Client) async {
        do {
            _ = try await client.send(Backend.Endpoints.Meta())
            Issue.record("an absent script answered successfully")
        } catch let failure as Backend.Failure {
            #expect(failure.kind == .transport || failure.kind == .offline)
        } catch {
            Issue.record("unexpected failure type: \(type(of: error))")
        }
    }
}
