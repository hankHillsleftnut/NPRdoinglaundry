import Foundation
import GRDB
@testable import Retrospect
import Testing

/// FR.b1.notfound: an answer the door refused for good (dead) is not "answered": the seam lists it as refused with
/// the person's words, so the questions page can offer the send again. Never text in the stream or the log; after
/// sign-out the watch ends and the next person's seam opens empty.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveFirstRunRefusalTests {
    private let now = Date(timeIntervalSince1970: 1_792_569_604)
    private let database: Store.LocalDatabase
    private let sender = ScriptedSender()
    private let log = Platform.Log.Recorder()
    private let outbox: Store.Outbox
    private let words = "my sister, and the people who stayed."

    init() throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        self.database = database
        outbox = Self.outbox(on: database, sender: sender, log: log, now: now)
    }

    private static func outbox(on database: Store.LocalDatabase, sender: ScriptedSender, log: Platform.Log.Recorder, now: Date) -> Store.Outbox {
        Store.Outbox(
            database: database, sender: sender, now: { now }, timeZone: { .gmt }, jitter: { $0 }, pick: { _ in 0 },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: log
        )
    }

    private func seam(on outbox: Store.Outbox) -> LiveFirstRunData {
        LiveFirstRunData(outbox: outbox, setAccess: { _ in }, now: { now })
    }

    private func rows() throws -> [Store.OutboxRow] {
        try database.writer.read { try Store.OutboxRow.order(Column("created_at"), Column.rowID).fetchAll($0) }
    }

    /// Answers care.most on a seam, has the door refuse it, and drains: the row is dead.
    private func refuseCareMost() async throws -> LiveFirstRunData {
        let first = seam(on: outbox)
        await first.open()
        #expect(await first.answer(.careMost, text: words, given: .typed) == .saved)
        let id = try #require(try rows().first).id
        sender.script(id, [.failure(Backend.Failure(.invalidRequest))])
        await outbox.drain(reason: .manual)
        #expect(try row(id).status == .dead)
        first.stop()
        return first
    }

    private func row(_ id: String) throws -> Store.OutboxRow {
        try #require(try database.writer.read { try Store.OutboxRow.fetchOne($0, key: id) })
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("a refused answer (dead) is not answered: refused holds the words, kept does not; answering again queues a new row and the refusal ends")
    func aRefusedAnswerIsOfferedAgain() async throws {
        _ = try await refuseCareMost()
        let dead = try #require(try rows().first)
        let data = seam(on: outbox)

        await data.open()
        #expect(data.refused[.careMost] == words, "known the moment the seam is loaded, before any stream value")
        #expect(!data.answeredKeys.contains(.careMost))
        try await until { data.refused[.careMost] != nil }

        #expect(!data.answeredKeys.contains(.careMost))
        #expect(data.refused[.careMost] == words)
        #expect(data.kept[.careMost] == nil)

        #expect(await data.answer(.careMost, text: words, given: .typed) == .saved)
        let all = try rows()
        #expect(all.count == 2, "a new row for the same key")
        #expect(try row(dead.id).status == .dead, "the dead row stays dead")
        #expect(data.refused.isEmpty)
        #expect(data.answeredKeys.contains(.careMost))
        try await until { (try? Store.Outbox.refusedAnswersNow(database)) == [] }
        #expect(try Store.Outbox.refusedAnswersNow(database).isEmpty, "a newer row for the key ends the refusal")
    }

    @Test("the refusal stream and the log never carry the person's words")
    func noWordsInStreamOrLog() async throws {
        _ = try await refuseCareMost()
        var seen: [Set<String>] = []
        for await keys in outbox.firstRunRefusals() {
            seen.append(keys)
            break
        }

        #expect(seen == [["care.most"]])
        let strings = ContentCheck.values(in: seen).compactMap { $0 as? String } + ContentCheck.values(in: log.events).compactMap { $0 as? String }
        #expect(!strings.contains { $0.contains("sister") })
    }

    @Test("sign-out: stop() ends the watch, and the next person's seam opens empty")
    func signOutEndsTheWatch() async throws {
        let data = seam(on: outbox)
        await data.open()
        data.stop()

        #expect(await data.answer(.careMost, text: words, given: .typed) == .failedKept(.signedOut))
        let id = UUID().uuidString.lowercased()
        try await database.writer.write { db in
            try Store.FirstRunAnswerRow(key: "care.most", text: "later", createdAt: now).save(db)
            try Store.OutboxRow(
                id: id, operation: .onboardingAnswer, entityID: id,
                payload: Data(#"{"questionKey":"care.most"}"#.utf8), attempts: 1, nextAttemptAt: now, status: .dead,
                lastErrorCode: "invalid_request", createdAt: now
            ).insert(db)
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(data.refused.isEmpty, "a stopped seam hears nothing")

        let next = try Store.LocalDatabase.inMemory(ownerUserID: "user-b")
        let other = seam(on: Self.outbox(on: next, sender: ScriptedSender(), log: Platform.Log.Recorder(), now: now))
        await other.open()
        #expect(other.isLoaded)
        #expect(other.refused.isEmpty)
        #expect(other.kept.isEmpty)
        #expect(other.answeredKeys.isEmpty)
    }
}

extension Store.Outbox {
    /// Test read of the refused keys now.
    static func refusedAnswersNow(_ database: Store.LocalDatabase) throws -> Set<String> {
        try database.writer.read { try refusedAnswers($0) }
    }
}
