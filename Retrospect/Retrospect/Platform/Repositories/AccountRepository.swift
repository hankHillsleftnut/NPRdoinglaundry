import Foundation

extension Platform.Repositories {
    /// The account reader's seam; tests can hold an answer while a newer request finishes.
    protocol AccountReading: Sendable {
        func close() async
        func lastAccount() async -> Backend.Account?
        func setBrief(enabled: Bool) async throws -> Bool
        func account() async throws -> Backend.Account
    }

    /// Network only, with the last good account kept in memory for this person's session.
    actor Account: AccountReading {
        private let client: any Backend.Sending
        private var closed = false
        private var keptAccount: Backend.Account?
        private var sent = 0
        private var keptFrom = 0

        init(client: any Backend.Sending) {
            self.client = client
        }

        func close() {
            closed = true
            keptAccount = nil
        }

        func lastAccount() -> Backend.Account? {
            keptAccount
        }

        func setBrief(enabled: Bool) async throws -> Bool {
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            sent += 1
            let request = sent
            let response = try await client.send(Backend.Endpoints.SetBriefEnabled(enabled: enabled))
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            if request > keptFrom {
                keptAccount?.briefEnabled = response.enabled
                keptFrom = request
            }
            return response.enabled
        }

        /// A late answer never replaces a newer kept answer or escapes a closed session.
        func account() async throws -> Backend.Account {
            guard !closed else { throw CancellationError() }
            sent += 1
            let request = sent
            let account = try await client.send(Backend.Endpoints.AccountSummary())
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            if request > keptFrom {
                keptAccount = account
                keptFrom = request
            }
            return account
        }
    }
}
