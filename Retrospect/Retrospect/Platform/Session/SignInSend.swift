import Foundation

extension Session {
    /// How a quiet sign-in ending is named in the log (B.signin-retry): nothing was shown, so the log is the only trace.
    enum QuietEnd: Sendable, Equatable {
        /// The person closed Apple's or Google's sheet.
        case sheetDismissed
        /// The task running the sign-in was cancelled (its screen went away).
        case taskCancelled
        /// A second tap while a sign-in was already running.
        case alreadyRunning
    }

    /// The one way a sign-in door (`/v2/auth/apple`, `/v2/auth/google`) is sent (B.signin-retry, change 24):
    /// wait for the wake, send, and send exactly once more if the first send never got a real answer.
    ///
    /// Why a second send of the same body is safe without an idempotency key: the body carries a one-time
    /// nonce, and the server lets exactly one request per nonce through (`use_nonce`). If the first send
    /// never arrived, the second is the only one processed. If both arrive, one wins and the other is
    /// refused as `invalid_credentials` before any account, Apple-code or session work, so nothing happens
    /// twice. The worst case is the failure the person would have seen with no retry at all.
    @MainActor
    struct SignInSend {
        /// How long the sign-in waits for a wake call that is still out before sending anyway.
        static let wakeLimit: Duration = .seconds(25)
        /// The breath between the first send and the second.
        static let retryPause: Duration = .seconds(1)

        let client: any Backend.Sending
        let provider: Provider
        let wake: ServerWake?
        let log: any Platform.LogSink
        let pause: @Sendable (Duration) async throws -> Void

        /// Only failures where the server never gave a real answer: a timeout, a dropped or failed connection,
        /// or the server (or the proxy in front of it) saying it was not ready. Never a refusal.
        nonisolated static func sendsAgain(after kind: Backend.Failure.Kind) -> Bool {
            switch kind {
            case .timedOut, .offline, .transport, .upstreamTimeout, .upstreamUnavailable: true
            default: false
            }
        }

        func send<E: Backend.Endpoint>(_ endpoint: E) async throws -> E.Response {
            await wake?.settled(within: Self.wakeLimit)
            do {
                return try await client.send(endpoint)
            } catch let failure as Backend.Failure where Self.sendsAgain(after: failure.kind) {
                log.record(.signInRetried(provider: provider, code: failure.kind.storedCode))
                try await pause(Self.retryPause)
                return try await client.send(endpoint)
            }
        }
    }
}
