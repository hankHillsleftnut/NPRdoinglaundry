import Foundation
import GRDB
@testable import Retrospect
import Testing

/// JR.edit-delete.a: deleting a journal entry from its page, live. The server forgets it first; nothing changes on
/// the phone until it has said yes.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveEntryWritesTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    /// What the stubbed server does with the next delete, and what it has deleted.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [(Int, String, String)] = [(200, "02", "entry.delete")]
        private var gone: Set<String> = []
        private var mode: Mode = .normal

        /// How the stubbed server treats the next deletes.
        enum Mode {
            case normal
            /// The delete happens but its answer never arrives (a timeout).
            case lostAfterDeleting
            /// The delete never reaches the server and times out.
            case lostBeforeDeleting
            /// A bare 404 from somewhere that is not the contract's door.
            case rawNotFound
            /// The delete works, but every list the server gives still has the entry (a list answered before it).
            case staleLists
            /// The delete happens and its answer is lost, and the read that would check it is refused too.
            case lostAfterDeletingReadsRefused
        }

        func behave(_ next: Mode) {
            lock.withLock { mode = next }
        }

        var behaviour: Mode {
            lock.withLock { mode }
        }

        func answer(_ next: [(Int, String, String)]) {
            lock.withLock { answers = next }
        }

        /// The next scripted answer; the last one repeats.
        func nextAnswer() -> (Int, String, String) {
            lock.withLock { answers.count > 1 ? answers.removeFirst() : answers[0] }
        }

        func forget(_ id: String) {
            lock.withLock { _ = gone.insert(id) }
        }

        var deleted: Set<String> {
            lock.withLock { gone }
        }
    }

    /// One person's phone: a store, a client over a stubbed server, and their journal.
    @MainActor
    private final class Phone {
        let session = URLSession.stubbed()
        let log = Platform.Log.Recorder()
        let reachability = StreamingReachability()
        let database: Store.LocalDatabase
        let outbox: Store.Outbox
        let data: LiveJournalData
        let server = Server()

        init(now: Date) throws {
            let database = try Store.LocalDatabase.inMemory()
            let client = Backend.Client(
                configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
                session: session, tokens: Tokens(), reachability: ManualReachability(), clock: TestClock(), log: log
            )
            let outbox = Store.Outbox(database: database, log: log)
            self.database = database
            self.outbox = outbox
            data = LiveJournalData(
                repository: Platform.Repositories.Journal(database: database, client: client, now: { now }, timeZone: { .gmt }),
                outbox: outbox, reachability: reachability, now: { now }, timeZone: { .gmt }
            )
            let server = server
            StubProtocol.register(on: session) { request in
                let path = request.url?.path ?? ""
                if request.httpMethod == "DELETE" {
                    switch server.behaviour {
                    case .lostAfterDeleting, .lostAfterDeletingReadsRefused:
                        server.forget(String(path.dropFirst("/v2/entries/".count)))
                        throw URLError(.timedOut)
                    case .lostBeforeDeleting:
                        throw URLError(.timedOut)
                    case .rawNotFound:
                        return (HTTPURLResponse.stub(request, status: 404), Data("<html>not here</html>".utf8))
                    case .normal, .staleLists:
                        break
                    }
                    let (status, folder, name) = server.nextAnswer()
                    if name == "entry.delete" || name == "error.not_found" {
                        server.forget(String(path.dropFirst("/v2/entries/".count)))
                    }
                    return try (HTTPURLResponse.stub(request, status: status), Fixtures.data(folder, name))
                }
                if path == "/v2/entries/today" || path == "/v2/entries" {
                    let hidden = server.behaviour == .staleLists ? [] : server.deleted
                    return try (HTTPURLResponse.stub(request, status: 200), Self.list(without: hidden, asDay: path == "/v2/entries/today"))
                }
                if request.httpMethod == "GET", server.behaviour == .lostAfterDeletingReadsRefused, server.deleted.contains(LiveEntryWritesTests.sent) {
                    return try (HTTPURLResponse.stub(request, status: 400), Fixtures.data("00", "error.invalid_request"))
                }
                if request.httpMethod == "GET", path == "/v2/entries/\(LiveEntryWritesTests.sent)", !server.deleted.contains(LiveEntryWritesTests.sent) {
                    return try (HTTPURLResponse.stub(request, status: 200), Fixtures.data("02", "entry"))
                }
                return try (HTTPURLResponse.stub(request, status: 404), Fixtures.data("00", "error.not_found"))
            }
        }

        /// The fixture's list without what the server has forgotten.
        private nonisolated static func list(without gone: Set<String>, asDay: Bool) throws -> Data {
            let fixture = try Fixtures.data("02", "entries.today")
            guard var envelope = try JSONSerialization.jsonObject(with: fixture) as? [String: Any],
                  var body = envelope["data"] as? [String: Any],
                  let entries = body["entries"] as? [[String: Any]]
            else { return fixture }
            body["entries"] = entries.filter { !gone.contains($0["id"] as? String ?? "") }
            if !asDay {
                body = ["entries": body["entries"] ?? [], "nextCursor": NSNull()]
            }
            envelope["data"] = body
            return try JSONSerialization.data(withJSONObject: envelope)
        }

        func requests(_ method: String, _ path: String? = nil) -> [URLRequest] {
            StubProtocol.requests(on: session).filter { $0.httpMethod == method && (path == nil || $0.url?.path == path) }
        }

        func sentRow(local: String = LiveEntryWritesTests.client, server id: String = LiveEntryWritesTests.sent, day: String = "2026-10-21") throws {
            try row(local: local, server: id, state: .sent, day: day)
        }

        func row(local: String, server: String?, state: Store.SyncState, day: String = "2026-10-21") throws {
            let row = Store.EntryRow(
                localID: local, serverID: server, kind: .typed, text: "dentist at 3 today, dreading it", createdAt: Date(timeIntervalSince1970: 1_792_591_200),
                day: day, mediaPath: nil, syncState: state, failureCode: nil, attempts: 0, reading: nil, origin: .new
            )
            try database.writer.write { try row.insert($0) }
        }

        /// The outbox row that sent the entry, still holding its words (a sent item is kept as `done`).
        func sentOutboxRow(local: String = LiveEntryWritesTests.client) throws {
            let item = Store.OutboxRow(
                id: local, operation: .entryCreate, entityID: local, payload: Data(LiveEntryWritesTests.words.utf8), attempts: 1,
                nextAttemptAt: Date(timeIntervalSince1970: 1_792_591_200), status: .done, lastErrorCode: nil,
                createdAt: Date(timeIntervalSince1970: 1_792_591_200)
            )
            try database.writer.write { try item.insert($0) }
        }

        func hasRow(_ id: String) async -> Bool {
            await data.repository.row(id: id) != nil
        }

        func outboxCount() throws -> Int {
            try database.writer.read { try Store.OutboxRow.fetchCount($0) }
        }
    }

    private static let sent = "00000000-0000-4000-8000-000000000101"
    private static let client = "00000000-0000-4000-8000-000000000901"
    private static let words = "dentist at 3 today, dreading it"
    private let now = Date(timeIntervalSince1970: 1_792_591_200)

    private func ids(_ phone: Phone) -> [String] {
        phone.data.today.value?.map(\.id) ?? []
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: (a) a sent entry

    @Test("deleting a sent entry sends one DELETE with no body, and the entry leaves the thread, the store and the drawer")
    func deletesASentEntry() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        try phone.sentOutboxRow()
        await phone.data.load()
        #expect(ids(phone).contains(Self.client))
        #expect(try phone.outboxCount() == 1)

        let outcome = await phone.data.delete(id: Self.client)

        #expect(outcome == .done)
        let deletes = phone.requests("DELETE")
        #expect(deletes.count == 1)
        #expect(deletes.first?.url?.path == "/v2/entries/\(Self.sent)")
        #expect(deletes.first?.httpBody?.isEmpty ?? true)
        #expect(!ids(phone).contains(Self.client))
        #expect(phone.data.today.value?.count == 2)
        #expect(await phone.hasRow(Self.client) == false)
        #expect(await phone.data.repository.cachedToday(day: "2026-10-21")?.contains { $0.serverId == Self.sent } == false)
        let drawer = try await phone.data.entries(cursor: nil, query: nil).get()
        #expect(!drawer.items.contains { $0.serverId == Self.sent })
        // the outbox row that sent it kept the words: it goes with the entry, and nothing is left to replay
        #expect(try phone.outboxCount() == 0)
        #expect(phone.requests("POST").isEmpty)
    }

    @Test("an entry with no row on this phone is deleted by its server id and leaves the thread")
    func deletesWithoutARow() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        await phone.data.load()

        let outcome = await phone.data.delete(id: Self.client)

        #expect(outcome == .done)
        // the thread's own copy tells the phone which server id the page's id stands for
        #expect(phone.requests("DELETE").first?.url?.path == "/v2/entries/\(Self.sent)")
        #expect(!ids(phone).contains(Self.client))
    }

    // MARK: (b) the brain is down

    @Test("a refusal keeps the entry everywhere; one try is one request; a retry finishes it")
    func brainDown() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.server.answer([(503, "00", "error.upstream_unavailable"), (200, "02", "entry.delete")])

        let refused = await phone.data.delete(id: Self.client)

        guard case .failed = refused else {
            Issue.record("a 503 is a failure, not done")
            return
        }
        #expect(phone.requests("DELETE").count == 1, "a write with no key is never sent twice on its own")
        #expect(ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client))
        #expect(await phone.data.repository.cachedToday(day: "2026-10-21")?.contains { $0.serverId == Self.sent } == true)

        let again = await phone.data.delete(id: Self.client)

        #expect(again == .done)
        #expect(phone.requests("DELETE").count == 2)
        #expect(!ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client) == false)
    }

    @Test("a 200 that does not say deleted is a failure, and nothing changes")
    func notDeleted() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        StubProtocol.register(on: phone.session) { request in
            (HTTPURLResponse.stub(request, status: 200), Data(#"{"success":true,"data":{"deleted":false}}"#.utf8))
        }

        let outcome = await phone.data.delete(id: Self.client)

        guard case .failed = outcome else {
            Issue.record("deleted:false is not done")
            return
        }
        #expect(await phone.hasRow(Self.client))
    }

    // MARK: a lost answer

    @Test("the delete worked but its answer was lost: one read finds the entry gone and the phone finishes the removal")
    func lostAnswerThatWorked() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        try phone.sentOutboxRow()
        await phone.data.load()
        phone.server.behave(.lostAfterDeleting)

        let outcome = await phone.data.delete(id: Self.client)

        #expect(outcome == .done)
        #expect(phone.requests("DELETE").count == 1)
        #expect(phone.requests("GET", "/v2/entries/\(Self.sent)").count == 1)
        #expect(!ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client) == false)
        #expect(try phone.outboxCount() == 0)
    }

    @Test("a lost answer where the server still has the entry is a failure, and the entry stays")
    func lostAnswerThatDidNotWork() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.server.behave(.lostBeforeDeleting)

        let outcome = await phone.data.delete(id: Self.client)

        guard case .failed = outcome else {
            Issue.record("a timeout with the entry still there is not done")
            return
        }
        #expect(phone.requests("GET", "/v2/entries/\(Self.sent)").count == 1)
        #expect(ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client))
    }

    @Test("a list that was on its way before the delete cannot bring the entry back")
    func lateListGhost() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.server.behave(.staleLists)

        #expect(await phone.data.delete(id: Self.client) == .done)
        await phone.data.afterDelete?.value
        let drawer = try await phone.data.entries(cursor: nil, query: nil).get()

        #expect(!ids(phone).contains(Self.client))
        #expect(!drawer.items.contains { $0.serverId == Self.sent })
        #expect(await phone.data.repository.cachedToday(day: "2026-10-21")?.contains { $0.serverId == Self.sent } == false)
    }

    @Test("a today list that resumes on the page after the delete, though fetched before it, cannot put the entry back")
    func lateTodayResumesAfterDelete() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        let before = try #require(phone.data.server)
        #expect(before.contains { $0.serverId == Self.sent })

        #expect(await phone.data.delete(id: Self.client) == .done)
        await phone.data.afterDelete?.value
        // a `loadToday` that was waiting on the old list lands now
        phone.data.server = before
        phone.data.publish()

        #expect(!ids(phone).contains(Self.client))
        #expect(!(phone.data.today.value ?? []).contains { $0.serverId == Self.sent })
    }

    @Test("a local write that fails is not called done; the entry stays and a second try finishes")
    func localWriteFails() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        try await phone.database.writer.write { try $0.execute(sql: "ALTER TABLE outbox RENAME TO outbox_away") }

        let outcome = await phone.data.delete(id: Self.client)

        guard case .failed = outcome else {
            Issue.record("a removal that did not write is not done")
            return
        }
        #expect(ids(phone).contains(Self.client))
        // an offline drawer read in between still finds it: nothing is hidden until the phone has let go of it
        let kept = await phone.data.repository.cachedToday(day: phone.data.repository.localDay()) ?? []
        #expect(kept.contains { $0.serverId == Self.sent }, "the kept copy still lists the entry the phone could not remove")
        try await phone.database.writer.write { try $0.execute(sql: "ALTER TABLE outbox_away RENAME TO outbox") }
        phone.server.answer([(404, "00", "error.not_found")])
        #expect(await phone.data.delete(id: Self.client) == .done)
        #expect(!ids(phone).contains(Self.client))
    }

    // MARK: not_found is only the contract's

    @Test("a bare 404 that is not the contract's not_found is a failure, not a delete")
    func rawNotFound() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.server.behave(.rawNotFound)

        let outcome = await phone.data.delete(id: Self.client)

        guard case .failed = outcome else {
            Issue.record("a wrong host's 404 is not done")
            return
        }
        #expect(ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client))
    }

    @Test("an id the phone cannot tie to a server copy is looked up first; a client id is never sent as a server id")
    func clientIdIsNotServerId() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        // today was never loaded and there is no row: the page's id is the client id
        phone.server.answer([(404, "00", "error.not_found")])

        let outcome = await phone.data.delete(id: Self.client)

        #expect(outcome == .failed(Flows.Failure(.notFound)))
        #expect(phone.requests("DELETE").isEmpty)
    }

    @Test("a server-only entry whose delete answer and check were both lost: the retry reuses the verified id and finishes")
    func retryAfterALostAnswerReusesTheVerifiedID() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        // not on this phone and not in today's thread: the page's id is looked up and verified as the server's
        phone.server.behave(.lostAfterDeletingReadsRefused)

        let first = await phone.data.delete(id: Self.sent)

        guard case .failed = first else {
            Issue.record("an unconfirmed delete is not done: \(first)")
            return
        }
        #expect(phone.server.deleted.contains(Self.sent), "the server did forget it")
        phone.server.behave(.normal)
        phone.server.answer([(404, "00", "error.not_found")])

        #expect(await phone.data.delete(id: Self.sent) == .done, "the server's not_found for the verified id is gone")
        #expect(phone.requests("DELETE").map { $0.url?.path } == ["/v2/entries/\(Self.sent)", "/v2/entries/\(Self.sent)"])
    }

    // MARK: (c) offline, signed out

    @Test("offline: failed(network), no request, nothing changed; after stop(): failed(signedOut), no request")
    func offlineAndSignedOut() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.reachability.send(false)
        try await waitUntil { !phone.data.isOnline }

        let offline = await phone.data.delete(id: Self.client)

        #expect(offline == .failed(Flows.Failure(.network)))
        #expect(phone.requests("DELETE").isEmpty)
        #expect(ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client))

        phone.reachability.send(true)
        try await waitUntil { phone.data.isOnline }
        phone.data.stop()
        let signedOut = await phone.data.delete(id: Self.client)

        #expect(signedOut == .failed(Flows.Failure(.signedOut)))
        #expect(phone.requests("DELETE").isEmpty)
    }

    // MARK: (d) only the server's copy can be deleted

    @Test("an entry still on the phone, or that didn't send, is refused as invalid with no request")
    func phoneOnlyRows() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        let waiting = "00000000-0000-4000-8000-0000000000d1"
        let failed = "00000000-0000-4000-8000-0000000000d2"
        let sending = "00000000-0000-4000-8000-0000000000d3"
        try phone.row(local: waiting, server: nil, state: .local)
        try phone.row(local: failed, server: nil, state: .failed)
        try phone.row(local: sending, server: nil, state: .sending)
        await phone.data.load()

        for id in [waiting, failed, sending] {
            #expect(await phone.data.delete(id: id) == .failed(Flows.Failure(.invalid)))
            #expect(await phone.hasRow(id))
        }
        #expect(phone.requests("DELETE").isEmpty)
    }

    @Test("the delete row is offered only where the server has the entry")
    func deleteRowStandings() {
        #expect(EntryPage.canDelete(.sent))
        #expect(EntryPage.canDelete(.read))
        #expect(!EntryPage.canDelete(.waiting))
        #expect(!EntryPage.canDelete(.notSent))
    }

    // MARK: (e) gone is gone, and nobody else's entry

    @Test("not_found on delete is done: the local copy goes")
    func notFoundIsDone() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.server.answer([(404, "00", "error.not_found")])

        let outcome = await phone.data.delete(id: Self.client)

        #expect(outcome == .done)
        #expect(!ids(phone).contains(Self.client))
        #expect(await phone.hasRow(Self.client) == false)
    }

    @Test("another person's id asked for on this phone is one request, answered not_found, and the other person's store is untouched")
    func twoPeople() async throws {
        let owner = try Phone(now: now)
        let stranger = try Phone(now: now)
        defer {
            StubProtocol.clear(owner.session)
            StubProtocol.clear(stranger.session)
        }
        try owner.sentRow()
        await owner.data.load()
        stranger.server.answer([(404, "00", "error.not_found")])
        await stranger.data.load()

        let outcome = await stranger.data.delete(id: Self.sent)

        #expect(outcome == .done)
        #expect(stranger.requests("DELETE").count == 1)
        #expect(owner.requests("DELETE").isEmpty)
        #expect(await owner.hasRow(Self.client))
        #expect(ids(owner).contains(Self.client))
        #expect(await owner.data.repository.cachedToday(day: "2026-10-21")?.contains { $0.serverId == Self.sent } == true)
    }

    // MARK: (g) logs

    @Test("the log carries neither the entry's words nor its id")
    func logsAreClean() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        phone.server.answer([(503, "00", "error.upstream_unavailable"), (200, "02", "entry.delete")])

        _ = await phone.data.delete(id: Self.client)
        _ = await phone.data.delete(id: Self.client)

        let lines = String(describing: phone.log.events)
        #expect(!lines.contains(Self.words))
        #expect(!lines.contains("dentist"))
        #expect(!lines.contains(Self.sent))
        #expect(!lines.contains(Self.client))
        #expect(!phone.log.events.isEmpty)
    }

    // MARK: the journal root

    @Test("after a delete the page pops, the haptic count moves, and the drawer asks again and no longer lists it")
    func rootDropsTheEntry() async throws {
        let phone = try Phone(now: now)
        defer { StubProtocol.clear(phone.session) }
        try phone.sentRow()
        await phone.data.load()
        let root = JournalRootModel(journal: phone.data)
        await root.drawer.load()
        root.open(id: Self.client)
        #expect(root.drawer.state != .loading)

        #expect(await root.entries.delete(id: Self.client) == .done)
        root.entryDeleted(id: Self.client)
        await root.reloading?.value

        #expect(root.path.isEmpty)
        #expect(root.deletes == 1)
        guard case let .list(sections) = root.drawer.state else {
            Issue.record("the drawer still lists the other two")
            return
        }
        #expect(sections.flatMap(\.rows).count == 2)
        #expect(!sections.flatMap(\.rows).contains { $0.id == Self.client })
    }
}
