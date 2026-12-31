//
//  SamplePaywall.swift
//  PW.paywall: ON-12 on sample data. Paper's prices (22MO-0 "$24.99", 22ML-0 "$239.99", 22MJ-0
//  "save 20%"; DECISIONS 7). The plan buttons are dummies (founder, 26 Oct night): `choose` answers
//  `.subscribed` at once, charges nothing, asks nothing of Apple, keeps nothing.
//
#if DEBUG
import Foundation

/// The launcher's ON-12 states (`-Screen first-run -State paywall|paywall-still|paywall-nudge`).
enum PaywallScenario: String, CaseIterable {
    /// The paywall as the flow shows it after the tease.
    case paywall
    /// The same frame, held for the 1:1 comparison with Paper (nothing leaves the page).
    case paywallStill = "paywall-still"
    /// The still, with play pressed on a script: once, then three quick (the nudge film for the founder).
    case paywallNudge = "paywall-nudge"

    /// The waits before each scripted play in `paywall-nudge`.
    static let nudgeFilm: [Duration] = [.seconds(2), .seconds(2), .milliseconds(300), .milliseconds(300)]
}

@MainActor
final class SamplePaywall: Flows.Paywall {
    static let offer = Flows.Offer(
        monthly: Flows.Plan(id: "sample.monthly", displayPrice: "$24.99", period: .month),
        yearly: Flows.Plan(id: "sample.yearly", displayPrice: "$239.99", period: .year),
        savingPercent: 20
    )

    /// How many plans were chosen (tests only read it; nothing is kept between launches).
    private(set) var choices = 0
    /// What a choice answers: `.subscribed` in the flow; `.cancelled` for the held launcher states, so a
    /// stray tap during the 1:1 comparison or the nudge film keeps the plans on screen.
    private let answer: Flows.Purchase

    init(answer: Flows.Purchase = .subscribed) {
        self.answer = answer
    }

    func offer() async -> Result<Flows.Offer, Flows.Failure> {
        .success(Self.offer)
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
