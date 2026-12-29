import Foundation

extension Platform.PersonStack {
    /// PW.purchase: this person's paywall. Built with the stack, so the listener for purchases that arrive outside
    /// Apple's sheet runs from launch for anyone signed in, and what StoreKit still holds unfinished is sent again.
    /// Closed with the stack, so one person's purchases are never sent under the next person's session.
    @MainActor
    final class Purchases: Group {
        let paywall: LivePaywall

        private init(paywall: LivePaywall) {
            self.paywall = paywall
        }

        /// `purchasing` is Apple's store in the app; previews and tests have none (nothing loads, nothing is sold).
        static func open(client: any Backend.Sending, userID: String, purchasing: (any Platform.Billing.Purchasing)?) -> Purchases {
            let paywall = LivePaywall(purchasing: purchasing ?? Platform.Billing.NoPurchasing(), client: client, userID: userID)
            paywall.start()
            return Purchases(paywall: paywall)
        }

        func close() async {
            paywall.stop()
        }
    }

    /// The person's paywall; read it as `platform.person?.paywall`.
    var paywall: LivePaywall {
        group(Purchases.self).paywall
    }
}
