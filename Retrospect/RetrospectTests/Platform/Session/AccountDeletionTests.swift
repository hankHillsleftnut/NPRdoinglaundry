import Foundation
import GRDB
import Observation
@testable import Retrospect
import Testing

/// Apple's sheet, faked: answers with a code for an Apple account, or throws (closed, failed).
@MainActor
final class FakeApple: Session.AppleReauthorizing {
    var answer: Result<Session.AppleCode, any Error>
    private(set) var asked = 0

    init(_ answer: Result<Session.AppleCode, any Error>) {
        self.answer = answer
    }

    /// A code for the harness's signed-in Apple account.
    static func same() -> FakeApple {
        FakeApple(.success(Session.AppleCode(code: "c0de.invented.0001", user: "001234.invented")))
    }

    func freshCode() async throws -> Session.AppleCode {
        asked += 1
        return try answer.get()
    }
}

/// Every session state a test has seen, observable so a test can wait for one without a clock.
@MainActor @Observable
final class SeenStates {
    var value: [Session.State] = []
}

/// PL3.7g.min: deleting the account on the phone, end to end on the platform: the session harness's manager and
/// client against a stubbed server, and the person's store on disk (an in-memory database would erase nothing real).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AccountDeletionTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("delete-\(UUID().uuidString)", isDirectory: true)
    let userID = SessionHarness.signedIn.userID

    func environment(_ h: SessionHarness) -> Platform.AppEnvironment {
        let folder = folder
        let store = h.store
        return Platform.AppEnvironment(
            configuration: .resolve(.local, info: [:], isRelease: false), log: h.recorder, session: h.manager, client: h.client,
            reachability: h.reachability,
            invites: Session.InviteCenter(store: h.store, client: h.client, session: h.manager, log: h.recorder),
            floor: Platform.VersionFloor(runningVersion: "1.0", log: h.recorder),
            openDatabase: { try Store.LocalDatabase.onDisk(ownerUserID: $0, directory: folder) },
            firstAuthorization: h.store,
            pendingInviteCode: { try? await store.pendingInviteCode() }
        )
    }

    func rows() throws -> Int {
        let database = try Store.LocalDatabase.onDisk(ownerUserID: userID, directory: folder)
        return try database.writer.read { try Store.OutboxRow.fetchCount($0) }
    }

    /// Signed in, the store open on disk with one unsent entry, a pending invite and Apple's kept first authorization.
    func signedInWithWords(_ h: SessionHarness, _ env: Platform.AppEnvironment) async throws {
        try h.keychain.write(Data("7KQ2".utf8), account: "pending_invite_code")
        await h.store.keep(Session.KeptFirstAuthorization(appleUser: "001234.invented", givenName: "sam", familyName: nil, email: nil))
        env.startSession()
        // the store opens behind a queue of main-actor hops: wait for it to open, not for a guess at how long that takes
        await observedUntil { env.outbox != nil }
        let outbox = try #require(env.outbox)
        try await outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "unsent words", createdAt: Date())))
        #expect(try rows() == 1)
    }

    /// Whether the session ever read as ended by the server ("please sign in again").
    private static func flashedSignInAgain(_ states: [Session.State]) -> Bool {
        states.contains { state in
            if case .signedOut(_, .revoked) = state {
                return true
            }
            return false
        }
    }

    private func states(_ h: SessionHarness) -> SeenStates {
        let seen = SeenStates()
        let stream = h.manager.states()
        Task { for await state in stream {
            seen.value.append(state)
        } }
        return seen
    }

    // MARK: Nothing sent

    @Test("Apple's sheet closed: nothing is sent, the flag is never set, and the phone keeps everything")
    func appleCancelledSendsNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)

        let outcome = await env.deleteAccount(apple: FakeApple(.failure(Session.SignInError.cancelled)))

        #expect(outcome == .cancelledAtApple)
        #expect(h.requests(to: "/v2/account").isEmpty)
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(h.stored() == SessionHarness.signedIn)
        #expect(env.outbox != nil)
        #expect(try rows() == 1)
        #expect(h.recorder.events.contains(.accountDeletion(.cancelledAtApple)))
    }

    @Test("a different Apple account chosen: nothing is sent and nothing changes")
    func aDifferentAppleAccountSendsNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)

        let outcome = await env.deleteAccount(apple: FakeApple(.success(.init(code: "c0de.other", user: "009999.someone.else"))))

        #expect(outcome == .failed(.differentAppleAccount))
        #expect(h.requests(to: "/v2/account").isEmpty)
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(try rows() == 1)
    }

    @Test("offline: Apple isn't asked and nothing starts")
    func offlineStartsNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        h.reachability.set(online: false)
        let apple = FakeApple.same()

        #expect(await env.deleteAccount(apple: apple) == .offline)

        #expect(apple.asked == 0)
        #expect(StubProtocol.requests(on: h.session).isEmpty)
        #expect(h.keychain.contents["pending_deletion"] == nil)
    }

    // MARK: Under way

    @Test("202: the flag is set before sending, the body is the contract's, the phone is erased, and nothing more goes out")
    func acceptedErasesEverything() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let seen = states(h)
        let flagAtSend = Platform.Box<Data?>(nil)
        let keychain = h.keychain
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { _, _ in
            flagAtSend.value = keychain.contents["pending_deletion"]
            return (202, accepted)
        }])

        let outcome = await env.deleteAccount(apple: FakeApple.same())

        #expect(outcome == .deleted)
        #expect(flagAtSend.value != nil, "the flag is kept BEFORE the request goes out")
        let sent = try #require(h.requests(to: "/v2/account").first)
        #expect(sent.httpMethod == "DELETE")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer invented.access.token")
        #expect(h.bodies(to: "/v2/account").first?["confirm"] as? String == "delete")
        #expect(h.bodies(to: "/v2/account").first?["appleAuthorizationCode"] as? String == "c0de.invented.0001")
        #expect(env.outbox == nil && env.journalData == nil)
        #expect(try rows() == 0, "the unsent entry went with the account")

        // Between the 202 and the end: held. No token is handed out, so no request goes out, and nothing signs out.
        let afterSend = StubProtocol.requests(on: h.session).count
        await #expect(throws: Backend.Failure(.unauthenticated)) { _ = try await h.client.send(SessionDoor()) }
        await h.manager.becameActive()
        #expect(StubProtocol.requests(on: h.session).count == afterSend)
        #expect(await h.manager.state == .signedIn(userID: userID, access: .member), "the goodbye shows over a held session")

        await env.finishAccountDeletion()

        #expect(h.keychain.contents.isEmpty, "session, signed-in-before, pending invite, first authorization and the flag")
        #expect(h.mirror().isEmpty)
        #expect(await h.manager.state == .signedOut(hasSignedInBefore: false, reason: .none), "the splash, never welcome back")
        #expect(StubProtocol.requests(on: h.session).count == afterSend, "no sign-out or refresh with the dead tokens")
        #expect(h.recorder.events.contains(.accountDeletion(.finished)))
        await observedUntil { seen.value.last == .signedOut(hasSignedInBefore: false, reason: .none) }
        #expect(!Self.flashedSignInAgain(seen.value), "no 'please sign in again' flash")
        #expect(!String(describing: h.recorder.events).contains("c0de"), "the Apple code is never in a log line")
    }

    @Test("a Google-only person: Apple's sheet is never shown, no code is sent, and the deletion goes through")
    func googleOnlyNeverAsksApple() async throws {
        let apple = SessionHarness.signedIn
        let google = Session.Credentials(
            accessToken: apple.accessToken, accessTokenExpiresAt: apple.accessTokenExpiresAt, refreshToken: apple.refreshToken,
            userID: apple.userID, access: apple.access, firstName: apple.firstName, provider: .google, appleUserID: nil
        )
        let h = try SessionHarness(stored: google)
        let env = environment(h)
        env.startSession()
        await observedUntil { env.outbox != nil }
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { _, _ in (202, accepted) }])
        // an Apple sheet that would fail the person if it were ever shown
        let sheet = FakeApple(.failure(Session.SignInError.cancelled))

        let outcome = await env.deleteAccount(apple: sheet)

        #expect(outcome == .deleted)
        #expect(sheet.asked == 0, "no Apple sheet for a Google-only person")
        let sent = try #require(h.requests(to: "/v2/account").first)
        #expect(sent.httpMethod == "DELETE")
        #expect(h.bodies(to: "/v2/account").first?["confirm"] as? String == "delete")
        #expect(h.bodies(to: "/v2/account").first?["appleAuthorizationCode"] == nil, "no Apple code in the body")
        #expect(try rows() == 0)
    }

    @Test("an Apple person is still asked, even when the sheet is cancelled (nothing sent)")
    func applePersonStillAsksApple() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let apple = FakeApple(.failure(Session.SignInError.cancelled))

        #expect(await env.deleteAccount(apple: apple) == .cancelledAtApple)

        #expect(apple.asked == 1)
        #expect(h.requests(to: "/v2/account").isEmpty)
    }

    @Test("session_revoked on the DELETE with no earlier try is a request that never landed: notNow, nothing erased")
    func aRevokedAnswerWithNoPriorFlagErasesNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let revoked = try Fixtures.data("00", "error.session_revoked")
        h.serve(["/v2/account": { _, _ in (401, revoked) }])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.notNow))

        #expect(try rows() == 1)
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(h.requests(to: "/v2/auth/refresh").isEmpty)
    }

    @Test("session_revoked on a retry whose flag was already set is not proof (1P review M2): nothing erased, the flag waits")
    func aRevokedAnswerWithAPriorFlagErasesNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        try await h.store.markDeletionPending()
        let revoked = try Fixtures.data("00", "error.session_revoked")
        h.serve(["/v2/account": { _, _ in (401, revoked) }])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))

        #expect(try rows() == 1)
        #expect(h.keychain.contents["pending_deletion"] != nil, "the launch asks the server again")
    }

    @Test("no answer, then a retry whose refresh says account_deleted (the lock landed): under way, the flag kept until the erase")
    func aRetryAfterNoAnswerWithAccountDeletedIsTheLock() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let internalError = try Fixtures.data("00", "error.internal")
        let deleted = try Fixtures.data("00", "error.account_deleted")
        h.serve(["/v2/account": { _, _ in (500, internalError) }])
        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))
        #expect(h.keychain.contents["pending_deletion"] != nil)
        #expect(try rows() == 1)

        h.advance(14 * 60 + 30) // the token now ends within 60 s: the retry needs a refresh
        h.serve(["/v2/auth/refresh": { _, _ in (401, deleted) }])
        let outcome = await env.deleteAccount(apple: FakeApple.same())

        #expect(outcome == .deleted, "the server's account_deleted is the proof")
        #expect(h.keychain.contents["pending_deletion"] != nil, "the flag stays until the erase is finished")
        #expect(try rows() == 0)
        let body = try #require(h.bodies(to: "/v2/auth/refresh").last)
        #expect(body["accessToken"] as? String != nil, "the last access token names the person if the refresh token can't")
    }

    @Test("no answer, then a retry whose refresh is session_revoked (CodeRabbit on #391, 1P review M2): not deleted, nothing erased")
    func aRetryAfterNoAnswerWithARefusedRefreshErasesNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let internalError = try Fixtures.data("00", "error.internal")
        let revoked = try Fixtures.data("00", "error.session_revoked")
        h.serve(["/v2/account": { _, _ in (500, internalError) }])
        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))

        h.advance(14 * 60 + 30)
        h.serve(["/v2/auth/refresh": { _, _ in (401, revoked) }])
        let outcome = await env.deleteAccount(apple: FakeApple.same())

        #expect(outcome == .sessionEnded, "the session ended for another reason: back to sign-in the normal way")
        #expect(try rows() == 1, "the unsent entry is still on the phone")
        #expect(h.keychain.contents["pending_deletion"] == nil, "no delete landed, so no launch erases the phone later")
    }

    @Test("no answer, then a retry whose refresh also gets no answer: still no answer, the flag stays")
    func aRetryAfterNoAnswerWithAFailingRefreshKeepsTheFlag() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let internalError = try Fixtures.data("00", "error.internal")
        h.serve(["/v2/account": { _, _ in (500, internalError) }])
        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))

        h.advance(14 * 60 + 30)
        h.serve(["/v2/auth/refresh": { _, _ in (500, internalError) }])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))
        #expect(h.keychain.contents["pending_deletion"] != nil)
        #expect(try rows() == 1)
    }

    @Test("who is asked for Apple: the server's word once loaded, then the account's provider, then the session's")
    func usesAppleDecision() {
        let apple = SessionHarness.signedIn
        let google = Self.google
        typealias Env = Platform.AppEnvironment
        // loaded: the server's own fact, whatever the provider says
        #expect(!Env.usesApple(needsAppleConfirmation: false, accountProvider: .apple, credentials: apple), "a kept Apple token")
        #expect(Env.usesApple(needsAppleConfirmation: true, accountProvider: .google, credentials: google))
        // not loaded: the provider
        #expect(!Env.usesApple(needsAppleConfirmation: nil, accountProvider: .google, credentials: apple))
        #expect(Env.usesApple(needsAppleConfirmation: nil, accountProvider: .apple, credentials: google))
        #expect(Env.usesApple(needsAppleConfirmation: nil, accountProvider: .unknown, credentials: google))
        #expect(!Env.usesApple(needsAppleConfirmation: nil, accountProvider: nil, credentials: google))
        #expect(Env.usesApple(needsAppleConfirmation: nil, accountProvider: nil, credentials: apple))
        #expect(Env.usesApple(needsAppleConfirmation: nil, accountProvider: nil, credentials: nil))
    }

    static var google: Session.Credentials {
        let apple = SessionHarness.signedIn
        return Session.Credentials(
            accessToken: apple.accessToken, accessTokenExpiresAt: apple.accessTokenExpiresAt, refreshToken: apple.refreshToken,
            userID: apple.userID, access: apple.access, firstName: apple.firstName, provider: .google, appleUserID: nil
        )
    }

    @Test("409 apple_confirmation_required to a DELETE with no code: Apple is asked after all and a second DELETE carries the code")
    func appleConfirmationRequiredAsksAppleAndSendsAgain() async throws {
        let h = try SessionHarness(stored: Self.google)
        let env = environment(h)
        env.startSession()
        await observedUntil { env.outbox != nil }
        let refused = try Fixtures.data("06", "error.apple_confirmation_required")
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { count, _ in count == 0 ? (409, refused) : (202, accepted) }])
        let apple = FakeApple.same()

        let outcome = await env.deleteAccount(apple: apple)

        #expect(outcome == .deleted)
        #expect(apple.asked == 1, "the sheet shows once, after the 409")
        let bodies = h.bodies(to: "/v2/account")
        #expect(bodies.count == 2)
        #expect(bodies.first?["appleAuthorizationCode"] == nil)
        #expect(bodies.last?["appleAuthorizationCode"] as? String == "c0de.invented.0001")
        #expect(h.recorder.events.contains(.accountDeletion(.refused(.appleConfirmationRequired))))
        #expect(!String(describing: h.recorder.events).contains("c0de"))
    }

    @Test("409 after the person closes Apple's sheet: nothing more is sent, the flag goes, nothing is erased")
    func appleConfirmationRequiredThenCancelled() async throws {
        let h = try SessionHarness(stored: Self.google)
        let env = environment(h)
        env.startSession()
        await observedUntil { env.outbox != nil }
        let refused = try Fixtures.data("06", "error.apple_confirmation_required")
        h.serve(["/v2/account": { _, _ in (409, refused) }])

        #expect(await env.deleteAccount(apple: FakeApple(.failure(Session.SignInError.cancelled))) == .cancelledAtApple)

        #expect(h.requests(to: "/v2/account").count == 1)
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(env.outbox != nil)
        #expect(try await h.manager.accessToken() == "invented.access.token", "the hold is released")
    }

    @Test("409 to a DELETE that already carried Apple's code is a plain refusal: sent once, Apple asked once, nothing erased")
    func appleConfirmationRequiredWithACodeIsNotNow() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let refused = try Fixtures.data("06", "error.apple_confirmation_required")
        h.serve(["/v2/account": { _, _ in (409, refused) }])
        let apple = FakeApple.same()

        #expect(await env.deleteAccount(apple: apple) == .failed(.notNow))

        #expect(apple.asked == 1)
        #expect(h.requests(to: "/v2/account").count == 1)
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(try rows() == 1)
    }

    @Test("the DELETE carries the token prepared under the hold: no second token fetch between the refresh and the request")
    func theDeleteCarriesThePreparedToken() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve([
            "/v2/auth/refresh": { _, _ in (200, SessionHarness.refreshAnswer()) },
            "/v2/account": { _, _ in (202, accepted) },
        ])
        h.advance(14 * 60 + 30) // the token ends within 60 s: the prepare refreshes

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .deleted)

        #expect(h.requests(to: "/v2/auth/refresh").count == 1)
        #expect(h.requests(to: "/v2/account").first?.value(forHTTPHeaderField: "Authorization") == "Bearer a2")
    }

    @Test("a 401 after sending is checked with one refresh: account_deleted means the account is locked, so the phone is erased")
    func aPlain401ThenARefusedRefreshIsDone() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let seen = states(h)
        let unauthenticated = try Fixtures.data("00", "error.unauthenticated")
        let revoked = try Fixtures.data("00", "error.account_deleted")
        h.serve([
            "/v2/account": { _, _ in (401, unauthenticated) },
            "/v2/auth/refresh": { _, _ in (401, revoked) },
        ])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .deleted)

        #expect(h.requests(to: "/v2/account").count == 1, "the delete is never replayed")
        #expect(h.requests(to: "/v2/auth/refresh").count == 1)
        #expect(try rows() == 0)
        await env.finishAccountDeletion()
        await observedUntil { seen.value.last == .signedOut(hasSignedInBefore: false, reason: .none) }
        #expect(!Self.flashedSignInAgain(seen.value), "the refused refresh doesn't end the session under the goodbye")
    }

    @Test("a 401 that was only an expired token (the phone's clock behind): the refresh works, nothing is erased, the flag goes")
    func aPlain401ThenAWorkingRefreshKeepsEverything() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let unauthenticated = try Fixtures.data("00", "error.unauthenticated")
        h.serve([
            "/v2/account": { _, _ in (401, unauthenticated) },
            "/v2/auth/refresh": { _, _ in (200, SessionHarness.refreshAnswer()) },
        ])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.notNow))

        #expect(h.requests(to: "/v2/account").count == 1)
        #expect(h.requests(to: "/v2/auth/refresh").count == 1)
        #expect(try rows() == 1)
        #expect(env.outbox != nil)
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(h.stored()?.accessToken == "a2", "the refreshed session is kept")
        #expect(try await h.manager.accessToken() == "a2", "the hold is released")
    }

    @Test(
        "a 5xx after sending may come after the lock: nothing erased, the flag KEPT for the next launch's question",
        arguments: [("error.internal", 500), ("error.upstream_unavailable", 503), ("error.upstream_timeout", 504)]
    )
    func aServerErrorKeepsTheFlag(_ fixture: String, _ status: Int) async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let body = try Fixtures.data("00", fixture)
        h.serve(["/v2/account": { _, _ in (status, body) }])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))

        #expect(h.requests(to: "/v2/account").count == 1, "sent once")
        #expect(h.keychain.contents["pending_deletion"] != nil)
        #expect(try rows() == 1)
        #expect(try await h.manager.accessToken() == "invented.access.token", "the hold is released")
    }

    // MARK: Refused or unanswered

    @Test(
        "a refusal shows the error line, erases nothing, clears the flag and leaves the session working; a retry can work",
        arguments: [("00", "error.rate_limited", 429), ("00", "error.invalid_credentials", 401)]
    )
    func aRefusalErasesNothing(_ folder: String, _ fixture: String, _ status: Int) async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        let refused = try Fixtures.data(folder, fixture)
        let accepted = try Fixtures.data("06", "account.delete.response")
        h.serve(["/v2/account": { count, _ in count == 0 ? (status, refused) : (202, accepted) }])

        let outcome = await env.deleteAccount(apple: FakeApple.same())

        #expect(outcome == .failed(fixture == "error.invalid_credentials" ? .appleRefused : .notNow))
        #expect(h.requests(to: "/v2/account").count == 1, "sent once, never retried by the client")
        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(h.stored() == SessionHarness.signedIn)
        #expect(env.outbox != nil)
        #expect(try rows() == 1)
        #expect(try await h.manager.accessToken() == "invented.access.token", "the hold is released")

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .deleted, "the retry asks Apple again and works")
    }

    @Test("no answer after sending: the error line, nothing erased, the flag kept for the next launch")
    func noAnswerKeepsTheFlag() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        h.serve(["/v2/account": { _, _ in throw URLError(.timedOut) }])

        #expect(await env.deleteAccount(apple: FakeApple.same()) == .failed(.noAnswer))

        #expect(h.keychain.contents["pending_deletion"] != nil)
        #expect(try rows() == 1)
        #expect(h.stored() == SessionHarness.signedIn)
        #expect(h.recorder.events.contains(.accountDeletion(.unsure)))
    }

    // MARK: The next launch

    @Test("killed after sending: the next launch finds the account locked and finishes the erase, with no 'sign in again'")
    func killedAfterSendingFinishesOnLaunch() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        try await h.store.markDeletionPending()
        let seen = states(h)
        let unauthenticated = try Fixtures.data("00", "error.unauthenticated")
        let revoked = try Fixtures.data("00", "error.account_deleted")
        h.serve([
            "/v2/access": { _, _ in (401, unauthenticated) },
            "/v2/auth/refresh": { _, _ in (401, revoked) },
        ])

        await env.resumeAccountDeletionIfPending()

        #expect(h.requests(to: "/v2/auth/refresh").count == 1, "one refresh tells a locked account from an expired token")
        #expect(try rows() == 0)
        #expect(h.keychain.contents.isEmpty)
        #expect(await h.manager.state == .signedOut(hasSignedInBefore: false, reason: .none))
        await observedUntil { seen.value.last == .signedOut(hasSignedInBefore: false, reason: .none) }
        #expect(!Self.flashedSignInAgain(seen.value))
    }

    @Test("a launch whose 401 was only an expired token: the refresh works, the flag goes, nothing is erased")
    func aLaunch401ThenAWorkingRefreshClearsTheFlag() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        try await h.store.markDeletionPending()
        let unauthenticated = try Fixtures.data("00", "error.unauthenticated")
        h.serve([
            "/v2/access": { _, _ in (401, unauthenticated) },
            "/v2/auth/refresh": { _, _ in (200, SessionHarness.refreshAnswer()) },
        ])

        await env.resumeAccountDeletionIfPending()

        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(try rows() == 1)
        #expect(h.stored()?.accessToken == "a2")
        #expect(h.recorder.events.contains(.accountDeletion(.resumeCleared)))
    }

    @Test("killed before the server heard: the next launch finds the session working, clears the flag and erases nothing")
    func killedBeforeTheServerHeardClearsTheFlag() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        try await h.store.markDeletionPending()
        let member = try Fixtures.data("00", "access.member")
        h.serve(["/v2/access": { _, _ in (200, member) }])

        await env.resumeAccountDeletionIfPending()

        #expect(h.keychain.contents["pending_deletion"] == nil)
        #expect(h.stored() == SessionHarness.signedIn)
        #expect(try rows() == 1)
        #expect(h.recorder.events.contains(.accountDeletion(.resumeCleared)))
        #expect(try await h.manager.accessToken() == "invented.access.token")
    }

    @Test("a launch that can't reach the server keeps the flag and erases nothing")
    func aLaunchOfflineKeepsTheFlag() async throws {
        let h = try SessionHarness()
        let env = environment(h)
        try await signedInWithWords(h, env)
        try await h.store.markDeletionPending()
        h.reachability.set(online: false)

        await env.resumeAccountDeletionIfPending()

        #expect(h.keychain.contents["pending_deletion"] != nil)
        #expect(try rows() == 1)
        #expect(h.recorder.events.contains(.accountDeletion(.resumeKept)))
    }

    @Test("the session already gone with the flag set: the next launch erases everything, signed-in-before included")
    func noSessionWithTheFlagFinishes() async throws {
        let h = try SessionHarness(stored: nil)
        try h.keychain.write(Data("1".utf8), account: "has_signed_in_before")
        try await h.store.markDeletionPending()
        let env = environment(h)

        await env.resumeAccountDeletionIfPending()

        #expect(h.keychain.contents.isEmpty)
        #expect(await h.manager.state == .signedOut(hasSignedInBefore: false, reason: .none))
        #expect(StubProtocol.requests(on: h.session).isEmpty)
    }

    @Test("no flag: a launch asks nothing")
    func noFlagAsksNothing() async throws {
        let h = try SessionHarness()
        let env = environment(h)

        await env.resumeAccountDeletionIfPending()

        #expect(StubProtocol.requests(on: h.session).isEmpty)
        #expect(h.stored() == SessionHarness.signedIn)
    }

    // MARK: The sequence alone

    @Test("the resume decision: 200 clears, only account_deleted finishes, a session ended otherwise clears, anything else keeps")
    func theResumeDecision() {
        #expect(Session.DeletionResume.after(nil) == .clear)
        #expect(Session.DeletionResume.after(Session.accountDeleted) == .finish)
        #expect(Session.DeletionResume.after(.sessionRevoked) == .clear, "not proof (1P review M2)")
        #expect(Session.DeletionResume.after(.unauthenticated) == .keep)
        #expect(Session.DeletionResume.after(.suspended) == .keep)
        #expect(Session.DeletionResume.after(.offline) == .keep)
        #expect(Session.DeletionResume.after(.internal) == .keep)
    }
}
