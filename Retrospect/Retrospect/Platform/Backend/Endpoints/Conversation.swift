import Foundation

extension Backend.Endpoints {
    /// `POST /v2/conversation` (contract 02 §2, BE.conversation): what the person wrote reaches Retro once and its
    /// reply comes back whole. `Idempotency-Key` equals `clientTurnId` (the entry's own id, lowercase); bucket
    /// `expensive`, so the answer can take a minute. `text: ""` is a valid silent reply.
    struct Conversation: Backend.Endpoint {
        /// The most the door takes, in UTF-16 units after trimming.
        static let longestText = 4000

        struct Body: Codable, Sendable, Equatable {
            let text: String
            /// Lowercase UUID, equal to the `Idempotency-Key`.
            let clientTurnId: String
            let createdAt: Date
        }

        struct Response: Decodable, Sendable, Equatable {
            struct Reply: Decodable, Sendable, Equatable {
                /// "" is a silent reply: Retro says nothing.
                let text: String
            }

            let reply: Reply
        }

        let turnID: UUID
        let content: Body

        /// Nil when the words are empty or too long for the door: nothing is sent then.
        init?(turnID: UUID, text: String, createdAt: Date) {
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, words.utf16.count <= Self.longestText else { return nil }
            self.turnID = turnID
            content = Body(text: words, clientTurnId: turnID.uuidString.lowercased(), createdAt: createdAt)
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .conversation
        }

        var body: Body? {
            content
        }

        var idempotencyKey: UUID? {
            turnID
        }

        /// The brain may take up to a minute (the client caps it there).
        var timeout: Duration {
            .seconds(70)
        }
    }
}
