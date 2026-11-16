import Foundation
@testable import Retrospect
import Security
import Testing

/// A request made with one person's token must never be answered with the next person's.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SessionCrossAccountTests {
    private static let other = Session.Credentials(
        accessToken: "other.access.token", accessTokenExpiresAt: Date(timeIntervalSince1970: 1_792_570_500),
        refreshToken: "other-refresh", userID: "00000000-0000-4000-8000-000000000002", access: .member
    )

    private func rejected(_ h: SessionHarness, failedToken: String) async -> Bool {
        do {
            _ = try await h.manager.refreshAfterUnauthorized(failedToken: failedToken)
            return false
        } catch let failure as Backend.Failure {
            return failure.kind == .unauthenticated
        } catch {
            return false
        }
    }

    @Test("after sign-out and another person's sign-in, a 401 on the first person's request is not replayed with the second's token")
    func signOutThenAnotherPerson() async throws {
        let h = try SessionHarness()
        let first = try await h.manager.accessToken()
        _ = await h.manager.signOut(force: true)
        try await h.manager.install(Self.other)

        #expect(await rejected(h, failedToken: first))
    }

    @Test("a different person signing in over the first (no sign-out between) also retires the first's token")
    func replacedByAnotherPerson() async throws {
        let h = try SessionHarness()
        let first = try await h.manager.accessToken()
        try await h.manager.install(Self.other)

        #expect(await rejected(h, failedToken: first))
    }

    @Test("an access state set for one person never lands on another (FR.b1.data: a late complete receipt)")
    func accessForOnePersonNeverLandsOnAnother() async throws {
        let h = try SessionHarness()
        try await h.manager.install(Self.other)

        await h.manager.setAccess(.staff, for: SessionHarness.signedIn.userID)
        #expect(await h.manager.state == .signedIn(userID: Self.other.userID, access: .member), "the first person's receipt changed nothing")

        await h.manager.setAccess(.staff, for: Self.other.userID)
        #expect(await h.manager.state == .signedIn(userID: Self.other.userID, access: .staff))
    }

    @Test("the same person's older token still gets the stored one: a refresh by someone else in flight is honoured")
    func samePersonKeepsWorking() async throws {
        let h = try SessionHarness()
        let first = try await h.manager.accessToken()
        let renewed = Session.Credentials(
            accessToken: "renewed.access", accessTokenExpiresAt: Date(timeIntervalSince1970: 1_792_571_500),
            refreshToken: "renewed-refresh", userID: SessionHarness.signedIn.userID, access: .member
        )
        try await h.manager.install(renewed)

        #expect(try await h.manager.refreshAfterUnauthorized(failedToken: first) == "renewed.access")
    }

    @Test("qualified access checks the account after a held mutation, not before the actor hop")
    func qualifiedAccessChecksAfterMutationGate() async throws {
        let h = try SessionHarness()
        let gate = Gate()
        defer { gate.open() }
        await h.manager.holdAccessMutation { try? await gate.wait() }
        let older = Task { await h.manager.setAccess(.approved, for: SessionHarness.signedIn.userID) }
        while gate.waiting == 0 {
            await Task.yield()
        }
        try await h.manager.install(Self.other)
        gate.open()
        await older.value
        #expect(h.stored() == Self.other)
        #expect(await h.manager.signedInCredentials == Self.other)
        #expect(await h.manager.state == .signedIn(userID: Self.other.userID, access: .member))
    }

    @Test("the store's conditional access update retains current tokens and rejects another user")
    func conditionalStoreAccessKeepsCurrentTokens() async throws {
        let h = try SessionHarness()
        try await h.store.save(Self.other)
        #expect(try await h.store.setAccess(.approved, for: SessionHarness.signedIn.userID) == false)
        #expect(h.stored() == Self.other)
        #expect(try await h.store.setAccess(.staff, for: Self.other.userID))
        #expect(h.stored()?.access == .staff)
        #expect(h.stored()?.accessToken == Self.other.accessToken)
        #expect(h.stored()?.refreshToken == Self.other.refreshToken)
    }

    @Test("a failed qualified access write keeps the new state in memory and retries the same credentials on active")
    func qualifiedAccessWriteFailureRetries() async throws {
        let h = try SessionHarness()
        _ = await h.manager.state
        h.keychain.failEveryCall(with: errSecInteractionNotAllowed)
        await h.manager.setAccess(.approved, for: SessionHarness.signedIn.userID)
        #expect(h.stored() == SessionHarness.signedIn)
        #expect(h.recorder.events.contains(.keychainWriteFailed(.session, status: errSecInteractionNotAllowed)))
        #expect(await h.manager.state == .signedIn(userID: SessionHarness.signedIn.userID, access: .approved))
        h.keychain.failEveryCall(with: nil)
        await h.manager.becameActive()
        #expect(h.stored()?.access == .approved)
        #expect(h.stored()?.accessToken == SessionHarness.signedIn.accessToken)
        #expect(h.stored()?.refreshToken == SessionHarness.signedIn.refreshToken)
    }
}
