//
//  Purchasing.swift
//  PW.purchase (contract 01 §8): what the app needs from Apple's store, as a protocol, so the paywall's logic is
//  tested with a fake and StoreKit is named in one file only (`SystemPurchasing`). Nothing here unlocks anything:
//  a purchase is only ever handed to the server, which decides.
//
import Foundation

extension Platform {
    /// Buying a plan through Apple (StoreKit 2; no RevenueCat).
    enum Billing {}
}

extension Platform.Billing {
    /// The founder's App Store Connect ids (contract 01 §8).
    static let monthlyID = "retro.monthly"
    static let yearlyID = "retro.yearly"
    static let productIDs = [monthlyID, yearlyID]
    /// How long first run waits for the server's word on the paywall. Past it there is no paywall this time.
    static let gateLimit: Duration = .seconds(3)

    /// One product as the store describes it.
    struct StoreProduct: Sendable, Equatable {
        let id: String
        /// `Product.displayPrice`: localized, with its currency.
        let displayPrice: String
        let price: Decimal
        /// One month or one year; nil for any other length (the paywall draws only those two).
        let period: Flows.Plan.Period?
        /// The introductory offer when it is a free trial; nil for none, or for a paid introductory price.
        let trial: Flows.Plan.Trial?
        /// `isEligibleForIntroOffer`.
        let trialEligible: Bool
    }

    /// A purchase as Apple signed it: the words to hand the server, and how to tell Apple it was delivered.
    /// It never prints its words (they are never logged).
    struct SignedTransaction: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        /// `VerificationResult.jwsRepresentation`.
        let jws: String
        /// `Transaction.finish()`: called only after the server's 200.
        let finish: @Sendable () async -> Void

        var description: String {
            "signed transaction"
        }

        var debugDescription: String {
            description
        }
    }

    /// What Apple's purchase sheet came to.
    enum PurchaseResult: Sendable {
        /// Bought, and the phone could check Apple's signature.
        case signed(SignedTransaction)
        /// Waiting on approval (Ask to Buy) or a bank's check: it arrives later through `updates()`.
        case pending
        case cancelled
        /// Bought, but the signature didn't check out on the phone: not sent, not finished.
        case unverified
    }

    /// Why the store couldn't do what was asked.
    enum Trouble: Error, Sendable, Equatable {
        /// The store couldn't be reached.
        case network
        /// The person closed Apple's sheet.
        case cancelled
        /// The product isn't on sale here, or was never loaded.
        case unavailable
        case failed
    }

    /// Apple's store. Every transaction it hands back passed the phone's signature check and is one of our
    /// products; the server checks again and is the only one believed.
    protocol Purchasing: Sendable {
        /// The products for `ids`, each with whether this Apple ID can still have its trial. Throws `Trouble`.
        func products(ids: [String]) async throws -> [StoreProduct]
        /// Shows Apple's sheet for a loaded product, with the person's account on the purchase. Throws `Trouble`.
        func purchase(id: String, accountToken: UUID) async throws -> PurchaseResult
        /// `Transaction.unfinished`: bought, not yet confirmed by the server.
        func unfinished() async -> [SignedTransaction]
        /// `Transaction.currentEntitlements`: what this Apple ID is subscribed to now.
        func currentEntitlements() async -> [SignedTransaction]
        /// `AppStore.sync()`: may ask for the Apple ID's password, so only ever on a tap. Throws `Trouble`.
        func sync() async throws
        /// `Transaction.updates`: purchases that arrive outside the sheet (an approval, a renewal, another device).
        func updates() -> AsyncStream<SignedTransaction>
        /// Apple's manage-subscriptions sheet; false when it couldn't be shown.
        func manageSubscriptions() async -> Bool
    }

    /// No store: previews and tests. Nothing loads, nothing is bought, nothing arrives.
    struct NoPurchasing: Purchasing {
        func products(ids _: [String]) async throws -> [StoreProduct] {
            throw Trouble.unavailable
        }

        func purchase(id _: String, accountToken _: UUID) async throws -> PurchaseResult {
            throw Trouble.unavailable
        }

        func unfinished() async -> [SignedTransaction] {
            []
        }

        func currentEntitlements() async -> [SignedTransaction] {
            []
        }

        func sync() async throws {
            throw Trouble.unavailable
        }

        func updates() -> AsyncStream<SignedTransaction> {
            AsyncStream { $0.finish() }
        }

        func manageSubscriptions() async -> Bool {
            false
        }
    }
}

// MARK: - The offer, from the store's products

extension Platform.Billing {
    /// How much a year of `yearly` saves against twelve of `monthly`: a whole percent, rounded down; nil when it
    /// saves nothing (or a price is missing). Worked out from the store's own prices, never typed.
    static func savingPercent(monthly: Decimal, yearly: Decimal) -> Int? {
        let twelveMonths = monthly * 12
        guard monthly > 0, yearly > 0, yearly < twelveMonths else { return nil }
        var exact = (twelveMonths - yearly) * 100 / twelveMonths
        var whole = Decimal()
        NSDecimalRound(&whole, &exact, 0, .down)
        let percent = NSDecimalNumber(decimal: whole).intValue
        return percent > 0 ? percent : nil
    }

    /// The paywall's offer from the store's products; nil unless both plans are there with the lengths the page
    /// draws (one month, one year).
    static func offer(from products: [StoreProduct]) -> Flows.Offer? {
        guard let monthly = products.first(where: { $0.id == monthlyID }), monthly.period == .month,
              let yearly = products.first(where: { $0.id == yearlyID }), yearly.period == .year
        else { return nil }
        return Flows.Offer(
            monthly: plan(monthly, period: .month),
            yearly: plan(yearly, period: .year),
            savingPercent: savingPercent(monthly: monthly.price, yearly: yearly.price)
        )
    }

    private static func plan(_ product: StoreProduct, period: Flows.Plan.Period) -> Flows.Plan {
        Flows.Plan(
            id: product.id, displayPrice: product.displayPrice, price: product.price, period: period,
            trial: product.trial, trialEligible: product.trialEligible
        )
    }

    /// `work`'s answer, or `fallback` when it hasn't come within `limit`: the caller never waits longer.
    static func first<Answer: Sendable>(
        within limit: Duration,
        fallback: Answer,
        sleep: @escaping @Sendable (Duration) async -> Void,
        _ work: @escaping @Sendable () async -> Answer
    ) async -> Answer {
        let (answers, continuation) = AsyncStream.makeStream(of: Answer.self)
        let job = Task {
            let answer = await work()
            continuation.yield(answer)
        }
        let timer = Task {
            await sleep(limit)
            continuation.yield(fallback)
        }
        defer {
            job.cancel()
            timer.cancel()
        }
        for await answer in answers {
            return answer
        }
        return fallback
    }
}
