import Foundation
import GRDB
@testable import Retrospect
import Testing

/// JR.mount.drawer: the journal root's model (the drawer, the account page) over one person's live journal.
/// Built on `LiveDrawerTests`' harness: an in-memory store, a stubbed session, a hand-set connection.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct JournalRootModelTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    /// One person's stack: their own store, session and connection.
    private struct Person {
        let session = URLSession.stubbed()
        let database: Store.LocalDatabase
        let reachability = StreamingReachability()
        let data: LiveJournalData

        init(now: Date) throws {
            let database = try Store.LocalDatabase.inMemory()
            let log = Platform.Log.Recorder()
            let client = Backend.Client(
                configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
                session: session, tokens: Tokens(), reachability: ManualReachability(), clock: TestClock(), log: log
            )
            self.database = database
            data = LiveJournalData(
                repository: Platform.Repositories.Journal(database: database, client: client, now: { now }, timeZone: { .gmt }),
                outbox: Store.Outbox(database: database, log: log), reachability: reachability, now: { now }, timeZone: { .gmt }
            )
        }

        /// What the server answers, by path (anything else: not found).
        func serve(_ fixtures: [String: (Int, String, String)]) {
            StubProtocol.register(on: session) { request in
                let (status, folder, name) = fixtures[request.url?.path ?? ""] ?? (404, "00", "error.not_found")
                return try (HTTPURLResponse.stub(request, status: status), Fixtures.data(folder, name))
            }
        }

        func unsentRow(_ id: String, text: String, now: Date) throws {
            let row = Store.EntryRow(
                localID: id, serverID: nil, kind: .typed, text: text, createdAt: now, day: "2026-10-21",
                mediaPath: nil, syncState: .local, failureCode: nil, attempts: 0, reading: nil, origin: .new
            )
            try database.writer.write { try row.insert($0) }
        }

        func requests(_ path: String) -> [URLRequest] {
            StubProtocol.requests(on: session).filter { $0.url?.path == path }
        }
    }

    private let now = Date(timeIntervalSince1970: 1_792_591_200)

    @Test("the drawer button opens the drawer, not the account page; the foot opens the account page and leaves the drawer as it was")
    func opensDrawerAndAccount() throws {
        let person = try Person(now: now)
        let model = JournalRootModel(journal: person.data)

        #expect(model.isDrawerOpen == false)
        #expect(model.accountShown == false)

        model.openDrawer()

        #expect(model.isDrawerOpen == true)
        #expect(model.accountShown == false)

        model.openAccount()

        #expect(model.accountShown == true)
        #expect(model.isDrawerOpen == true, "the drawer state is untouched")
    }

    @Test("the drawer lists the person's entries newest first, over the same journal the thread reads")
    func drawerListsRealEntries() async throws {
        let person = try Person(now: now)
        defer { StubProtocol.clear(person.session) }
        person.serve(["/v2/entries": (200, "02", "entries.list")])
        let model = JournalRootModel(journal: person.data)

        await model.drawer.load()

        #expect(model.journal === person.data, "one object: the drawer and the thread share the journal")
        guard case let .list(sections) = model.drawer.state else {
            Issue.record("expected a list, got \(model.drawer.state)")
            return
        }
        let ids = sections.flatMap(\.rows).map(\.id)
        // a row's id is the outbox key when the app sent it, else the server's: 103 came from elsewhere
        #expect(ids == [
            "00000000-0000-4000-8000-000000000103",
            "00000000-0000-4000-8000-000000000902",
            "00000000-0000-4000-8000-000000000901",
        ])
        #expect(person.requests("/v2/entries").count == 1)
    }

    @Test("a second person gets their own model: the first person's unsent row is nowhere in it, and signing the first out changes nothing")
    func twoPeople() async throws {
        let alice = try Person(now: now)
        let bob = try Person(now: now)
        defer {
            StubProtocol.clear(alice.session)
            StubProtocol.clear(bob.session)
        }
        alice.serve(["/v2/entries": (200, "02", "entries.list")])
        bob.serve(["/v2/entries": (200, "02", "entries.search.empty")])
        let aliceUnsent = "00000000-0000-4000-8000-0000000000a1"
        try alice.unsentRow(aliceUnsent, text: "alice's private words", now: now)

        let first = JournalRootModel(journal: alice.data)
        await first.drawer.load()
        guard case let .list(aliceSections) = first.drawer.state else {
            Issue.record("expected alice's list, got \(first.drawer.state)")
            return
        }
        #expect(aliceSections.flatMap(\.rows).contains { $0.id == aliceUnsent || $0.words.contains("alice's private words") })

        let second = JournalRootModel(journal: bob.data)
        alice.data.stop()
        await second.drawer.load()

        #expect(second.drawer !== first.drawer)
        #expect(second.entries !== first.entries)
        #expect(second.drawer.state == .empty)
        #expect(bob.requests("/v2/entries").count == 1)
        #expect(alice.requests("/v2/entries").count == 1, "nothing of bob's went through alice")
    }

    @Test("offline, the drawer says so and still shows a list or the empty line, never a failure")
    func offline() async throws {
        let person = try Person(now: now)
        defer { StubProtocol.clear(person.session) }
        person.serve(["/v2/entries/today": (200, "02", "entries.today"), "/v2/entries": (200, "02", "entries.list")])
        let model = JournalRootModel(journal: person.data)
        await person.data.load()
        try person.unsentRow("00000000-0000-4000-8000-0000000000a2", text: "still on the phone", now: now)

        person.reachability.send(false)
        await observedUntil { model.drawer.isOffline }
        await model.drawer.load()

        #expect(model.drawer.isOffline == true)
        switch model.drawer.state {
        case .list, .empty: break
        default: Issue.record("expected a list or the empty line offline, got \(model.drawer.state)")
        }
        person.data.stop()
    }

    @Test("the entries folder is lit: nothing in it is fenced, and the route table has no dark folder for it")
    func entriesFolderIsLit() {
        #expect(EntriesRoutes.darkFolders.isEmpty)
        #expect(!ApprovedRouteGroups.darkFolders.contains("Features/Entries"))
    }
}
