import Foundation

extension Backend.Endpoints {
    /// `POST /v2/episodes/:id/feedback` (contract 03 §5): "more like this" / "less like this" on an episode. Idempotent:
    /// the key is the body's own `clientFeedbackId` (the outbox row's id), so a replay answers 200 with the same row.
    /// A tap sends the verdict only; typed or voice words (`text`) are later.
    struct EpisodeFeedback: Backend.Endpoint {
        typealias Response = Posted

        /// How the feedback was given.
        enum Given: String, Flows.ContractEnum {
            case tap, typed, voice, unknown
        }

        /// The request body. The outbox stores it encoded and sends the same bytes on every attempt.
        struct Body: Codable, Sendable, Equatable {
            /// Lowercase UUID, as the contract writes it; equals the `Idempotency-Key`.
            let clientFeedbackId: String
            let verdict: Backend.Podcasts.FeedbackVerdict
            let given: Given

            init(clientFeedbackID: UUID, verdict: Backend.Podcasts.FeedbackVerdict, given: Given = .tap) {
                clientFeedbackId = clientFeedbackID.uuidString.lowercased()
                self.verdict = verdict
                self.given = given
            }
        }

        /// The stored row (201, or 200 on a replay).
        struct Stored: Decodable, Sendable, Equatable {
            let id: String
            let verdict: Backend.Podcasts.FeedbackVerdict?
            let createdAt: Date
        }

        struct Posted: Decodable, Sendable, Equatable {
            let feedback: Stored
        }

        let episodeID: String
        let content: Body

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .episodeFeedback
        }

        var pathParameters: [String: String] {
            ["id": episodeID]
        }

        var body: Body? {
            content
        }

        var idempotencyKey: UUID? {
            UUID(uuidString: content.clientFeedbackId)
        }
    }
}
