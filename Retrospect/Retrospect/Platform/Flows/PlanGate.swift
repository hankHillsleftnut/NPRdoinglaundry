//
//  PlanGate.swift
//  PW.everyone (contract 01 §8): with the paywall on, a reply from retro and asking You need a plan; the server
//  answers `subscription_required` and nothing else changes. Writing, reading, settings and deleting stay open.
//  This is the one place that says "show the plans": raised only by something the person just did themselves (a
//  message they sent got no reply, a question they asked got no answer, or they tapped the quiet line), never by
//  background work (a look at the threads, a refresh). The plans rise over what they were doing and can be
//  closed; their words are kept. When a plan is confirmed, what was refused is asked again.
//
import Foundation
import Observation

extension Flows {
    @MainActor @Observable
    final class PlanGate {
        /// What the person was doing when a plan was needed: it picks the page's headline and who presents it.
        enum Reason: String, Hashable, Sendable, CaseIterable {
            /// A message they sent in the journal got no reply.
            case reply
            /// A question they asked You got no answer.
            case asking
        }

        /// The plans are up, and why; nil when they are not.
        private(set) var raised: Reason?
        /// Counts the plans confirmed here (bought or restored), so a page can ask again what was refused.
        private(set) var unlocks = 0

        @ObservationIgnored private var retries: [() -> Void] = []

        init() {}

        /// The person's own action was refused for want of a plan, or they tapped the quiet line: the plans rise.
        /// A second raise while they are up changes nothing.
        func raise(_ reason: Reason) {
            guard raised == nil else { return }
            raised = reason
        }

        /// The person closed the plans. Nothing is lost and nothing is asked again.
        func close() {
            raised = nil
        }

        /// The server confirmed a plan (bought or restored): the plans close, and what was refused is asked again.
        func unlocked() {
            raised = nil
            unlocks += 1
            retries.forEach { $0() }
        }

        /// What to ask again once a plan is confirmed (retro's reply to a message that got none).
        func whenUnlocked(_ retry: @escaping () -> Void) {
            retries.append(retry)
        }
    }
}

extension Flows.PlanGate.Reason {
    /// The plans page's headline over what the person was doing.
    var headline: String {
        switch self {
        case .reply: "retro replies with a plan."
        case .asking: "retro answers with a plan."
        }
    }

    /// The line under it: nothing of theirs is behind the page.
    var line: String {
        "everything you wrote is still here."
    }

    /// The quiet line where the reply or the answer would be.
    var quietLine: String {
        headline
    }

    /// The words that open the plans from the quiet line.
    static let seePlans = "see the plans"

    /// Every line said about plans outside the paywall itself (tests read them).
    static var allLines: [String] {
        allCases.flatMap { [$0.headline, $0.line, $0.quietLine] } + [seePlans]
    }
}
