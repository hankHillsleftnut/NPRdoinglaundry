import AuthenticationServices
import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SignInCoordinatorTests {
    /// Apple's side, with live timing: `complete` waits until the test lets the server answer.
    @MainActor
    private final class SlowApple: Session.AppleSigningIn {
        var answer: Result<Session.SignInOutcome, any Error> = .success(
            Session.SignInOutcome(userID: "user-a", firstName: "sam", isNew: true, access: .waitlisted)
        )
        private(set) var prepares = 0
        private(set) var completes = 0
        private var waiting: CheckedContinuation<Void, Never>?
        var holds = false
        /// Waits until the calling task is cancelled, as a real server call would.
        var hangsUntilCancelled = false

        private(set) var warms = 0

        func warm() { warms += 1 }
        func prepare(_: ASAuthorizationAppleIDRequest) { prepares += 1 }

        func complete(_: Result<ASAuthorization, any Error>) async throws -> Session.SignInOutcome {
            completes += 1
            if hangsUntilCancelled {
                try await Task.sleep(for: .seconds(3600))
            }
            if holds {
                await withCheckedContinuation { waiting = $0 }
            }
            return try answer.get()
        }

        func release() {
            waiting?.resume()
            waiting = nil
        }
    }

    private struct AppleBroke: Error {}

    private let recorder = Platform.Log.Recorder()

    private func coordinator(_ apple: SlowApple) -> Session.SignInCoordinator {
        Session.SignInCoordinator(apple: apple, log: recorder)
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 200 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("signing in shows signingIn while the server is asked, then idle with the outcome; the session takes over from there")
    func signingInThenIdle() async {
        let apple = SlowApple()
        apple.holds = true
        let c = coordinator(apple)

        c.finish(.failure(AppleBroke()))
        await settle { c.phase == .signingIn }
        #expect(c.phase == .signingIn)

        apple.release()
        await settle { c.phase == .idle }
        #expect(c.phase == .idle)
        #expect(c.outcome?.userID == "user-a" && c.outcome?.access == .waitlisted)
    }

    @Test("a second tap while a sign-in is running does nothing")
    func aSecondTapIsIgnored() async {
        let apple = SlowApple()
        apple.holds = true
        let c = coordinator(apple)
        c.finish(.failure(AppleBroke()))
        await settle { c.phase == .signingIn }

        c.finish(.failure(AppleBroke()))
        await Task.yield()
        apple.release()
        await settle { c.phase == .idle }

        #expect(apple.completes == 1)
    }

    @Test("a dismissed Apple sheet is quiet: idle, no failure")
    func cancelledIsQuiet() async {
        let apple = SlowApple()
        apple.answer = .failure(Session.SignInError.cancelled)
        let c = coordinator(apple)

        await c.complete(.failure(AppleBroke()))

        #expect(c.phase == .idle)
        #expect(c.outcome == nil)
        // B.signin-retry: quiet on screen, never in the log
        #expect(recorder.events == [.signInEndedQuietly(provider: .apple, reason: .sheetDismissed)])
    }

    @Test("the page appearing warms the server through Apple's door, and changes nothing else")
    func warming() {
        let apple = SlowApple()
        let c = coordinator(apple)

        c.warm()

        #expect(apple.warms == 1)
        #expect(apple.prepares == 0 && apple.completes == 0)
        #expect(c.phase == .idle)
        #expect(recorder.events.isEmpty)
    }

    @Test("a request cancelled under a caller who is still waiting is a real failure with words, never a silent return to rest")
    func aCancelTheCallerDidNotCauseIsAFailure() async {
        let apple = SlowApple()
        // what the client throws when URLSession reports the request cancelled, while this task carries on
        apple.answer = .failure(CancellationError())
        let c = coordinator(apple)

        let done = await c.complete(.failure(AppleBroke()))

        #expect(done == .failed(Flows.Failure(.unknown)))
        #expect(c.phase == .failed(Flows.Failure(.unknown)))
        #expect(LiveSignIn.result(of: done) == .failed, "the screen shows the try-again line")
        #expect(recorder.events.isEmpty, "a failure is shown, so it is not a quiet ending")
    }

    @Test("what a cancellation means depends on who was cancelled")
    func cancellationByWhom() {
        #expect(Session.SignInCoordinator.phase(after: CancellationError(), callerCancelled: true) == .idle)
        #expect(Session.SignInCoordinator.phase(after: CancellationError(), callerCancelled: false) == .failed(Flows.Failure(.unknown)))
        // a dismissed sheet is quiet either way; a real failure is a failure either way
        for cancelled in [true, false] {
            #expect(Session.SignInCoordinator.phase(after: Session.SignInError.cancelled, callerCancelled: cancelled) == .idle)
            #expect(Session.SignInCoordinator.phase(after: Backend.Failure(.timedOut), callerCancelled: cancelled) == .failed(Flows.Failure(.unreachable)))
        }
    }

    @Test("failures: the server's words pass through, a refused save asks to unlock, the rest is a plain try again; a new try starts clean")
    func failures() async {
        let apple = SlowApple()
        let c = coordinator(apple)

        apple.answer = .failure(Backend.Failure(.inviteRequired, message: "you need an invite."))
        await c.complete(.failure(AppleBroke()))
        #expect(c.phase == .failed(Flows.Failure(.inviteRequired, message: "you need an invite.")))

        apple.answer = .failure(Backend.Failure(.offline))
        await c.complete(.failure(AppleBroke()))
        #expect(c.phase == .failed(Flows.Failure(.network)))

        apple.answer = .failure(Session.KeychainError(status: -25308))
        await c.complete(.failure(AppleBroke()))
        if case let .failed(failure) = c.phase {
            #expect(failure.message?.contains("unlock") == true)
        } else {
            Issue.record("expected a failure")
        }

        apple.answer = .failure(Session.SignInError.notPrepared)
        await c.complete(.failure(AppleBroke()))
        #expect(c.phase == .failed(Flows.Failure(.unknown)))

        c.dismissFailure()
        #expect(c.phase == .idle)
    }

    @Test("a new attempt clears the last outcome, so a cancelled second try never reads as the first one's success")
    func aNewAttemptClearsTheOutcome() async {
        let apple = SlowApple()
        let c = coordinator(apple)
        await c.complete(.failure(AppleBroke()))
        #expect(c.outcome?.userID == "user-a")

        apple.answer = .failure(Session.SignInError.cancelled)
        let second = await c.complete(.failure(AppleBroke()))

        #expect(second == .cancelled)
        #expect(c.outcome == nil)
    }

    @Test("complete returns how it ended: signed in with the outcome, cancelled, or failed with words")
    func completionValues() async {
        let apple = SlowApple()
        let c = coordinator(apple)

        let ok = await c.complete(.failure(AppleBroke()))
        #expect(ok == .signedIn(Session.SignInOutcome(userID: "user-a", firstName: "sam", isNew: true, access: .waitlisted)))

        apple.answer = .failure(Backend.Failure(.rateLimited(retryAfter: nil), message: "give it a minute."))
        let limited = await c.complete(.failure(AppleBroke()))
        if case let .failed(failure) = limited {
            #expect(failure.message == "give it a minute.")
        } else {
            Issue.record("failed")
        }
    }

    @Test("prepare while a sign-in is running does not replace the pending nonce")
    func prepareDuringSignInIsIgnored() async {
        let apple = SlowApple()
        apple.holds = true
        let c = coordinator(apple)
        c.finish(.failure(AppleBroke()))
        await settle { c.phase == .signingIn }

        c.prepare(ASAuthorizationAppleIDProvider().createRequest())

        #expect(apple.prepares == 0)
        apple.release()
        await settle { c.phase == .idle }
    }

    @Test("a caller cancelled while the server is being asked ends quietly in idle, never stuck on signingIn and never a false failure")
    func cancellationEndsTheSignIn() async {
        let apple = SlowApple()
        apple.hangsUntilCancelled = true
        let c = coordinator(apple)

        let task = Task { await c.complete(.failure(AppleBroke())) }
        await settle { c.phase == .signingIn }
        #expect(c.phase == .signingIn)
        task.cancel()
        let done = await task.value

        #expect(c.phase == .idle)
        #expect(done == .cancelled)
        #expect(recorder.events == [.signInEndedQuietly(provider: .apple, reason: .taskCancelled)])
    }

    @Test("a second tap while the first is running does nothing and reports alreadyRunning, so a screen shows no false failure")
    func secondTapIsNotAFailure() async {
        let apple = SlowApple()
        apple.holds = true
        let c = coordinator(apple)
        let first = Task { await c.complete(.failure(AppleBroke())) }
        await settle { c.phase == .signingIn }

        let second = await c.complete(.failure(AppleBroke()))

        #expect(second == .alreadyRunning)
        #expect(c.phase == .signingIn, "the first attempt carries on")
        #expect(recorder.events == [.signInEndedQuietly(provider: .apple, reason: .alreadyRunning)])
        apple.release()
        let done = await first.value
        if case .signedIn = done {} else {
            Issue.record("the first attempt still succeeds")
        }
    }

    @Test("a failure's words go as soon as the next tap starts, not when its result arrives")
    func aNewTapClearsTheOldFailure() async {
        let apple = SlowApple()
        apple.answer = .failure(Backend.Failure(.offline))
        let c = coordinator(apple)
        await c.complete(.failure(AppleBroke()))
        #expect(c.phase == .failed(Flows.Failure(.network)))

        c.prepare(ASAuthorizationAppleIDProvider().createRequest())

        #expect(c.phase == .idle)
    }
}
