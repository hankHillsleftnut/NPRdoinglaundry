import Foundation
@testable import Retrospect

/// Stands in for the client: answers each send from a script, remembers
/// every send it saw, and can hold a send open until a test lets it go.
final class ScriptedSender: Store.OutboxSending, @unchecked Sendable {
    struct Send: Equatable {
        let id: String
        let payload: Data
        let attempts: Int
    }

    private let lock = NSLock()
    private var scripts: [String: [Result<Store.OutboxSendResult, Backend.Failure>]] = [:]
    private var sendsSeen: [Send] = []
    private var inFlight = 0
    private var mostInFlight = 0
    /// Called with the row while it's being sent, before the answer.
    var inspect: (@Sendable (Store.OutboxRow) -> Void)?
    /// Every send waits here until the gate opens.
    var gate: Gate?

    var sends: [Send] {
        lock.withLock { sendsSeen }
    }

    /// The most sends that were ever open at once.
    var peakConcurrency: Int {
        lock.withLock { mostInFlight }
    }

    /// Answers for `id`, in order; after the script runs out, success.
    func script(_ id: String, _ outcomes: [Result<Store.OutboxSendResult, Backend.Failure>]) {
        lock.withLock { scripts[id] = outcomes }
    }

    func send(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
        lock.withLock {
            sendsSeen.append(Send(id: item.id, payload: item.payload, attempts: item.attempts))
            inFlight += 1
            mostInFlight = max(mostInFlight, inFlight)
        }
        defer { lock.withLock { inFlight -= 1 } }
        inspect?(item)
        if let gate {
            try await gate.wait()
        }
        let next: Result<Store.OutboxSendResult, Backend.Failure>? = lock.withLock {
            guard var queue = scripts[item.id], !queue.isEmpty else { return nil }
            let first = queue.removeFirst()
            scripts[item.id] = queue
            return first
        }
        return try (next ?? .success(Store.OutboxSendResult(serverID: "server-\(item.id)", reading: .waiting))).get()
    }
}

/// A door tests open by hand. Waiting on a closed gate suspends; cancelling a waiting task throws
/// `CancellationError` in that task only, the other waiters keep waiting. A cancel that lands
/// anywhere during `wait` is seen: the waiter is registered and the task's cancellation checked
/// under one lock, which the cancellation handler also takes.
final class Gate: @unchecked Sendable {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var opened = false
    private var waiters: [Waiter] = []

    init() {}

    var waiting: Int {
        lock.withLock { waiters.count }
    }

    func open() {
        let resumed: [Waiter] = lock.withLock {
            opened = true
            defer { waiters = [] }
            return waiters
        }
        resumed.forEach { $0.continuation.resume() }
    }

    func wait() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let now: Result<Void, any Error>? = lock.withLock {
                    if opened {
                        return .success(())
                    }
                    if Task.isCancelled {
                        return .failure(CancellationError())
                    }
                    waiters.append(Waiter(id: id, continuation: continuation))
                    return nil
                }
                if let now {
                    continuation.resume(with: now)
                }
            }
        } onCancel: {
            let cancelled: Waiter? = lock.withLock {
                guard let index = waiters.firstIndex(where: { $0.id == id }) else { return nil }
                return waiters.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }
}
