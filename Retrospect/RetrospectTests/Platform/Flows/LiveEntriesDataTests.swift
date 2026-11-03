import Foundation
import GRDB
@testable import Retrospect
import Testing

/// JR.live.drawer: the drawer (JR-3) on a person's real entries. `LiveEntriesData` is the seam a real
/// `DrawerModel` reads over `LiveJournalData`: days and meta from the server's list, a search with its spans,
/// an older answer that never overwrites a newer search, offline as the phone's rows plus today's kept list
/// (never an error), nothing after `stop()`, and one person's rows never in another person's drawer.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveEntriesDataTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    /// 2026-10-21 14:00 UTC: the fixtures' day.
    private static let now = Date(timeIntervalSince1970: 1_792_591_200)

    /// Holds the first list: closed, `/v2/entries` answers 503 and the client waits on the person's test clock
    /// for its retry; opened (and the clock advanced), the retry gets the list.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var open = false

        var isOpen: Bool {
            lock.withLock { open }
        }

        func release() {
            lock.withLock { open = true }
        }
    }

    /// One signed-in person: their own store, session, connection, clock and live journal.
    @MainActor private struct Person {
        let session = URLSession.stubbed()
        /// What the client asks before a send.
        let network = ManualReachability()
        /// What the journal watches for its own `isOnline`.
        let connection = StreamingReachability()
        let clock = TestClock()
        let log = Platform.Log.Recorder()
        let database: Store.LocalDatabase
        let live: LiveJournalData

        init() throws {
            let database = try Store.LocalDatabase.inMemory()
            let now = LiveEntriesDataTests.now
            let client = Backend.Client(
                configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
                session: session, tokens: Tokens(), reachability: network, clock: clock, jitter: { $0 }, log: log
            )
            self.database = database
            live = LiveJournalData(
                repository: Platform.Repositories.Journal(database: database, client: client, now: { now }, timeZone: { .gmt }),
                outbox: Store.Outbox(database: database, log: log), reachability: connection, now: { now }, timeZone: { .gmt }
            )
        }

        func end() {
            live.stop()
            StubProtocol.clear(session)
        }
    }

    /// Answers the person's doors: the list (held behind `gate` while it is closed), a search, today, and
    /// not found elsewhere.
    private func serve(_ person: Person, list: String = "entries.list", gate: Gate? = nil) {
        StubProtocol.register(on: person.session) { request in
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""
            switch path {
            case "/v2/entries" where query.contains("q="):
                return try (HTTPURLResponse.stub(request), Fixtures.data("02", "entries.search"))
            case "/v2/entries" where gate?.isOpen == false:
                return try (HTTPURLResponse.stub(request, status: 503), Fixtures.data("00", "error.upstream_unavailable"))
            case "/v2/entries":
                return try (HTTPURLResponse.stub(request), Fixtures.data("02", list))
            case "/v2/entries/today":
                return try (HTTPURLResponse.stub(request), Fixtures.data("02", "entries.today"))
            default:
                return try (HTTPURLResponse.stub(request, status: 404), Fixtures.data("00", "error.not_found"))
            }
        }
    }

    private func phoneRow(_ person: Person, _ id: String, text: String, day: String = "2026-10-21", at seconds: TimeInterval = 0) throws {
        let row = Store.EntryRow(
            localID: id, serverID: nil, kind: .typed, text: text, createdAt: Self.now.addingTimeInterval(seconds), day: day,
            mediaPath: nil, syncState: .local, failureCode: nil, attempts: 0, reading: nil, origin: .new
        )
        try person.database.writer.write { try row.insert($0) }
    }

    private func makeDrawer(_ person: Person) -> DrawerModel {
        DrawerModel(data: LiveEntriesData(person.live), debounce: .zero)
    }

    private func sections(_ drawer: DrawerModel) -> [DrawerModel.Section] {
        if case let .list(sections) = drawer.state {
            return sections
        }
        return []
    }

    private func listRequests(_ person: Person) -> Int {
        StubProtocol.requests(on: person.session).filter { $0.url?.path == "/v2/entries" }.count
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: (a) the list and search

    @Test("the list: days newest first, meta from the kind and the time in the person's zone, online")
    func listsDays() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        try phoneRow(person, "00000000-0000-4000-8000-0000000000d1", text: "still on the phone", day: "2026-10-20", at: -82800)

        let drawer = makeDrawer(person)
        await drawer.load()

        #expect(drawer.isOffline == false)
        #expect(sections(drawer).map(\.title) == ["today", "yesterday"])
        #expect(sections(drawer).first?.rows.map(\.meta) == ["shared · 20:15", "voice note · 18:40", "written · 13:02"])
        #expect(sections(drawer).last?.rows.map(\.meta) == ["written · 15:00"])
        #expect(sections(drawer).last?.rows.first?.status == .waiting)
    }

    @Test("a search: one group with the server's spans; the list typed away from never lands over it")
    func searchWinsOverTheHeldList() async throws {
        let person = try Person()
        defer { person.end() }
        let gate = Gate()
        serve(person, gate: gate)
        let drawer = makeDrawer(person)

        let held = Task { await drawer.load() }
        try await waitUntil { person.clock.pendingSleeps == 1 }
        drawer.query = "canal"
        await drawer.settle()

        #expect(sections(drawer).map(\.title) == ["1 match"])
        #expect(sections(drawer).first?.rows.first?.matches == [32 ..< 37])
        #expect(sections(drawer).first?.rows.first?.meta == "today · 18:40")

        gate.release()
        person.clock.advance(by: .seconds(10))
        await held.value

        #expect(sections(drawer).map(\.title) == ["1 match"], "the older list never replaces the newer search")
        #expect(listRequests(person) == 3)
    }

    // MARK: (b) offline

    @Test("offline: the phone's unsent rows and today's kept entries, said once, never an error")
    func offlineListsWhatThePhoneKeeps() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        await person.live.load()
        try phoneRow(person, "00000000-0000-4000-8000-0000000000d2", text: "dentist again tomorrow", at: 60)
        person.network.set(online: false)
        person.connection.send(false)
        try await waitUntil { !person.live.isOnline }
        StubProtocol.register(on: person.session) { _ in throw URLError(.notConnectedToInternet) }

        let drawer = makeDrawer(person)
        await drawer.load()

        #expect(drawer.isOffline)
        guard case let .list(sections) = drawer.state else {
            Issue.record("offline the drawer lists what it keeps, got \(drawer.state)")
            return
        }
        #expect(sections.map(\.title) == ["today"])
        let rows = sections.flatMap(\.rows)
        #expect(rows.count == 4)
        #expect(rows.first { $0.words == "dentist again tomorrow" }?.status == .waiting)
        #expect(rows.contains { $0.words == "dentist at 3 today, dreading it" })
    }

    // MARK: (c) sign-out

    @Test("after stop(): the reads are signedOut and nothing more is asked of the door")
    func stopEndsTheReads() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        let data = LiveEntriesData(person.live)
        _ = await data.entries(cursor: nil, query: nil)
        let asked = StubProtocol.requests(on: person.session).count

        person.live.stop()
        let list = await data.entries(cursor: nil, query: nil)
        let one = await data.entry(id: "00000000-0000-4000-8000-000000000101")

        #expect(list == .failure(.signedOut))
        #expect(one == .failure(.signedOut))
        #expect(StubProtocol.requests(on: person.session).count == asked)
    }

    // MARK: (c2) sign-out in the middle of a read

    /// Keeps the person's store busy until `release()`: a read of it waits, so a test can sign the person out
    /// while the read is on its way.
    private final class StoreHold: @unchecked Sendable {
        private let lock = NSLock()
        private let gate = DispatchSemaphore(value: 0)
        private var held = false

        var isHeld: Bool {
            lock.withLock { held }
        }

        func release() {
            gate.signal()
        }

        init(_ person: Person) {
            let writer = person.database.writer
            DispatchQueue.global().async { [self] in
                try? writer.write { _ in
                    lock.withLock { held = true }
                    gate.wait()
                }
            }
        }
    }

    private func entryRequests(_ person: Person) -> Int {
        StubProtocol.requests(on: person.session).filter { $0.url?.path.hasPrefix("/v2/entries/0") == true }.count
    }

    @Test("a stop during the store read: the list asks the door for nothing and answers signedOut")
    func stopDuringTheStoreReadOfTheList() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        try phoneRow(person, "00000000-0000-4000-8000-0000000000d4", text: "kept on this phone")
        let hold = StoreHold(person)
        try await waitUntil { hold.isHeld }

        let read = Task { await LiveEntriesData(person.live).entries(cursor: nil, query: nil) }
        try await Task.sleep(for: .milliseconds(50))
        person.live.stop()
        hold.release()

        #expect(await read.value == .failure(.signedOut))
        #expect(listRequests(person) == 0)
    }

    @Test("a stop while the list is on its way and it fails offline: signedOut, not the old person's rows")
    func stopThenTheOfflineFallback() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        await person.live.load()
        try phoneRow(person, "00000000-0000-4000-8000-0000000000d5", text: "kept on this phone")
        let wait = DispatchSemaphore(value: 0)
        let started = Gate()
        StubProtocol.register(on: person.session) { _ in
            started.release()
            wait.wait()
            throw URLError(.notConnectedToInternet)
        }

        let read = Task { await LiveEntriesData(person.live).entries(cursor: nil, query: nil) }
        try await waitUntil { started.isOpen }
        let asked = StubProtocol.requests(on: person.session).count
        person.live.stop()
        // the client's own retry finds the phone offline and asks the door nothing more
        person.network.set(online: false)
        wait.signal()
        for _ in 0 ..< 20 {
            person.clock.advance(by: .seconds(600))
            wait.signal()
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(await read.value == .failure(.signedOut))
        #expect(StubProtocol.requests(on: person.session).count == asked)
    }

    @Test("a stop during the store read of one entry: nothing is asked of the door and the answer is signedOut")
    func stopDuringTheStoreReadOfAnEntry() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        let hold = StoreHold(person)
        try await waitUntil { hold.isHeld }

        let read = Task { await LiveEntriesData(person.live).entry(id: "00000000-0000-4000-8000-000000000101") }
        try await Task.sleep(for: .milliseconds(50))
        person.live.stop()
        hold.release()

        #expect(await read.value == .failure(.signedOut))
        #expect(entryRequests(person) == 0)
    }

    @Test("a stop while one entry is being fetched: the fetched copy lands nowhere")
    func stopDuringTheFetchOfAnEntry() async throws {
        let person = try Person()
        defer { person.end() }
        let gate = Gate()
        StubProtocol.register(on: person.session) { request in
            if gate.isOpen {
                return try (HTTPURLResponse.stub(request), Fixtures.data("02", "entry"))
            }
            return try (HTTPURLResponse.stub(request, status: 503), Fixtures.data("00", "error.upstream_unavailable"))
        }

        let read = Task { await LiveEntriesData(person.live).entry(id: "00000000-0000-4000-8000-000000000101") }
        try await waitUntil { person.clock.pendingSleeps == 1 }
        person.live.stop()
        gate.release()
        person.clock.advance(by: .seconds(10))

        #expect(await read.value == .failure(.signedOut))
    }

    @Test("the list answers, then stop() runs before its caller resumes: signedOut, not the old person's list")
    func stopAfterTheListAnswered() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        try phoneRow(person, "00000000-0000-4000-8000-0000000000d7", text: "kept on this phone")
        let answered = Gate()
        person.live.readAnswered = { [weak live = person.live] in
            answered.release()
            live?.stop()
        }

        let result = await LiveEntriesData(person.live).entries(cursor: nil, query: nil)

        #expect(answered.isOpen)
        #expect(listRequests(person) == 1)
        #expect(result == .failure(.signedOut))
    }

    @Test("one entry answers, then stop() runs before its caller resumes: signedOut, not the old person's entry")
    func stopAfterAnEntryAnswered() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        let id = "00000000-0000-4000-8000-0000000000d8"
        try phoneRow(person, id, text: "kept on this phone")
        let answered = Gate()
        person.live.readAnswered = { [weak live = person.live] in
            answered.release()
            live?.stop()
        }

        let result = await LiveEntriesData(person.live).entry(id: id)

        #expect(answered.isOpen)
        #expect(result == .failure(.signedOut))
    }

    @Test("a 503 on the first list call, then stop() during the backoff: exactly one request, signedOut")
    func stopDuringTheBackoffOfTheList() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person, gate: Gate())

        let read = Task { await LiveEntriesData(person.live).entries(cursor: nil, query: nil) }
        try await waitUntil { person.clock.pendingSleeps == 1 }
        #expect(listRequests(person) == 1)
        person.live.stop()
        person.clock.advance(by: .seconds(600))

        #expect(await read.value == .failure(.signedOut))
        #expect(listRequests(person) == 1)
        #expect(person.clock.heldSleeps == 0)
    }

    @Test("a 503 on the first entry call, then stop() during the backoff: exactly one request, signedOut")
    func stopDuringTheBackoffOfAnEntry() async throws {
        let person = try Person()
        defer { person.end() }
        StubProtocol.register(on: person.session) { request in
            try (HTTPURLResponse.stub(request, status: 503), Fixtures.data("00", "error.upstream_unavailable"))
        }

        let read = Task { await LiveEntriesData(person.live).entry(id: "00000000-0000-4000-8000-000000000101") }
        try await waitUntil { person.clock.pendingSleeps == 1 }
        #expect(entryRequests(person) == 1)
        person.live.stop()
        person.clock.advance(by: .seconds(600))

        #expect(await read.value == .failure(.signedOut))
        #expect(entryRequests(person) == 1)
        #expect(person.clock.heldSleeps == 0)
    }

    @Test("retry of a failed row from another day reaches the outbox")
    func retryReachesYesterdaysFailedRow() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person)
        let id = "00000000-0000-4000-8000-0000000000d6"
        let row = Store.EntryRow(
            localID: id, serverID: nil, kind: .typed, text: "from yesterday", createdAt: Self.now.addingTimeInterval(-86400),
            day: "2026-10-20", mediaPath: nil, syncState: .failed, failureCode: "invalid_request", attempts: 5, reading: nil, origin: .new
        )
        let payload = try Backend.Coding.encoder.encode(Backend.Endpoints.CreateEntry.Body(
            text: "from yesterday", kind: .typed, clientEntryID: UUID(uuidString: id) ?? UUID(), createdAt: row.createdAt
        ))
        let item = Store.OutboxRow(
            id: id, operation: .entryCreate, entityID: id, payload: payload, attempts: 5,
            nextAttemptAt: Self.now, status: .dead, lastErrorCode: "invalid_request", createdAt: Self.now
        )
        try await person.database.writer.write {
            try row.insert($0)
            try item.insert($0)
        }
        let drawer = makeDrawer(person)
        await drawer.load()
        let notSent = sections(drawer).flatMap(\.rows).first { $0.clientEntryId == id }
        #expect(notSent?.status == .notSent)

        if let notSent {
            drawer.tap(notSent)
        }
        // the outbox takes it back (pending again); the send itself is the outbox's, unchanged
        try await waitUntil {
            let status = try? person.database.writer.read { try Store.OutboxRow.fetchOne($0, key: id)?.status }
            return status == .pending
        }
    }

    // MARK: (d) two people

    @Test("two people: A's unsent row never reaches B's drawer, and A's held answer lands nowhere after A stops")
    func onePersonsRowsStayTheirs() async throws {
        let a = try Person()
        let b = try Person()
        defer {
            a.end()
            b.end()
        }
        let gate = Gate()
        serve(a, gate: gate)
        serve(b, list: "entries.search.empty")
        try phoneRow(a, "00000000-0000-4000-8000-0000000000d3", text: "only on the first phone")
        let aDrawer = makeDrawer(a)
        let bDrawer = makeDrawer(b)

        let held = Task { await aDrawer.load() }
        try await waitUntil { a.clock.pendingSleeps == 1 }
        await bDrawer.load()
        #expect(bDrawer.state == .empty)

        a.live.stop()
        gate.release()
        a.clock.advance(by: .seconds(10))
        await held.value

        if case .list = aDrawer.state {
            Issue.record("a server answer released after sign-out landed in the drawer")
        }
        #expect(bDrawer.state == .empty)
        #expect(listRequests(b) == 1)
        let bRows = try await b.database.writer.read { try Store.EntryRow.fetchCount($0) }
        #expect(bRows == 0)
    }

    // MARK: (e) empty

    @Test("empty: no entries on the server and none on the phone is MYD-0")
    func emptyIsEmpty() async throws {
        let person = try Person()
        defer { person.end() }
        serve(person, list: "entries.search.empty")

        let drawer = makeDrawer(person)
        await drawer.load()

        #expect(drawer.state == .empty)
    }
}
