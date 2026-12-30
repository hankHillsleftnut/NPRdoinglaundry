import Foundation

extension Platform.PersonStack {
    /// PW.purchase: this person's paywall. Built with the stack, so the listener for purchases that arrive outside
    /// Apple's sheet runs from launch for anyone signed in, and what StoreKit still holds unfinished is sent again.
    /// Closed with the stack, so one person's purchases are never sent under the next person's session.
    @MainActor
    final class Purchases: Group {
        let paywall: LivePaywall
        /// PW.everyone: where "show the plans" is said for this person (`Flows.PlanGate`).
        let planGate: Flows.PlanGate

        private init(paywall: LivePaywall, planGate: Flows.PlanGate) {
            self.paywall = paywall
            self.planGate = planGate
        }

        /// `purchasing` is Apple's store in the app; previews and tests have none (nothing loads, nothing is sold).
        static func open(
            client: any Backend.Sending, userID: String, purchasing: (any Platform.Billing.Purchasing)?, planGate: Flows.PlanGate
        ) -> Purchases {
            let paywall = LivePaywall(purchasing: purchasing ?? Platform.Billing.NoPurchasing(), client: client, userID: userID)
            paywall.start()
            return Purchases(paywall: paywall, planGate: planGate)
        }

        func close() async {
            paywall.stop()
        }
    }

    /// The person's paywall; read it as `platform.person?.paywall`.
    var paywall: LivePaywall {
        group(Purchases.self).paywall
    }

    /// PW.everyone: the person's plan gate; read it as `platform.person?.planGate`.
    var planGate: Flows.PlanGate {
        group(Purchases.self).planGate
    }
}
