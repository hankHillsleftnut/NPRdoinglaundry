import Foundation

extension Backend.Endpoints {
    /// `POST /v2/sources/:id/connected` (contract 06 §4, BE.sources.device): an on-phone source was allowed on this phone.
    /// The body is exactly `{ "granted": true }`; the door answers the source's row.
    struct MarkSourceConnected: Backend.Endpoint {
        typealias Response = Backend.Endpoints.SourceOut

        struct Body: Codable, Sendable, Equatable {
            let granted: Bool

            init() {
                granted = true
            }
        }

        let sourceID: String
        let body: Body?

        init(sourceID: String) {
            self.sourceID = sourceID
            body = Body()
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .sourceConnected
        }

        var pathParameters: [String: String] {
            ["id": sourceID]
        }
    }

    /// `{ source }`, the source's row as the list shows it.
    struct SourceOut: Decodable, Sendable, Equatable {
        let source: Backend.Sources.Source
    }

    /// `POST /v2/sources/:id/batches` (BE.sources.device): days of what the phone read, 1...100 items, sent with an
    /// `Idempotency-Key`. The same key with the same body is one job on the server, so the outbox can send it again;
    /// the same key with a different body is a second job, so the body is encoded once, when it is queued, and kept.
    struct SendSourceBatch: Backend.Endpoint {
        /// Where a run starts and ends, by the last completed day it covers.
        struct Cursor: Codable, Sendable, Equatable {
            let lastDay: String

            private enum CodingKeys: String, CodingKey {
                case lastDay = "last_day"
            }
        }

        enum RunType: String, Codable, Sendable, Equatable {
            case initialBackfill = "initial_backfill"
            case incrementalSync = "incremental_sync"
        }

        struct Body: Codable, Sendable, Equatable {
            let runType: RunType
            let cursorBefore: Cursor?
            let cursorAfter: Cursor?
            let items: [HealthItem]
        }

        struct Queued: Decodable, Sendable, Equatable {
            struct Count: Decodable, Sendable, Equatable {
                let items: Int
            }

            let source: Backend.Sources.Source
            let queued: Count
        }

        typealias Response = Queued

        let sourceID: String
        let key: UUID
        let body: Body?

        init(sourceID: String, key: UUID, body: Body) {
            self.sourceID = sourceID
            self.key = key
            self.body = body
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .sourceBatches
        }

        var pathParameters: [String: String] {
            ["id": sourceID]
        }

        var timeout: Duration {
            .seconds(30)
        }

        /// The stored batch key (a UUID: 36 characters, inside the door's 8...200).
        var idempotencyKey: UUID? {
            key
        }
    }
}
