import Foundation
@testable import Retrospect

/// Apple's store for tests: answers from what the test sets, counts what was asked, and notes which purchases
/// were finished (and in what order against the server's sends, through `events`).
final class FakePurchasing: Platform.Billing.Purchasing, @unchecked Sendable {
    private let lock = NSLock()
    private var state = State()
    private let updatesStream: AsyncStream<Platform.Billing.SignedTransaction>
    private let updatesContinuation: AsyncStream<Platform.Billing.SignedTransaction>.Continuation

    private struct State {
        var products: Result<[Platform.Billing.StoreProduct], Platform.Billing.Trouble> = .success([])
        var purchase: Result<Purchase, Platform.Billing.Trouble> = .success(.cancelled)
        var unfinished: [String] = []
        var current: [String] = []
        var syncTrouble: Platform.Billing.Trouble?
        var manages = true
        var productAsks = 0
        var purchases: [(id: String, token: UUID)] = []
        var syncs = 0
        var manageAsks = 0
        var finished: [String] = []
    }

    /// What the sheet comes to, with the signed words when it is a purchase.
    enum Purchase {
        case signed(String)
        case pending, cancelled, unverified
    }

    init() {
        (updatesStream, updatesContinuation) = AsyncStream.makeStream(of: Platform.Billing.SignedTransaction.self)
    }

    // MARK: - What the test sets

    func setProducts(_ result: Result<[Platform.Billing.StoreProduct], Platform.Billing.Trouble>) {
        lock.withLock { state.products = result }
    }

    func setPurchase(_ result: Result<Purchase, Platform.Billing.Trouble>) {
        lock.withLock { state.purchase = result }
    }

    func setUnfinished(_ signed: [String]) {
        lock.withLock { state.unfinished = signed }
    }

    func setCurrent(_ signed: [String]) {
        lock.withLock { state.current = signed }
    }

    func setSync(_ trouble: Platform.Billing.Trouble?) {
        lock.withLock { state.syncTrouble = trouble }
    }

    func setManages(_ shows: Bool) {
        lock.withLock { state.manages = shows }
    }

    /// A purchase arrives outside the sheet (an approval, a renewal).
    func arrive(_ signed: String) {
        updatesContinuation.yield(transaction(signed))
    }

    // MARK: - What the test reads

    var productAsks: Int {
        lock.withLock { state.productAsks }
    }

    var purchases: [(id: String, token: UUID)] {
        lock.withLock { state.purchases }
    }

    var syncs: Int {
        lock.withLock { state.syncs }
    }

    var manageAsks: Int {
        lock.withLock { state.manageAsks }
    }

    /// The signed words of every purchase finished with Apple, in order.
    var finished: [String] {
        lock.withLock { state.finished }
    }

    // MARK: - Purchasing

    func products(ids _: [String]) async throws -> [Platform.Billing.StoreProduct] {
        try lock.withLock {
            state.productAsks += 1
            return try state.products.get()
        }
    }

    func purchase(id: String, accountToken: UUID) async throws -> Platform.Billing.PurchaseResult {
        let outcome = try lock.withLock {
            state.purchases.append((id, accountToken))
            return try state.purchase.get()
        }
        switch outcome {
        case let .signed(signed): return .signed(transaction(signed))
        case .pending: return .pending
        case .cancelled: return .cancelled
        case .unverified: return .unverified
        }
    }

    func unfinished() async -> [Platform.Billing.SignedTransaction] {
        lock.withLock { state.unfinished }.map(transaction)
    }

    func currentEntitlements() async -> [Platform.Billing.SignedTransaction] {
        lock.withLock { state.current }.map(transaction)
    }

    func sync() async throws {
        let trouble = lock.withLock {
            state.syncs += 1
            return state.syncTrouble
        }
        if let trouble {
            throw trouble
        }
    }

    func updates() -> AsyncStream<Platform.Billing.SignedTransaction> {
        updatesStream
    }

    func manageSubscriptions() async -> Bool {
        lock.withLock {
            state.manageAsks += 1
            return state.manages
        }
    }

    private func transaction(_ signed: String) -> Platform.Billing.SignedTransaction {
        Platform.Billing.SignedTransaction(jws: signed) { [weak self] in
            guard let self else { return }
            lock.withLock {
                self.state.finished.append(signed)
                self.state.unfinished.removeAll { $0 == signed }
            }
        }
    }
}

extension Platform.Billing.StoreProduct {
    /// The local test configuration's two plans (`Retrospect.storekit`).
    static let monthly = Platform.Billing.StoreProduct(
        id: Platform.Billing.monthlyID, displayPrice: "$19.99", price: Decimal(string: "19.99") ?? 0, period: .month, trial: nil, trialEligible: false
    )
    static func yearly(trialEligible: Bool = true) -> Platform.Billing.StoreProduct {
        Platform.Billing.StoreProduct(
            id: Platform.Billing.yearlyID, displayPrice: "$199.99", price: Decimal(string: "199.99") ?? 0, period: .year,
            trial: Flows.Plan.Trial(count: 1, unit: .month), trialEligible: trialEligible
        )
    }
}
