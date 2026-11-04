import Foundation
import GRDB
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AppEnvironmentTests {
    @Test("the preview environment builds without network, disk or Keychain, logging to memory")
    func thePreviewEnvironmentLogsToMemory() throws {
        let environment = Platform.AppEnvironment.preview()

        let recorder = try #require(environment.log as? Platform.Log.Recorder)
        #expect(recorder.events.isEmpty)
        #expect(environment.updateRequired == false)
    }

    @Test("the live environment logs to the system log")
    func theLiveEnvironmentLogsToTheSystemLog() {
        let environment = Platform.AppEnvironment.live(launch: .standard, reachability: Backend.PathReachability(monitor: nil))

        #expect(environment.log is Platform.Log.SystemSink)
        #expect(environment.updateRequired == false)
    }

    @Test("live() uses the production configuration")
    func liveUsesTheProductionConfiguration() {
        let configuration = Platform.AppEnvironment.live(launch: .standard, reachability: Backend.PathReachability(monitor: nil)).configuration

        #expect(configuration.environment == .production)
        #expect(configuration.baseURL.absoluteString == "https://retrospect-api.onrender.com")
    }

    @Test("live(launch:) follows the launch's environment and keeps its options")
    func liveFollowsTheLaunchsEnvironment() {
        let launch = Platform.LaunchOptions.parse(["app", "-Environment", "local", "-Data", "sample", "-State", "offline"])

        let environment = Platform.AppEnvironment.live(launch: launch, log: Platform.Log.Recorder(), reachability: Backend.PathReachability(monitor: nil))

        #expect(environment.configuration.environment == .local)
        #expect(environment.launch == launch)
    }

    @Test("ignored launch options are logged by flag")
    func ignoredLaunchOptionsAreLoggedByFlag() {
        let recorder = Platform.Log.Recorder()

        _ = Platform.AppEnvironment.live(
            launch: .parse(["app", "-Data", "nonsense", "-Account", "month"]),
            log: recorder,
            reachability: Backend.PathReachability(monitor: nil)
        )

        #expect(recorder.events == [.launchOptionIgnored(.unknownValue(.data)), .launchOptionIgnored(.accountNeedsStaging)])
    }

    @Test("the scene going active and to the background lands as foreground and background events")
    func scenePhasesLandAsEvents() async throws {
        let environment = Platform.AppEnvironment.preview()
        let database = try Store.LocalDatabase.inMemory()
        await environment.diagnostics.attach(database)

        environment.scenePhaseChanged(to: .active)
        environment.scenePhaseChanged(to: .inactive)
        await environment.scenePhaseChanged(to: .background)?.value

        // Read without Recorder.rows first: rows itself flushes, which would
        // hide a missing background flush.
        let persisted = try await database.writer.read { try Store.DiagnosticRow.inRing(.events).fetchAll($0).map(\.payload) }
        #expect(try persisted == [
            Platform.Diagnostics.Recorder.encode(.event(.appForeground)),
            Platform.Diagnostics.Recorder.encode(.event(.appBackground)),
        ])
        let events = try await environment.diagnostics.rows(in: .events).map(\.payload)
        #expect(try events == [
            Platform.Diagnostics.Recorder.encode(.event(.appForeground)),
            Platform.Diagnostics.Recorder.encode(.event(.appBackground)),
        ], "in the order the scene changed")
    }

    @Test("going to the background keeps the app awake until the flush has landed, and ends the task exactly once")
    func backgroundFlushRunsUnderABackgroundTask() async throws {
        let tasks = BackgroundTaskSpy()
        let environment = Platform.AppEnvironment.preview(backgroundTasks: tasks.tasks)
        let database = try Store.LocalDatabase.inMemory()
        await environment.diagnostics.attach(database)

        environment.scenePhaseChanged(to: .background)
        #expect(tasks.begun == ["com.shauryanarang.Retrospect.diagnostics.flush"])
        #expect(tasks.ended == 0, "still awake while the flush runs")
        await environment.lifecycleSettled()

        #expect(tasks.ended == 1)
        #expect(try await environment.diagnostics.rows(in: .events).count == 1)
        tasks.expire()
        #expect(tasks.ended == 1, "expiring after the end doesn't end it twice")
    }

    @Test("a background task that expires before the flush ends is ended once by the expiration handler, then never again")
    func anExpiredBackgroundTaskEndsOnce() {
        let tasks = BackgroundTaskSpy()
        let environment = Platform.AppEnvironment.preview(backgroundTasks: tasks.tasks)

        environment.scenePhaseChanged(to: .background)
        tasks.expire()
        tasks.expire()

        #expect(tasks.ended == 1)
    }

    @Test("signing out unloads and drops the player, so nothing keeps playing for the next person")
    func signOutDropsThePlayer() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        await environment.sessionDidChange(to: "user-a").value
        let player = try #require(environment.playback)
        await player.load(Flows.PlaybackItem(id: "b1", kind: .brief, title: "today's brief", parts: [], durationSeconds: 60))
        #expect(player.item?.id == "b1", "the person's brief is the player's item (its fetch fails here; it stays the item)")

        await environment.sessionWillChange().value

        #expect(environment.playback == nil)
        #expect(player.item == nil && player.state == .idle, "the old person's audio is unloaded, not just dropped")
    }

    @Test("signing in builds the journal stack on that person's store; signing out stops it and erases it, and the next person starts empty")
    func theJournalStackFollowsTheSession() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        #expect(environment.journalData == nil)
        #expect(environment.outbox == nil)

        await environment.sessionDidChange(to: "user-a").value
        let outbox = try #require(environment.outbox)
        #expect(environment.journalData != nil)
        try await outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "private words", createdAt: Date())))
        #expect(try await database.writer.read { try Store.EntryRow.fetchCount($0) } == 1)

        await environment.sessionWillChange().value

        #expect(environment.journalData == nil)
        #expect(environment.outbox == nil)
        #expect(try await database.writer.read { try Store.EntryRow.fetchCount($0) } == 0, "the store is erased")
        #expect(try await database.writer.read { try Store.OutboxRow.fetchCount($0) } == 0)

        await environment.sessionDidChange(to: "user-b").value
        #expect(environment.journalData != nil)
        #expect(try await database.writer.read { try Store.EntryRow.fetchCount($0) } == 0, "the next person starts empty")
    }

    @Test("opening the authenticated store lands waiting diagnostics in that user's database")
    func openingTheStoreAttachesDiagnostics() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        environment.scenePhaseChanged(to: .active)

        await environment.sessionDidChange(to: "user-a").value
        await environment.scenePhaseChanged(to: .background)?.value

        let events = try await database.writer.read { try Store.DiagnosticRow.inRing(.events).fetchAll($0).map(\.payload) }
        #expect(try events == [
            Platform.Diagnostics.Recorder.encode(.event(.appForeground)),
            Platform.Diagnostics.Recorder.encode(.event(.appBackground)),
        ])
    }

    @Test("a session the server ended keeps the person's unsent words on the phone; the same person gets them back, another person's sign-in erases them first")
    func serverEndedKeepsRowsUntilAnotherPersonSignsIn() async throws {
        let a = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let b = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let environment = Platform.AppEnvironment.preview(openDatabase: { $0 == "user-a" ? a : b })
        await environment.sessionDidChange(to: "user-a").value
        let outbox = try #require(environment.outbox)
        try await outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "unsent words", createdAt: Date())))

        await environment.closeStore(erasing: false)
        #expect(environment.outbox == nil && environment.journalData == nil, "everything stopped")
        #expect(try await a.writer.read { try Store.EntryRow.fetchCount($0) } == 1, "the words are still on the phone")
        #expect(try await a.writer.read { try Store.OutboxRow.fetchCount($0) } == 1)

        await environment.sessionDidChange(to: "user-a").value
        #expect(try await a.writer.read { try Store.OutboxRow.fetchCount($0) } == 1, "the same person signs back in and still has them")
        await environment.closeStore(erasing: false)

        await environment.sessionDidChange(to: "user-b").value
        #expect(try await a.writer.read { try Store.EntryRow.fetchCount($0) } == 0, "a different person: the last person's rows are gone")
        #expect(try await a.writer.read { try Store.OutboxRow.fetchCount($0) } == 0)
        #expect(environment.outbox != nil)
    }

    @Test("sign-out without force is told, detaches and erases before the next user's store opens")
    func signingOutSeparatesUsers() async throws {
        let first = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let second = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let environment = Platform.AppEnvironment.preview(openDatabase: { $0 == "user-a" ? first : second })
        await environment.sessionDidChange(to: "user-a").value
        environment.scenePhaseChanged(to: .active)
        environment.scenePhaseChanged(to: .background)
        await environment.sessionWillChange().value
        await environment.diagnostics.record(.event(.screenShown(.signIn)))
        await environment.diagnostics.flush()
        #expect(try await first.writer.read { try Store.DiagnosticRow.inRing(.events).fetchCount($0) } == 0)

        await environment.sessionDidChange(to: "user-b").value

        let events = try await second.writer.read { try Store.DiagnosticRow.inRing(.events).fetchAll($0).map(\.payload) }
        #expect(try events == [Platform.Diagnostics.Recorder.encode(.event(.screenShown(.signIn)))])
        #expect(try await first.writer.read { try Store.DiagnosticRow.inRing(.events).fetchCount($0) } == 0)
    }

    @Test("a store open failure logs no content and leaves diagnostics detached")
    func aStoreOpenFailureLeavesDiagnosticsDetached() async throws {
        let log = Platform.Log.Recorder()
        let environment = Platform.AppEnvironment.preview(log: log, openDatabase: { _ in throw CocoaError(.fileReadNoSuchFile) })

        await environment.sessionDidChange(to: "user-a").value
        await environment.scenePhaseChanged(to: .background)?.value

        #expect(log.events == [.diagnosticsWriteFailed])
        #expect(try await environment.diagnostics.rows(in: .events).isEmpty)
    }

    @Test("live() joins the session and the client, sets the old app's bridges, and logs when staging resolves to this Mac")
    func liveJoinsTheSessionAndTheClient() async {
        let recorder = Platform.Log.Recorder()
        Platform.Bridges.refreshLegacy = nil
        Platform.Bridges.legacySignedOut = nil

        let environment = Platform.AppEnvironment.live(
            launch: .parse(["app", "-Environment", "staging"]), log: recorder, reachability: Backend.PathReachability(monitor: nil)
        )

        #expect(recorder.events == [.stagingResolvedToLocal])
        #expect(environment.configuration.environment == .local)
        #expect(Platform.Bridges.refreshLegacy != nil)
        #expect(Platform.Bridges.legacySignedOut != nil)
        // A signed-out session never reaches the server: no client is needed to say so.
        #expect(await environment.session.signOut(force: true) == .signedOut)
        Platform.Bridges.refreshLegacy = nil
        Platform.Bridges.legacySignedOut = nil
    }

    @Test("the preview session starts signed out, with no Keychain and no network")
    func thePreviewSessionStartsSignedOut() async {
        let environment = Platform.AppEnvironment.preview()

        #expect(await environment.session.state == .signedOut(hasSignedInBefore: false, reason: .none))
        await #expect(throws: Backend.Failure(.unauthenticated)) { _ = try await environment.session.accessToken() }
    }

    @Test("the preview environment points at local staging and reads no bundle")
    func thePreviewEnvironmentPointsAtLocalStaging() {
        let configuration = Platform.AppEnvironment.preview().configuration

        #expect(configuration.environment == .local)
        #expect(configuration.appVersion == "0 (0)")
    }

    @Test("each preview environment is its own, so tests never share state")
    func eachPreviewEnvironmentIsItsOwn() throws {
        let first = Platform.AppEnvironment.preview()
        let second = Platform.AppEnvironment.preview()
        first.log.record(.refreshed)
        first.floor.serverRequiresUpdate()

        let secondLog = try #require(second.log as? Platform.Log.Recorder)
        #expect(secondLog.events.isEmpty)
        #expect(second.updateRequired == false)
    }

    // MARK: Request rows (DG.4.live)

    // The first two tests prove the wiring (they fail without it). The last two are regression guards: a stubbed
    // client writes into the environment's recorder (the one the first two prove is the client's), not the
    // environment's own client, which no test can point at a stub without a session seam the new-backend guard forbids.

    @Test("live(): the client records into the environment's own recorder, the one sign-in attaches and sign-out detaches")
    func liveClientSharesTheEnvironmentsRecorder() {
        let environment = Platform.AppEnvironment.live(
            launch: .standard, log: Platform.Log.Recorder(), reachability: Backend.PathReachability(monitor: nil)
        )
        defer {
            Platform.Bridges.refreshLegacy = nil
            Platform.Bridges.legacySignedOut = nil
        }

        #expect(Self.recorder(of: environment.client) === environment.diagnostics, "one recorder for requests and everything else")
    }

    @Test("preview(): the client records into the environment's own recorder, so tests and previews see the release wiring")
    func previewClientSharesTheEnvironmentsRecorder() {
        let environment = Platform.AppEnvironment.preview()

        #expect(Self.recorder(of: environment.client) === environment.diagnostics)
        #expect(Self.recorder(of: environment.client) !== Platform.AppEnvironment.preview().diagnostics, "each environment has its own")
    }

    @Test("guard (stubbed client): request rows wait before sign-in, land in that person's store, never reach the next person")
    func requestRowsFollowThePerson() async throws {
        let first = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let second = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let environment = Platform.AppEnvironment.preview(openDatabase: { $0 == "user-a" ? first : second })
        let (client, urlSession) = try Self.stubbedClient(recordingInto: environment, status: 200, body: Fixtures.data("00", "meta"))
        defer { StubProtocol.clear(urlSession) }

        _ = try await client.send(Backend.Endpoints.Meta())
        await client.recordsSettled()
        #expect(try await Self.networkCount(in: first) == 0, "no store yet: the row waits in memory")
        await environment.sessionDidChange(to: "user-a").value
        #expect(try await Self.networkCount(in: first) == 1, "the waiting row lands when the person's store opens")

        _ = try await client.send(Backend.Endpoints.Meta())
        _ = try await client.send(Backend.Endpoints.Meta())
        await client.recordsSettled()
        await environment.sessionWillChange().value
        #expect(try await Self.networkCount(in: first) == 0, "Log Out erases the person's rows")

        _ = try await client.send(Backend.Endpoints.Meta())
        await client.recordsSettled()
        await environment.sessionDidChange(to: "user-b").value
        #expect(try await Self.networkCount(in: second) == 1, "the next person gets only what happened after Log Out")
        #expect(try await Self.networkCount(in: first) == 0)
    }

    @Test("a request that started before Log Out and ended after it never lands in the next person's store")
    func anInFlightRequestNeverReachesTheNextPerson() async throws {
        let first = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let second = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let environment = Platform.AppEnvironment.preview(openDatabase: { $0 == "user-a" ? first : second })
        let meta = try Fixtures.data("00", "meta")
        let gate = DispatchSemaphore(value: 0)
        let (client, urlSession) = Self.stubbedClient(recordingInto: environment) { request in
            gate.wait() // the server answers only once the test lets it
            return (HTTPURLResponse.stub(request), meta)
        }
        defer { StubProtocol.clear(urlSession) }
        await environment.sessionDidChange(to: "user-a").value

        let inFlight = Task { try await client.send(Backend.Endpoints.Meta()) }
        while StubProtocol.requests(on: urlSession).isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        await environment.sessionWillChange().value
        gate.signal()
        _ = try await inFlight.value
        await client.recordsSettled()
        await environment.sessionDidChange(to: "user-b").value

        #expect(try await Self.networkCount(in: second) == 0, "user-a's late answer is dropped, not written for user-b")
        #expect(try await Self.networkCount(in: first) == 0)
    }

    @Test("a person whose store never opened: when their session ends, the rows waiting in memory never reach the next person")
    func rowsOfAPersonWithNoStoreNeverReachTheNextPerson() async throws {
        struct Unopenable: Error {}
        let second = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let environment = Platform.AppEnvironment.preview(openDatabase: { userID in
            guard userID == "user-b" else { throw Unopenable() }
            return second
        })
        let (client, urlSession) = try Self.stubbedClient(recordingInto: environment, status: 200, body: Fixtures.data("00", "meta"))
        defer { StubProtocol.clear(urlSession) }
        let (states, feed) = AsyncStream.makeStream(of: Session.State.self)
        environment.follow(states)
        feed.yield(.signedIn(userID: "user-a", access: .member))
        try await Self.settle { environment.storeOpenFailed }

        _ = try await client.send(Backend.Endpoints.Meta()) // user-a's: no store to land in, so it waits in memory
        await client.recordsSettled()
        feed.yield(.signedOut(hasSignedInBefore: true, reason: .revoked)) // the server ends the session: no Log Out
        try await Self.settle { !environment.storeOpenFailed }
        feed.yield(.signedIn(userID: "user-b", access: .member))
        try await Self.settle { environment.outbox != nil }

        #expect(try await Self.networkCount(in: second) == 0, "user-a's waiting row is dropped, not written for user-b")
    }

    @Test("reopenStore on an open store closes and opens the same person's store, rows kept")
    func reopenStoreKeepsRows() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        await environment.sessionDidChange(to: "a").value
        let first = try #require(environment.person)
        try await #require(environment.outbox).enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "kept words", createdAt: Date())))

        await environment.reopenStore()?.value

        let second = try #require(environment.person)
        #expect(second !== first, "a new stack on the same store")
        #expect(await environment.unsentEntryCount() == 1, "rows kept, never erased")
        #expect(!environment.storeOpenFailed)
    }

    @Test("reopenStore queued behind a switch from A to B reopens B's store, never A's")
    func reopenStoreActsForTheCurrentPerson() async throws {
        let databaseA = try Store.LocalDatabase.inMemory(ownerUserID: "a")
        let databaseB = try Store.LocalDatabase.inMemory(ownerUserID: "b")
        let environment = Platform.AppEnvironment.preview(openDatabase: { $0 == "a" ? databaseA : databaseB })
        await environment.sessionDidChange(to: "a").value

        environment.sessionDidChange(to: "b") // queued ahead of the reopen, not awaited
        let reopen = environment.reopenStore()
        await reopen?.value
        await environment.lifecycleSettled()

        try await #require(environment.outbox).enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "b words", createdAt: Date())))
        #expect(try await databaseB.writer.read { try Store.EntryRow.fetchCount($0) } == 1, "the open store is B's")
        #expect(try await databaseA.writer.read { try Store.EntryRow.fetchCount($0) } == 0)
    }

    private static func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "the environment did not settle")
    }

    @Test("guard (stubbed client): a request row holds only method, route, status, code and time; no URL, body, token or message")
    func requestRowsInTheEnvironmentHoldNoContent() async throws {
        let environment = Platform.AppEnvironment.preview()
        let refusal = Data(#"{"success":false,"error":{"code":"invalid_request","message":"private words from the server"}}"#.utf8)
        let (client, urlSession) = Self.stubbedClient(recordingInto: environment, status: 400, body: refusal)
        defer { StubProtocol.clear(urlSession) }
        try await environment.diagnostics.attach(Store.LocalDatabase.inMemory())

        _ = try? await client.send(Backend.Endpoints.Meta())
        await client.recordsSettled()

        let rows = try await environment.diagnostics.rows(in: .network)
        #expect(try Self.requests(in: rows).map(Self.timeless) == [.init(method: .get, route: .meta, status: 400, code: .invalidRequest, ms: 0)])
        let allowed: Set = ["method", "route", "status", "code", "ms", "retries", "idempotency"]
        for row in rows {
            let fields = try #require(JSONSerialization.jsonObject(with: row.payload) as? [String: Any])
            #expect(Set(fields.keys).isSubset(of: allowed), "no field outside the closed list")
            let text = try #require(String(bytes: row.payload, encoding: .utf8))
            for content in ["private words", "Bearer", "X-App-Version", environment.configuration.baseURL.absoluteString] {
                #expect(!text.contains(content))
            }
            let decoded = try Backend.Coding.decoder.decode(Platform.Diagnostics.Request.self, from: row.payload)
            #expect(ContentCheck.values(in: decoded).isEmpty, "no string, URL or data anywhere in the row")
        }
    }

    /// The recorder the client was built with, read by reflection (the client keeps it private).
    private static func recorder(of client: Backend.Client) -> AnyObject? {
        let stored = Mirror(reflecting: client).children.first { $0.label == "diagnostics" }?.value
        return (stored as? any Platform.Diagnostics.Sink).map { $0 as AnyObject }
    }

    /// A client like the environment's (same recorder, same configuration and session), answering every request
    /// from a stub with `status` and `body`, so no test reaches a server.
    private static func stubbedClient(
        recordingInto environment: Platform.AppEnvironment, status: Int, body: Data
    ) -> (Backend.Client, URLSession) {
        stubbedClient(recordingInto: environment) { (HTTPURLResponse.stub($0, status: status), body) }
    }

    /// The same, answering every request with `handler`.
    private static func stubbedClient(
        recordingInto environment: Platform.AppEnvironment, handler: @escaping StubProtocol.Handler
    ) -> (Backend.Client, URLSession) {
        let urlSession = URLSession.stubbed()
        StubProtocol.register(on: urlSession, handler)
        let client = Backend.Client(
            configuration: environment.configuration, session: urlSession, tokens: environment.session,
            reachability: Backend.PathReachability(monitor: nil), log: Platform.Log.Recorder(), diagnostics: environment.diagnostics
        )
        return (client, urlSession)
    }

    private static func requests(in rows: [Store.DiagnosticRow]) throws -> [Platform.Diagnostics.Request] {
        try rows.map { try Backend.Coding.decoder.decode(Platform.Diagnostics.Request.self, from: $0.payload) }
    }

    /// The row with its time set to zero: a real clock measures it.
    private static func timeless(_ request: Platform.Diagnostics.Request) -> Platform.Diagnostics.Request {
        .init(
            method: request.method, route: request.route, status: request.status, code: request.code, ms: 0,
            retries: request.retries, idempotency: request.idempotency
        )
    }

    private static func networkCount(in database: Store.LocalDatabase) async throws -> Int {
        try await database.writer.read { try Store.DiagnosticRow.inRing(.network).fetchCount($0) }
    }
}

/// Stands in for UIKit's background tasks: counts begins and ends, and can
/// fire the expiration handler.
private final class BackgroundTaskSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var begunNames: [String] = []
    private var endedCount = 0
    private var handles: [Platform.BackgroundTasks.Handle] = []

    var begun: [String] {
        lock.withLock { begunNames }
    }

    var ended: Int {
        lock.withLock { endedCount }
    }

    var tasks: Platform.BackgroundTasks {
        Platform.BackgroundTasks { [self] name in
            let handle = Platform.BackgroundTasks.Handle { self.lock.withLock { self.endedCount += 1 } }
            lock.withLock {
                begunNames.append(name)
                handles.append(handle)
            }
            return handle
        }
    }

    func expire() {
        lock.withLock { handles }.forEach { $0.end() }
    }
}
