import Foundation
@testable import Retrospect

/// Stands in for `Backend.Client` behind `Backend.Sending`: answers each endpoint type from a script,
/// remembers every endpoint it was sent, and can hold a type's answers behind a `Gate` until a test
/// lets them go. The outbox-level `ScriptedSender` scripts one layer up (rows, not endpoints).
///
/// Like the client, `send` throws `Backend.Failure`, or `CancellationError` when the calling task
/// was cancelled: before the send (then nothing is recorded, as nothing reaches the wire), while it
/// waits on a gate, or between the gate opening and the answer. Each send takes the next answer of
/// its type the moment it arrives, so several gated sends released together are answered in send
/// order, and a cancelled send has used its answer up (the server did answer; nobody listened).
/// An endpoint type with nothing scripted is answered with `Backend.Failure(.internal)` naming the
/// type, never a crash.
final class ScriptedBackend: Backend.Sending, @unchecked Sendable {
    private let lock = NSLock()
    /// Per endpoint type, the answers still to give, in order (`Result<E.Response, Backend.Failure>` boxed).
    private var scripts: [ObjectIdentifier: [Any]] = [:]
    /// Per endpoint type, the gate every send of that type waits on before it is answered.
    private var gates: [ObjectIdentifier: Gate] = [:]
    private var recorded: [any Backend.Endpoint] = []

    init() {}

    /// Every endpoint sent, in order, whatever it was answered with.
    var sent: [any Backend.Endpoint] {
        lock.withLock { recorded }
    }

    /// The endpoints of one type sent, in order.
    func sent<E: Backend.Endpoint>(_: E.Type) -> [E] {
        lock.withLock { recorded.compactMap { $0 as? E } }
    }

    /// Answers for `type`, in order; a send after the queue runs out is refused with `Backend.Failure(.internal)`.
    /// Scripting a type again replaces what was left of its queue.
    func script<E: Backend.Endpoint>(_: E.Type, _ outcomes: [Result<E.Response, Backend.Failure>]) {
        lock.withLock { scripts[ObjectIdentifier(E.self)] = outcomes }
    }

    /// Every send of `type` waits on `gate` before it is answered; nil lets them through again.
    func hold<E: Backend.Endpoint>(_: E.Type, behind gate: Gate?) {
        lock.withLock { gates[ObjectIdentifier(E.self)] = gate }
    }

    func send<E: Backend.Endpoint>(_ endpoint: E) async throws -> E.Response {
        try Task.checkCancellation()
        let key = ObjectIdentifier(E.self)
        let (gate, next): (Gate?, Result<E.Response, Backend.Failure>?) = lock.withLock {
            recorded.append(endpoint)
            guard var queue = scripts[key], !queue.isEmpty else { return (gates[key], nil) }
            let first = queue.removeFirst()
            scripts[key] = queue
            return (gates[key], first as? Result<E.Response, Backend.Failure>)
        }
        if let gate {
            try await gate.wait()
            try Task.checkCancellation()
        }
        guard let next else {
            throw Backend.Failure(.internal, message: "ScriptedBackend: nothing scripted for \(E.self)")
        }
        return try next.get()
    }
}
