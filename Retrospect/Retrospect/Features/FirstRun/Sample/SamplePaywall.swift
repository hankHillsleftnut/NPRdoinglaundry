//
//  SamplePaywall.swift
//  PW.paywall: ON-12 on sample data. Paper's prices (22MO-0 "$24.99", 22ML-0 "$239.99", 22MJ-0
//  "save 20%"; DECISIONS 7). Nothing here is real: `choose` answers what the scenario says at once, charges
//  nothing, asks nothing of Apple, keeps nothing. DEBUG only; the app's provider is `LivePaywall`.
//
#if DEBUG
import Foundation

/// The launcher's ON-12 states (`-Screen first-run -State paywall|paywall-still|paywall-nudge`, and one held
/// frame for each state a real purchase adds: `paywall-loading|paywall-load-failed|paywall-no-trial|
/// paywall-pending|paywall-other-account|paywall-unconfirmed|paywall-failed|paywall-nothing-to-restore`, and
/// `paywall-over-reply|paywall-over-asking`: the plans as a sheet over a page, PW.everyone).
enum PaywallScenario: String, CaseIterable {
    /// The paywall as the flow shows it after the tease.
    case paywall
    /// The same frame, held for the 1:1 comparison with Paper (nothing leaves the page).
    case paywallStill = "paywall-still"
    /// The still, with play pressed on a script: once, then three quick (the nudge film for the founder).
    case paywallNudge = "paywall-nudge"
    /// The plans haven't come yet: two quiet pills hold their place.
    case loading = "paywall-loading"
    /// The plans didn't load: why, "try again", and the way on.
    case loadFailed = "paywall-load-failed"
    /// A person who has had their trial: no trial line, only that plans renew.
    case noTrial = "paywall-no-trial"
    /// The yearly plan was tapped and is waiting for approval (Ask to Buy).
    case pending = "paywall-pending"
    /// The yearly plan was tapped and the purchase belongs to another account.
    case otherAccount = "paywall-other-account"
    /// The yearly plan was tapped; Apple took it and the server hasn't confirmed it.
    case unconfirmed = "paywall-unconfirmed"
    /// The yearly plan was tapped and it didn't go through.
    case failed = "paywall-failed"
    /// Restore was tapped and this Apple ID has nothing.
    case nothingToRestore = "paywall-nothing-to-restore"
    /// PW.everyone: the plans risen as a sheet over a page, after a message that needs a plan for its reply.
    case overReply = "paywall-over-reply"
    /// PW.everyone: the same, after a question to You that needs a plan for its answer.
    case overAsking = "paywall-over-asking"

    /// The waits before each scripted play in `paywall-nudge`.
    static let nudgeFilm: [Duration] = [.seconds(2), .seconds(2), .milliseconds(300), .milliseconds(300)]

    /// What the sample store has for this state.
    var plans: SamplePaywall.Plans {
        switch self {
        case .loading: .never
        case .loadFailed: .fails
        case .noTrial: .noTrial
        default: .paper
        }
    }

    /// What a tap on a plan answers. The held states answer "cancelled", so a stray tap keeps the plans on screen.
    var answer: Flows.Purchase {
        switch self {
        case .paywall: .subscribed
        case .pending: .pending
        case .otherAccount: .otherAccount
        case .unconfirmed: .unconfirmed(Flows.Failure(.unreachable))
        case .failed: .failed(Flows.Failure(.server))
        default: .cancelled
        }
    }

    /// PW.everyone: why the plans rose, for the two states that show them as a sheet over a page.
    var over: Flows.PlanGate.Reason? {
        switch self {
        case .overReply: .reply
        case .overAsking: .asking
        default: nil
        }
    }

    /// The launcher taps the yearly plan once the page is up, so the state's line is on its frame.
    var tapsYearly: Bool {
        switch self {
        case .pending, .otherAccount, .unconfirmed, .failed: true
        default: false
        }
    }
}

@MainActor
final class SamplePaywall: Flows.Paywall {
    /// What the sample store answers when asked for the plans.
    enum Plans {
        /// Paper's two plans; the yearly one with a month free this person can still have.
        case paper
        /// The same plans for a person who has had their trial.
        case noTrial
        case fails
        /// The store never answers (the loading frame).
        case never
    }

    static let offer = offer(trialEligible: true)

    static func offer(trialEligible: Bool) -> Flows.Offer {
        Flows.Offer(
            monthly: Flows.Plan(id: "sample.monthly", displayPrice: "$24.99", period: .month),
            yearly: Flows.Plan(
                id: "sample.yearly", displayPrice: "$239.99", period: .year,
                trial: Flows.Plan.Trial(count: 1, unit: .month), trialEligible: trialEligible
            ),
            savingPercent: 20
        )
    }

    /// How many plans were chosen (tests only read it; nothing is kept between launches).
    private(set) var choices = 0
    /// What a choice answers: `.subscribed` in the flow; `.cancelled` for the held launcher states, so a
    /// stray tap during the 1:1 comparison or the nudge film keeps the plans on screen.
    private let answer: Flows.Purchase
    private let plans: Plans

    init(answer: Flows.Purchase = .subscribed, plans: Plans = .paper) {
        self.answer = answer
        self.plans = plans
    }

    func offer() async -> Result<Flows.Offer, Flows.Failure> {
        switch plans {
        case .paper: return .success(Self.offer)
        case .noTrial: return .success(Self.offer(trialEligible: false))
        case .fails: return .failure(Flows.Failure(.unreachable))
        case .never:
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
            }
            return .failure(Flows.Failure(.unreachable))
        }
    }

    func choose(_: Flows.Plan) async -> Flows.Purchase {
        choices += 1
        return answer
    }

    func confirm() async -> Flows.Purchase {
        answer
    }

    /// The sample has nothing to restore and asks nobody.
    func restore() async -> Flows.Restore {
        .nothing
    }

    func entitlement() async -> Result<Flows.Entitlement, Flows.Failure> {
        .success(Flows.Entitlement(required: true, active: false))
    }
}
#endif
