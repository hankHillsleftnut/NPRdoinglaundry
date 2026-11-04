//
//  FixedPricePaywall.swift
//  FR.b6.paywall: the release paywall provider. Fixed prices that charge nothing (founder P-2): no StoreKit,
//  no network, nothing kept. PW.purchase replaces the three literals below with the store's display price.
//
import Foundation

final class FixedPricePaywall: Flows.Paywall {
    func offer() async -> Result<Flows.Offer, Flows.Failure> {
        .success(Flows.Offer(
            monthly: Flows.Plan(id: "month", displayPrice: "$24.99", period: .month),
            yearly: Flows.Plan(id: "year", displayPrice: "$239.99", period: .year),
            saving: "save 20%"
        ))
    }

    /// Either plan moves on at once; nothing is charged, sent or kept.
    func choose(_ plan: Flows.Plan) async -> Flows.Purchase {
        .subscribed
    }
}
