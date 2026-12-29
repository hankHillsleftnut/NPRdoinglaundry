import Foundation

extension Backend {
    /// Contract 01 §8: whether this person has paid, as the server keeps it from what Apple signed. With no live
    /// subscription the answer is `active` and `required` alone (fixture `entitlement.inactive`).
    struct Entitlement: Decodable, Sendable, Equatable {
        enum Environment: String, Flows.ContractEnum {
            case production, sandbox, unknown
        }

        let active: Bool
        /// The server's switch (`PAYWALL_ENABLED`): false, and the app shows no paywall whatever `active` says.
        let required: Bool
        let productId: String?
        let inTrial: Bool?
        let expiresAt: Date?
        let willRenew: Bool?
        let environment: Environment?

        init(
            active: Bool, required: Bool, productId: String? = nil, inTrial: Bool? = nil, expiresAt: Date? = nil, willRenew: Bool? = nil,
            environment: Environment? = nil
        ) {
            self.active = active
            self.required = required
            self.productId = productId
            self.inTrial = inTrial
            self.expiresAt = expiresAt
            self.willRenew = willRenew
            self.environment = environment
        }
    }

    /// `POST /v2/entitlement`'s answer: whose the purchase is, and the entitlement after it.
    struct EntitlementLink: Decodable, Sendable, Equatable {
        enum Link: String, Flows.ContractEnum {
            case linked
            /// Bought for, or already unlocking, another Retrospect account: nothing is unlocked here.
            case otherAccount = "other_account"
            case unknown
        }

        let link: Link
        let entitlement: Entitlement
    }

    /// `POST /v2/entitlement`'s body: the purchase exactly as Apple signed it. It never prints its words.
    struct SignedTransactionBody: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        let signedTransaction: String

        var description: String {
            "signed transaction"
        }

        var debugDescription: String {
            description
        }
    }
}

extension Backend.Endpoints {
    /// `GET /v2/entitlement` (contract 01 §8). First run's switch asks with a short timeout and no second send,
    /// so a slow server never holds the run.
    struct ReadEntitlement: Backend.Endpoint {
        typealias Response = Backend.Entitlement

        let timeout: Duration
        let retry: Backend.RetryPolicy

        init(timeout: Duration = .seconds(20), retry: Backend.RetryPolicy = .read()) {
            self.timeout = timeout
            self.retry = retry
        }

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .entitlement
        }
    }

    /// `POST /v2/entitlement` (contract 01 §8): right after a purchase or a restore, and for every transaction
    /// StoreKit still holds unfinished. Sending the same purchase twice is safe (the server keeps one row per
    /// purchase), but the client sends a keyless write once; the app sends again itself, on a tap or at launch.
    struct LinkEntitlement: Backend.Endpoint {
        typealias Response = Backend.EntitlementLink

        let body: Backend.SignedTransactionBody?

        init(signedTransaction: String) {
            body = Backend.SignedTransactionBody(signedTransaction: signedTransaction)
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .entitlement
        }
    }
}
