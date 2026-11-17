import Foundation
@testable import Retrospect
import Testing

@Suite(.timeLimit(.minutes(1)))
struct EndpointTests {
    @Test func goalsReadIsAnAuthenticatedGetWithNoBodyOrQuery() {
        let endpoint = Backend.Endpoints.GoalsRead()
        #expect(endpoint.method == .get)
        #expect(endpoint.path == .goalsRead)
        #expect(endpoint.path.rawValue == "/v2/goals/read")
        #expect(endpoint.requiresAuth)
        #expect(endpoint.body == nil)
        #expect(endpoint.query.isEmpty && endpoint.pathParameters.isEmpty)
        #expect(endpoint.idempotencyKey == nil)
    }

    @Test func goalsReadRequestCarriesTheBearerHeader() async throws {
        let client = FixtureServer().client()
        let request = try await client.request(for: Backend.Endpoints.GoalsRead(), token: "goals-test-access")
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/v2/goals/read")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer goals-test-access")
        #expect(request.httpBody == nil && request.url?.query == nil)
    }

    @Test("You's eight paths are diagnostic templates, never filled URLs")
    func youTemplates() {
        let paths: [Backend.PathTemplate] = [
            .youPortrait,
            .youUnderstanding,
            .youNodeByKindByID,
            .youClaimVerdict,
            .youSearch,
            .youSearchSources,
            .youSourceByKindByID,
            .sources,
        ]
        #expect(paths.map(\.rawValue) == [
            "/v2/you/portrait",
            "/v2/you/understanding",
            "/v2/you/nodes/:kind/:id",
            "/v2/you/claims/:kind/:id/verdict",
            "/v2/you/search",
            "/v2/you/search/sources",
            "/v2/you/sources/:kind/:id",
            "/v2/sources",
        ])
        #expect(paths.allSatisfy { Platform.Diagnostics.Route($0).rawValue == $0.rawValue })
    }

    @Test("meta is a public GET with no body, no key and the default timeout")
    func metaIsAPublicGet() {
        let meta = Backend.Endpoints.Meta()

        #expect(meta.method == .get)
        #expect(meta.path == .meta)
        #expect(meta.path.rawValue == "/v2/meta")
        #expect(!meta.requiresAuth)
        #expect(meta.body == nil)
        #expect(meta.idempotencyKey == nil)
        #expect(meta.pathParameters.isEmpty)
        #expect(meta.query.isEmpty)
        #expect(meta.timeout == .seconds(20))
    }

    @Test("send report is an authenticated POST keyed by the report id, with a long timeout")
    func sendReportIsAPostKeyedByTheReportID() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-4000-8000-0000000000d1"))
        let report = Platform.Diagnostics.Report(
            reportID: id, createdAt: Date(timeIntervalSince1970: 1_792_569_604), note: nil,
            environment: Platform.Diagnostics.Environment(sources: .init(
                info: nil, osVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0), machine: "arm64",
                locale: Locale(identifier: "en_US"), timeZone: .gmt, contentSize: .large, reduceMotion: false, voiceOver: false,
                network: .unknown, freeDiskBytes: nil
            )),
            account: .init(provider: .apple, access: .member, entitlement: .trial),
            events: [], network: [], outbox: .empty, failures: [], performance: .none, crashes: []
        )
        let send = Backend.Endpoints.SendReport(report: report)

        #expect(send.method == .post)
        #expect(send.path == .diagnostics)
        #expect(send.path.rawValue == "/v2/diagnostics")
        #expect(send.requiresAuth)
        #expect(send.body == report)
        #expect(send.idempotencyKey == id)
        #expect(send.timeout == .seconds(60))
    }

    @Test("the auth doors: apple and refresh are public POSTs, signout needs the token; refresh and signout wait ten seconds")
    func theAuthDoors() {
        let apple = Backend.Endpoints.AppleSignIn(.init(identityToken: "t", authorizationCode: "c", rawNonce: "n", firstAuthorization: nil))
        let refresh = Backend.Endpoints.Refresh(refreshToken: "r")
        let signOut = Backend.Endpoints.SignOut(refreshToken: "r")

        #expect(apple.method == .post && apple.path.rawValue == "/v2/auth/apple" && !apple.requiresAuth)
        #expect(refresh.method == .post && refresh.path.rawValue == "/v2/auth/refresh" && !refresh.requiresAuth)
        #expect(signOut.method == .post && signOut.path.rawValue == "/v2/auth/signout" && signOut.requiresAuth)
        #expect(refresh.timeout == .seconds(10))
        #expect(signOut.timeout == .seconds(10))
        #expect(refresh.body == Backend.RefreshTokenBody(refreshToken: "r"))
        #expect(signOut.body == Backend.RefreshTokenBody(refreshToken: "r"))
        #expect([apple.idempotencyKey, refresh.idempotencyKey, signOut.idempotencyKey].allSatisfy { $0 == nil }, "sign-in and refresh are sent once")
    }

    @Test("the invite doors: check and redeem are authenticated POSTs with the code; only redeem carries the tear's key")
    func theInviteDoors() {
        let key = UUID()
        let check = Backend.Endpoints.InviteCheck(code: "7KQ2M9XD4RTAB")
        let redeem = Backend.Endpoints.InviteRedeem(code: "7KQ2M9XD4RTAB", key: key)

        #expect(check.method == .post && check.path.rawValue == "/v2/invites/check" && check.requiresAuth)
        #expect(check.idempotencyKey == nil, "a check is sent once and spends nothing")
        #expect(redeem.method == .post && redeem.path.rawValue == "/v2/invites/redeem" && redeem.requiresAuth)
        #expect(redeem.idempotencyKey == key)
        #expect(redeem.body == Backend.InviteCodeBody(code: "7KQ2M9XD4RTAB"))
        #expect(Backend.Endpoints.Access().path.rawValue == "/v2/access")
        #expect(Backend.Endpoints.JoinWaitlist(reason: nil).body == Backend.WaitlistBody(reason: nil))
        #expect(Backend.Endpoints.InvitesMine().method == .get)
    }

    @Test("answer guess is a keyed POST to /v2/guesses/:id with the verdict as its body")
    func answerGuessIsAKeyedPost() throws {
        let key = try #require(UUID(uuidString: "00000000-0000-4000-8000-000000000777"))
        let answer = Backend.Endpoints.AnswerGuess(guessID: "g1", content: .init(verdict: .no), key: key)

        #expect(answer.method == .post)
        #expect(answer.path == .guessByID)
        #expect(answer.path.rawValue == "/v2/guesses/:id")
        #expect(answer.pathParameters == ["id": "g1"])
        #expect(answer.requiresAuth)
        #expect(answer.idempotencyKey == key)
        #expect(try #require(String(data: Backend.Coding.encoder.encode(answer.body), encoding: .utf8)) == #"{"verdict":"no"}"#)
    }

    @Test("delete account is an authenticated DELETE to /v2/account, sent once, with the word and Apple's code")
    func deleteAccountIsAnAuthenticatedDeleteSentOnce() throws {
        let delete = Backend.Endpoints.DeleteAccount(appleAuthorizationCode: "c0de.fake.0000")

        #expect(delete.method == .delete)
        #expect(delete.path == .account)
        #expect(delete.path.rawValue == "/v2/account")
        #expect(delete.requiresAuth)
        #expect(delete.idempotencyKey == nil)
        #expect(delete.retry == .never)
        #expect(Backend.RetryPolicy.effective(delete.retry, method: .delete, hasIdempotencyKey: false).attempts == 1)
        #expect(delete.timeout == .seconds(30))
        let body = try #require(String(data: Backend.Coding.encoder.encode(delete.body), encoding: .utf8))
        #expect(body == #"{"appleAuthorizationCode":"c0de.fake.0000","confirm":"delete"}"# || body ==
            #"{"confirm":"delete","appleAuthorizationCode":"c0de.fake.0000"}"#)
    }

    @Test("the account door and the public preview are the doors a report never names")
    func theUnrecordedDoors() {
        #expect(Backend.unrecordedPaths == [.invitePreview, .account])
    }

    @Test func briefEnabledIsAnAuthenticatedPutSentOnce() async throws {
        let endpoint = Backend.Endpoints.SetBriefEnabled(enabled: false)
        #expect(endpoint.method == .put && endpoint.path == .briefsEnabled)
        #expect(endpoint.retry == .never && endpoint.timeout == .seconds(20))
        #expect(endpoint.requiresAuth && endpoint.idempotencyKey == nil)
        let request = try await FixtureServer().client().request(for: endpoint, token: "shape-access")
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/v2/briefs/enabled")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer shape-access")
        #expect(request.httpBody == Data(#"{"enabled":false}"#.utf8))
        let response = try JSONDecoder.contract.decode(
            Backend.Envelope<Backend.Endpoints.SetBriefEnabled.Response>.self,
            from: Fixtures.data("02", "briefs.enabled.response")
        )
        #expect(response.data.enabled)
    }

    @Test("every path template is a /v2 path")
    func everyPathTemplateIsAV2Path() {
        #expect(Backend.PathTemplate.allCases.allSatisfy { $0.rawValue.hasPrefix("/v2/") || $0 == .invitePreview })
    }

    @Test("the library is an authenticated GET to /v2/podcasts; cursor and limit go in the query only when given")
    func theLibraryIsAGetWithItsPage() {
        let first = Backend.Endpoints.PodcastLibrary()
        let next = Backend.Endpoints.PodcastLibrary(cursor: "MjAyNi0xMC0xMQ", limit: 20)

        #expect(first.method == .get && first.path == .podcasts && first.path.rawValue == "/v2/podcasts" && first.requiresAuth)
        #expect(first.query.isEmpty)
        #expect(next.query == [URLQueryItem(name: "cursor", value: "MjAyNi0xMC0xMQ"), URLQueryItem(name: "limit", value: "20")])
        #expect(first.idempotencyKey == nil && first.retry == .read())
        #expect(Backend.Endpoints.PodcastLibrary(limit: 100).query == [URLQueryItem(name: "limit", value: "50")], "the door refuses more than 50")
        #expect(Backend.Endpoints.PodcastLibrary(limit: 0).query == [URLQueryItem(name: "limit", value: "1")])
    }

    @Test("one episode is an authenticated GET to /v2/episodes/:id with the id as its parameter")
    func episodeByIDIsAGetWithItsID() {
        let episode = Backend.Endpoints.EpisodeByID(id: "0b6f3a52-6c1e-4d0a-9b1e-2f7c0d4e9a01")

        #expect(episode.method == .get)
        #expect(episode.path == .episodeByID && episode.path.rawValue == "/v2/episodes/:id")
        #expect(episode.pathParameters == ["id": "0b6f3a52-6c1e-4d0a-9b1e-2f7c0d4e9a01"])
        #expect(episode.requiresAuth && episode.idempotencyKey == nil)
    }

    @Test("one brief is an authenticated GET to /v2/briefs/:id with the id as its parameter, decoding the brief")
    func briefByIDIsAGetWithItsID() throws {
        let brief = Backend.Endpoints.BriefByID(id: "7c1e0d4e-9a01-4d0a-9b1e-2f7c0b6f3a52")

        #expect(brief.method == .get)
        #expect(brief.path == .briefByID && brief.path.rawValue == "/v2/briefs/:id")
        #expect(brief.pathParameters == ["id": "7c1e0d4e-9a01-4d0a-9b1e-2f7c0b6f3a52"])
        #expect(brief.requiresAuth && brief.idempotencyKey == nil)

        let body = Data("""
        {"brief":{"id":"b1","date":"2025-10-20","kind":"brief","parts":[{"text":"one.","why":null,"sources":[],"startSeconds":0}],\
        "audio":null,"createdAt":"2025-10-20T07:00:00Z"}}
        """.utf8)
        let found = try Backend.Coding.decoder.decode(Backend.Endpoints.BriefByID.Found.self, from: body)
        #expect(found.brief.id == "b1" && found.brief.date == "2025-10-20" && found.brief.audio == nil)
    }

    @Test("episode feedback is a POST to /v2/episodes/:id/feedback keyed by its clientFeedbackId, a tap sends the verdict only")
    func episodeFeedbackIsKeyedByItsID() throws {
        let id = try #require(UUID(uuidString: "AA11BB22-CC33-4D44-8E55-FF6677889900"))
        let feedback = Backend.Endpoints.EpisodeFeedback(episodeID: "ep1", content: .init(clientFeedbackID: id, verdict: .less))

        #expect(feedback.method == .post)
        #expect(feedback.path == .episodeFeedback && feedback.path.rawValue == "/v2/episodes/:id/feedback")
        #expect(feedback.pathParameters == ["id": "ep1"])
        #expect(feedback.idempotencyKey == id)
        #expect(feedback.requiresAuth)
        #expect(feedback.content.clientFeedbackId == "aa11bb22-cc33-4d44-8e55-ff6677889900")
        let encoded = try Backend.Coding.encoder.encode(feedback.content)
        let sent = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: String])
        #expect(sent == ["clientFeedbackId": "aa11bb22-cc33-4d44-8e55-ff6677889900", "verdict": "less", "given": "tap"])
    }

    @Test("an onboarding answer is a POST keyed by its clientEntryId, retried with the same key, sent as the contract writes it")
    func anOnboardingAnswerIsKeyedByItsClientEntryID() throws {
        let id = try #require(UUID(uuidString: "B1F0C6A2-4C1E-4A57-9D34-0F8F6F2E1A02"))
        let body = Backend.Endpoints.OnboardingAnswer.Body(
            questionKey: .highLow, text: "", given: .skipped, clientEntryID: id, createdAt: Date(timeIntervalSince1970: 1_792_588_180)
        )
        let answer = Backend.Endpoints.OnboardingAnswer(body: body)

        #expect(answer.method == .post)
        #expect(answer.path == .onboardingAnswers && answer.path.rawValue == "/v2/onboarding/answers")
        #expect(answer.requiresAuth)
        #expect(answer.idempotencyKey == id, "the key is the answer's own id, so a retry can't make a second answer")
        #expect(answer.retry == .keyedWrite())
        let json = try #require(String(data: Backend.Coding.encoder.encode(answer.body), encoding: .utf8))
        #expect(json ==
            #"{"clientEntryId":"b1f0c6a2-4c1e-4a57-9d34-0f8f6f2e1a02","createdAt":"2026-10-21T13:09:40.000Z","given":"skipped","questionKey":"high.low","text":""}"#)
    }

    @Test("onboarding complete is an authenticated POST with an empty object as its body and no key")
    func onboardingCompleteIsAPostWithAnEmptyBody() throws {
        let complete = Backend.Endpoints.OnboardingComplete()

        #expect(complete.method == .post)
        #expect(complete.path == .onboardingComplete && complete.path.rawValue == "/v2/onboarding/complete")
        #expect(complete.requiresAuth && complete.idempotencyKey == nil)
        let body = try #require(complete.body)
        #expect(try #require(String(data: Backend.Coding.encoder.encode(body), encoding: .utf8)) == "{}")
    }

    @Test("F338: the voice door is an authenticated POST of the lines, never retried; clips decode in order, a missing one is nil")
    func voiceSpeak() throws {
        let speak = Backend.Endpoints.VoiceSpeak(lines: ["first, where are you based?", "take your time."], fixed: true)
        #expect(speak.method == .post)
        #expect(speak.path == .voiceSpeak && speak.path.rawValue == "/v2/voice/speak")
        #expect(speak.requiresAuth && speak.idempotencyKey == nil)
        #expect(speak.retry == .never)
        #expect(speak.timeout == VoiceTiming.voicePrepareTimeout)
        #expect(Backend.Endpoints.VoiceSpeak(lines: ["one line"], fixed: false).timeout == VoiceTiming.voiceFetchTimeout)
        let body = try #require(speak.body)
        #expect(try #require(String(data: Backend.Coding.encoder.encode(body), encoding: .utf8))
            == #"{"fixed":true,"lines":["first, where are you based?","take your time."]}"#)
        let reply = try Backend.Coding.decoder.decode(
            Backend.Endpoints.VoiceSpeak.Spoken.self,
            from: Data(#"{"format":"mp3","clips":[{"audio":"bXAz"},{"audio":null},{"audio":"not base64!"}]}"#.utf8)
        )
        #expect(reply.audio == [Data("mp3".utf8), nil, nil])
        let other = try Backend.Coding.decoder.decode(
            Backend.Endpoints.VoiceSpeak.Spoken.self, from: Data(#"{"format":"wav","clips":[{"audio":"bXAz"}]}"#.utf8)
        )
        #expect(other.audio == [nil], "a format the player was not built for is not played")
    }

    @Test("WK.onboarding-voice: reflect is an authenticated POST of the question and the answer, never retried")
    func onboardingReflect() throws {
        let reflect = Backend.Endpoints.OnboardingReflect(question: "first, where are you based?", answer: "i'm in london")
        #expect(reflect.method == .post)
        #expect(reflect.path == .onboardingReflect && reflect.path.rawValue == "/v2/onboarding/reflect")
        #expect(reflect.requiresAuth && reflect.idempotencyKey == nil)
        #expect(reflect.timeout == VoiceTiming.reflectTimeout)
        #expect(reflect.retry == .never)
        let body = try #require(reflect.body)
        #expect(try #require(String(data: Backend.Coding.encoder.encode(body), encoding: .utf8))
            == #"{"answer":"i'm in london","question":"first, where are you based?"}"#)
        let reply = try Backend.Coding.decoder.decode(
            Backend.Endpoints.OnboardingReflect.Reflected.self, from: Data(#"{"reflection":"london. got it.","placeholder":true}"#.utf8)
        )
        #expect(reply == .init(reflection: "london. got it.", placeholder: true))
        // F371: with the voice asked for, the line's audio comes back in the same answer
        let voiced = Backend.Endpoints.OnboardingReflect(question: "q?", answer: "a", voice: true)
        let voicedBody = try #require(voiced.body)
        #expect(try #require(String(data: Backend.Coding.encoder.encode(voicedBody), encoding: .utf8))
            == #"{"answer":"a","question":"q?","voice":true}"#)
        let both = try Backend.Coding.decoder.decode(
            Backend.Endpoints.OnboardingReflect.Reflected.self, from: Data(#"{"reflection":"noted.","placeholder":false,"audio":"bXAz"}"#.utf8)
        )
        #expect(both.clip == Data("mp3".utf8))
        #expect(reply.clip == nil)
    }
}
