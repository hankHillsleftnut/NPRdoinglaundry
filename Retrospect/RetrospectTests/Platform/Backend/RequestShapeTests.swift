import Foundation
@testable import Retrospect
import Testing

/// Exercises the real request builder without sending. Each fixture is either a row or an explicit later seam.
struct RequestShapeTests {
    private struct Row {
        let fixture: String
        let path: String
        let method: String
        let authenticated: Bool
        let keyField: String?
        let externalKey: Bool
        let build: (Backend.Client, Data) async throws -> URLRequest
    }

    private static let key = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 1, 0x23))

    private static func row<Body: Decodable>(
        _ fixture: String, _ body: Body.Type, path: String, method: String = "POST", authenticated: Bool = true,
        keyField: String? = nil, externalKey: Bool = false, endpoint: @escaping (Body) throws -> some Backend.Endpoint
    ) -> Row {
        Row(fixture: fixture, path: path, method: method, authenticated: authenticated, keyField: keyField, externalKey: externalKey) { client, data in
            let value = try Backend.Coding.decoder.decode(body, from: data)
            let door = try endpoint(value)
            #expect(door.requiresAuth == authenticated, "\(fixture)")
            return try await client.request(for: door, token: door.requiresAuth ? "shape-access" : nil)
        }
    }

    private static var rows: [Row] {
        typealias E = Backend.Endpoints
        return [
            row("00/auth-apple.request", Backend.AppleSignInBody.self, path: "/v2/auth/apple", authenticated: false) { E.AppleSignIn($0) },
            row("00/auth-apple.request.minimal", Backend.AppleSignInBody.self, path: "/v2/auth/apple", authenticated: false) { E.AppleSignIn($0) },
            row("00/refresh.request", Backend.RefreshTokenBody.self, path: "/v2/auth/refresh", authenticated: false) { E.Refresh(refreshToken: $0.refreshToken)
            },
            row("00/signout.request", Backend.RefreshTokenBody.self, path: "/v2/auth/signout") { E.SignOut(refreshToken: $0.refreshToken) },
            row("00/waitlist.request", Backend.WaitlistBody.self, path: "/v2/waitlist") { E.JoinWaitlist(reason: $0.reason) },
            row("00/redeem.request", Backend.InviteCodeBody.self, path: "/v2/invites/redeem", externalKey: true) { E.InviteRedeem(code: $0.code, key: key) },
            row("00/diagnostics.request", Platform.Diagnostics.Report.self, path: "/v2/diagnostics", keyField: "reportId") { E.SendReport(report: $0) },
            row("00/diagnostics.request.minimal", Platform.Diagnostics.Report.self, path: "/v2/diagnostics", keyField: "reportId") { E.SendReport(report: $0) },
            row("00/events.request", E.SendEvents.Batch.self, path: "/v2/events") {
                try E.SendEvents(sessionID: #require(UUID(uuidString: $0.sessionId)), events: $0.events)
            },
            row("00/feedback.request", E.SendFeedback.Body.self, path: "/v2/feedback") { E.SendFeedback(content: $0) },
            row("01/answer.create.request", E.OnboardingAnswer.Body.self, path: "/v2/onboarding/answers", keyField: "clientEntryId") {
                E.OnboardingAnswer(body: $0)
            },
            row("01/answer.create.request.skipped", E.OnboardingAnswer.Body.self, path: "/v2/onboarding/answers", keyField: "clientEntryId") {
                E.OnboardingAnswer(body: $0)
            },
            row("01/invite.check.request", Backend.InviteCodeBody.self, path: "/v2/invites/check") { E.InviteCheck(code: $0.code) },
            row("01/invite.redeem.request", Backend.InviteCodeBody.self, path: "/v2/invites/redeem", externalKey: true) {
                E.InviteRedeem(code: $0.code, key: key)
            },
            row("02/entry.create.request", E.CreateEntry.Body.self, path: "/v2/entries", keyField: "clientEntryId") {
                try E.CreateEntry(clientEntryID: #require(UUID(uuidString: $0.clientEntryId)), content: $0)
            },
            row("02/entry.create.request.voice", E.CreateEntry.Body.self, path: "/v2/entries", keyField: "clientEntryId") {
                try E.CreateEntry(clientEntryID: #require(UUID(uuidString: $0.clientEntryId)), content: $0)
            },
            row("02/thread.send.request", E.JournalSend.Body.self, path: "/v2/journal/messages", keyField: "clientMessageId") {
                let id = try #require(UUID(uuidString: $0.clientMessageId))
                return E.JournalSend(messageID: id, entry: .init(text: $0.text, kind: $0.kind, clientEntryID: id, createdAt: $0.createdAt))
            },
            row("02/briefs.enabled.request", E.SetBriefEnabled.Body.self, path: "/v2/briefs/enabled", method: "PUT") {
                E.SetBriefEnabled(enabled: $0.enabled)
            },
            row("02/guess.answer.request", E.AnswerGuess.Body.self, path: "/v2/guesses/guess_1", externalKey: true) {
                E.AnswerGuess(guessID: "guess_1", content: $0, key: key)
            },
        ]
    }

    /// These fixtures have no Backend.Endpoints type on main. Replace each entry with a row as its seam lands.
    private static let notYetAnEndpoint: [String: String] = [
        "00/auth-google.request": "PL1.4 (Google sign-in)",
        "00/public-waitlist.request": "PL1.7 (public waitlist)",
        "01/device.register.request": "PL5.1 (push registration)",
        "01/source.connect.ondevice.request": "PL3.7b2 (source connection)",
        "01/job.create.request": "CT.03-first (jobs door deferred)",
        "02/entry.edit.request": "PL3.1e (journal edit door)",
        "02/correction.request": "PL3.1e (journal correction door)",
        "02/correction.request.minimal": "PL3.1e (journal correction door)",
        "02/correction.confirm.request": "PL3.1e (journal correction confirmation)",
        "02/conversation.request": "JR.chat.data (conversation seam)",
        "03/feedback.request": "PL3.4e (podcast feedback)",
    ]

    @Test("every request fixture in contracts 00–03 is covered or names its later endpoint bite")
    func coverage() throws {
        let folders = try FileManager.default.contentsOfDirectory(atPath: Fixtures.root.path)
            .filter { $0.count == 2 && $0.allSatisfy(\.isNumber) && $0 <= "03" }
        var fixtures: Set<String> = []
        for folder in folders {
            let names = try FileManager.default.contentsOfDirectory(atPath: Fixtures.root.appendingPathComponent(folder).path)
            for name in names where name.hasSuffix(".json") && name.contains(".request") {
                fixtures.insert("\(folder)/\(name.dropLast(5))")
            }
        }
        let covered = Self.rows.map(\.fixture)
        #expect(Set(covered).count == covered.count, "duplicate row")
        #expect(Set(covered).isDisjoint(with: Self.notYetAnEndpoint.keys))
        #expect(fixtures == Set(covered).union(Self.notYetAnEndpoint.keys))
        #expect(Self.notYetAnEndpoint.values.allSatisfy { !$0.isEmpty })
    }

    @Test("the actual client request has the contract's path, headers and exact body keys")
    func requestShapes() async throws {
        let server = FixtureServer()
        let client = server.client()
        let configuration = Backend.Configuration.resolve(.local, info: [:])
        for row in Self.rows {
            let parts = row.fixture.split(separator: "/").map(String.init)
            let data = try Fixtures.data(parts[0], parts[1])
            let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let request = try await row.build(client, data)
            #expect(request.httpMethod == row.method, "\(row.fixture)")
            #expect(request.url?.path == row.path, "\(row.fixture)")
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            #expect(query.isEmpty, "request fixtures put their fields in the body")
            #expect(request.value(forHTTPHeaderField: "X-App-Version") == configuration.appVersion)
            #expect(request.value(forHTTPHeaderField: "Authorization") == (row.authenticated ? "Bearer shape-access" : nil))
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let body = try #require(request.httpBody)
            let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(Set(sent.keys) == Set(fixture.keys), "\(row.fixture)")
            let expectedKey: String? = if let field = row.keyField {
                try #require(fixture[field] as? String).lowercased()
            } else {
                row.externalKey ? Self.key.uuidString.lowercased() : nil
            }
            #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == expectedKey, "\(row.fixture)")
        }
    }
}
