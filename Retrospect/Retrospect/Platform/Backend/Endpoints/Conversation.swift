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
            /// The server id of the journal entry these words are (1P review H1): the brain reuses that entry instead
            /// of saving a copy, so deleting the entry takes the words, Retro's reply and what was learned from them.
            var entryId: String?
        }

        struct Response: Decodable, Sendable, Equatable {
            struct Reply: Decodable, Sendable, Equatable {
                /// "" is a silent reply: Retro says nothing.
                let text: String
                /// What the reply rests on (contract 02 §1). Kept only so a delete can silence a reply that cited the
                /// deleted entry at once (24b review M2); never shown, never stored.
                var used: [Flows.Journal.SourceRef]?
            }

            let reply: Reply
        }

        let turnID: UUID
        let content: Body

        /// Nil when the words are empty or too long for the door: nothing is sent then.
        init?(turnID: UUID, text: String, createdAt: Date, entryID: String? = nil) {
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, words.utf16.count <= Self.longestText else { return nil }
            self.turnID = turnID
            content = Body(text: words, clientTurnId: turnID.uuidString.lowercased(), createdAt: createdAt, entryId: entryID?.lowercased())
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

        /// `LiveJournalData.fetchReply` owns the wait-and-ask-again policy (20 s, twice, same key); the client sends
        /// once so the two layers never stack into many calls on an `expensive` route.
        var retry: Backend.RetryPolicy {
            .never
        }

        /// The brain may take up to a minute; `Client.longestTimeout` is 60 s.
        var timeout: Duration {
            .seconds(60)
        }
    }
}

extension Backend.Endpoints.Conversation.Response.Reply {
    private enum CodingKeys: String, CodingKey {
        case text, used
    }

    /// `used` is read leniently: a citation this build can't read never costs the reply itself.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(text: container.decode(String.self, forKey: .text))
        used = try? container.decodeIfPresent([Flows.Journal.SourceRef].self, forKey: .used)
    }
}
