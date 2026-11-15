import Foundation
@testable import Retrospect
import Testing

/// The pending flag's rules in `Session.AccountDeletion`, port by port (CodeRabbit on #391): a flag that can't be read is
/// never evidence of an earlier try, and a flag an earlier try set is never cleared by a later try.
@Suite(.timeLimit(.minutes(1)))
struct AccountDeletionFlagTests {
    /// Every port, faked, with what the sequence did to it.
    final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var _cleared = 0
        private var _erased = 0
        private var _sent: [String?] = []
        var cleared: Int { lock.withLock { _cleared } }
        var erased: Int { lock.withLock { _erased } }
        var sent: [String?] { lock.withLock { _sent } }

        var flag: Bool?
        var prepare: Result<String, Backend.Failure> = .success("t.access")
        var answers: [Result<Void, Backend.Failure>] = []
        var apple: Result<Session.AppleCode, any Error> = .success(Session.AppleCode(code: "c0de.invented.0001", user: "u"))
        var needsApple = false

        init(flag: Bool?) {
            self.flag = flag
        }

        func ports() -> Session.AccountDeletion.Ports {
            .init(
                isOnline: { true },
                signedInAppleUser: { "u" },
                needsAppleCode: { self.needsApple },
                prepare: { try self.prepare.get() },
                freshAppleCode: { try self.apple.get() },
                isPending: { self.flag },
                markPending: { true },
                clearPending: { self.lock.withLock { self._cleared += 1 } },
                hold: { _ in },
                send: { _, code in
                    let index: Int = self.lock.withLock {
                        self._sent.append(code)
                        return self._sent.count - 1
                    }
                    let answer = self.answers[min(index, self.answers.count - 1)]
                    try answer.get()
                    return try JSONDecoder().decode(Backend.AccountDeletion.self, from: Fixtures.data("06", "account.delete.response"))
                },
                endRevokedSession: {},
                probe: { .keep },
                eraseLocal: { self.lock.withLock { self._erased += 1 } },
                log: { _ in }
            )
        }

        func run() async -> Session.DeletionOutcome {
            await Session.AccountDeletion(ports: ports()).run()
        }
    }

    static let needsApple = Backend.Failure(.unknown(code: "apple_confirmation_required"))

    @Test("an unreadable flag and a refused refresh: never proof of a delete, so nothing is erased", arguments: [nil, true, false] as [Bool?])
    func refusedRefreshIsNeverProof(_ flag: Bool?) async {
        let fake = Fake(flag: flag)
        fake.prepare = .failure(Backend.Failure(.sessionRevoked))

        #expect(await fake.run() == .sessionEnded)

        #expect(fake.erased == 0, "session_revoked is reuse, an expired family or a sign-out: a deleted account says account_deleted")
        #expect(fake.cleared == 1, "no delete landed, so no flag waits to erase the phone at a launch")
        #expect(fake.sent.isEmpty)
    }

    @Test("account_deleted on the refresh is the server's proof: the phone is erased, whatever the flag", arguments: [nil, true, false] as [Bool?])
    func accountDeletedIsTheProof(_ flag: Bool?) async {
        let fake = Fake(flag: flag)
        fake.prepare = .failure(Backend.Failure(Session.accountDeleted))

        #expect(await fake.run() == .deleted)
        #expect(fake.erased == 1)
        #expect(fake.cleared == 0, "the flag stays until the erase is finished")
    }

    @Test("an unreadable flag and session_revoked on the DELETE: not erased, the flag stays")
    func unreadableFlagAndRevokedAnswer() async {
        let fake = Fake(flag: nil)
        fake.answers = [.failure(Backend.Failure(.sessionRevoked))]

        #expect(await fake.run() == .failed(.noAnswer))
        #expect(fake.erased == 0)
        #expect(fake.cleared == 0)
    }

    @Test("409 with an earlier try's flag, then Apple's sheet closed: the flag is kept (that try may still lock the account)")
    func appleAfterAllKeepsAnEarlierFlag() async {
        let fake = Fake(flag: true)
        fake.answers = [.failure(Self.needsApple)]
        fake.apple = .failure(Session.SignInError.cancelled)

        #expect(await fake.run() == .cancelledAtApple)

        #expect(fake.cleared == 0)
        #expect(fake.erased == 0)
    }

    @Test("409 with no earlier flag, then Apple's sheet closed: the flag this try set goes")
    func appleAfterAllClearsItsOwnFlag() async {
        let fake = Fake(flag: false)
        fake.answers = [.failure(Self.needsApple)]
        fake.apple = .failure(Session.SignInError.cancelled)

        #expect(await fake.run() == .cancelledAtApple)
        #expect(fake.cleared == 1)
    }

    @Test("409 with an earlier flag, Apple's code, then a refusal of the retry: still never cleared")
    func appleAfterAllRetryRefusedKeepsAnEarlierFlag() async {
        let fake = Fake(flag: true)
        fake.answers = [.failure(Self.needsApple), .failure(Backend.Failure(.invalidCredentials))]

        #expect(await fake.run() == .failed(.appleRefused))

        #expect(fake.sent == [nil, "c0de.invented.0001"])
        #expect(fake.cleared == 0)
        #expect(fake.erased == 0)
    }

    @Test("a plain refusal with an earlier flag: nothing erased and the flag kept for the launch's question")
    func refusalKeepsAnEarlierFlag() async {
        let fake = Fake(flag: true)
        fake.answers = [.failure(Backend.Failure(.rateLimited(retryAfter: nil)))]

        #expect(await fake.run() == .failed(.notNow))
        #expect(fake.cleared == 0)
        #expect(fake.erased == 0)
    }

    @Test("a plain refusal with no earlier flag: the flag this try set goes")
    func refusalClearsItsOwnFlag() async {
        let fake = Fake(flag: false)
        fake.answers = [.failure(Backend.Failure(.rateLimited(retryAfter: nil)))]

        #expect(await fake.run() == .failed(.notNow))
        #expect(fake.cleared == 1)
    }
}
