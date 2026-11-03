import Foundation

extension Backend {
    /// The one thing the app needs from the backend: send a door's endpoint, get its response.
    /// `Backend.Client` is the real one; tests hand in a scripted one (`ScriptedBackend`), so a
    /// repository or the outbox's sender can be driven without a `URLSession`.
    ///
    /// `send` throws only `Backend.Failure`, or `CancellationError` when the calling task was
    /// cancelled (the house shape: a thrown failure, not a returned `Result`, so every caller
    /// keeps the `try await` it already has).
    protocol Sending: Sendable {
        func send<E: Endpoint>(_ endpoint: E) async throws -> E.Response
    }
}
