import Foundation
@testable import Retrospect
import Testing

/// ST.live.delete on AccountDeletionTests' on-disk harness: the real platform behind the model, a stubbed server.
extension AccountDeletionTests {
    private func makeModel(_ env: Platform.AppEnvironment, dwell: DeletionPorts) -> AccountDeletionModel {
        AccountDeletionModel.make(platform: env, apple: { FakeApple.same() }, sleep: { _ in await dwell.clock.wait() })
    }

    @Test("(f) 202: goodbye shows over a still-signed-in session with the phone erased; finish ends at the splash")
    func acceptedReachesTheSplash() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { _, _ in (202, accepted) }])
        let clock = DeletionPorts([])
        let model = makeModel(env, dwell: clock)

        model.confirm()
        await observedUntil { model.state == .goodbye }

        #expect(try rows() == 0, "the person's outbox is gone")
        #expect(await h.manager.state == .signedIn(userID: userID, access: .member), "the session ends after the goodbye, not before")

        clock.clock.open()
        await model.finished()

        let state = await h.manager.state
        #expect(state == .signedOut(hasSignedInBefore: false, reason: .none))
        let screen = NewAppRoot.screen(
            for: state, pendingCode: false, gateHeld: false, storeOpenFailed: false, youreInSeen: true,
            firstRun: Store.PersonFlags.FirstRun(started: true, done: true), flagsPending: false, flagsRead: false, updateRequired: false
        )
        // Change 39 (F149, F291): an erased phone is a new phone, and a new phone's first page is the invite gate.
        #expect(screen == .inviteGate)
        #expect(h.requests(to: "/v2/account").count == 1)
    }

    @Test("(g) a 429 shows the notNow line and erases nothing; a 5xx keeps the pending flag")
    func refusedAndUnansweredEraseNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let refused = try Fixtures.data("00", "error.rate_limited")
        h.serve(["/v2/account": { _, _ in (429, refused) }])
        let clock = DeletionPorts([])
        let model = makeModel(env, dwell: clock)

        model.confirm()
        await model.finished()

        #expect(model.state == .problem(.notNow))
        #expect(!AccountDeletionModel.Problem.notNow.line.isEmpty)
        #expect(try rows() == 1)
        #expect(await h.manager.state == .signedIn(userID: userID, access: .member))

        let down = try Fixtures.data("00", "error.internal")
        h.serve(["/v2/account": { _, _ in (500, down) }])
        model.confirm()
        await model.finished()

        #expect(model.state == .problem(.noAnswer))
        #expect(try rows() == 1)
        #expect(await h.manager.isDeletionPending == true)
    }

    @Test("(g2) a 409 to a delete sent with no Apple code: Apple's sheet, then a second DELETE with the code, then goodbye")
    func appleConfirmationRequiredReachesTheGoodbye() async throws {
        let h = try SessionHarness(stored: AccountDeletionTests.google)
        let env = environment(h)
        env.startSession()
        await observedUntil { env.outbox != nil }
        let refused = try Fixtures.data("06", "error.apple_confirmation_required")
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { count, _ in count == 0 ? (409, refused) : (202, accepted) }])
        let apple = FakeApple.same()
        let clock = DeletionPorts([])
        let model = AccountDeletionModel.make(platform: env, apple: { apple }, sleep: { _ in await clock.clock.wait() })

        model.confirm()
        await observedUntil { model.state == .goodbye }

        #expect(apple.asked == 1)
        #expect(h.bodies(to: "/v2/account").last?["appleAuthorizationCode"] as? String == "c0de.invented.0001")
        clock.clock.open()
        await model.finished()
    }

    @Test("(h) a refresh refused BEFORE the delete is sent is not a deletion: nothing sent or erased, the session ends as revoked")
    func refusedRefreshBeforeSendingErasesNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let revoked = try Fixtures.data("00", "error.session_revoked")
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve([
            "/v2/auth/refresh": { _, _ in (401, revoked) },
            "/v2/account": { _, _ in (202, accepted) },
        ])
        h.advance(14 * 60 + 30) // the token now ends within 60 s: the first request needs a refresh
        let clock = DeletionPorts([])
        let model = makeModel(env, dwell: clock)

        model.confirm()
        await model.finished()

        #expect(model.state == .idle, "the goodbye never shows while the account exists")
        #expect(h.requests(to: "/v2/account").isEmpty, "the DELETE was never sent")
        #expect(try rows() == 1, "the unsent entry is still on the phone (a server-ended session keeps the store)")
        #expect(h.keychain.contents["pending_deletion"] == nil, "nothing was sent, so no flag waits for a launch")
        #expect(await h.manager.isDeletionPending != true)
        // the session ended the normal way: back to sign-in with "please sign in again", not held alive for a retry
        let ended = await h.manager.state
        if case .signedOut(_, .revoked) = ended {} else {
            Issue.record("expected the server-ended sign-out, got \(ended)")
        }

        // a second "delete account" doesn't loop through the same refused refresh
        let refreshes = h.requests(to: "/v2/auth/refresh").count
        model.confirm()
        await model.finished()
        #expect(model.state != .goodbye)
        #expect(h.requests(to: "/v2/auth/refresh").count == refreshes, "no session, no refresh")
        #expect(h.requests(to: "/v2/account").isEmpty)
    }

    @Test("(i) an approved (not member) account reaches the goodbye and the splash with no store to erase")
    func approvedAccountFinishes() async throws {
        let member = SessionHarness.signedIn
        let approved = Session.Credentials(
            accessToken: member.accessToken, accessTokenExpiresAt: member.accessTokenExpiresAt, refreshToken: member.refreshToken,
            userID: member.userID, access: .approved, firstName: member.firstName, provider: .apple, appleUserID: member.appleUserID
        )
        let h = try SessionHarness(stored: approved)
        let env = environment(h)
        env.startSession()
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { _, _ in (202, accepted) }])
        let clock = DeletionPorts([])
        let model = makeModel(env, dwell: clock)

        model.confirm()
        await observedUntil { model.state == .goodbye }
        clock.clock.open()
        await model.finished()

        #expect(await h.manager.state == .signedOut(hasSignedInBefore: false, reason: .none))
    }
}
