import Foundation

// 24b (changes 5, 6, 36 · F120 F137): the journal as message threads (contract 02 §2b, migration 041). Your words
// still go into your bank once (an entry); Retro's replies are stored by the server as Retro's messages in the
// thread, never as entries, so they are never read back as facts about you (M7). The app reads Retro's words and
// where a thread began from these doors; it never shows them as yours or as something to cite.

extension Backend {
    enum Threads {
        /// One message as the doors give it. A person's has `replyState`; Retro's has `replyTo`. Unknown values
        /// decode as `.unknown`, so a newer server never breaks the thread.
        struct Message: Decodable, Sendable, Equatable {
            enum Role: String, Flows.ContractEnum {
                case person, retro, unknown
            }

            /// Where Retro's reply to a person's message stands.
            enum ReplyState: String, Flows.ContractEnum {
                case notAsked = "none", pending, done, silent, unknown
            }

            /// The message's own id: for a message sent from a phone, the phone's id (the entry's `clientEntryId`);
            /// for an entry sent before threads, the entry's id.
            let id: String
            let threadId: String
            let position: Int
            let role: Role
            let text: String
            let createdAt: Date
            let day: String
            let reading: Flows.Journal.Entry.Reading?
            let replyState: ReplyState?
            /// Retro's only: the person's message it answers.
            let replyTo: String?
            /// Retro's only: what the reply rests on. Read only so a delete can silence a reply that cited the deleted
            /// entry at once (24b review M2); never shown, never stored.
            var used: [Flows.Journal.SourceRef]?
        }

        /// How a thread began. The app draws its quiet divider only for `gap` and `topic`.
        struct Break: Decodable, Sendable, Equatable {
            enum Reason: String, Flows.ContractEnum {
                case first, gap, topic, manual, share, legacy, unknown
            }

            let reason: Reason
            let at: Date?

            /// A divider sits before the thread's first message.
            var drawsDivider: Bool {
                reason == .gap || reason == .topic
            }
        }

        /// A thread in the side list.
        struct Summary: Decodable, Sendable, Equatable {
            let id: String
            let title: String?
            let lastActivityAt: Date
            let messageCount: Int
            /// An entry sent before threads, shown as a one-message thread under its own id.
            let legacy: Bool
            let `break`: Break
        }
    }
}

extension Backend.Endpoints {
    /// `POST /v2/journal/messages` (contract 02 §2b): one message into the endless journal; the server picks the
    /// thread (the latest, or a new one when it breaks). Idempotent on `clientMessageId`, which is the entry's own
    /// outbox key and the `Idempotency-Key`: a retry lands where the first send did, with the same position.
    struct JournalSend: Backend.Endpoint {
        struct Body: Codable, Sendable, Equatable {
            /// Lowercase UUID, equal to the `Idempotency-Key`.
            let clientMessageId: String
            let kind: CreateEntry.Kind
            let text: String
            let createdAt: Date
        }

        struct Sent: Decodable, Sendable, Equatable {
            struct Thread: Decodable, Sendable, Equatable {
                let id: String
                /// This message is the thread's first.
                let startsThread: Bool
                let `break`: Backend.Threads.Break
            }

            let message: Backend.Threads.Message
            let thread: Thread
        }

        typealias Response = Sent

        let messageID: UUID
        let content: Body

        /// The same entry the outbox stored for `POST /v2/entries`, sent to the threads door instead.
        init(messageID: UUID, entry: CreateEntry.Body) {
            self.messageID = messageID
            content = Body(clientMessageId: messageID.uuidString.lowercased(), kind: entry.kind, text: entry.text, createdAt: entry.createdAt)
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .journalMessages
        }

        var body: Body? {
            content
        }

        var idempotencyKey: UUID? {
            messageID
        }
    }

    /// `GET /v2/threads` (contract 02 §2b): the threads, newest activity first.
    struct ThreadsList: Backend.Endpoint {
        struct Listed: Decodable, Sendable, Equatable {
            let threads: [Backend.Threads.Summary]
            let nextCursor: String?
        }

        typealias Response = Listed

        let limit: Int

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .threads
        }

        var query: [URLQueryItem] {
            [URLQueryItem(name: "limit", value: String(limit))]
        }
    }

    /// `GET /v2/threads/:id` (contract 02 §2b): one thread's newest messages, oldest first, in the server's order.
    struct ThreadByID: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let thread: Backend.Threads.Summary
            let messages: [Backend.Threads.Message]
        }

        typealias Response = Found

        let id: String

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .threadByID
        }

        var pathParameters: [String: String] {
            ["id": id]
        }
    }

    /// `POST /v2/threads/:id/messages/:mid/reply` (contract 02 §2b): Retro's reply to one message, once. The same
    /// ask again returns the stored reply; while it is still being written the door answers `upstream_timeout`.
    /// `reply: null` is Retro saying nothing.
    struct ThreadReply: Backend.Endpoint {
        struct Answered: Decodable, Sendable, Equatable {
            let reply: Backend.Threads.Message?
        }

        typealias Response = Answered

        let threadID: String
        let messageID: UUID

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .threadReply
        }

        var pathParameters: [String: String] {
            ["id": threadID, "mid": messageID.uuidString.lowercased()]
        }

        var idempotencyKey: UUID? {
            messageID
        }

        /// `LiveThreads` owns the wait-and-ask-again (the door is `expensive`); the client sends once.
        var retry: Backend.RetryPolicy {
            .never
        }

        var timeout: Duration {
            .seconds(60)
        }
    }

    /// `DELETE /v2/entries/:id` (contract 02 §5): deletes the entry and everything taken from it; with threads,
    /// Retro's replies that quoted it go too (the server sweeps them). A repeat is the same delete.
    struct DeleteEntry: Backend.Endpoint {
        struct Deleted: Decodable, Sendable, Equatable {
            let deleted: Bool
        }

        typealias Response = Deleted

        /// The server's id for the entry.
        let id: String

        var method: Backend.Method {
            .delete
        }

        var path: Backend.PathTemplate {
            .entryByID
        }

        var pathParameters: [String: String] {
            ["id": id]
        }

        var timeout: Duration {
            .seconds(40)
        }
    }
}

extension Backend.Threads.Message {
    private enum CodingKeys: String, CodingKey {
        case id, threadId, position, role, text, createdAt, day, reading, replyState, replyTo, used
    }

    /// `used` is read leniently: a citation this build can't read never costs the message.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(String.self, forKey: .id),
            threadId: container.decode(String.self, forKey: .threadId),
            position: container.decode(Int.self, forKey: .position),
            role: container.decode(Role.self, forKey: .role),
            text: container.decode(String.self, forKey: .text),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            day: container.decode(String.self, forKey: .day),
            reading: container.decodeIfPresent(Flows.Journal.Entry.Reading.self, forKey: .reading),
            replyState: container.decodeIfPresent(ReplyState.self, forKey: .replyState),
            replyTo: container.decodeIfPresent(String.self, forKey: .replyTo)
        )
        used = try? container.decodeIfPresent([Flows.Journal.SourceRef].self, forKey: .used)
    }
}
