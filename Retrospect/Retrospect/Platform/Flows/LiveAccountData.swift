import Foundation
import Observation

extension Flows {
    /// What ST-9 and the delete flow read. V0 deliberately exposes no subscription plan.
    struct Account: Equatable, Sendable {
        let signedInWith: Backend.Account.SignedInWith
        let memberSince: Date?
        var briefEnabled: Bool?
        let needsAppleConfirmation: Bool
        var plan: Settings.Plan? {
            nil
        }

        init(_ account: Backend.Account) {
            signedInWith = account.signedInWith
            memberSince = account.memberSince
            briefEnabled = account.briefEnabled
            needsAppleConfirmation = account.deletion.needsAppleConfirmation
        }
    }

    enum AccountState: Equatable, Sendable {
        case loading
        case content(Account)
        case offline(Account?)
        case failed(Failure)

        var account: Account? {
            switch self {
            case let .content(account): account
            case let .offline(account): account
            case .loading, .failed: nil
            }
        }
    }

    @MainActor
    protocol AccountData: AnyObject, Observable {
        var state: AccountState { get }
        func load() async
        func setBrief(enabled: Bool) async throws
        func refresh() async
    }
}

extension Flows.AccountState: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String {
        switch self {
        case .loading: "loading"
        case .content: "content"
        case .offline: "offline"
        case .failed: "failed"
        }
    }

    var debugDescription: String {
        description
    }
}

@MainActor
@Observable
final class LiveAccountData: Flows.AccountData {
    private(set) var state: Flows.AccountState = .loading

    @ObservationIgnored private let repository: any Platform.Repositories.AccountReading
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopped = false

    init(repository: any Platform.Repositories.AccountReading) {
        self.repository = repository
    }

    /// Flip the guards before suspending: no answer may land after sign-out starts.
    func stop() async {
        stopped = true
        generation += 1
        state = .loading
        await repository.close()
    }

    func load() async {
        guard !stopped else { return }
        if case .loading = state, let kept = await repository.lastAccount(), !stopped, case .loading = state {
            state = .content(Flows.Account(kept))
        }
        await fetch()
    }

    func refresh() async {
        await fetch()
    }

    func setBrief(enabled: Bool) async throws {
        guard !stopped else { throw CancellationError() }
        if case .offline = state {
            throw Backend.Failure(.offline)
        }
        guard case let .content(previous) = state else { throw Backend.Failure(.invalidRequest) }
        generation += 1
        let mine = generation
        var optimistic = previous
        optimistic.briefEnabled = enabled
        state = .content(optimistic)
        do {
            let saved = try await repository.setBrief(enabled: enabled)
            guard isNewest(mine) else { return }
            optimistic.briefEnabled = saved
            state = .content(optimistic)
        } catch {
            if isNewest(mine) {
                state = .content(previous)
            }
            throw error
        }
    }

    private func fetch() async {
        guard !stopped else { return }
        generation += 1
        let mine = generation
        do {
            let fresh = try await repository.account()
            guard isNewest(mine) else { return }
            state = .content(Flows.Account(fresh))
        } catch is CancellationError {
            return
        } catch {
            guard isNewest(mine) else { return }
            show((error as? Backend.Failure)?.flowFailure ?? .unknown)
        }
    }

    /// Offline keeps whatever is shown; a refusal only fails a page with nothing to show.
    private func show(_ failure: Flows.Failure) {
        let shown = state.account
        if failure.kind == .network {
            state = .offline(shown)
        } else if let shown {
            state = .content(shown)
        } else {
            state = .failed(failure)
        }
    }

    private func isNewest(_ request: Int) -> Bool {
        !stopped && request == generation
    }
}
