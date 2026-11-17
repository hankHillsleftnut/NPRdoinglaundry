import AuthenticationServices
import CryptoKit
import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GoogleSignInTests {
    @Test("a full client id and its prefix give the same configuration")
    func fullClientID() throws {
        let prefix = try #require(Session.GoogleConfiguration(clientIDPrefix: "123-invented"))
        let full = try #require(Session.GoogleConfiguration(clientIDPrefix: " 123-invented.apps.googleusercontent.com\n"))
        #expect(full.clientID == prefix.clientID)
        #expect(full.callbackScheme == prefix.callbackScheme)
        #expect(full.redirectURI == prefix.redirectURI)
        #expect(Session.GoogleConfiguration(clientIDPrefix: ".apps.googleusercontent.com") == nil)
        #expect(Session.GoogleConfiguration(clientIDPrefix: "invalid.id.apps.googleusercontent.com") == nil)
    }

    private final class FakeGoogle: Session.GoogleAuthorizing {
        var outcome: Session.GoogleAuthorization = .success(idToken: "invented.google.token")
        var hashes: [String] = []
        var waiting: CheckedContinuation<Void, Never>?
        var holds = false

        func run(nonceHash: String) async -> Session.GoogleAuthorization {
            hashes.append(nonceHash)
            if holds {
                await withCheckedContinuation { waiting = $0 }
            }
            return outcome
        }
    }

    private func make(_ h: SessionHarness, seam: FakeGoogle? = nil) -> LiveSignIn {
        let google = seam.map {
            Session.GoogleSignIn(
                client: h.client,
                installer: h.manager,
                authorization: $0,
                makeNonce: { Session.Nonce(raw: "invented-google-nonce-for-tests") }
            )
        }
        return LiveSignIn(Session.SignInCoordinator(
            apple: Session.AppleSignIn(client: h.client, installer: h.manager, log: h.recorder),
            log: h.recorder, google: google
        ))
    }

    @Test("B03: the app as built has Google sign-in on: the project sets the client id, and its callback scheme is one the app registers")
    func theBuiltAppOffersGoogle() throws {
        // no command-line override: this is the test host's own bundle, built from the project's settings
        let config = try #require(Session.GoogleConfiguration.read(), "GOOGLE_SIGN_IN_CLIENT_ID_PREFIX is not set in the project")
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes.contains(config.callbackScheme), "Google's return address must be a URL scheme in Info.plist")
    }

    @Test("no client id means no live Google action")
    func hiddenWithoutConfiguration() throws {
        let h = try SessionHarness(stored: nil)
        let model = SignInModel(look: .splash, coordinator: make(h))
        #expect(SignInScreen(model: model).googleAction == nil)
        #expect(Session.GoogleConfiguration(clientIDPrefix: "") == nil)
        #expect(Session.GoogleConfiguration(clientIDPrefix: "$(GOOGLE_SIGN_IN_CLIENT_ID_PREFIX)") == nil)
        let configured = try #require(Session.GoogleConfiguration(clientIDPrefix: "123-invented"))
        #expect(configured.clientID == "123-invented.apps.googleusercontent.com")
        #expect(configured.callbackScheme == "com.googleusercontent.apps.123-invented")
    }

    @Test("Google holds pending through the request and hands first-run routing the backend access state once")
    func pendingAndRouting() async throws {
        let h = try SessionHarness(stored: nil)
        let answer = try Fixtures.data("00", "auth.response.waitlisted")
        h.serve(["/v2/auth/google": { _, _ in (200, answer) }])
        let seam = FakeGoogle()
        seam.holds = true
        let live = make(h, seam: seam)
        let model = SignInModel(look: .splash, coordinator: live)
        var destinations: [Session.AccessState] = []
        model.onSignedIn = { _, access in destinations.append(access) }
        let task = Task { await model.googleStarted() }
        while seam.waiting == nil {
            await Task.yield()
        }
        #expect(model.buttons == .pending)
        await model.googleStarted()
        #expect(await live.google() == .cancelled)
        #expect(seam.hashes.count == 1)
        seam.waiting?.resume()
        seam.waiting = nil
        await task.value
        #expect(destinations == [.waitlisted])
        #expect(model.arrivals == 1)
    }

    @Test("B.signin-retry: Google wakes the server as its sheet opens, and a first send that times out is sent once more")
    func wakesAndSendsOnceMore() async throws {
        let h = try SessionHarness(stored: nil)
        let answer = try Fixtures.data("00", "auth.response")
        h.serve(["/v2/auth/google": { count, _ in
            if count == 0 {
                throw URLError(.timedOut)
            }
            return (200, answer)
        }])
        let pings = Platform.Box(0)
        let wake = Session.ServerWake(
            ping: {
                pings.value += 1
                return Backend.HealthPing.Answer(status: 200, ms: 5)
            },
            log: h.recorder
        )
        let google = Session.GoogleSignIn(
            client: h.client, installer: h.manager, authorization: FakeGoogle(), log: h.recorder, wake: wake, pause: { _ in },
            makeNonce: { Session.Nonce(raw: "invented-google-nonce-for-tests") }
        )
        let live = LiveSignIn(Session.SignInCoordinator(
            apple: Session.AppleSignIn(client: h.client, installer: h.manager, log: h.recorder), log: h.recorder, google: google
        ))

        let result = await live.google()

        if case .signedIn = result {} else {
            Issue.record("expected a sign-in after the one retry, got \(result)")
        }
        #expect(pings.value == 1)
        let sent = h.requests(to: "/v2/auth/google")
        #expect(sent.count == 2)
        #expect(sent.first?.httpBody == sent.last?.httpBody)
        #expect(h.recorder.events.contains(.signInRetried(provider: .google, code: .timedOut)))
    }

    @Test("server refusal and a refused Keychain save both map to failed")
    func backendAndSaveFailure() async throws {
        let h = try SessionHarness(stored: nil)
        let refused = try Fixtures.data("00", "error.unauthenticated")
        let answer = try Fixtures.data("00", "auth.response")
        h.serve(["/v2/auth/google": { count, _ in count == 0 ? (401, refused) : (200, answer) }])
        let live = make(h, seam: FakeGoogle())
        #expect(await live.google() == .failed)
        _ = await h.manager.state
        h.keychain.failEveryCall(with: errSecInteractionNotAllowed)
        #expect(await live.google() == .failed)
        #expect(h.stored() == nil)
        #expect(h.mirror().isEmpty)
    }

    @Test("Google installs the session with the same result and access states as Apple")
    func installsSession() async throws {
        for access in [Session.AccessState.waitlisted, .approved, .member] {
            let h = try SessionHarness(stored: nil)
            let answer = try Fixtures.data("00", "auth.response")
            var response = try #require(JSONSerialization.jsonObject(with: answer) as? [String: Any])
            var data = try #require(response["data"] as? [String: Any])
            data["access"] = ["state": access.rawValue]
            response["data"] = data
            let body = try JSONSerialization.data(withJSONObject: response)
            h.serve(["/v2/auth/google": { _, _ in (200, body) }])
            let seam = FakeGoogle()
            let live = make(h, seam: seam)
            let model = SignInModel(look: .splash, coordinator: live)
            #expect(SignInScreen(model: model).googleAction != nil)
            #expect(await live.google() == .signedIn(firstName: "sam", access: access))
            #expect(await h.manager.state == .signedIn(userID: "00000000-0000-4000-8000-000000000001", access: access))
            #expect(h.stored()?.provider == .google)
            #expect(seam.hashes == [Session.Nonce.hash("invented-google-nonce-for-tests")])
            let sent = try #require(h.bodies(to: "/v2/auth/google").first)
            #expect(Set(sent.keys) == ["idToken", "rawNonce"])
            #expect(sent["idToken"] as? String == "invented.google.token")
            #expect(sent["rawNonce"] as? String == "invented-google-nonce-for-tests")
            #expect(h.requests(to: "/v2/auth/google").first?.httpMethod == "POST")
            #expect(h.requests(to: "/v2/auth/google").first?.value(forHTTPHeaderField: "Authorization") == nil)
        }
    }

    @Test("cancel is silent; failure uses Apple's words; neither installs a session")
    func cancellationAndFailure() async throws {
        let h = try SessionHarness(stored: nil)
        let seam = FakeGoogle()
        let model = SignInModel(look: .returning, coordinator: make(h, seam: seam))
        seam.outcome = .cancelled
        await model.googleStarted()
        #expect(model.phase == .rest && model.failures == 0 && model.arrivals == 0)
        seam.outcome = .failed
        await model.googleStarted()
        #expect(model.phase == .failed && model.failure == SignInModel.failureLine)
        #expect(h.requests(to: "/v2/auth/google").isEmpty)
        #expect(h.stored() == nil)
    }

    @Test("callback state and destination match before accepting a code")
    func callbackValidation() throws {
        let config = try #require(Session.GoogleConfiguration(clientIDPrefix: "123-invented"))
        let attempt = try Session.GoogleOAuthAttempt(configuration: config, nonceHash: "hashed-nonce")
        let callback = "\(config.redirectURI)?code=invented&state="
        #expect(throws: Session.GoogleOAuthError.self) {
            try attempt.code(from: #require(URL(string: callback + "wrong")))
        }
        #expect(try attempt.code(from: #require(URL(string: callback + attempt.state))) == "invented")
        #expect(throws: Session.GoogleOAuthError.self) {
            try attempt.code(from: #require(URL(string: "wrong:/oauthredirect?code=x&state=" + attempt.state)))
        }
        let query = try #require(URLComponents(url: attempt.authorizationURL, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.contains(URLQueryItem(name: "nonce", value: "hashed-nonce")))
        #expect(query.contains(URLQueryItem(name: "scope", value: "openid email profile")))
        #expect(query.contains(URLQueryItem(name: "response_type", value: "code")))
        #expect(query.contains(URLQueryItem(name: "code_challenge_method", value: "S256")))
        let exchangeBody = try #require(attempt.tokenRequest(code: "invented").httpBody)
        let exchange = try #require(String(data: exchangeBody, encoding: .utf8))
        #expect(exchange.contains("code_verifier="))
        #expect(!exchange.contains("client_secret"))
        let fields = try #require(URLComponents(string: "https://fixture.invalid/?" + exchange)?.queryItems)
        let verifier = try #require(fields.first { $0.name == "code_verifier" }?.value)
        let challenge = Session.Nonce.base64URL(Array(SHA256.hash(data: Data(verifier.utf8))))
        #expect(query.contains(URLQueryItem(name: "code_challenge", value: challenge)))
        #expect(throws: Session.GoogleOAuthError.self) {
            try attempt.code(from: #require(URL(string: callback + attempt.state + "&state=wrong")))
        }
        #expect(throws: Session.GoogleOAuthError.self) {
            try attempt.code(from: #require(URL(string: config.redirectURI + "?error=access_denied&state=wrong")))
        }
        #expect(throws: Session.SignInError.cancelled) {
            try attempt.code(from: #require(URL(string: config.redirectURI + "?error=access_denied&state=" + attempt.state)))
        }
    }

    @Test("public-client token exchange accepts only a successful response with an id token")
    func tokenExchange() async throws {
        let network = URLSession.stubbed()
        defer { StubProtocol.clear(network) }
        let config = try #require(Session.GoogleConfiguration(clientIDPrefix: "123-invented"))
        let attempt = try Session.GoogleOAuthAttempt(configuration: config, nonceHash: "hashed-nonce")
        let exchange = Backend.GoogleTokenExchange(network: network)
        StubProtocol.register(on: network) { request in
            #expect(request.url?.host == "oauth2.googleapis.com" && request.url?.path == "/token")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
            return (HTTPURLResponse.stub(request, status: 200), Data(#"{"id_token":"invented-token"}"#.utf8))
        }
        #expect(try await exchange.idToken(for: attempt, code: "invented-code") == "invented-token")
        for (status, body) in [(400, #"{"error":"invalid_grant"}"#), (200, #"{"id_token":""}"#), (200, "{}"), (200, "malformed")] {
            StubProtocol.register(on: network) { request in (HTTPURLResponse.stub(request, status: status), Data(body.utf8)) }
            await #expect(throws: (any Error).self) { try await exchange.idToken(for: attempt, code: "invented-code") }
        }
    }
}
