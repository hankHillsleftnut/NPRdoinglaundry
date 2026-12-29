//
//  SystemPurchasing.swift
//  PW.purchase: Apple's store through StoreKit 2. The one file that names StoreKit (a source fence in the tests
//  keeps it so). It hands back only transactions whose signature the phone could check and that are ours; it
//  never logs a transaction, its signed words or an id.
//
import Foundation
import StoreKit
import UIKit

extension Platform.Billing {
    actor SystemPurchasing: Purchasing {
        /// The products as loaded, by id: a purchase needs the store's own object.
        private var loaded: [String: StoreKit.Product] = [:]

        init() {}

        func products(ids: [String]) async throws -> [StoreProduct] {
            let products: [StoreKit.Product]
            do {
                products = try await StoreKit.Product.products(for: ids)
            } catch {
                throw Self.trouble(error)
            }
            var found: [StoreProduct] = []
            for product in products {
                loaded[product.id] = product
                await found.append(Self.describe(product))
            }
            return found
        }

        func purchase(id: String, accountToken: UUID) async throws -> PurchaseResult {
            guard let product = loaded[id] else { throw Trouble.unavailable }
            let result: StoreKit.Product.PurchaseResult
            do {
                result = try await product.purchase(options: [.appAccountToken(accountToken)])
            } catch {
                let trouble = Self.trouble(error)
                if trouble == .cancelled {
                    return .cancelled
                }
                throw trouble
            }
            switch result {
            case let .success(verification):
                guard case .verified = verification else { return .unverified }
                return Self.signed(verification).map { .signed($0) } ?? .unverified
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        }

        func unfinished() async -> [SignedTransaction] {
            var found: [SignedTransaction] = []
            for await verification in StoreKit.Transaction.unfinished {
                if let signed = Self.signed(verification) {
                    found.append(signed)
                }
            }
            return found
        }

        func currentEntitlements() async -> [SignedTransaction] {
            var found: [SignedTransaction] = []
            for await verification in StoreKit.Transaction.currentEntitlements {
                if let signed = Self.signed(verification) {
                    found.append(signed)
                }
            }
            return found
        }

        func sync() async throws {
            do {
                try await StoreKit.AppStore.sync()
            } catch {
                throw Self.trouble(error)
            }
        }

        nonisolated func updates() -> AsyncStream<SignedTransaction> {
            AsyncStream { continuation in
                let listening = Task {
                    for await verification in StoreKit.Transaction.updates {
                        if let signed = Self.signed(verification) {
                            continuation.yield(signed)
                        }
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in listening.cancel() }
            }
        }

        @MainActor
        func manageSubscriptions() async -> Bool {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return false }
            do {
                try await StoreKit.AppStore.showManageSubscriptions(in: scene)
                return true
            } catch {
                return false
            }
        }

        // MARK: - From StoreKit's types

        private static func describe(_ product: StoreKit.Product) async -> StoreProduct {
            var eligible = false
            if let subscription = product.subscription {
                eligible = await subscription.isEligibleForIntroOffer
            }
            return StoreProduct(
                id: product.id,
                displayPrice: product.displayPrice,
                price: product.price,
                period: product.subscription.flatMap { period($0.subscriptionPeriod) },
                trial: product.subscription?.introductoryOffer.flatMap(freeTrial),
                trialEligible: eligible
            )
        }

        /// One month or one year; nil for anything else.
        private static func period(_ period: StoreKit.Product.SubscriptionPeriod) -> Flows.Plan.Period? {
            guard period.value == 1 else { return nil }
            switch period.unit {
            case .month: return .month
            case .year: return .year
            default: return nil
            }
        }

        /// The offer's free length; nil unless it is a free trial.
        private static func freeTrial(_ offer: StoreKit.Product.SubscriptionOffer) -> Flows.Plan.Trial? {
            guard offer.paymentMode == .freeTrial else { return nil }
            let unit: Flows.Plan.Trial.Unit
            switch offer.period.unit {
            case .day: unit = .day
            case .week: unit = .week
            case .month: unit = .month
            case .year: unit = .year
            @unknown default: return nil
            }
            return Flows.Plan.Trial(count: offer.period.value * max(1, offer.periodCount), unit: unit)
        }

        /// A transaction to hand the server: only one the phone could verify, and only one of ours.
        private static func signed(_ verification: StoreKit.VerificationResult<StoreKit.Transaction>) -> SignedTransaction? {
            guard case let .verified(transaction) = verification, productIDs.contains(transaction.productID) else { return nil }
            return SignedTransaction(jws: verification.jwsRepresentation) {
                await transaction.finish()
            }
        }

        private static func trouble(_ error: any Error) -> Trouble {
            if let trouble = error as? Trouble {
                return trouble
            }
            if error is URLError {
                return .network
            }
            guard let storeError = error as? StoreKitError else { return .failed }
            switch storeError {
            case .networkError: return .network
            case .userCancelled: return .cancelled
            case .notAvailableInStorefront: return .unavailable
            default: return .failed
            }
        }
    }
}
