//
//  LivePaywall.swift
//  PW.purchase (contract 01 §8): the live paywall. Apple's store sells; the server decides. A purchase carries
//  the person's Retrospect id (`appAccountToken`), goes to `POST /v2/entitlement` as Apple signed it, and is
//  finished with Apple only after the server's 200. Nothing unlocks from the phone's say alone: `subscribed` and
//  `restored` are the server's `active`. Purchases that arrive outside the sheet (an approval, a renewal) and
//  ones StoreKit still holds unfinished are sent the same way, from launch on. Nothing here logs: the client's
//  fixed request line names the door and its status, never a transaction, its signed words or an id.
//
import Foundation

@MainActor
final class LivePaywall: Flows.Paywall {
    private let purchasing: any Platform.Billing.Purchasing
    private let client: any Backend.Sending
    /// The person's Retrospect id, which every purchase carries; nil when the id isn't a UUID (nothing is sold then).
    private let accountToken: UUID?
    private let sleep: @Sendable (Duration) async -> Void
    private var listener: Task<Void, Never>?
    /// The read of the server's switch in flight or done: true shows the paywall, nil is "couldn't tell".
    private var gate: Task<Bool?, Never>?
    private var stopped = false

    init(
        purchasing: any Platform.Billing.Purchasing,
        client: any Backend.Sending,
        userID: String,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.purchasing = purchasing
        self.client = client
        accountToken = UUID(uuidString: userID)
        self.sleep = sleep
    }

    // MARK: - Launch

    /// Once, when the person's stack opens: what StoreKit still holds unfinished goes to the server (a purchase
    /// made while the server couldn't be reached), then every purchase that arrives outside the sheet.
    func start() {
        guard listener == nil, !stopped else { return }
        let purchasing = purchasing
        listener = Task { [weak self] in
            let unfinished = await purchasing.unfinished()
            _ = await self?.send(unfinished)
            for await signed in purchasing.updates() {
                guard let self else { return }
                _ = await deliver(signed)
            }
        }
    }

    /// The person's session ended: nothing more is listened for or sent.
    func stop() {
        stopped = true
        listener?.cancel()
        listener = nil
        gate?.cancel()
        gate = nil
    }

    // MARK: - Flows.Paywall

    func offer() async -> Result<Flows.Offer, Flows.Failure> {
        do {
            let products = try await purchasing.products(ids: Platform.Billing.productIDs)
            guard let offer = Platform.Billing.offer(from: products) else { return .failure(Flows.Failure(.notFound)) }
            return .success(offer)
        } catch {
            return .failure(Self.failure(error))
        }
    }

    func choose(_ plan: Flows.Plan) async -> Flows.Purchase {
        guard let accountToken else { return .failed(Flows.Failure(.signedOut)) }
        let result: Platform.Billing.PurchaseResult
        do {
            result = try await purchasing.purchase(id: plan.id, accountToken: accountToken)
        } catch {
            return Self.trouble(error) == .cancelled ? .cancelled : .failed(Self.failure(error))
        }
        switch result {
        case let .signed(signed):
            switch await deliver(signed) {
            case let .linked(entitlement): return entitlement.active ? .subscribed : .failed(Flows.Failure(.server))
            case .otherAccount: return .otherAccount
            // Apple has the purchase and the server doesn't: it stays unfinished, and is sent again
            case let .failed(failure): return .unconfirmed(failure)
            }
        case .pending: return .pending
        case .cancelled: return .cancelled
        case .unverified: return .failed(Flows.Failure(.unknown))
        }
    }

    func confirm() async -> Flows.Purchase {
        let sent = await send(purchasing.unfinished())
        if sent.active {
            return .subscribed
        }
        if sent.otherAccount {
            return .otherAccount
        }
        if let failure = sent.failure {
            return .unconfirmed(failure)
        }
        // nothing left to send: the listener may have delivered it already, so the server is asked
        switch await entitlement() {
        case let .success(entitlement): return entitlement.active ? .subscribed : .pending
        case let .failure(failure): return .unconfirmed(failure)
        }
    }

    func restore() async -> Flows.Restore {
        do {
            try await purchasing.sync()
        } catch {
            switch Self.trouble(error) {
            case .cancelled: return .cancelled
            case .network: return .offline
            case .unavailable, .failed: return .failed(Self.failure(error))
            }
        }
        let sent = await send(purchasing.currentEntitlements())
        if sent.active {
            return .restored
        }
        if sent.otherAccount {
            return .otherAccount
        }
        if let failure = sent.failure {
            return failure.isOffline ? .offline : .failed(failure)
        }
        return .nothing
    }

    func entitlement() async -> Result<Flows.Entitlement, Flows.Failure> {
        do {
            let answer = try await client.send(Backend.Endpoints.ReadEntitlement())
            return .success(Flows.Entitlement(required: answer.required, active: answer.active))
        } catch let failure as Backend.Failure {
            return .failure(failure.flowFailure)
        } catch {
            return .failure(Flows.Failure(.unknown))
        }
    }

    /// Settings' "manage subscription": Apple's own sheet, in the app; false when it couldn't be shown.
    func manageSubscriptions() async -> Bool {
        await purchasing.manageSubscriptions()
    }

    // MARK: - First run's switch

    /// Starts reading the server's switch ahead of the question, so the answer is there when the tease ends.
    func prepareGate() {
        _ = gateRead()
    }

    /// Whether first run shows the paywall: the server's `required` and not `active`. False whenever that isn't
    /// known within `limit` (slow, unreachable, signed out), so the run never hangs and never shows a paywall
    /// the server didn't ask for.
    func paywallDue(within limit: Duration = Platform.Billing.gateLimit) async -> Bool {
        let answer: Bool? = await Platform.Billing.first(within: limit, fallback: nil, sleep: sleep) { [weak self] in
            await self?.gateAnswer()
        }
        return answer ?? false
    }

    /// The read that was prepared; when it couldn't tell, one fresh read.
    private func gateAnswer() async -> Bool? {
        if let known = await gateRead().value {
            return known
        }
        gate = nil
        return await gateRead().value
    }

    private func gateRead() -> Task<Bool?, Never> {
        if let gate {
            return gate
        }
        let client = client
        let read = Task<Bool?, Never> {
            let answer = try? await client.send(Backend.Endpoints.ReadEntitlement(timeout: Platform.Billing.gateLimit, retry: .never))
            return answer.map { $0.required && !$0.active }
        }
        gate = read
        return read
    }

    // MARK: - To the server

    private enum Delivery {
        case linked(Backend.Entitlement)
        case otherAccount
        case failed(Flows.Failure)
    }

    /// What a batch of purchases came to, together.
    private struct Sent {
        var active = false
        var otherAccount = false
        var failure: Flows.Failure?
    }

    /// One purchase to the server. Apple is told it was delivered (`finish`) only after the server's 200, so a
    /// purchase the server never got stays with StoreKit and is sent again at the next launch.
    private func deliver(_ signed: Platform.Billing.SignedTransaction) async -> Delivery {
        guard !stopped else { return .failed(Flows.Failure(.signedOut)) }
        do {
            let answer = try await client.send(Backend.Endpoints.LinkEntitlement(signedTransaction: signed.jws))
            await signed.finish()
            // what the switch read before this purchase is stale now
            gate = nil
            switch answer.link {
            case .linked: return .linked(answer.entitlement)
            case .otherAccount: return .otherAccount
            case .unknown: return .failed(Flows.Failure(.unknown))
            }
        } catch let failure as Backend.Failure {
            return .failed(failure.flowFailure)
        } catch {
            return .failed(Flows.Failure(.unknown))
        }
    }

    private func send(_ transactions: [Platform.Billing.SignedTransaction]) async -> Sent {
        var sent = Sent()
        for signed in transactions {
            switch await deliver(signed) {
            case let .linked(entitlement): sent.active = sent.active || entitlement.active
            case .otherAccount: sent.otherAccount = true
            case let .failed(failure): sent.failure = sent.failure ?? failure
            }
        }
        return sent
    }

    private static func trouble(_ error: any Error) -> Platform.Billing.Trouble {
        error as? Platform.Billing.Trouble ?? .failed
    }

    private static func failure(_ error: any Error) -> Flows.Failure {
        switch trouble(error) {
        case .network: Flows.Failure(.network)
        case .unavailable: Flows.Failure(.notFound)
        case .cancelled, .failed: Flows.Failure(.unknown)
        }
    }
}
