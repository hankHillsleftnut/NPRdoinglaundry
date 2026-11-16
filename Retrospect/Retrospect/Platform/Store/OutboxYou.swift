//
//  OutboxYou.swift
//  YO.node: "still true" / "not right" on a belief, through the outbox, never lost. One tap is one `you.verdict` row
//  (entity = the claim `"<kind>/<id>"`, row id = the door's `Idempotency-Key`). A second tap on the same claim is a
//  second row: the door answers the same. The log carries the operation's name only, never a belief or a note.
//
import Foundation
import GRDB

extension Store.Outbox {
    /// Queues one verdict on a claim. Returns the row's id, which is the door's key.
    @discardableResult
    func enqueueVerdict(ref: Flows.NodeRef, verdict: Flows.NodeAnswer) throws -> UUID {
        let value: Backend.You.Verdict.Value = verdict == .stillTrue ? .stillTrue : .notRight
        let payload = try Backend.Coding.encoder.encode(Backend.You.Verdict.Body(verdict: value, note: nil))
        let key = UUID()
        let queuedAt = now()
        let item = Store.OutboxRow(
            id: key.uuidString.lowercased(), operation: .youVerdict, entityID: Self.claim(ref), payload: payload, attempts: 0,
            nextAttemptAt: queuedAt, status: .pending, lastErrorCode: nil, createdAt: queuedAt
        )
        try database.writer.write { try item.insert($0) }
        log.record(.outbox(.enqueued(operation: .youVerdict)))
        if started {
            Task { await drain(reason: .afterWrite) }
        }
        return key
    }

    /// Verdicts still waiting to be sent (queued, or in flight), by claim `"<kind>/<id>"`; the newest of a claim's wins.
    /// A refused (`dead`) row is final for that tap only (the drain skips it), so it is not here and holds nothing back.
    nonisolated func queuedVerdicts() -> [String: Flows.NodeAnswer] {
        verdicts(statuses: [.pending, .inFlight])
    }

    /// Verdicts the door has taken, by claim; the newest delivered one of a claim's wins. A delivered "not right" is
    /// the person's word after its row has left the queue (the server then answers the claim `not_found`).
    nonisolated func deliveredVerdicts() -> [String: Flows.NodeAnswer] {
        verdicts(statuses: [.done])
    }

    nonisolated private func verdicts(statuses: [Store.OutboxStatus]) -> [String: Flows.NodeAnswer] {
        let marks = Array(repeating: "?", count: statuses.count).joined(separator: ", ")
        let rows = (try? database.writer.read { db in
            try Store.OutboxRow.fetchAll(
                db,
                sql: "SELECT * FROM outbox WHERE operation = ? AND status IN (\(marks)) ORDER BY created_at, rowid",
                arguments: StatementArguments([Store.OutboxOperation.youVerdict.rawValue] + statuses.map(\.rawValue))
            )
        }) ?? []
        var answers: [String: Flows.NodeAnswer] = [:]
        for row in rows {
            guard let body = try? Backend.Coding.decoder.decode(Backend.You.Verdict.Body.self, from: row.payload) else { continue }
            switch body.verdict {
            case .stillTrue: answers[row.entityID] = .stillTrue
            case .notRight: answers[row.entityID] = .notRight
            case .unknown: continue
            }
        }
        return answers
    }

    /// The entity of a claim's verdict row.
    nonisolated static func claim(_ ref: Flows.NodeRef) -> String {
        ref.kind + "/" + ref.id
    }
}

extension Store.ClientSender {
    /// `you.verdict`: the stored verdict goes to its claim's door, keyed by the row's own id.
    func sendVerdict(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
        guard let key = UUID(uuidString: item.id) else { throw Backend.Failure(.invalidRequest) }
        let parts = item.entityID.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw Backend.Failure(.invalidRequest) }
        let body: Backend.You.Verdict.Body
        do {
            body = try Backend.Coding.decoder.decode(Backend.You.Verdict.Body.self, from: item.payload)
        } catch {
            throw Backend.Failure(.invalidRequest)
        }
        _ = try await client.send(Backend.Endpoints.ClaimVerdict(kind: parts[0], id: parts[1], body: body, key: key))
        return Store.OutboxSendResult()
    }
}
