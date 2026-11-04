//
//  OutboxFeedback.swift
//  PC.feedback: "more like this" / "less like this" on an episode through the outbox (contract 03 §5), never lost.
//  One tap is one `episode.feedback` row (entity = the episode, row id = the feedback's own id = the door's key). A
//  second verdict on the same episode is a new row with a new id: the door keeps every row and the writer takes the
//  latest. Nothing of the person's goes to the log: the operation's name only.
//
import Foundation

extension Store.Outbox {
    /// Queues one verdict on `episodeID`. Returns the feedback's id, which is the row's id and the door's key.
    @discardableResult
    func enqueueEpisodeFeedback(episodeID: String, verdict: Backend.Podcasts.FeedbackVerdict, id: UUID = UUID()) throws -> UUID {
        let payload = try Backend.Coding.encoder.encode(Backend.Endpoints.EpisodeFeedback.Body(clientFeedbackID: id, verdict: verdict))
        let queuedAt = now()
        let item = Store.OutboxRow(
            id: id.uuidString.lowercased(), operation: .episodeFeedback, entityID: episodeID, payload: payload, attempts: 0,
            nextAttemptAt: queuedAt, status: .pending, lastErrorCode: nil, createdAt: queuedAt
        )
        try database.writer.write { db in
            try item.insert(db)
        }
        log.record(.outbox(.enqueued(operation: .episodeFeedback)))
        if started {
            Task { await drain(reason: .afterWrite) }
        }
        return id
    }
}
