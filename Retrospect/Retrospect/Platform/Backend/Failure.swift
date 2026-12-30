import Foundation

extension Backend {
    /// Why a request failed, in full: one kind per contract 00 code, the invite
    /// codes, and what can go wrong on the phone's side. Platform code (the
    /// session, the outbox, invites) needs these distinctions; screens get the
    /// coarser `Flows.Failure` through `flowFailure`.
    ///
    /// Two failures are equal when their kinds are; `message` is for display.
    struct Failure: Error, Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            case invalidRequest
            case invalidCredentials
            case unauthenticated
            case sessionRevoked
            case inviteRequired
            case suspended
            case notFound
            case idempotencyMismatch
            case updateRequired
            case rateLimited(retryAfter: Duration?)
            case spendLimited(retryAfter: Duration?)
            /// The paywall is on and this person has no live subscription (contract 01 §8): only retro's replies,
            /// asking You and corrections answer it. Never sent again by itself; a plan is what changes the answer.
            case subscriptionRequired
            case upstreamTimeout
            case upstreamUnavailable
            case `internal`
            case inviteInvalid
            case inviteUsed
            case inviteExpired
            /// No connection.
            case offline
            /// The request took longer than the endpoint allows.
            case timedOut
            /// The server answered with a body the app couldn't read.
            case decoding
            /// Any other failure between the phone and the server.
            case transport
            /// A code outside the contract's list. Logged as a kind, never with its text.
            case unknown(code: String)
        }

        let kind: Kind
        /// The server's plain-words message (contract 00 §2), safe to show as is;
        /// nil when the failure didn't come from the server.
        let message: String?
        /// The failure came in the contract's own error body (our server said it), not a bare status from a gateway
        /// in front of it. 24b review M1: only the threads door's own `upstream_unavailable` means "no threads yet".
        let fromServer: Bool
        /// The error code of the contract body this failure was built from; nil when the failure did not come from
        /// one (a bare HTTP status from a wrong host, a transport error). A caller that must tell the contract's
        /// `not_found` from any other 404 reads this.
        private(set) var contractCode: String?
        /// The body's `retryAfterSeconds` (A19). `upstream_timeout` carries one while a reply is still being written,
        /// and its kind has nowhere to keep it.
        private var hinted: Duration?

        /// How long the server asked us to wait before the same request again; nil when it didn't say.
        var retryAfter: Duration? {
            switch kind {
            case let .rateLimited(wait), let .spendLimited(wait): wait ?? hinted
            default: hinted
            }
        }

        init(_ kind: Kind, message: String? = nil, fromServer: Bool = false) {
            self.kind = kind
            self.message = message
            self.fromServer = fromServer
        }

        /// The failure a server error body describes.
        init(_ body: ErrorBody) {
            self.init(Self.kind(code: body.code, retryAfterSeconds: body.retryAfterSeconds), message: body.message, fromServer: true)
            contractCode = body.code
            hinted = body.retryAfterSeconds.map { .seconds($0) }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.kind == rhs.kind
        }

        /// Whether sending the same request again can work. `spendLimited` is
        /// false on purpose: like `rateLimited` it carries a `retryAfter`, but it
        /// means the day's budget is spent, and a screen tells the person rather
        /// than the client trying again. `invalidCredentials` stays false too.
        var isRetryable: Bool {
            switch kind {
            case .rateLimited, .upstreamTimeout, .upstreamUnavailable, .internal, .offline, .timedOut, .transport:
                true
            case .invalidRequest, .invalidCredentials, .unauthenticated, .sessionRevoked, .inviteRequired, .suspended, .notFound,
                 .idempotencyMismatch, .updateRequired, .spendLimited, .subscriptionRequired, .inviteInvalid, .inviteUsed, .inviteExpired,
                 .decoding, .unknown:
                false
            }
        }

        /// What a screen is told. `unauthenticated` reaches a screen only when the
        /// refresh (PL1.5) has already failed, so it reads as signed out.
        var flowFailure: Flows.Failure {
            switch kind {
            // "offline" is the phone's own state: a server that is slow, asleep or unreachable is not it (DS-001)
            case .offline: .network
            case .timedOut, .transport: .unreachable
            case .upstreamTimeout, .upstreamUnavailable, .internal, .decoding: Flows.Failure(.server, message: message)
            case .notFound: Flows.Failure(.notFound, message: message)
            case let .rateLimited(retryAfter): Flows.Failure(.rateLimited(retryAfterSeconds: retryAfter?.wholeSeconds), message: message)
            case let .spendLimited(retryAfter): Flows.Failure(.spendLimited(retryAfterSeconds: retryAfter?.wholeSeconds), message: message)
            case .updateRequired: Flows.Failure(.updateRequired, message: message)
            case .subscriptionRequired: Flows.Failure(.subscriptionRequired, message: message)
            case .unauthenticated, .sessionRevoked: Flows.Failure(.signedOut, message: message)
            case .inviteRequired: Flows.Failure(.inviteRequired, message: message)
            case .suspended: Flows.Failure(.suspended, message: message)
            case .invalidRequest, .idempotencyMismatch: Flows.Failure(.invalid, message: message)
            case .invalidCredentials: Flows.Failure(.invalidCredentials, message: message)
            case .inviteInvalid: Flows.Failure(.inviteInvalid, message: message)
            case .inviteUsed: Flows.Failure(.inviteUsed, message: message)
            case .inviteExpired: Flows.Failure(.inviteExpired, message: message)
            case .unknown: Flows.Failure(.unknown, message: message)
            }
        }

        private static func kind(code: String, retryAfterSeconds: Int?) -> Kind {
            let retryAfter = retryAfterSeconds.map { Duration.seconds($0) }
            switch code {
            case "rate_limited": return .rateLimited(retryAfter: retryAfter)
            case "spend_limited": return .spendLimited(retryAfter: retryAfter)
            default: return codes[code] ?? .unknown(code: code)
            }
        }

        /// Contract 00 §2's codes and §4's invite codes, except the two that carry a retry-after.
        private static let codes: [String: Kind] = [
            "invalid_request": .invalidRequest,
            "invalid_credentials": .invalidCredentials,
            "unauthenticated": .unauthenticated,
            "session_revoked": .sessionRevoked,
            "invite_required": .inviteRequired,
            "suspended": .suspended,
            "not_found": .notFound,
            "idempotency_mismatch": .idempotencyMismatch,
            "update_required": .updateRequired,
            "subscription_required": .subscriptionRequired,
            "upstream_timeout": .upstreamTimeout,
            "upstream_unavailable": .upstreamUnavailable,
            "internal": .internal,
            "invite_invalid": .inviteInvalid,
            "invite_used": .inviteUsed,
            "invite_expired": .inviteExpired,
        ]
    }
}

private extension Duration {
    var wholeSeconds: Int {
        Int(components.seconds)
    }
}

extension Backend.Failure.Kind {
    /// The stable name the store keeps (`entries.failure_code`, `outbox.last_error_code`):
    /// the contract code when the server answered, else the phone-side kind.
    var code: String {
        storedCode.rawValue
    }

    /// The kind for a stored code; nil for a code this build doesn't know. A
    /// retry-after and an unknown server code don't survive the round trip
    /// (they're not stored), so `rateLimited` comes back with no wait and
    /// `unknown` with its own name.
    init?(code: String) {
        guard let stored = Store.FailureCode(rawValue: code), stored != .unknown || code == Store.FailureCode.unknown.rawValue,
              let kind = Self.byStoredCode[stored]
        else { return nil }
        self = kind
    }

    private static let byStoredCode: [Store.FailureCode: Self] = [
        .invalidRequest: .invalidRequest, .invalidCredentials: .invalidCredentials, .unauthenticated: .unauthenticated,
        .sessionRevoked: .sessionRevoked, .inviteRequired: .inviteRequired, .suspended: .suspended, .notFound: .notFound,
        .idempotencyMismatch: .idempotencyMismatch, .updateRequired: .updateRequired, .rateLimited: .rateLimited(retryAfter: nil),
        .spendLimited: .spendLimited(retryAfter: nil), .subscriptionRequired: .subscriptionRequired,
        .upstreamTimeout: .upstreamTimeout, .upstreamUnavailable: .upstreamUnavailable,
        .internal: .internal, .inviteInvalid: .inviteInvalid, .inviteUsed: .inviteUsed, .inviteExpired: .inviteExpired,
        .offline: .offline, .timedOut: .timedOut, .decoding: .decoding, .transport: .transport, .unknown: .unknown(code: "unknown"),
    ]
}
