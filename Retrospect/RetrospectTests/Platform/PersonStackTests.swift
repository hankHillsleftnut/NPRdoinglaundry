import Foundation
import GRDB
@testable import Retrospect
import Testing

/// Podcasts data that cannot give an episode (no connection, or a saved answer whose signed link ran out).
@MainActor @Observable
private final class NoEpisodes: Flows.PodcastsData {
    var state: Flows.Podcasts.LibraryState = .loading
    func library() async -> Flows.Podcasts.LibraryState { state }
    func refresh() async {}
    func episode(id _: String) async -> Result<Flows.Podcasts.Episode, Flows.Failure> { .failure(Flows.Failure(.network)) }
}

/// ATT.3: everything built per signed-in person lives in one `PersonStack`, opened on their store and closed in
/// today's teardown order. `AppEnvironment` only holds the stack and forwards to it.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PersonStackTests {
    @Test func sourcesBelongToTheConnectGroupAndStopWithThePerson() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)
        #expect(stack.sources === stack.group(Platform.PersonStack.Connect.self).sources)
        let otherDatabase = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let (other, _) = Self.open(on: otherDatabase, userID: "user-b")
        #expect(stack.sources !== other.sources)
        await stack.close()
        await stack.sources.refresh()
        await stack.sources.connect("google_calendar")
        #expect(stack.sources.sources.isEmpty && other.sources.sources.isEmpty)
        await other.close()
    }

    @Test func paywallBelongsToThePurchasesGroupAndSellsNothingWithoutAStore() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)
        #expect(stack.paywall === stack.group(Platform.PersonStack.Purchases.self).paywall)
        // tests and previews have no store: no plans load, so no paywall can be drawn and nothing is sold
        #expect(await stack.paywall.offer() == .failure(Flows.Failure(.notFound)))
        #expect(await stack.paywall.manageSubscriptions() == false)
        await stack.close()
    }

    @Test func goalsGroupOpensAndClosesWithThePerson() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)
        #expect(stack.goalsData === stack.group(Platform.PersonStack.Goals.self).data)
        #expect(stack.goalsData.state == .loading)
        await stack.close()
        await stack.goalsData.load()
        await stack.goalsData.refresh()
        #expect(stack.goalsData.state == .loading)
    }

    /// A sender that keeps a send open until the test releases it, and does not give up when its task is cancelled:
    /// the drain stays in flight, so `outbox.stop()` has to wait for it the way it waits for a slow server.
    private final class HeldSender: Store.OutboxSending, @unchecked Sendable {
        private let lock = NSLock()
        private var released = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        var held: Int {
            lock.withLock { waiters.count }
        }

        func release() {
            let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
                released = true
                defer { waiters = [] }
                return waiters
            }
            resumed.forEach { $0.resume() }
        }

        func send(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let open: Bool = lock.withLock {
                    if released {
                        return true
                    }
                    waiters.append(continuation)
                    return false
                }
                if open {
                    continuation.resume()
                }
            }
            return Store.OutboxSendResult(serverID: "server-\(item.id)", reading: .waiting)
        }
    }

    private static func open(
        on database: Store.LocalDatabase, userID: String = "user-a", sender: (any Store.OutboxSending)? = nil,
        nowPlaying: (any Platform.Media.NowPlayingSink)? = nil
    ) -> (Platform.PersonStack, Platform.AppEnvironment) {
        let environment = Platform.AppEnvironment.preview()
        let stack = Platform.PersonStack.open(
            database: database, userID: userID,
            using: .init(client: environment.client, session: environment.session, reachability: environment.reachability, log: environment.log),
            sender: sender, nowPlaying: nowPlaying
        )
        return (stack, environment)
    }

    private static func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "did not settle")
    }

    @Test("(a) open builds all eight per-person objects on the person's store, opens the first run and starts the outbox")
    func openBuildsTheStack() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)

        #expect(await stack.outbox.database === database)
        #expect(stack.journalData.repository === stack.repository, "the journal's data reads the stack's own repository")
        #expect(stack.firstRun.questions.isEmpty == false)
        #expect(stack.playback.item == nil && stack.playback.state == .idle)
        #expect(await stack.personFlags.youreInSeen() == false, "the flags read the person's store")
        try await Self.settle { stack.firstRun.isLoaded }
        #expect(await stack.outbox.started, "the outbox is started, so what was left unsent goes out")
        await stack.close()
    }

    @Test("(PC.nowplaying) the stack's player tells the system what plays, and close clears it")
    func playerTellsTheLockScreen() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let sink = FakeNowPlaying()
        let (stack, _) = Self.open(on: database, nowPlaying: sink)
        await stack.playback.load(Flows.PlaybackItem(id: "b1", kind: .brief, title: "today's brief", parts: [], durationSeconds: 60))
        try await Self.settle { stack.playback.state != .buffering }
        await stack.close()
        let last = try #require(sink.updates.last, "close wrote to the system")
        #expect(last == nil, "and what it wrote was the clearing")
    }

    @Test("(b) close stops the flags, the first run and the journal before the outbox, waits for the outbox's send in flight, and only then unloads the player")
    func closeStopsInOrderAndWaitsForTheOutbox() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let sender = HeldSender()
        let (stack, _) = Self.open(on: database, sender: sender)
        try await Self.settle { stack.firstRun.isLoaded }
        await stack.playback.load(Flows.PlaybackItem(id: "b1", kind: .brief, title: "today's brief", parts: [], durationSeconds: 60))
        #expect(stack.playback.item?.id == "b1")
        #expect(await stack.firstRun.answer(.namePlace, text: "sam, in london.", given: .typed) == .saved)
        try await stack.outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "private words", createdAt: Date())))
        try await Self.settle { sender.held > 0 } // the outbox is sending; the server has not answered

        let closed = Platform.Box(false)
        let closing = Task { @MainActor in
            await stack.close()
            closed.value = true
        }
        for _ in 0 ..< 500 where await !stack.outbox.stopped {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await stack.outbox.stopped, "close reached the outbox")
        try await Task.sleep(for: .milliseconds(50))

        #expect(closed.value == false, "close waits for the send in flight")
        #expect(await stack.personFlags.youreInSeen() == nil, "the flags closed before the outbox")
        await stack.briefShapes.note(.look, briefID: "late")
        #expect(await stack.briefShapes.record(for: "late") == nil, "the shapes closed before the outbox")
        #expect(try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM brief_shapes") } == 0)
        #expect(await stack.firstRun.answer(.careMost, text: "my sister.", given: .typed) == .failedKept(.signedOut), "the first run stopped before the outbox")
        #expect(stack.journalData.stopped, "the journal's data stopped before the outbox")
        #expect(await stack.repository.closed, "the repository closed before the outbox")
        #expect(stack.playback.item?.id == "b1", "the player is unloaded only after the outbox has stopped")
        #expect(await stack.mediaSource.erased == false, "the media source is erased only after the outbox has stopped")

        sender.release()
        await closing.value

        #expect(closed.value)
        #expect(stack.playback.item == nil && stack.playback.state == .idle, "the player is unloaded, not just dropped")
        #expect(await stack.mediaSource.erased, "the media source is erased last: nothing is stored after it")
        #expect(await stack.outbox.stopped)
    }

    @Test("(c) after close, a late journal load or first-run answer lands nothing in the store")
    func lateWritesLandNothing() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)
        try await Self.settle { stack.firstRun.isLoaded }

        await stack.close()
        await stack.journalData.load()
        await stack.journalData.refresh()
        let answer = await stack.firstRun.answer(.namePlace, text: "sam, in london.", given: .typed)
        await stack.firstRun.finishQuestions()

        #expect(answer == .failedKept(.signedOut))
        #expect(stack.firstRun.completeQueued == false)
        if case .loading = stack.journalData.today {} else {
            Issue.record("a load after close fetched something: \(stack.journalData.today)")
        }
        #expect(try await database.writer.read { try Store.CachedDocument.fetchCount($0) } == 0, "nothing cached after close")
        #expect(try await database.writer.read { try Store.FirstRunAnswerRow.fetchCount($0) } == 0, "no answer kept after close")
        #expect(try await database.writer.read { try Store.OutboxRow.fetchCount($0) } == 0, "nothing queued after close")
    }

    @Test("close drops later brief shape notes")
    func closesBriefShapes() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)
        await stack.briefShapes.note(.look, briefID: "a")
        #expect(await stack.briefShapes.record(for: "a")?.looks == 1)

        await stack.close()
        await stack.briefShapes.note(.look, briefID: "b")

        #expect(await stack.briefShapes.record(for: "a") == nil)
        #expect(try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM brief_shapes") } == 1)
    }

    /// An environment whose person's outbox sends through `sender`, with their store open and one entry held in
    /// flight: the stack's close has to wait for it, so the test can look at the environment meanwhile.
    private static func openWithHeldSend(
        _ sender: HeldSender
    ) async throws -> (Platform.AppEnvironment, Platform.PersonStack) {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database }, outboxSender: sender)
        #expect(environment.person == nil)
        await environment.sessionDidChange(to: "user-a").value
        let person = try #require(environment.person)
        try await person.outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "private words", createdAt: Date())))
        try await Self.settle { sender.held > 0 } // the outbox is sending; the server has not answered
        return (environment, person)
    }

    @Test("(d) the environment forwards the person's objects while signed in and drops them the moment the session ends, before the stack's close has finished")
    func environmentDropsThePersonBeforeTheCloseFinishes() async throws {
        let sender = HeldSender()
        let (environment, person) = try await Self.openWithHeldSend(sender)
        #expect(environment.outbox === person.outbox)
        #expect(environment.journalData === person.journalData)
        #expect(environment.mediaSource === person.mediaSource)
        #expect(environment.playback === person.playback)
        #expect(environment.personFlags === person.personFlags)
        #expect(environment.firstRun === person.firstRun)

        let closed = Platform.Box(false)
        let closing = environment.sessionWillChange()
        let watching = Task { @MainActor in
            await closing.value
            closed.value = true
        }
        try await Self.settle { environment.person == nil }

        #expect(closed.value == false, "the close still waits for the send in flight")
        #expect(sender.held > 0, "the send in flight is still held")
        #expect(environment.outbox == nil, "nothing of the last person is reachable while their stack closes")
        #expect(environment.journalData == nil)
        #expect(environment.mediaSource == nil)
        #expect(environment.playback == nil)
        #expect(environment.personFlags == nil)
        #expect(environment.firstRun == nil)

        sender.release()
        await watching.value

        #expect(closed.value)
        #expect(environment.person == nil)
        #expect(await person.outbox.stopped, "the close finished once the send was answered")
    }

    @Test("(e) the player is unloaded before the person is dropped: nothing of theirs sounds while the close waits for the outbox")
    func playerIsSilencedBeforeTheDrop() async throws {
        let sender = HeldSender()
        let (environment, person) = try await Self.openWithHeldSend(sender)
        await person.playback.load(Flows.PlaybackItem(id: "b1", kind: .brief, title: "today's brief", parts: [], durationSeconds: 60))
        #expect(person.playback.item?.id == "b1")

        let closed = Platform.Box(false)
        let closing = environment.sessionWillChange()
        let watching = Task { @MainActor in
            await closing.value
            closed.value = true
        }
        try await Self.settle { environment.person == nil }

        #expect(closed.value == false, "the close still waits for the send in flight")
        #expect(
            person.playback.item == nil && person.playback.state == .idle,
            "the player is unloaded before the drop, not after the outbox: the mini players can't reach it to pause it"
        )

        sender.release()
        await watching.value
        #expect(closed.value)
    }

    // MARK: Episodes (FR.b5.tease)

    private struct EpisodeTokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private final class Downloads: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var urls: [URL] = []

        func add(_ url: URL) {
            lock.withLock { urls.append(url) }
        }
    }

    @Test("(g) an episode item resolves through the person's podcasts data to its signed link, keeps the file under the episode id, and a second load asks for nothing")
    func anEpisodeResolvesThroughPodcastsData() async throws {
        let session = URLSession.stubbed()
        let body = try Fixtures.data("03", "episode.v2")
        StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: EpisodeTokens(), reachability: ManualReachability(), clock: TestClock(), log: Platform.Log.Recorder()
        )
        let podcasts = LivePodcastsData(repository: Platform.Repositories.Podcasts(client: client), now: { Date(timeIntervalSince1970: 1_792_569_604) })
        let downloads = Downloads()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tease-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = Platform.Media.Source(
            directory: directory, now: { Date(timeIntervalSince1970: 1_792_569_604) }, isOnline: { true },
            download: { url in
                downloads.add(url)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try Data("audio".utf8).write(to: file)
                return file
            },
            refetch: { nil }
        )
        let repository = try Platform.Repositories.Journal(database: Store.LocalDatabase.inMemory(ownerUserID: "user-a"), client: client)
        let id = "0b6f3a52-6c1e-4d0a-9b1e-2f7c0d4e9a01"
        let item = Flows.PlaybackItem(id: id, kind: .episode, title: "x", parts: [], durationSeconds: 612.4)

        let file = try await Platform.PersonStack.audioFile(for: item, rate: 1, repository: repository, source: source, podcasts: podcasts)
        #expect(file.lastPathComponent == "\(id).mp3")
        #expect(StubProtocol.requests(on: session).filter { $0.url?.path == "/v2/episodes/\(id)" }.count == 1)
        #expect(downloads.urls.count == 1)

        // the second load asks the data again for the link (the kept file is the one played) and downloads nothing
        let again = try await Platform.PersonStack.audioFile(for: item, rate: 1, repository: repository, source: source, podcasts: podcasts)
        #expect(again == file)
        #expect(downloads.urls.count == 1)

        // after the person is gone nothing is fetched or kept
        await podcasts.stop()
        let requests = StubProtocol.requests(on: session).count
        await #expect(throws: CancellationError.self) {
            try await Platform.PersonStack.audioFile(for: item, rate: 1, repository: repository, source: source, podcasts: podcasts)
        }
        #expect(StubProtocol.requests(on: session).count == requests)
        #expect(downloads.urls.count == 1)
    }

    @Test("(i) a downloaded episode plays when its signed link can't be had; an episode not on the phone still says offline")
    func aDownloadedEpisodePlaysOffline() async throws {
        let session = URLSession.stubbed()
        let body = try Fixtures.data("03", "episode.v2")
        StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: EpisodeTokens(), reachability: ManualReachability(), clock: TestClock(), log: Platform.Log.Recorder()
        )
        let at = Date(timeIntervalSince1970: 1_792_569_604)
        let podcasts = LivePodcastsData(repository: Platform.Repositories.Podcasts(client: client), now: { at })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tease-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = Platform.Media.Source(
            directory: directory, now: { at }, isOnline: { true },
            download: { _ in
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try Data("audio".utf8).write(to: file)
                return file
            },
            refetch: { nil }
        )
        let repository = try Platform.Repositories.Journal(database: Store.LocalDatabase.inMemory(ownerUserID: "user-a"), client: client)
        let id = "0b6f3a52-6c1e-4d0a-9b1e-2f7c0d4e9a01"
        let item = Flows.PlaybackItem(id: id, kind: .episode, title: "x", parts: [], durationSeconds: 612.4)
        let file = try await Platform.PersonStack.audioFile(for: item, rate: 1, repository: repository, source: source, podcasts: podcasts)

        let none = NoEpisodes()
        let again = try await Platform.PersonStack.audioFile(for: item, rate: 1, repository: repository, source: source, podcasts: none)
        #expect(again == file)

        let other = Flows.PlaybackItem(id: "e-other", kind: .episode, title: "x", parts: [], durationSeconds: 60)
        await #expect(throws: Platform.Media.Source.Failure.offline) {
            try await Platform.PersonStack.audioFile(for: other, rate: 1, repository: repository, source: source, podcasts: none)
        }
    }

    @Test("(h) after close an episode load never reaches a file, and nothing is fetched or kept")
    func afterCloseAnEpisodeDoesNotLoad() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let (stack, _) = Self.open(on: database)
        await stack.close()
        await stack.playback.load(Flows.PlaybackItem(id: "e1", kind: .episode, title: "x", parts: [], durationSeconds: 60))
        // a signed-out resolve ends quietly (a CancellationError, as the player expects), so the load never reaches a file
        try await Task.sleep(for: .milliseconds(200))
        switch stack.playback.state {
        case .paused, .playing, .ended: Issue.record("an episode must not load after close, got \(stack.playback.state)")
        default: break
        }
    }
}
