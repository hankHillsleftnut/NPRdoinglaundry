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
}
