import Foundation

extension Store {
    /// What the server answered for one outbox item: the ids and state to
    /// write back to its entity.
    struct OutboxSendResult: Sendable, Equatable {
        /// The server's id for the entity (an entry's `id`).
        var serverID: String?
        var reading: Reading?
        /// The server's `createdAt` (clamped if the phone's clock was ahead) and its `day`.
        var createdAt: Date?
        var day: String?
        /// A report's short reference (`r-7KQ2`), for the "sent" toast.
        var reference: String?
        /// Where the account stands after `onboarding.complete` (`member`), for the session to keep.
        var access: Session.AccessState?
        var disconnectedSourceID: String?

        init(
            serverID: String? = nil, reading: Reading? = nil, createdAt: Date? = nil, day: String? = nil, reference: String? = nil,
            access: Session.AccessState? = nil, disconnectedSourceID: String? = nil
        ) {
            self.disconnectedSourceID = disconnectedSourceID
            self.reference = reference
            self.serverID = serverID
            self.reading = reading
            self.createdAt = createdAt
            self.day = day
            self.access = access
        }
    }

    /// Sends one outbox item. The drainer owns everything else: when to send,
    /// what a failure means, what to write back. Throws `Backend.Failure`, or
    /// `CancellationError` when the drain was cancelled mid-send.
    protocol OutboxSending: Sendable {
        func send(_ item: OutboxRow) async throws -> OutboxSendResult
    }

    /// The production sender: the stored payload goes out through the backend
    /// (`Backend.Client` in the app, any `Backend.Sending` in tests) with the
    /// stored key, byte for byte the same on every attempt (`Backend.Coding.encoder`
    /// sorts keys, so decoding the payload and encoding it again makes the same bytes).
    struct ClientSender: OutboxSending {
        let client: any Backend.Sending

        init(client: any Backend.Sending) {
            self.client = client
        }

        // swiftlint:disable:next cyclomatic_complexity
        func send(_ item: OutboxRow) async throws -> OutboxSendResult {
            switch item.operation {
            case .sourceConnected, .sourceBatch:
                return try await sendSource(item)
            case .entryCreate:
                guard let key = UUID(uuidString: item.id) else { throw Backend.Failure(.invalidRequest) }
                let body: Backend.Endpoints.CreateEntry.Body
                do {
                    body = try Backend.Coding.decoder.decode(Backend.Endpoints.CreateEntry.Body.self, from: item.payload)
                } catch {
                    throw Backend.Failure(.invalidRequest)
                }
                let created = try await client.send(Backend.Endpoints.CreateEntry(clientEntryID: key, content: body))
                return OutboxSendResult(
                    serverID: created.entry.id, reading: Reading(rawValue: created.entry.reading.rawValue) ?? .unknown,
                    createdAt: created.entry.createdAt, day: created.entry.day
                )
            case .guessAnswer:
                guard let key = UUID(uuidString: item.id) else { throw Backend.Failure(.invalidRequest) }
                let body: Backend.Endpoints.AnswerGuess.Body
                do {
                    body = try Backend.Coding.decoder.decode(Backend.Endpoints.AnswerGuess.Body.self, from: item.payload)
                } catch {
                    throw Backend.Failure(.invalidRequest)
                }
                _ = try await client.send(Backend.Endpoints.AnswerGuess(guessID: item.entityID, content: body, key: key))
                return OutboxSendResult()
            case .diagnosticsSend:
                return try await sendReport(item)
            case .onboardingAnswer:
                return try await sendAnswer(item)
            case .onboardingComplete:
                return try await sendComplete()
            case .episodeFeedback:
                return try await sendFeedback(item)
            case .youVerdict:
                return try await sendVerdict(item)
            case .unknown:
                // Written by a newer build; left in the queue for it.
                throw Backend.Failure(.invalidRequest)
            }
        }

        /// `episode.feedback`: the stored verdict goes to its episode's door, keyed by the feedback's own id (the row's id).
        private func sendFeedback(_ item: OutboxRow) async throws -> OutboxSendResult {
            guard let key = UUID(uuidString: item.id) else { throw Backend.Failure(.invalidRequest) }
            let body: Backend.Endpoints.EpisodeFeedback.Body
            do {
                body = try Backend.Coding.decoder.decode(Backend.Endpoints.EpisodeFeedback.Body.self, from: item.payload)
            } catch {
                throw Backend.Failure(.invalidRequest)
            }
            guard body.clientFeedbackId == key.uuidString.lowercased() else { throw Backend.Failure(.invalidRequest) }
            _ = try await client.send(Backend.Endpoints.EpisodeFeedback(episodeID: item.entityID, content: body))
            return OutboxSendResult()
        }

        /// `diagnostics.send`: the stored report goes to its door; the door's key is the report's own id, which is also the row's id.
        private func sendReport(_ item: OutboxRow) async throws -> OutboxSendResult {
            let report: Platform.Diagnostics.Report
            do {
                report = try Backend.Coding.decoder.decode(Platform.Diagnostics.Report.self, from: item.payload)
            } catch {
                throw Backend.Failure(.invalidRequest)
            }
            guard report.reportId.lowercased() == item.id else { throw Backend.Failure(.invalidRequest) }
            let receipt = try await client.send(Backend.Endpoints.SendReport(report: report))
            return OutboxSendResult(reference: receipt.reference)
        }
    }
}

extension Backend.Failure.Kind {
    /// How long a spend refusal holds its outbox item: the server's Retry-After (contract 00 §2), else an hour.
    var spendWait: TimeInterval {
        guard case let .spendLimited(retryAfter?) = self else { return 3600 }
        return max(1, TimeInterval(retryAfter.components.seconds))
    }
}

extension Store.Outbox {
    /// What a failure means for the item and the pass (kept beside the sender, out of the actor's body).
    /// A 404 waits for a first-run row (the door may not be deployed yet; the row is idempotent) and is final for the rest.
    static func outcome(of failure: Backend.Failure, operation: Store.OutboxOperation) -> Outcome {
        if failure.kind == .notFound {
            return keepsRetrying(operation) ? .retry : .dead
        }
        return switch failure.kind {
        // an old build (426) gates every door: all wait for the update. A spent day (429) holds only its own item.
        case .offline, .unauthenticated, .sessionRevoked, .updateRequired: .pause
        case .spendLimited: .wait
        case .rateLimited, .upstreamTimeout, .upstreamUnavailable, .internal, .timedOut, .transport: .retry
        case .invalidRequest, .invalidCredentials, .inviteRequired, .suspended, .notFound, .idempotencyMismatch,
             .inviteInvalid, .inviteUsed, .inviteExpired, .decoding, .unknown: .dead
        }
    }
}
