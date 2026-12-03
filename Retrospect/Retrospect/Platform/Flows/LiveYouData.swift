// Person-scoped You reads and submitted searches; closing discards every late response.
import Foundation
import Observation

@MainActor
@Observable
final class LiveYouData: YouData {
    private(set) var restState: Flows.YouState<Flows.YouAtRest> = .loading
    private(set) var understandingState: Flows.YouState<Flows.WhatIKnow> = .loading
    @ObservationIgnored private let repository: any Platform.Repositories.YouReading
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var generation: [String: Int] = [:]
    @ObservationIgnored private var nodes: [Flows.NodeRef: Flows.YouState<Flows.Node>] = [:]
    /// The claim a requested node stands for (the node's own `ref`): the verdict door and its queued rows are by claim.
    @ObservationIgnored private var claims: [Flows.NodeRef: Flows.NodeRef] = [:]
    @ObservationIgnored private var sources: [Flows.NodeRef: Flows.YouState<Flows.SourceEntry>] = [:]
    /// Nodes whose kept state may predate the door hearing the person's word (a kept copy, a read begun before the word
    /// was delivered, or anything shown when the word was given): a delivered word is laid over them as a queued one is.
    @ObservationIgnored private var mayPredateVerdict: Set<Flows.NodeRef> = []
    /// Moves on every word the person gives here, by claim, so a read of that claim on its way when one is given knows it
    /// may predate it (a word on another claim says nothing about this read; CodeRabbit on #391).
    @ObservationIgnored private var wordsGiven: [String: Int] = [:]

    @ObservationIgnored private let outbox: Store.Outbox

    init(repository: any Platform.Repositories.YouReading, outbox: Store.Outbox, now: @escaping @Sendable () -> Date = { Date() }) {
        self.repository = repository
        self.outbox = outbox
        self.now = now
    }

    var isStopped: Bool {
        stopped
    }

    /// The newest look at rest got no answer from the server (`.unreachable`): what is shown may be old, so the look is still owed.
    @ObservationIgnored private(set) var wentUnanswered = false

    var heldAtRest: Flows.YouAtRest? {
        stopped ? nil : restState.value
    }

    var heldWhatIKnow: Flows.WhatIKnow? {
        stopped ? nil : understandingState.value
    }

    @ObservationIgnored private var searches: [UUID: Task<Backend.You.Search, any Error>] = [:]

    func stop() async {
        stopped = true
        for task in searches.values {
            task.cancel()
        }
        searches = [:]
        generation = [:]
        restState = .loading
        wentUnanswered = false
        understandingState = .loading
        understandingOut = false
        releaseUnderstandingWaiters()
        nodes = [:]
        claims = [:]
        mayPredateVerdict = []
        wordsGiven = [:]
        sources = [:]
        await repository.close()
    }

    private func begin(_ key: String) -> Int {
        let next = (generation[key] ?? 0) + 1
        generation[key] = next
        return next
    }

    private func newest(_ request: Int, _ key: String) -> Bool {
        !stopped && !Task.isCancelled && generation[key] == request
    }

    /// The one reading of a thrown error: the client's failure as the screens name it, or a seam's own.
    private static func flowFailure(_ error: any Error) -> Flows.Failure {
        (error as? Backend.Failure)?.flowFailure ?? (error as? Flows.Failure) ?? .unknown
    }

    private static func failed<T>(_ error: any Error, keeping state: Flows.YouState<T>, resource: Bool = false) -> Flows.YouState<T> {
        let failure = flowFailure(error)
        if resource, failure.kind == .notFound {
            return .failed(.gone)
        }
        if failure.isOffline {
            return .offline(state.value)
        }
        if let shown = state.value {
            return .content(shown)
        }
        return .failed(failure)
    }

    func atRest() async -> Flows.YouState<Flows.YouAtRest> {
        guard !stopped else { return .loading }
        let mine = begin("rest")
        if case .loading = restState, let kept = await repository.lastAtRest(), newest(mine, "rest") {
            restState = .content(kept)
        }
        guard newest(mine, "rest") else { return restState }
        do {
            let value = try await repository.atRest()
            if newest(mine, "rest") {
                restState = .content(value)
                wentUnanswered = false
            }
        } catch is CancellationError {
            // Cancellation changes nothing.
        } catch {
            if newest(mine, "rest") {
                wentUnanswered = Self.flowFailure(error).kind == .unreachable
                restState = Self.failed(error, keeping: restState)
            }
        }
        return restState
    }

    /// The newest read of the areas is still out, and the older reads waiting for what it brings (#399).
    @ObservationIgnored private var understandingOut = false
    @ObservationIgnored private var understandingWaiters: [CheckedContinuation<Void, Never>] = []

    /// YO-5 and the map's labels both read the areas. The newest read still wins; an older one that
    /// overlaps it answers with what the newest brought, never with the `.loading` it was passed by.
    func whatIKnow() async -> Flows.YouState<Flows.WhatIKnow> {
        guard !stopped else { return .loading }
        let mine = begin("understanding")
        understandingOut = true
        await readUnderstanding(mine)
        guard generation["understanding"] != mine else {
            understandingOut = false
            releaseUnderstandingWaiters()
            return understandingState
        }
        // checked again on every wake: when the newest read was cancelled, every waiter wakes at once, the
        // first reads again, and the rest wait for that read, never answering "loading" while it is out
        while understandingOut, !stopped {
            await withCheckedContinuation { understandingWaiters.append($0) }
        }
        // the read that passed this one was cancelled and brought nothing: read again, not "loading" for good
        if case .loading = understandingState, !stopped, !Task.isCancelled {
            return await whatIKnow()
        }
        return understandingState
    }

    /// Reads parked on the newest one (tests only).
    var understandingWaiting: Int {
        understandingWaiters.count
    }

    private func releaseUnderstandingWaiters() {
        let waiters = understandingWaiters
        understandingWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func readUnderstanding(_ mine: Int) async {
        if case .loading = understandingState, let kept = await repository.lastUnderstanding(), newest(mine, "understanding") {
            understandingState = .content(Flows.YouWords.understanding(kept))
        }
        guard newest(mine, "understanding") else { return }
        do {
            let value = try await repository.understanding()
            if newest(mine, "understanding") {
                understandingState = .content(Flows.YouWords.understanding(value))
            }
        } catch is CancellationError {
            // Cancellation changes nothing.
        } catch {
            if newest(mine, "understanding") {
                understandingState = Self.failed(error, keeping: understandingState)
            }
        }
    }

    func refresh() async {
        guard !stopped else { return }
        _ = await atRest()
        _ = await whatIKnow()
    }

    func node(_ ref: Flows.NodeRef) async -> Flows.YouState<Flows.Node> {
        guard !stopped else { return .loading }
        let key = "node:" + ref.kind + ":" + ref.id
        let mine = begin(key)
        // what the person had said when this read began: the server may answer from before a word it hadn't heard yet
        let (queuedAtStart, deliveredAtStart, givenAtStart) = (outbox.queuedVerdicts(), outbox.deliveredVerdicts(), wordsGiven)
        if nodes[ref] == nil, let kept = await repository.lastNode(ref), newest(mine, key) {
            nodes[ref] = .content(Flows.YouWords.node(kept, now: now()))
            mayPredateVerdict.insert(ref)
        }
        guard newest(mine, key) else { return merged(nodes[ref] ?? .loading, ref) }
        do {
            let value = try await repository.node(ref)
            if newest(mine, key) {
                let shown = Flows.YouWords.node(value, now: now())
                nodes[ref] = .content(shown)
                let claim = Store.Outbox.claim(shown.ref)
                let predates = givenAtStart[claim] != wordsGiven[claim] || queuedAtStart[claim] != nil
                    || deliveredAtStart[claim] != outbox.deliveredVerdicts()[claim]
                if predates {
                    mayPredateVerdict.insert(ref)
                } else {
                    mayPredateVerdict.remove(ref)
                }
            }
        } catch is CancellationError {
            // Cancellation changes nothing.
        } catch {
            if newest(mine, key) {
                nodes[ref] = Self.failed(error, keeping: nodes[ref] ?? .loading, resource: true)
            }
        }
        return merged(nodes[ref] ?? .loading, ref)
    }

    /// A node with the person's queued word on it, until the server's own read agrees. Once a "not right" has been
    /// delivered, the claim's `not_found` (or an offline kept copy) still reads as the person's own word, not as gone.
    private func merged(_ state: Flows.YouState<Flows.Node>, _ ref: Flows.NodeRef) -> Flows.YouState<Flows.Node> {
        if let claim = state.value?.ref {
            claims[ref] = claim
        }
        let claim = Store.Outbox.claim(claims[ref] ?? ref)
        if let queued = outbox.queuedVerdicts()[claim] {
            return Platform.Repositories.You.merging(state, verdict: queued)
        }
        let delivered = outbox.deliveredVerdicts()[claim]
        if delivered != nil, mayPredateVerdict.contains(ref) {
            // read before the door heard the word: the word stands over it until a read begun after delivery
            return Platform.Repositories.You.merging(state, verdict: delivered)
        }
        return Platform.Repositories.You.delivered(state, verdict: delivered)
    }

    func source(kind: String, id: String) async -> Flows.YouState<Flows.SourceEntry> {
        guard !stopped else { return .loading }
        let ref = Flows.NodeRef(kind: kind, id: id)
        let key = "source:" + kind + ":" + id
        let mine = begin(key)
        if sources[ref] == nil, let kept = await repository.lastSource(kind: kind, id: id), newest(mine, key) {
            sources[ref] = .content(Flows.YouWords.source(kept))
        }
        guard newest(mine, key) else { return sources[ref] ?? .loading }
        do {
            let value = try await repository.source(kind: kind, id: id)
            if newest(mine, key) {
                sources[ref] = .content(Flows.YouWords.source(value))
            }
        } catch is CancellationError {
            // Cancellation changes nothing.
        } catch {
            if newest(mine, key) {
                sources[ref] = Self.failed(error, keeping: sources[ref] ?? .loading, resource: true)
            }
        }
        return sources[ref] ?? .loading
    }

    func ask(_ question: String) async -> Result<Flows.Answer, Flows.Failure> {
        let query = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stopped, !Task.isCancelled else { return .failure(.signedOut) }
        guard !query.isEmpty else { return .failure(.invalid) }
        guard query.count <= 200 else { return .failure(.tooLong) }
        let id = UUID()
        let repository = repository
        let task = Task { try await repository.search(.init(query: query, clientSearchId: id)) }
        searches[id] = task
        defer { searches[id] = nil }
        do {
            let value = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard !stopped, !Task.isCancelled else { return .failure(.signedOut) }
            return .success(Flows.YouWords.search(value))
        } catch is CancellationError {
            // The model drops this sentinel, including after the person's stack closes.
            return .failure(.signedOut)
        } catch {
            guard !stopped, !Task.isCancelled else { return .failure(.signedOut) }
            if let failure = error as? Backend.Failure {
                if failure.kind == .timedOut {
                    return .failure(.server)
                }
                return .failure(failure.flowFailure)
            }
            return .failure((error as? Flows.Failure) ?? .server)
        }
    }

    /// The fast list, alongside the search. Any failure is nil: the page keeps its staged words, and the
    /// search itself says what went wrong, if anything did.
    func found(_ question: String) async -> [Flows.SourceResult]? {
        let query = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stopped, !Task.isCancelled, !query.isEmpty, query.count <= 200, let value = try? await repository.found(.init(
            query: query,
            clientSearchId: UUID()
        )), !stopped, !Task.isCancelled else { return nil }
        return Flows.YouWords.found(value)
    }

    /// Queues the person's word on a belief this seam has read (the outbox sends it, offline or not). The kept node stays the
    /// server's; the word is merged over it when read. False when nothing was queued.
    @discardableResult
    func answer(_ answer: Flows.NodeAnswer, node id: String) async -> Bool {
        guard !stopped, let ref = nodes.keys.first(where: { nodes[$0]?.value?.id == id }), let claim = nodes[ref]?.value?.ref else { return false }
        claims[ref] = claim
        // what is shown now, under any ref of this claim, predates the word; a read on its way learns it from `wordsGiven`
        wordsGiven[Store.Outbox.claim(claim), default: 0] += 1
        for (shown, state) in nodes where state.value?.ref == claim {
            mayPredateVerdict.insert(shown)
        }
        do {
            try await outbox.enqueueVerdict(ref: claim, verdict: answer)
            return true
        } catch {
            return false
        }
    }
}
