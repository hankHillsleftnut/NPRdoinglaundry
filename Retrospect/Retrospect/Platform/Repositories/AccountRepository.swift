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
        /// Brief saves run one at a time, in the order they were asked for, so the server always ends on the last choice.
        private var writeTail: Task<Void, Never>?
        private var writesStarted = 0
        private var writesPending = 0
        /// Moves when a save starts and when it ends, so a read can tell a save overlapped it.
        private var writeEvents = 0
        /// The latest choice that has not been refused: what a read that overlapped a save must not undo.
        private var choice: Bool?
        /// The brief value the server last confirmed, by a save or by a read no save overlapped.
        private var confirmed: Bool?

        init(client: any Backend.Sending) {
            self.client = client
        }

        func close() {
            closed = true
            keptAccount = nil
            choice = nil
            confirmed = nil
        }

        func lastAccount() -> Backend.Account? {
            keptAccount
        }

        /// Queues the save behind any earlier one, from this page or a page visited before it.
        func setBrief(enabled: Bool) async throws -> Bool {
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            writesStarted += 1
            writesPending += 1
            writeEvents += 1
            let number = writesStarted
            choice = enabled
            let earlier = writeTail
            let save = Task { [self] in
                await earlier?.value
                return try await saveBrief(enabled: enabled, number: number)
            }
            writeTail = Task { _ = await save.result }
            return try await save.value
        }

        /// One save on the wire. Runs only after every earlier save has ended.
        private func saveBrief(enabled: Bool, number: Int) async throws -> Bool {
            defer {
                writesPending -= 1
                writeEvents += 1
            }
            do {
                guard !closed else { throw CancellationError() }
                let response = try await client.send(Backend.Endpoints.SetBriefEnabled(enabled: enabled))
                guard !closed else { throw CancellationError() }
                confirmed = response.enabled
                keptAccount?.briefEnabled = response.enabled
                if number == writesStarted {
                    choice = response.enabled
                }
                return response.enabled
            } catch {
                if number == writesStarted, !closed {
                    choice = confirmed
                    if let confirmed {
                        keptAccount?.briefEnabled = confirmed
                    }
                }
                throw error
            }
        }

        /// A late answer never replaces a newer kept answer or escapes a closed session. A read that a save overlapped
        /// carries the person's choice, not a value the server may have read before the save landed.
        func account() async throws -> Backend.Account {
            guard !closed else { throw CancellationError() }
            sent += 1
            let request = sent
            let pendingAtStart = writesPending
            let eventsAtStart = writeEvents
            var account = try await client.send(Backend.Endpoints.AccountSummary())
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            if pendingAtStart > 0 || writesPending > 0 || writeEvents != eventsAtStart, let choice {
                account.briefEnabled = choice
            } else {
                confirmed = account.briefEnabled
            }
            if request > keptFrom {
                keptAccount = account
                keptFrom = request
            }
            return account
        }
    }
}
