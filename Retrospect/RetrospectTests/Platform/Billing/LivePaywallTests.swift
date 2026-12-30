import Foundation
@testable import Retrospect
import Testing

/// PW.purchase (contract 01 §8): Apple sells, the server decides. Nothing unlocks from the phone's say alone.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LivePaywallTests {
    typealias Read = Backend.Endpoints.ReadEntitlement
    typealias Link = Backend.Endpoints.LinkEntitlement

    static let userID = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"
    static let active = Backend.Entitlement(active: true, required: true, productId: "retro.yearly", inTrial: true, willRenew: true)
    static let inactive = Backend.Entitlement(active: false, required: true)

    private func make(
        userID: String? = nil,
        // a wait that only ends when its task is cancelled: the timeout never wins unless a test wants it to
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    ) -> (LivePaywall, FakePurchasing, ScriptedBackend) {
        let store = FakePurchasing()
        store.setProducts(.success([.monthly, .yearly()]))
        let backend = ScriptedBackend()
        return (LivePaywall(purchasing: store, client: backend, userID: userID ?? Self.userID, sleep: sleep), store, backend)
    }

    private func linked(_ entitlement: Backend.Entitlement? = nil) -> Result<Backend.EntitlementLink, Backend.Failure> {
        .success(Backend.EntitlementLink(link: .linked, entitlement: entitlement ?? Self.active))
    }

    // MARK: - The offer

    @Test("the plans are the store's: its prices as worded, its trial, and a saving worked out from the two prices")
    func offer() async throws {
        let (paywall, store, _) = make()
        let offer = try await paywall.offer().get()
        #expect(offer.monthly.id == "retro.monthly" && offer.yearly.id == "retro.yearly")
        #expect(offer.monthly.displayPrice == "$19.99" && offer.yearly.displayPrice == "$199.99")
        #expect(offer.monthly.period == .month && offer.yearly.period == .year)
        #expect(offer.savingPercent == 16)
        #expect(offer.saving == "save 16%")
        #expect(offer.yearly.offeredTrial == Flows.Plan.Trial(count: 1, unit: .month))
        #expect(offer.monthly.offeredTrial == nil)
        #expect(store.productAsks == 1)
    }

    @Test("a trial already had is not offered again")
    func trialNotEligible() async throws {
        let (paywall, store, _) = make()
        store.setProducts(.success([.monthly, .yearly(trialEligible: false)]))
        let offer = try await paywall.offer().get()
        #expect(offer.yearly.trial != nil)
        #expect(offer.yearly.offeredTrial == nil)
    }

    @Test("a missing plan, a plan of another length, or a store that can't be reached is a failure, never half an offer")
    func offerFails() async {
        let (paywall, store, _) = make()
        store.setProducts(.success([.monthly]))
        #expect(await paywall.offer() == .failure(Flows.Failure(.notFound)))
        let weekly = Platform.Billing.StoreProduct(
            id: Platform.Billing.yearlyID, displayPrice: "$4.99", price: 5, period: nil, trial: nil, trialEligible: false
        )
        store.setProducts(.success([.monthly, weekly]))
        #expect(await paywall.offer() == .failure(Flows.Failure(.notFound)))
        store.setProducts(.failure(.network))
        #expect(await paywall.offer() == .failure(Flows.Failure(.network)))
        store.setProducts(.failure(.failed))
        #expect(await paywall.offer() == .failure(Flows.Failure(.unknown)))
    }

    @Test("the saving is a whole percent rounded down, and none when a year saves nothing", arguments: [
        ("19.99", "199.99", 16 as Int?), ("24.99", "239.99", 19), ("10", "96", 20), ("10", "120", nil), ("10", "130", nil),
        ("10", "119.99", nil), ("0", "100", nil), ("10", "0", nil),
    ])
    func saving(_ monthly: String, _ yearly: String, _ percent: Int?) throws {
        let month = try #require(Decimal(string: monthly))
        let year = try #require(Decimal(string: yearly))
        #expect(Platform.Billing.savingPercent(monthly: month, yearly: year) == percent)
    }

    // MARK: - Buying

    @Test("a purchase carries the person's id, goes to the server as Apple signed it, and is finished only after the 200")
    func buys() async throws {
        let (paywall, store, backend) = make()
        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.signed("signed-yearly")))
        backend.script(Link.self, [linked()])
        #expect(await paywall.choose(offer.yearly) == .subscribed)
        #expect(store.purchases.map(\.id) == ["retro.yearly"])
        #expect(store.purchases.first?.token == UUID(uuidString: Self.userID))
        #expect(backend.sent(Link.self).map(\.body?.signedTransaction) == ["signed-yearly"])
        #expect(store.finished == ["signed-yearly"])
    }

    @Test("the server didn't confirm it: not subscribed, not finished, so it is sent again later", arguments: [
        Backend.Failure(.offline), Backend.Failure(.upstreamUnavailable), Backend.Failure(.invalidRequest), Backend.Failure(.timedOut),
    ])
    func unconfirmed(_ failure: Backend.Failure) async throws {
        let (paywall, store, backend) = make()
        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.signed("signed-monthly")))
        backend.script(Link.self, [.failure(failure)])
        #expect(await paywall.choose(offer.monthly) == .unconfirmed(failure.flowFailure))
        #expect(store.finished.isEmpty)
    }

    @Test("a purchase that belongs to another account is its own answer, and unlocks nothing")
    func otherAccount() async throws {
        let (paywall, store, backend) = make()
        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.signed("signed-other")))
        backend.script(Link.self, [.success(Backend.EntitlementLink(link: .otherAccount, entitlement: Self.inactive))])
        #expect(await paywall.choose(offer.yearly) == .otherAccount)
        // the server answered (a 200), so Apple is told it was delivered
        #expect(store.finished == ["signed-other"])
    }

    @Test("linked but not active is never subscribed")
    func linkedInactive() async throws {
        let (paywall, store, backend) = make()
        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.signed("signed-expired")))
        backend.script(Link.self, [linked(Self.inactive)])
        #expect(await paywall.choose(offer.yearly) == .failed(Flows.Failure(.server)))
    }

    @Test("waiting on approval, a closed sheet and an unverified purchase send nothing and unlock nothing")
    func nothingSent() async throws {
        let (paywall, store, backend) = make()
        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.pending))
        #expect(await paywall.choose(offer.yearly) == .pending)
        store.setPurchase(.success(.cancelled))
        #expect(await paywall.choose(offer.yearly) == .cancelled)
        store.setPurchase(.failure(.cancelled))
        #expect(await paywall.choose(offer.yearly) == .cancelled)
        store.setPurchase(.success(.unverified))
        #expect(await paywall.choose(offer.yearly) == .failed(Flows.Failure(.unknown)))
        store.setPurchase(.failure(.network))
        #expect(await paywall.choose(offer.yearly) == .failed(Flows.Failure(.network)))
        #expect(backend.sent.isEmpty)
        #expect(store.finished.isEmpty)
    }

    @Test("without a Retrospect id to put on the purchase, nothing is sold")
    func noAccountToken() async throws {
        let (paywall, store, backend) = make(userID: "not-a-uuid")
        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.signed("signed")))
        #expect(await paywall.choose(offer.yearly) == .failed(Flows.Failure(.signedOut)))
        #expect(store.purchases.isEmpty && backend.sent.isEmpty)
    }

    @Test("confirm sends again what Apple took and the server never got")
    func confirm() async {
        let (paywall, store, backend) = make()
        store.setUnfinished(["signed-late"])
        backend.script(Link.self, [.failure(Backend.Failure(.offline)), linked()])
        #expect(await paywall.confirm() == .unconfirmed(Flows.Failure(.network)))
        #expect(store.finished.isEmpty)
        #expect(await paywall.confirm() == .subscribed)
        #expect(store.finished == ["signed-late"])
    }

    @Test("confirm with nothing left to send asks the server: active is subscribed, anything else still waits")
    func confirmAsksTheServer() async {
        let (paywall, _, backend) = make()
        backend.script(Read.self, [.success(Self.inactive), .success(Self.active), .failure(Backend.Failure(.offline))])
        #expect(await paywall.confirm() == .pending)
        #expect(await paywall.confirm() == .subscribed)
        #expect(await paywall.confirm() == .unconfirmed(Flows.Failure(.network)))
    }

    // MARK: - Launch

    @Test("at launch what StoreKit still holds is sent, then whatever arrives outside the sheet; each is finished after its 200")
    func launch() async {
        let (paywall, store, backend) = make()
        store.setUnfinished(["signed-unfinished"])
        backend.script(Link.self, [linked(), .failure(Backend.Failure(.upstreamUnavailable)), linked()])
        paywall.start()
        paywall.start()
        await until { store.finished == ["signed-unfinished"] }
        store.arrive("signed-refused")
        await until { backend.sent(Link.self).count == 2 }
        store.arrive("signed-renewal")
        await until { store.finished == ["signed-unfinished", "signed-renewal"] }
        #expect(backend.sent(Link.self).map(\.body?.signedTransaction) == ["signed-unfinished", "signed-refused", "signed-renewal"])
        // launch never asks Apple to sync: that can show a password prompt, so it is only ever a tap
        #expect(store.syncs == 0)
        paywall.stop()
    }

    @Test("after the session ends nothing more is sent")
    func stopped() async {
        let (paywall, store, backend) = make()
        paywall.stop()
        paywall.start()
        store.setUnfinished(["signed"])
        #expect(await paywall.confirm() != .subscribed)
        #expect(backend.sent(Link.self).isEmpty)
    }

    // MARK: - Restore

    @Test("restore asks Apple once, on the tap, and hands each current subscription to the server")
    func restores() async {
        let (paywall, store, backend) = make()
        store.setCurrent(["signed-a", "signed-b"])
        backend.script(Link.self, [linked(Self.inactive), linked()])
        #expect(await paywall.restore() == .restored)
        #expect(store.syncs == 1)
        #expect(backend.sent(Link.self).map(\.body?.signedTransaction) == ["signed-a", "signed-b"])
    }

    @Test("restore's other answers: nothing, another account, closed, offline, failed")
    func restoreOutcomes() async {
        let (paywall, store, backend) = make()
        #expect(await paywall.restore() == .nothing)
        #expect(backend.sent.isEmpty)

        store.setCurrent(["signed"])
        backend.script(Link.self, [
            .success(Backend.EntitlementLink(link: .otherAccount, entitlement: Self.inactive)),
            linked(Self.inactive),
            .failure(Backend.Failure(.offline)),
            .failure(Backend.Failure(.upstreamUnavailable)),
        ])
        #expect(await paywall.restore() == .otherAccount)
        #expect(await paywall.restore() == .nothing)
        #expect(await paywall.restore() == .offline)
        #expect(await paywall.restore() == .failed(Flows.Failure(.server)))

        store.setSync(.cancelled)
        #expect(await paywall.restore() == .cancelled)
        store.setSync(.network)
        #expect(await paywall.restore() == .offline)
        store.setSync(.failed)
        #expect(await paywall.restore() == .failed(Flows.Failure(.unknown)))
        #expect(backend.sent(Link.self).count == 4)
    }

    @Test("manage subscription asks Apple's store for its sheet and says whether it showed")
    func manage() async {
        let (paywall, store, _) = make()
        #expect(await paywall.manageSubscriptions())
        store.setManages(false)
        #expect(await paywall.manageSubscriptions() == false)
        #expect(store.manageAsks == 2)
    }

    // MARK: - The entitlement and first run's switch

    @Test("the entitlement is the server's required and active")
    func reads() async {
        let (paywall, _, backend) = make()
        backend.script(Read.self, [.success(Self.active), .failure(Backend.Failure(.offline))])
        #expect(await paywall.entitlement() == .success(Flows.Entitlement(required: true, active: true)))
        #expect(await paywall.entitlement() == .failure(Flows.Failure(.network)))
    }

    @Test("the paywall is due only when the server requires it and the person hasn't paid", arguments: [
        (true, false, true), (true, true, false), (false, false, false), (false, true, false),
    ])
    func due(_ required: Bool, _ active: Bool, _ due: Bool) async {
        let (paywall, _, backend) = make()
        backend.script(Read.self, [.success(Backend.Entitlement(active: active, required: required))])
        #expect(await paywall.paywallDue() == due)
        #expect(Flows.Entitlement(required: required, active: active).paywallDue == due)
        // asked with the short timeout, and sent once
        let asked = backend.sent(Read.self)
        #expect(asked.map(\.timeout) == [Platform.Billing.gateLimit] && asked.map(\.retry) == [.never])
    }

    @Test("unknown is no paywall: a failed read (after one fresh try), and a server slower than the limit")
    func dueUnknown() async {
        let (paywall, _, backend) = make()
        backend.script(Read.self, [.failure(Backend.Failure(.offline)), .failure(Backend.Failure(.timedOut))])
        #expect(await paywall.paywallDue() == false)
        #expect(backend.sent(Read.self).count == 2)

        // the server never answers; the limit passes at once
        let (slow, _, held) = make(sleep: { _ in })
        let gate = Gate()
        held.hold(Read.self, behind: gate)
        held.script(Read.self, [.success(Self.inactive)])
        #expect(await slow.paywallDue() == false)
        gate.open()
    }

    @Test("a prepared read is the one that answers; one that couldn't tell is read again; a purchase makes it stale")
    func prepared() async throws {
        let (paywall, store, backend) = make()
        backend.script(Read.self, [.success(Self.inactive), .success(Self.active)])
        paywall.prepareGate()
        #expect(await paywall.paywallDue())
        #expect(await paywall.paywallDue())
        #expect(backend.sent(Read.self).count == 1)

        let offer = try await paywall.offer().get()
        store.setPurchase(.success(.signed("signed")))
        backend.script(Link.self, [linked()])
        #expect(await paywall.choose(offer.yearly) == .subscribed)
        #expect(await paywall.paywallDue() == false)
        #expect(backend.sent(Read.self).count == 2)
    }

    // MARK: - Never logged

    @Test("a signed purchase never prints its words, and the door's log lines carry no content")
    func neverPrinted() {
        let signed = Platform.Billing.SignedTransaction(jws: "apple-signed.secret.words") {}
        #expect(!"\(signed)".contains("secret") && !String(reflecting: signed).contains("secret"))
        let body = Backend.SignedTransactionBody(signedTransaction: "apple-signed.secret.words")
        #expect(!"\(body)".contains("secret") && !String(reflecting: body).contains("secret"))
        let sink = Platform.Log.SystemSink()
        sink.record(.requestSent(path: .entitlement, status: 200, ms: 40))
        sink.record(.unknownErrorCode(path: .entitlement))
        sink.record(.requestReplayed(path: .entitlement))
        #expect(Platform.Diagnostics.Route(.entitlement) == .entitlement)
    }

    @Test("source fence: StoreKit is named in one file, and the sample paywall is never built outside DEBUG")
    func fence() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect")
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        var importers: [String] = []
        var sampleBuilders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("import StoreKit") {
                importers.append(file.lastPathComponent)
            }
            // the sample (dummy) paywall never reaches a release build
            let live = text.components(separatedBy: "#if DEBUG").first ?? text
            if live.contains("SamplePaywall("), !["SamplePaywall.swift", "FirstRunScreens+Launcher.swift"].contains(file.lastPathComponent) {
                sampleBuilders.append(file.lastPathComponent)
            }
            let words = ["Product.products", "AppStore.sync", "Transaction.updates", "Transaction.currentEntitlements", ".jwsRepresentation"]
            if file.lastPathComponent != "SystemPurchasing.swift", words.contains(where: text.contains) {
                // comments may name them; code may not
                let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
                for word in words {
                    #expect(!code.contains(word), "\(file.lastPathComponent) names \(word)")
                }
            }
        }
        #expect(importers == ["SystemPurchasing.swift"])
        #expect(sampleBuilders.isEmpty, "the sample paywall is built outside DEBUG in \(sampleBuilders)")
        let system = try String(contentsOf: app.appendingPathComponent("Platform/Billing/SystemPurchasing.swift"), encoding: .utf8)
        #expect(!system.contains("logger") && !system.contains("print(") && !system.contains("log.record"))
    }

    private func until(_ condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 2000 where !condition() {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition())
    }
}

/// Contract 01 §8: the entitlement doors' shapes.
struct EntitlementEndpointTests {
    @Test("reading is an authenticated GET with no body; linking is a POST of Apple's signed words, sent once")
    func shapes() throws {
        let read = Backend.Endpoints.ReadEntitlement()
        #expect(read.method == .get && read.path == .entitlement && read.path.rawValue == "/v2/entitlement")
        #expect(read.requiresAuth && read.body == nil && read.idempotencyKey == nil)
        let link = Backend.Endpoints.LinkEntitlement(signedTransaction: "signed-words")
        #expect(link.method == .post && link.path == .entitlement && link.requiresAuth)
        #expect(Backend.RetryPolicy.effective(link.retry, method: link.method, hasIdempotencyKey: link.idempotencyKey != nil) == .never)
        let sent = try #require(try JSONSerialization.jsonObject(with: Backend.Coding.encoder.encode(link.body)) as? [String: String])
        #expect(sent == ["signedTransaction": "signed-words"])
        #expect(!Backend.unrecordedPaths.contains(.entitlement))
    }

    @Test("the fixtures decode: active with its details, inactive with none; an unknown link or environment still decodes")
    func fixtures() throws {
        struct Envelope<Payload: Decodable>: Decodable {
            let data: Payload
        }
        let trial = try JSONDecoder.contract.decode(Envelope<Backend.Entitlement>.self, from: Fixtures.data("01", "entitlement.active-trial")).data
        #expect(trial.active && trial.required && trial.productId == "retro.yearly" && trial.inTrial == true && trial.environment == .production)
        #expect(trial.expiresAt != nil && trial.willRenew == true)
        let none = try JSONDecoder.contract.decode(Envelope<Backend.Entitlement>.self, from: Fixtures.data("01", "entitlement.inactive")).data
        #expect(none == Backend.Entitlement(active: false, required: true))
        let link = try JSONDecoder.contract.decode(
            Backend.EntitlementLink.self,
            from: Data(#"{"link":"other_account","entitlement":{"active":false,"required":true}}"#.utf8)
        )
        #expect(link.link == .otherAccount && !link.entitlement.active)
        let later = try JSONDecoder.contract.decode(
            Backend.EntitlementLink.self,
            from: Data(#"{"link":"shared","entitlement":{"active":true,"required":false,"environment":"xcode"}}"#.utf8)
        )
        #expect(later.link == .unknown && later.entitlement.environment == .unknown)
    }
}
