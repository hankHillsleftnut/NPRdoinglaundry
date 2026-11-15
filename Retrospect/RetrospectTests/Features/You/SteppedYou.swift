import Foundation
@testable import Retrospect

/// A You seam whose answers the test hands back one at a time, in any order (stale-answer races).
@MainActor
final class SteppedYou: YouData {
    private var pending: [CheckedContinuation<Result<Flows.Answer, Flows.Failure>, Never>?] = []

    private(set) var questions: [String] = []
    private(set) var cancelled = 0
    var calls: Int {
        pending.count
    }

    func ask(_ question: String) async -> Result<Flows.Answer, Flows.Failure> {
        questions.append(question)
        let result = await withCheckedContinuation { pending.append($0) }
        if Task.isCancelled {
            cancelled += 1
        }
        return result
    }

    /// Yields until `count` questions are waiting.
    func waitForPending(_ count: Int) async {
        while pending.count < count {
            await Task.yield()
        }
    }

    /// Answers the question asked at `index` (0 = the first asked).
    func reply(at index: Int, _ answer: Flows.Answer) {
        pending[index]?.resume(returning: .success(answer))
        pending[index] = nil
    }

    func fail(at index: Int, _ failure: Flows.Failure) {
        pending[index]?.resume(returning: .failure(failure))
        pending[index] = nil
    }

    func atRest() async -> Flows.YouState<Flows.YouAtRest> {
        .content(Flows.YouAtRest(questionAbout: nil))
    }

    func whatIKnow() async -> Flows.YouState<Flows.WhatIKnow> {
        .content(Flows.WhatIKnow(changedThisWeek: nil, areas: []))
    }

    func source(kind _: String, id _: String) async -> Flows.YouState<Flows.SourceEntry> {
        .failed(.gone)
    }

    func node(_: Flows.NodeRef) async -> Flows.YouState<Flows.Node> {
        .failed(.gone)
    }

    func answer(_: Flows.NodeAnswer, node _: String) async -> Bool { true }
}
