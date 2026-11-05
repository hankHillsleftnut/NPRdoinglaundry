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
        #expect(screen == .signIn(returning: false, endedByServer: false))
        #expect(h.requests(to: "/v2/account").count == 1)
    }

    @Test("(g) 409 shows the notNow line and erases nothing; a 5xx keeps the pending flag")
    func refusedAndUnansweredEraseNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let refused = try Fixtures.data("06", "error.apple_confirmation_required")
        h.serve(["/v2/account": { _, _ in (409, refused) }])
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

    @Test("(h) a refresh refused BEFORE the delete is sent is not a deletion: notNow, nothing sent, nothing erased, no goodbye")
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

        #expect(model.state == .problem(.notNow), "the goodbye never shows while the account exists")
        #expect(h.requests(to: "/v2/account").isEmpty, "the DELETE was never sent")
        #expect(try rows() == 1, "the unsent entry is still on the phone")
        #expect(env.outbox != nil)
        #expect(h.keychain.contents["pending_deletion"] == nil, "nothing was sent, so no flag waits for a launch")
        #expect(await h.manager.isDeletionPending != true)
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
