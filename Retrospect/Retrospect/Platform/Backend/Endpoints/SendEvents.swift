import Foundation

extension Backend.Endpoints {
    /// `POST /v2/events` (contract 00 §5b): what the app did, a few events at a time, so we can see where people
    /// start and where they stop. The events are the report's own (`Platform.Diagnostics.Event`): ids from closed
    /// lists, times and numbers. There is no field that could hold a person's words.
    ///
    /// At most once: no `Idempotency-Key`, and never sent again (`retry` is `.never`). Open to waitlisted people too.
    struct SendEvents: Backend.Endpoint {
        typealias Response = Answer

        struct Batch: Codable, Sendable, Equatable {
            /// One opening of the app, lowercase UUID. Not the device, not the person.
            let sessionId: String
            let events: [Platform.Diagnostics.Stamped<Platform.Diagnostics.Event>]
        }

        struct Answer: Decodable, Sendable, Equatable {
            /// False when the server is not keeping events: the app stops sending until its next launch.
            let keeping: Bool
        }

        /// The door's limit for one batch.
        static let mostEvents = 100

        let batch: Batch

        init(sessionID: UUID, events: [Platform.Diagnostics.Stamped<Platform.Diagnostics.Event>]) {
            batch = Batch(sessionId: sessionID.uuidString.lowercased(), events: Array(events.prefix(Self.mostEvents)))
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .events
        }

        var body: Batch? {
            batch
        }

        var retry: Backend.RetryPolicy {
            .never
        }

        /// Short: it is sent as the app leaves, and a batch that is slow is a batch not worth waiting for.
        var timeout: Duration {
            .seconds(10)
        }
    }
}
