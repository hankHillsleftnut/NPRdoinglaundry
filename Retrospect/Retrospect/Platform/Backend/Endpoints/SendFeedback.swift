import Foundation

extension Backend.Endpoints {
    /// `POST /v2/feedback` (contract 00 §5c): a line to us. The body's `id` is made on the phone and is the
    /// idempotency: the same note again answers the same and is stored once; the same id with other words is
    /// `idempotency_mismatch`. No `Idempotency-Key` header, and the client never sends it twice by itself: the
    /// person's "try again" is the retry. Open to waitlisted people too.
    struct SendFeedback: Backend.Endpoint {
        typealias Response = Kept

        struct Body: Codable, Sendable, Equatable {
            /// Lowercase UUID.
            let id: String
            /// Trimmed, 1 to 1,000 UTF-16 units.
            let words: String
            let about: Flows.Note.About?
            let screen: Platform.Diagnostics.Screen?

            init(_ note: Flows.Note) {
                id = note.id.uuidString.lowercased()
                words = Flows.Note.trimmed(note.words)
                about = note.about
                screen = note.screen
            }

            /// The door is strict about nulls: a key with nothing to say is left out.
            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(id, forKey: .id)
                try container.encode(words, forKey: .words)
                try container.encodeIfPresent(about, forKey: .about)
                try container.encodeIfPresent(screen, forKey: .screen)
            }
        }

        /// The door answers `{}`.
        struct Kept: Decodable, Sendable, Equatable {}

        let content: Body

        init(_ note: Flows.Note) {
            content = Body(note)
        }

        /// A body already made (the contract's fixture, in tests).
        init(content: Body) {
            self.content = content
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .feedback
        }

        var body: Body? {
            content
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }
}
