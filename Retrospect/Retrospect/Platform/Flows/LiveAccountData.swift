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
    /// Reads and saves are ordered apart: a read never hides a save, and a save never hides a newer read.
    @ObservationIgnored private var readGeneration = 0
    @ObservationIgnored private var writeGeneration = 0
    @ObservationIgnored private var writesPending = 0
    /// Moves when a save starts and when it ends, so a read can tell a save overlapped it.
    @ObservationIgnored private var writeEvents = 0
    /// The brief value the server last confirmed: what a refused save puts back.
    @ObservationIgnored private var confirmedBrief: Bool?
    @ObservationIgnored private var stopped = false

    init(repository: any Platform.Repositories.AccountReading) {
        self.repository = repository
    }

    /// Flip the guards before suspending: no answer may land after sign-out starts.
    func stop() async {
        stopped = true
        readGeneration += 1
        writeGeneration += 1
        state = .loading
        await repository.close()
    }

    func load() async {
        guard !stopped else { return }
        if case .loading = state, let kept = await repository.lastAccount(), !stopped, case .loading = state {
            confirmedBrief = kept.briefEnabled
            state = .content(Flows.Account(kept))
        }
        await fetch()
    }

    func refresh() async {
        await fetch()
    }

    /// Tries the save whenever there is an account to show: the client refuses at once when the phone is offline, and
    /// a connection that came back is found by trying. A refusal puts back what was there, offline flag included.
    func setBrief(enabled: Bool) async throws {
        guard !stopped else { throw CancellationError() }
        let before = state
        guard var optimistic = before.account else { throw Backend.Failure(.invalidRequest) }
        writeGeneration += 1
        let mine = writeGeneration
        writesPending += 1
        writeEvents += 1
        defer {
            writesPending -= 1
            writeEvents += 1
        }
        optimistic.briefEnabled = enabled
        state = .content(optimistic)
        do {
            let saved = try await repository.setBrief(enabled: enabled)
            guard !stopped else { return }
            confirmedBrief = saved
            guard mine == writeGeneration else { return }
            showBrief(saved) { .content($0) }
        } catch {
            if !stopped, mine == writeGeneration {
                putBack(before)
            }
            throw error
        }
    }

    private func fetch() async {
        guard !stopped else { return }
        readGeneration += 1
        let mine = readGeneration
        let pendingAtStart = writesPending
        let eventsAtStart = writeEvents
        do {
            let fresh = try await repository.account()
            guard isNewestRead(mine) else { return }
            var account = Flows.Account(fresh)
            if pendingAtStart > 0 || writesPending > 0 || writeEvents != eventsAtStart {
                // A save overlapped this read, which may have been answered before the save landed.
                account.briefEnabled = state.account?.briefEnabled
            } else {
                confirmedBrief = account.briefEnabled
            }
            state = .content(account)
        } catch is CancellationError {
            return
        } catch {
            guard isNewestRead(mine) else { return }
            show((error as? Backend.Failure)?.flowFailure ?? .unknown)
        }
    }

    /// Sets the brief value on whatever account is shown now, so a read that landed meanwhile is kept.
    private func showBrief(_ enabled: Bool?, _ make: (Flows.Account) -> Flows.AccountState) {
        guard var account = state.account else { return }
        account.briefEnabled = enabled
        state = make(account)
    }

    /// A refused newest save: the brief goes back to the last confirmed value, and the state to what it was.
    private func putBack(_ before: Flows.AccountState) {
        let brief = confirmedBrief ?? before.account?.briefEnabled
        if case .offline = before {
            showBrief(brief) { .offline($0) }
        } else if case .offline = state {
            showBrief(brief) { .offline($0) }
        } else {
            showBrief(brief) { .content($0) }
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

    private func isNewestRead(_ request: Int) -> Bool {
        !stopped && request == readGeneration
    }
}
