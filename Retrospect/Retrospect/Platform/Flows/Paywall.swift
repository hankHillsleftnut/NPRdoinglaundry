//
//  Paywall.swift
//  PW.paywall (ON-12): the seam the paywall and settings' subscription rows read. The page shows the plans this
//  returns and reports which one was chosen. The live provider is `LivePaywall` (StoreKit 2 behind
//  `Platform.Billing.Purchasing`, an appAccountToken on every purchase, and the server's answer before anything
//  unlocks: contract 01 §8); the sample answers in DEBUG (Features/FirstRun/Sample/SamplePaywall).
//  Prices are the store's display strings (`Product.displayPrice`): never literals in a view, and the yearly
//  saving is worked out from the two real prices.
//
import Foundation
import Observation

extension Flows {
    /// TestFlight audit H1 (F626, 3 Dec): the first run shows no paywall until real purchases land (StoreKit 2,
    /// PW.purchase). A page with prices that charge nothing is rejected by Beta App Review (3.1.1, 2.1) and makes
    /// testers think they paid, so the run ends after the tease instead. The live provider is here now; the page
    /// and the server's switch that replaces this come next (Paywall 3 and 4).
    static let paywallInFirstRun = false

    /// One plan as the paywall shows it.
    struct Plan: Hashable, Sendable, Identifiable {
        enum Period: String, Hashable, Sendable {
            case month
            case year
        }

        /// How long a free trial lasts ("one month").
        struct Trial: Hashable, Sendable {
            enum Unit: String, Hashable, Sendable {
                case day, week, month, year
            }

            let count: Int
            let unit: Unit
        }

        let id: String
        /// The price for one period as the store words it ("$19.99").
        let displayPrice: String
        /// The same price as a number, in the store's currency: only for working out the yearly saving.
        let price: Decimal
        let period: Period
        /// The free trial the store offers on this plan (its introductory offer), if any.
        let trial: Trial?
        /// Whether this person can still have it (`isEligibleForIntroOffer`): once per subscription group.
        let trialEligible: Bool

        init(id: String, displayPrice: String, price: Decimal = 0, period: Period, trial: Trial? = nil, trialEligible: Bool = false) {
            self.id = id
            self.displayPrice = displayPrice
            self.price = price
            self.period = period
            self.trial = trial
            self.trialEligible = trialEligible
        }

        /// The trial this person would get by choosing the plan now; nil when there is none for them.
        var offeredTrial: Trial? {
            trialEligible ? trial : nil
        }
    }

    /// What the paywall offers: the two plans, and how much a year of the yearly plan saves against twelve months
    /// of the monthly one (a whole percent, rounded down; nil when it saves nothing).
    struct Offer: Hashable, Sendable {
        let monthly: Plan
        let yearly: Plan
        let savingPercent: Int?

        /// "save 16%", for the badge on the yearly plan.
        var saving: String? {
            savingPercent.map { "save \($0)%" }
        }
    }

    /// The answer to a chosen plan. Only `subscribed` unlocks anything, and only the server says it.
    enum Purchase: Hashable, Sendable {
        /// Apple took the purchase and the server confirmed it for this account.
        case subscribed
        /// The person closed Apple's sheet: nothing is said.
        case cancelled
        /// Waiting on someone else's approval (Ask to Buy): nothing is unlocked until it comes.
        case pending
        /// The purchase belongs to another Retrospect account: nothing is unlocked here.
        case otherAccount
        /// Apple took the purchase but the server hasn't confirmed it yet; `confirm()` sends it again.
        case unconfirmed(Failure)
        case failed(Failure)
    }

    /// What "restore purchases" came to.
    enum Restore: Hashable, Sendable {
        case restored
        /// This Apple ID has no subscription to restore.
        case nothing
        /// It has one, and it belongs to another Retrospect account.
        case otherAccount
        /// The person closed Apple's sign-in: nothing is said.
        case cancelled
        case offline
        case failed(Failure)
    }

    /// Whether the person must pay and whether they have, as the server says (contract 01 §8).
    struct Entitlement: Hashable, Sendable {
        let required: Bool
        let active: Bool

        /// The paywall is shown only when the server wants one and the person hasn't paid.
        var paywallDue: Bool {
            required && !active
        }
    }

    /// The paywall's plans, what happens when one is chosen, and restore.
    @MainActor
    protocol Paywall: AnyObject {
        /// The plans to show.
        func offer() async -> Result<Offer, Failure>
        /// The person chose `plan`.
        func choose(_ plan: Plan) async -> Purchase
        /// Sends again a purchase Apple took and the server hasn't confirmed (after `.unconfirmed`), or asks the
        /// server whether one has landed since (after `.pending`).
        func confirm() async -> Purchase
        /// "restore purchases": asks Apple for this Apple ID's subscriptions and hands them to the server.
        /// Only ever on a tap (it can ask for the Apple ID's password).
        func restore() async -> Restore
        /// What the server says now.
        func entitlement() async -> Result<Entitlement, Failure>
    }
}
