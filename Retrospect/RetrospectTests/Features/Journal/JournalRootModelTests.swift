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
    @MainActor private struct Person {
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

    @Test("reopening the mounted drawer reloads notes saved since its initial load")
    func reopeningReloads() async throws {
        let person = try Person(now: now)
        defer { StubProtocol.clear(person.session) }
        person.serve(["/v2/entries": (200, "02", "entries.search.empty")])
        let model = JournalRootModel(journal: person.data)
        await model.drawer.load()
        #expect(model.drawer.state == .empty)
        let id = "00000000-0000-4000-8000-0000000000a3"
        try person.unsentRow(id, text: "new note", now: now)
        model.openDrawer()
        await model.reloadDrawer()
        guard case let .list(sections) = model.drawer.state else {
            Issue.record("expected the new note")
            return
        }
        #expect(sections.flatMap(\.rows).contains { $0.id == id })
    }

    @Test("the drawer button opens the drawer")
    func opensDrawer() throws {
        let person = try Person(now: now)
        let model = JournalRootModel(journal: person.data)

        #expect(model.isDrawerOpen == false)

        model.openDrawer()

        #expect(model.isDrawerOpen == true)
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

    // MARK: - JR.live.entry: open one entry and read it

    private let sentID = "00000000-0000-4000-8000-000000000101"

    @Test("a tapped drawer row pushes its entry and marks it 'here'; back pops it and clears the mark")
    func tapOpensAndBackCloses() async throws {
        // the row's id is the outbox key the app sent it with (the list fixture's 101)
        let rowID = "00000000-0000-4000-8000-000000000901"
        let person = try Person(now: now)
        defer { StubProtocol.clear(person.session) }
        person.serve(["/v2/entries": (200, "02", "entries.list")])
        let model = JournalRootModel(journal: person.data)
        await model.drawer.load()
        guard case let .list(sections) = model.drawer.state, let row = sections.flatMap(\.rows).first(where: { $0.id == rowID }) else {
            Issue.record("expected the sent row in the list, got \(model.drawer.state)")
            return
        }
        #expect(row.status == .rest)
        #expect(model.path.isEmpty)

        model.drawer.tap(row)

        #expect(model.path == [rowID])
        #expect(model.drawer.hereID == rowID)
        if case let .list(updated) = model.drawer.state {
            #expect(updated.flatMap(\.rows).filter(\.here).map(\.id) == [rowID])
        }

        model.back()

        #expect(model.path.isEmpty)
        #expect(model.drawer.hereID == nil)
        if case let .list(updated) = model.drawer.state {
            #expect(updated.flatMap(\.rows).allSatisfy { !$0.here })
        }
    }

    @Test("back with another entry still under it keeps the mark on the one that is showing")
    func backKeepsTheMarkWhileStacked() throws {
        let person = try Person(now: now)
        let model = JournalRootModel(journal: person.data)

        model.open(id: "first")
        model.open(id: "second")
        model.back()

        #expect(model.path == ["first"])
        #expect(model.drawer.hereID == "first")
    }

    @Test("the pushed page reads a sent entry from the server in one request, and an unsent one from the phone in none")
    func pushedPageReads() async throws {
        let person = try Person(now: now)
        defer { StubProtocol.clear(person.session) }
        person.serve(["/v2/entries/\(sentID)": (200, "02", "entry")])
        let unsent = "00000000-0000-4000-8000-0000000000b1"
        try person.unsentRow(unsent, text: "still on the phone", now: now)
        let model = JournalRootModel(journal: person.data)

        let sent = EntryPageModel(id: sentID, data: model.entries)
        await sent.load()
        guard case let .shown(words, meta, _) = sent.state else {
            Issue.record("expected the entry, got \(sent.state)")
            return
        }
        #expect(words == "dentist at 3 today, dreading it")
        #expect(meta.contains("written"))
        #expect(person.requests("/v2/entries/\(sentID)").count == 1)

        let local = EntryPageModel(id: unsent, data: model.entries)
        await local.load()
        guard case let .shown(localWords, _, _) = local.state else {
            Issue.record("expected the unsent entry, got \(local.state)")
            return
        }
        #expect(localWords == "still on the phone")
        #expect(person.requests("/v2/entries/\(unsent)").isEmpty, "an unsent entry opens from the phone: no request")
    }

    @Test("an entry the server doesn't have is a failed line, not a crash; after sign-out it fails again with no request")
    func failedLines() async throws {
        let person = try Person(now: now)
        defer { StubProtocol.clear(person.session) }
        person.serve([:])
        let model = JournalRootModel(journal: person.data)

        let missing = EntryPageModel(id: sentID, data: model.entries)
        await missing.load()
        guard case .failed = missing.state else {
            Issue.record("expected a failed line, got \(missing.state)")
            return
        }
        let before = person.requests("/v2/entries/\(sentID)").count

        person.data.stop()
        let afterStop = EntryPageModel(id: sentID, data: model.entries)
        await afterStop.load()

        guard case .failed = afterStop.state else {
            Issue.record("expected a failed line after sign-out, got \(afterStop.state)")
            return
        }
        #expect(person.requests("/v2/entries/\(sentID)").count == before, "no request after sign-out")
    }

    @Test("another person's entry id opens nothing of the first person's: failed, and none of their rows")
    func strangersEntry() async throws {
        let alice = try Person(now: now)
        let bob = try Person(now: now)
        defer {
            StubProtocol.clear(alice.session)
            StubProtocol.clear(bob.session)
        }
        alice.serve([:])
        bob.serve([:])
        let aliceRow = "00000000-0000-4000-8000-0000000000b2"
        try alice.unsentRow(aliceRow, text: "alice's private words", now: now)
        let bobModel = JournalRootModel(journal: bob.data)

        let page = EntryPageModel(id: aliceRow, data: bobModel.entries)
        await page.load()

        guard case .failed = page.state else {
            Issue.record("expected a failed line, got \(page.state)")
            return
        }
        #expect(alice.requests("/v2/entries/\(aliceRow)").isEmpty)
    }

    @Test("the thread's long-press menu offers 'open this entry' only when the host sets it; the call goes through with the entry")
    func menuOpensThroughTheHost() {
        let entries = SampleJournalContent.todayEntries
        let model = JournalViewModel(data: ScriptedJournalData(entries: entries), today: SampleJournalContent.today)
        #expect(model.menu(for: entries[0]).map(\.id) == ["copy"])

        var opened: String?
        model.openEntry = { opened = $0.id }
        let rows = model.menu(for: entries[0])

        #expect(rows.map(\.id) == ["copy", "open"])
        rows[1].action()
        #expect(opened == entries[0].id)
        // the container carries the hook add-only: nil by default
        #expect(JournalPageContainer(today: SampleJournalContent.today).openEntry == nil)
    }

    @Test("the entries folder is lit: nothing in it is fenced, and the route table has no dark folder for it")
    func entriesFolderIsLit() {
        #expect(EntriesRoutes.darkFolders.isEmpty)
        #expect(!ApprovedRouteGroups.darkFolders.contains("Features/Entries"))
    }
}
