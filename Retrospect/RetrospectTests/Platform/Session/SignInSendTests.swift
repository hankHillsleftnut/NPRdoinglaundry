import Foundation
@testable import Retrospect
import Testing

/// B.signin-retry (change 24): how a sign-in door is sent. It waits for the wake, and sends exactly once
/// more when the first send got no real answer. (Why the second send is safe: `Session.SignInSend`'s note,
/// pinned on the server by backend/tests/sessions-apple.test.ts.)
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SignInSendTests {
    private let recorder = Platform.Log.Recorder()
    private let backend = ScriptedBackend()
    private let pauses = Platform.Box([Duration]())

    private var endpoint: Backend.Endpoints.AppleSignIn {
        Backend.Endpoints.AppleSignIn(Backend.AppleSignInBody(
            identityToken: "invented.identity.token", authorizationCode: "invented-code", rawNonce: "invented-raw-nonce-0001", firstAuthorization: nil
        ))
    }

    private var answer: Backend.AuthResponse {
        Backend.AuthResponse(
            accessToken: "a", refreshToken: "r", accessTokenExpiresAt: Date(timeIntervalSince1970: 1_792_570_500),
            user: .init(id: "u", firstName: nil, isNew: false), access: .init(state: .member)
        )
    }

    private func sender(provider: Session.Provider = .apple, wake: Session.ServerWake? = nil) -> Session.SignInSend {
        let pauses = pauses
        return Session.SignInSend(client: backend, provider: provider, wake: wake, log: recorder, pause: { pauses.value.append($0) })
    }

    private func script(_ outcomes: [Result<Backend.AuthResponse, Backend.Failure>]) {
        backend.script(Backend.Endpoints.AppleSignIn.self, outcomes)
    }

    private var sent: [Backend.Endpoints.AppleSignIn] {
        backend.sent(Backend.Endpoints.AppleSignIn.self)
    }

    @Test("an answer on the first send: one send, no pause, nothing logged")
    func firstSendAnswers() async throws {
        script([.success(answer)])

        let response = try await sender().send(endpoint)

        #expect(response == answer)
        #expect(sent.count == 1)
        #expect(pauses.value.isEmpty)
        #expect(recorder.events.isEmpty)
    }

    @Test(
        "no real answer the first time is sent once more with the same body, after a short pause, and logged with its reason",
        arguments: [Backend.Failure.Kind.timedOut, .offline, .transport, .upstreamTimeout, .upstreamUnavailable]
    )
    func sentOnceMore(kind: Backend.Failure.Kind) async throws {
        script([.failure(Backend.Failure(kind)), .success(answer)])

        let response = try await sender().send(endpoint)

        #expect(response == answer)
        #expect(sent.count == 2)
        #expect(sent.first?.body == sent.last?.body, "the same credential and the same nonce both times")
        #expect(pauses.value == [Session.SignInSend.retryPause])
        #expect(recorder.events == [.signInRetried(provider: .apple, code: kind.storedCode)])
    }

    @Test("two sends with no real answer: the second failure is the one reported, and there is never a third send")
    func neverAThirdSend() async {
        script([.failure(Backend.Failure(.timedOut)), .failure(Backend.Failure(.offline)), .success(answer)])

        await #expect(throws: Backend.Failure(.offline)) { _ = try await sender().send(endpoint) }

        #expect(sent.count == 2)
        #expect(recorder.events.count == 1)
    }

    @Test(
        "a real answer that refuses is never sent again",
        arguments: [
            Backend.Failure.Kind.invalidCredentials, .invalidRequest, .internal, .rateLimited(retryAfter: .seconds(1)), .rateLimited(retryAfter: nil),
            .suspended, .inviteRequired, .updateRequired, .decoding, .unauthenticated, .unknown(code: "something_new"),
        ]
    )
    func refusalsAreFinal(kind: Backend.Failure.Kind) async {
        script([.failure(Backend.Failure(kind)), .success(answer)])

        await #expect(throws: Backend.Failure(kind)) { _ = try await sender().send(endpoint) }

        #expect(sent.count == 1)
        #expect(pauses.value.isEmpty)
        #expect(recorder.events.isEmpty)
    }

    @Test("the list of failures that are sent again is exactly the five with no real answer")
    func theRetryList() {
        let all: [Backend.Failure.Kind] = [
            .invalidRequest, .invalidCredentials, .unauthenticated, .sessionRevoked, .inviteRequired, .suspended, .notFound, .idempotencyMismatch,
            .updateRequired, .rateLimited(retryAfter: nil), .spendLimited(retryAfter: nil), .upstreamTimeout, .upstreamUnavailable, .internal,
            .inviteInvalid, .inviteUsed, .inviteExpired, .offline, .timedOut, .decoding, .transport, .unknown(code: "x"),
        ]
        let again = all.filter { Session.SignInSend.sendsAgain(after: $0) }
        #expect(again == [.upstreamTimeout, .upstreamUnavailable, .offline, .timedOut, .transport])
    }

    @Test("a caller cancelled during the pause stops there: no second send")
    func cancelledDuringThePause() async {
        script([.failure(Backend.Failure(.timedOut)), .success(answer)])
        let sender = Session.SignInSend(client: backend, provider: .apple, wake: nil, log: recorder, pause: { _ in throw CancellationError() })

        await #expect(throws: CancellationError.self) { _ = try await sender.send(endpoint) }

        #expect(sent.count == 1)
    }

    @Test("with a wake call still out, nothing is sent until it answers")
    func waitsForTheWake() async throws {
        script([.success(answer)])
        let held = Platform.Box<CheckedContinuation<Backend.HealthPing.Answer, Never>?>(nil)
        let wake = Session.ServerWake(
            ping: { await withCheckedContinuation { held.value = $0 } }, log: recorder, pause: { _ in try? await Task.sleep(for: .seconds(3600)) }
        )
        wake.start()
        for _ in 0 ..< 500 where held.value == nil {
            try? await Task.sleep(for: .milliseconds(2))
        }
        let sender = sender(wake: wake)
        let endpoint = endpoint

        let sending = Task { try await sender.send(endpoint) }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(sent.isEmpty, "the credential waits for the server to be up")

        held.value?.resume(returning: Backend.HealthPing.Answer(status: 200, ms: 42000))
        let response = try await sending.value

        #expect(response == answer)
        #expect(sent.count == 1)
    }

    @Test("Google's door is sent the same way, and its retry is logged as Google's")
    func googleToo() async throws {
        backend.script(Backend.Endpoints.GoogleSignIn.self, [.failure(Backend.Failure(.timedOut)), .success(answer)])
        let endpoint = Backend.Endpoints.GoogleSignIn(Backend.GoogleSignInBody(idToken: "invented.google.token", rawNonce: "invented-raw-nonce-0002"))

        let response = try await sender(provider: .google).send(endpoint)

        #expect(response == answer)
        #expect(backend.sent(Backend.Endpoints.GoogleSignIn.self).count == 2)
        #expect(recorder.events == [.signInRetried(provider: .google, code: .timedOut)])
    }
}
