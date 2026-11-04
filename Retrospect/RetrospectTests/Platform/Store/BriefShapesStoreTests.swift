import Foundation
import GRDB
@testable import Retrospect
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BriefShapesStoreTests {
    private let now = Date(timeIntervalSince1970: 1_792_569_600)

    @Test("notes create and update a brief, preserved by another store on the same database")
    func roundTrips() async throws {
        let database = try Store.LocalDatabase.inMemory()
        let store = Store.BriefShapes(database: database, now: { now })
        #expect(await store.record(for: "a") == nil)
        await store.note(.look, briefID: "a")
        await store.note(.started, briefID: "a")
        await store.note(.progressed(seconds: 90, duration: 100), briefID: "a")
        let expected = Flows.BriefShapeRecord.fresh(briefID: "a", at: now)
            .applying(.look, at: now).applying(.started, at: now)
            .applying(.progressed(seconds: 90, duration: 100), at: now)
        #expect(await store.record(for: "a") == expected)
        let reopened = Store.BriefShapes(database: database)
        #expect(await reopened.record(for: "a") == expected)
        #expect(await reopened.record(for: "b") == nil)
        let stamp = try await database.writer.read { try String.fetchOne($0, sql: "SELECT first_seen_at FROM brief_shapes") }
        #expect(stamp == "2026-10-21T08:00:00.000Z")
    }

    @Test("erase empties brief shapes with the person's other data")
    func erases() async throws {
        let database = try Store.LocalDatabase.inMemory()
        let store = Store.BriefShapes(database: database)
        await store.note(.look, briefID: "a")
        try database.erase()
        #expect(await store.record(for: "a") == nil)
    }

    @Test("closed stores return nil and drop writes, including to an existing row")
    func closes() async throws {
        let database = try Store.LocalDatabase.inMemory()
        let store = Store.BriefShapes(database: database)
        await store.note(.look, briefID: "a")
        await store.close()
        await store.note(.look, briefID: "a")
        await store.note(.look, briefID: "b")
        #expect(await store.record(for: "a") == nil)
        let reopened = Store.BriefShapes(database: database)
        #expect(await reopened.record(for: "a")?.looks == 1)
        #expect(await reopened.record(for: "b") == nil)
    }

    @Test("every write retains only the fourteen newest briefs")
    func prunesOldest() async throws {
        let database = try Store.LocalDatabase.inMemory()
        let times = Platform.Box((0 ..< 15).map { now.addingTimeInterval(Double($0)) })
        let store = Store.BriefShapes(database: database, now: { times.value.removeFirst() })
        for index in 0 ..< 15 {
            await store.note(.look, briefID: "brief-\(index)")
        }
        #expect(await store.record(for: "brief-0") == nil)
        #expect(await store.record(for: "brief-1") != nil)
        #expect(await store.record(for: "brief-14") != nil)
        #expect(try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM brief_shapes") } == 14)
    }
}
