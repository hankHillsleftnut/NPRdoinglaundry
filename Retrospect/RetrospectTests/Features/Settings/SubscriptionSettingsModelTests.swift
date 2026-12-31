import Foundation
@testable import Retrospect
import Testing

/// A paywall whose restore the test answers by hand; nothing else is asked of it by settings.
@MainActor
private final class RestoringPaywall: Flows.Paywall {
    private var pending: CheckedContinuation<Flows.Restore, Never>?
    private(set) var restores = 0

    func offer() async -> Result<Flows.Offer, Flows.Failure> {
        .failure(Flows.Failure(.unknown))
    }

    func choose(_: Flows.Plan) async -> Flows.Purchase {
        .cancelled
    }

    func confirm() async -> Flows.Purchase {
        .cancelled
    }

    func restore() async -> Flows.Restore {
        restores += 1
        return await withCheckedContinuation { pending = $0 }
    }

    func entitlement() async -> Result<Flows.Entitlement, Flows.Failure> {
        .success(Flows.Entitlement(required: true, active: false))
    }

    var isRestoring: Bool {
        pending != nil
    }

    func answer(_ outcome: Flows.Restore) {
        pending?.resume(returning: outcome)
        pending = nil
    }
}

/// Contract 06 §7: settings' "manage subscription" and "restore purchases".
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SubscriptionSettingsModelTests {
    @MainActor
    private final class Counts {
        var sheets = 0
        var refreshes = 0
        var opened: [URL] = []
    }

    private func make(sheetShows: Bool = true) -> (SubscriptionSettingsModel, RestoringPaywall, Counts) {
        let paywall = RestoringPaywall()
        let counts = Counts()
        let model = SubscriptionSettingsModel(
            paywall: paywall,
            showManage: {
                counts.sheets += 1
                return sheetShows
            },
            refreshAccount: { counts.refreshes += 1 }
        )
        return (model, paywall, counts)
    }

    private func restore(_ model: SubscriptionSettingsModel, _ paywall: RestoringPaywall, answering outcome: Flows.Restore) async {
        async let done: Void = model.restore()
        while !paywall.isRestoring {
            await Task.yield()
        }
        #expect(model.restoreState == .restoring && model.isRestoring)
        #expect(model.restoreLine == "restoring")
        paywall.answer(outcome)
        await done
    }

    @Test("manage subscription shows Apple's sheet in the app, and opens nothing else when it shows")
    func manageShowsTheSheet() async {
        let (model, _, counts) = make(sheetShows: true)
        await model.manage { counts.opened.append($0) }
        #expect(counts.sheets == 1)
        #expect(counts.opened.isEmpty)
    }

    @Test("when the sheet can't show, manage subscription opens Apple's subscriptions page")
    func manageFallsBack() async {
        let (model, _, counts) = make(sheetShows: false)
        await model.manage { counts.opened.append($0) }
        #expect(counts.sheets == 1)
        #expect(counts.opened.map(\.absoluteString) == ["https://apps.apple.com/account/subscriptions"])
    }

    @Test("restore says what it came to, and only a failure is shown as an error", arguments: [
        (Flows.Restore.restored, "restored. you're all set.", false),
        (.nothing, "nothing to restore on this apple id.", false),
        (.otherAccount, "this apple id's plan belongs to another retro account.", false),
        (.offline, "you're offline. try again when you're back.", false),
        (.failed(Flows.Failure(.server)), "couldn't restore. tap to try again.", true),
    ])
    func restoreOutcomes(_ outcome: Flows.Restore, _ line: String, _ failed: Bool) async {
        let (model, paywall, counts) = make()
        #expect(model.restoreState == .idle && model.restoreLine == nil)
        await restore(model, paywall, answering: outcome)
        #expect(model.restoreState == .done(outcome))
        #expect(model.restoreLine == line)
        #expect(model.restoreFailed == failed)
        #expect(!model.isRestoring)
        // the account is read again only when something was restored (contract 06 §7)
        #expect(counts.refreshes == (outcome == .restored ? 1 : 0))
        #expect(line == line.lowercased() && !line.contains("—"))
    }

    @Test("a closed Apple sign-in says nothing: the row is as it was")
    func cancelled() async {
        let (model, paywall, counts) = make()
        await restore(model, paywall, answering: .cancelled)
        #expect(model.restoreState == .idle && model.restoreLine == nil)
        #expect(counts.refreshes == 0)
    }

    @Test("a second tap while restoring does nothing; a tap after an answer asks again")
    func oneAtATime() async {
        let (model, paywall, _) = make()
        async let first: Void = model.restore()
        while !paywall.isRestoring {
            await Task.yield()
        }
        await model.restore()
        #expect(paywall.restores == 1)
        paywall.answer(.failed(Flows.Failure(.unreachable)))
        await first
        await restore(model, paywall, answering: .restored)
        #expect(paywall.restores == 2)
        #expect(model.restoreState == .done(.restored))
    }

    @Test("nothing is asked of Apple until a row is tapped")
    func nothingWithoutATap() {
        let (model, paywall, counts) = make()
        #expect(model.restoreState == .idle)
        #expect(paywall.restores == 0 && counts.sheets == 0)
    }

    @Test("your plan is shown when there is a plan to name or live rows to manage and restore one")
    func planGroup() {
        let (model, _, _) = make()
        #expect(!AccountSettingsPage.showsPlanGroup(plan: nil, subscription: nil))
        #expect(AccountSettingsPage.showsPlanGroup(plan: nil, subscription: model))
        let plan = Flows.Settings.Plan(name: "yearly", renewsOn: Date(timeIntervalSince1970: 0), price: "$199.99")
        #expect(AccountSettingsPage.showsPlanGroup(plan: plan, subscription: nil))
    }
}
