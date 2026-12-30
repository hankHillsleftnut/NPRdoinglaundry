//
//  PaywallWords.swift
//  PW.purchase: every line the paywall says beyond Paper's own, apart from the view so each can be tested.
//  Lowercase, plain, short. An amount is always the store's display price, handed in: none is typed here.
//
import Foundation

enum PaywallWords {
    static let loadingPlans = "loading the plans"
    /// The one way past the page without a plan, offered only when the plans can't be loaded.
    static let carryOn = "carry on without a plan for now"

    static func loadFailedLine(_ failure: Flows.Failure) -> String {
        failure.isOffline ? "you're offline. the plans need a connection." : "the plans didn't load."
    }

    static func busyLine(_ busy: PaywallModel.Busy) -> String {
        switch busy {
        case .buying: "one moment"
        case .confirming: "checking"
        case .restoring: "restoring"
        }
    }

    /// "one month", "7 days": a trial's length in words.
    static func trialWords(_ trial: Flows.Plan.Trial) -> String {
        trial.count == 1 ? "one \(trial.unit.rawValue)" : "\(trial.count) \(trial.unit.rawValue)s"
    }

    /// What is charged and when, in full, for a plan whose trial this person can still have; nil otherwise.
    /// The amount is the store's own and sits in the same line, at the same size, as the word "free".
    static func trialLine(_ plan: Flows.Plan) -> String? {
        guard let trial = plan.offeredTrial else { return nil }
        return "\(trialWords(trial)) free, then \(plan.displayPrice) a \(plan.period.rawValue). cancel anytime in settings."
    }

    /// Plans renew until cancelled; where to cancel is said once (the trial line says it when there is one).
    static func renewLine(afterTrialLine: Bool) -> String {
        afterTrialLine ? "plans renew automatically until you cancel." : "plans renew automatically. cancel anytime in settings."
    }

    /// The lines under the plans: each offered trial (the yearly plan's first), then the renewal line.
    static func terms(for offer: Flows.Offer) -> [String] {
        let trials = [offer.yearly, offer.monthly].compactMap(trialLine)
        return trials + [renewLine(afterTrialLine: !trials.isEmpty)]
    }
}
