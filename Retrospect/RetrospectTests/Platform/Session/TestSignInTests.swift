// The code under test exists in debug builds only, so these tests do too (a Release test build compiles without them).
#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// B.test-signin (change 32): the test-only sign-in. This suite runs in a debug build, where the code exists;
/// that a Release build has none of it is proved by scripts/check-test-signin-debug-only.mjs.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TestSignInTests {
    /// Invented for this file, from a repeated word so nothing here looks like (or is) a real key: 40 characters.
    private let secret = String(repeating: "invented-", count: 4) + "word"

    private final class RecordingInstaller: Session.Installing, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Session.Credentials] = []
        var fails = false
        var installed: [Session.Credentials] {
            lock.withLock { stored }
        }

        func install(_ credentials: Session.Credentials) async throws {
            if fails {
                throw Session.KeychainError(status: -25308)
            }
            lock.withLock { stored.append(credentials) }
        }
    }

    private let signedOut = Session.State.signedOut(hasSignedInBefore: false, reason: .none)

    private func answer(access: Session.AccessState = .member) -> Backend.AuthResponse {
        Backend.AuthResponse(
            accessToken: "invented.access", refreshToken: "invented-refresh", accessTokenExpiresAt: Date(timeIntervalSince1970: 1_792_570_500),
            user: .init(id: "00000000-0000-4000-8000-0000000000aa", firstName: nil, isNew: false), access: .init(state: access)
        )
    }

    // MARK: Asking

    @Test("a launch that doesn't ask gets nothing: no flag and no switch means the app runs as it always does")
    func notAsked() {
        #expect(Session.TestSignIn.request(arguments: ["Retrospect"], environment: [:]) == nil)
        // the secret alone is not a request: something must ask
        #expect(Session.TestSignIn.request(arguments: ["Retrospect", "-Data", "live"], environment: ["RETRO_TEST_SIGNIN_SECRET": secret]) == nil)
        #expect(Session.TestSignIn.request(arguments: [], environment: ["RETRO_TEST_SIGNIN": "0", "RETRO_TEST_SIGNIN_SECRET": secret]) == nil)
    }

    @Test("the flag or the switch asks; the key comes from the flag, then the environment, then the default")
    func asking() throws {
        let environment = ["RETRO_TEST_SIGNIN_SECRET": secret]
        let byFlag = try #require(Session.TestSignIn.request(arguments: ["app", "-TestSignIn"], environment: environment)).get()
        #expect(byFlag == .init(secret: secret, key: "agent"))
        let named = try #require(Session.TestSignIn.request(arguments: ["app", "-TestSignIn", "month", "-Data", "live"], environment: environment)).get()
        #expect(named.key == "month")
        let nextIsAFlag = try #require(Session.TestSignIn.request(arguments: ["app", "-TestSignIn", "-Data", "live"], environment: environment)).get()
        #expect(nextIsAFlag.key == "agent")
        let bySwitch = try #require(Session.TestSignIn.request(
            arguments: ["app"], environment: ["RETRO_TEST_SIGNIN": "1", "RETRO_TEST_SIGNIN_SECRET": secret, "RETRO_TEST_SIGNIN_KEY": "fresh"]
        )).get()
        #expect(bySwitch.key == "fresh")
    }

    @Test("asked for without a usable secret or with a bad key: a problem, and nothing to send")
    func unusable() {
        #expect(Session.TestSignIn.request(arguments: ["app", "-TestSignIn"], environment: [:]) == .failure(.noSecret))
        #expect(Session.TestSignIn.request(arguments: ["app", "-TestSignIn"], environment: ["RETRO_TEST_SIGNIN_SECRET": "short"]) == .failure(.noSecret))
        for key in ["Agent", "a b", "../x", "a:b", String(repeating: "x", count: 33), "é"] {
            #expect(
                Session.TestSignIn.request(arguments: ["app", "-TestSignIn", key], environment: ["RETRO_TEST_SIGNIN_SECRET": secret]) == .failure(.badKey),
                "\(key)"
            )
        }
    }

    @Test("a request never prints its secret")
    func theSecretIsNeverPrinted() {
        let request = Session.TestSignIn.Request(secret: secret, key: "agent")
        for text in [
            "\(request)",
            String(describing: request),
            String(reflecting: request),
            "\(Result<Session.TestSignIn.Request, Session.TestSignIn.Problem>.success(request))",
        ] {
            #expect(!text.contains(secret), "\(text)")
        }
    }

    // MARK: Running

    @Test("signed out: the door is asked once with the secret and the key, and its answer is installed as an ordinary session")
    func signsIn() async {
        let installer = RecordingInstaller()
        let asked = Platform.Box([Session.TestSignIn.Request]())
        let response = answer(access: .member)

        let outcome = await Session.TestSignIn.run(
            .success(.init(secret: secret, key: "agent")),
            ask: { request in
                asked.value.append(request)
                return .success(response)
            },
            installer: installer, state: { signedOut }
        )

        #expect(outcome == .signedIn(access: .member))
        #expect(asked.value == [.init(secret: secret, key: "agent")])
        #expect(installer.installed == [Session.Credentials(
            accessToken: "invented.access", accessTokenExpiresAt: Date(timeIntervalSince1970: 1_792_570_500), refreshToken: "invented-refresh",
            userID: "00000000-0000-4000-8000-0000000000aa", access: .member, firstName: nil, provider: .unknown, appleUserID: nil
        )])
    }

    @Test("someone already signed in is left alone: the door is never asked")
    func alreadySignedIn() async {
        let installer = RecordingInstaller()
        let asks = Platform.Box(0)
        let response = answer()

        let outcome = await Session.TestSignIn.run(
            .success(.init(secret: secret, key: "agent")),
            ask: { _ in
                asks.value += 1
                return .success(response)
            },
            installer: installer, state: { .signedIn(userID: "someone", access: .member) }
        )

        #expect(outcome == .alreadySignedIn)
        #expect(asks.value == 0)
        #expect(installer.installed.isEmpty)
    }

    @Test("it waits for the session's first answer, and gives up without sending if the session can't be read")
    func waitsForTheSession() async {
        let installer = RecordingInstaller()
        let reads = Platform.Box(0)
        let response = answer()
        let state: @MainActor () -> Session.State? = {
            reads.value += 1
            return reads.value > 3 ? .signedOut(hasSignedInBefore: false, reason: .none) : nil
        }

        let outcome = await Session.TestSignIn.run(
            .success(.init(secret: secret, key: "agent")), ask: { _ in .success(response) }, installer: installer, state: state, pause: { _ in }
        )
        #expect(outcome == .signedIn(access: .member))

        let asks = Platform.Box(0)
        for unreadable in [Session.State?.none, .locked] {
            let stuck = await Session.TestSignIn.run(
                .success(.init(secret: secret, key: "agent")),
                ask: { _ in
                    asks.value += 1
                    return .success(response)
                },
                installer: RecordingInstaller(), state: { unreadable }, pause: { _ in }
            )
            #expect(stuck == .failed(.sessionUnreadable))
        }
        #expect(asks.value == 0)
    }

    @Test("a problem with the request, a refusal, no answer, or a refused save: failed, with nothing installed")
    func failures() async {
        let installer = RecordingInstaller()
        let request = Result<Session.TestSignIn.Request, Session.TestSignIn.Problem>.success(.init(secret: secret, key: "agent"))

        let noSecret = await Session.TestSignIn.run(.failure(.noSecret), ask: { _ in .failure(.noAnswer) }, installer: installer, state: { signedOut })
        #expect(noSecret == .failed(.noSecret))
        let refused = await Session.TestSignIn.run(request, ask: { _ in .failure(.refused(status: 401)) }, installer: installer, state: { signedOut })
        #expect(refused == .failed(.refused(status: 401)))
        let silent = await Session.TestSignIn.run(request, ask: { _ in .failure(.noAnswer) }, installer: installer, state: { signedOut })
        #expect(silent == .failed(.noAnswer))
        let garbled = await Session.TestSignIn.run(request, ask: { _ in .failure(.unreadableAnswer) }, installer: installer, state: { signedOut })
        #expect(garbled == .failed(.unreadableAnswer))
        #expect(installer.installed.isEmpty)

        let refusing = RecordingInstaller()
        refusing.fails = true
        let response = answer()
        let notSaved = await Session.TestSignIn.run(request, ask: { _ in .success(response) }, installer: refusing, state: { signedOut })
        #expect(notSaved == .failed(.notSaved))
    }

    // MARK: The door

    @Test("the door is a POST of exactly the secret and the key to /v2/auth/test, with no Authorization header")
    func theRequest() throws {
        let call = try Backend.TestSignInDoor.request(secret: secret, key: "month", baseURL: #require(URL(string: "https://example.invalid")))

        #expect(call.url?.absoluteString == "https://example.invalid/v2/auth/test")
        #expect(call.httpMethod == "POST")
        #expect(call.value(forHTTPHeaderField: "Authorization") == nil)
        let sent = try #require(call.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: sent) as? [String: String])
        #expect(body == ["secret": secret, "key": "month"])
    }

    @Test("the door reads the contract's sign-in answer; a refusal carries only its status; silence and nonsense say so")
    func theDoor() async throws {
        let session = URLSession.stubbed()
        defer { StubProtocol.clear(session) }
        let base = try #require(URL(string: "https://example.invalid"))
        let fixture = try Fixtures.data("00", "auth.response")

        StubProtocol.register(on: session) { (HTTPURLResponse.stub($0), fixture) }
        let ok = await Backend.TestSignInDoor.ask(secret: secret, key: "agent", baseURL: base, session: session)
        #expect((try? ok.get())?.accessToken.isEmpty == false)

        StubProtocol.register(on: session) { (
            HTTPURLResponse.stub($0, status: 401),
            Data(#"{"success":false,"error":{"code":"invalid_credentials","message":"x"}}"#.utf8)
        ) }
        #expect(await Backend.TestSignInDoor.ask(secret: secret, key: "agent", baseURL: base, session: session) == .failure(.refused(status: 401)))

        StubProtocol.register(on: session) { _ in throw URLError(.timedOut) }
        #expect(await Backend.TestSignInDoor.ask(secret: secret, key: "agent", baseURL: base, session: session) == .failure(.noAnswer))

        StubProtocol.register(on: session) { (HTTPURLResponse.stub($0), Data("not json".utf8)) }
        #expect(await Backend.TestSignInDoor.ask(secret: secret, key: "agent", baseURL: base, session: session) == .failure(.unreadableAnswer))
    }
}
#endif
