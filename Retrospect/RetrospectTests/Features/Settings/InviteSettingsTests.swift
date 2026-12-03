import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct InviteSettingsTests {
    private static let code = "7KQ2M9XD4RTAB"
    private static let link = "https://retro.example/i/\(code)"

    private static func mine(_ rows: [(id: String, link: String?, state: String)]) throws -> Session.InvitesMine {
        let invites = rows.map { row -> [String: Any] in
            [
                "id": row.id, "link": row.link as Any? ?? NSNull(), "createdAt": "2026-10-21T08:00:04.200Z",
                "state": row.state, "usedBy": row.state == "used" ? "someone" : NSNull(),
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: ["invites": invites])
        return try Backend.Coding.decoder.decode(Session.InvitesMine.self, from: data)
    }

    // MARK: - states

    @Test func noInvitesAtAllIsNoneYet() throws {
        #expect(try InviteListState.from(Self.mine([])) == .noneYet)
    }

    @Test func everyInviteUsedIsNoneLeft() throws {
        let used = try Self.mine([("a", nil, "used"), ("b", nil, "revoked"), ("c", nil, "used")])
        #expect(InviteListState.from(used) == .noneLeft)
    }

    @Test func anUnusedInviteWithoutALinkIsNotReadyNotNoneLeft() throws {
        #expect(try InviteListState.from(Self.mine([("a", nil, "unused")])) == .notReady)
    }

    @Test func unusedInvitesWithLinksAreOffered() throws {
        let state = try InviteListState.from(Self.mine([("a", Self.link, "unused"), ("b", nil, "used")]))
        #expect(try state == .content([InviteOffer(id: "a", link: #require(URL(string: Self.link)))]))
    }

    @Test func aUsedInviteIsNeverOfferedEvenWithALink() throws {
        let state = try InviteListState.from(Self.mine([("a", Self.link, "used"), ("b", Self.link, "revoked")]))
        #expect(state == .noneLeft)
    }

    @Test func theModelWalksLoadingThenContent() async throws {
        let answer = try Self.mine([("a", Self.link, "unused")])
        let model = InviteListModel { answer }
        #expect(model.state == .loading)
        await model.load()
        #expect(try model.state == .content([InviteOffer(id: "a", link: #require(URL(string: Self.link)))]))
    }

    @Test func offlineAndFailedAreToldApart() async {
        let offline = InviteListModel { throw Backend.Failure(.offline) }
        await offline.load()
        #expect(offline.state == .offline)

        // DS-001: a server that doesn't answer is a failure with try again, never offline
        for kind in [Backend.Failure.Kind.timedOut, .transport] {
            let silent = InviteListModel { throw Backend.Failure(kind) }
            await silent.load()
            #expect(silent.state == .failed(nil))
        }

        let broken = InviteListModel { throw Backend.Failure(.internal, message: "something broke") }
        await broken.load()
        #expect(broken.state == .failed("something broke"))

        let unknown = InviteListModel { throw URLError(.badServerResponse) }
        await unknown.load()
        #expect(unknown.state == .failed(nil))
    }

    @Test func tryAgainAfterAFailureCanSucceed() async throws {
        let answer = try Self.mine([("a", Self.link, "unused")])
        let counter = Counter()
        let model = InviteListModel {
            if counter.next() == 1 {
                throw Backend.Failure(.offline)
            }
            return answer
        }
        await model.load()
        #expect(model.state == .offline)
        await model.load()
        #expect(model.state != .offline)
        #expect(try model.state == .content([InviteOffer(id: "a", link: #require(URL(string: Self.link)))]))
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.withLock { value += 1; return value } }
    }

    // MARK: - share text

    @Test func theShareTextCarriesTheLinkAndTheCode() throws {
        let offer = try InviteOffer(id: "a", link: #require(URL(string: Self.link)))
        #expect(offer.code == Self.code)
        #expect(offer.shareText.contains(Self.link))
        #expect(offer.shareText.contains("\n\(Self.code)\n"))
        #expect(offer.shareText.contains("type this code"))
        let words = offer.shareText.replacingOccurrences(of: Self.link, with: "").replacingOccurrences(of: Self.code, with: "")
        #expect(words == words.lowercased())
    }

    // MARK: - nothing in logs

    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    @Test func readingTheInvitesLogsNoCode() async throws {
        let body = Data("""
        {"success":true,"data":{"invites":[{"id":"a","link":"\(Self.link)","createdAt":"2026-10-21T08:00:04.200Z","state":"unused","usedBy":null}]}}
        """.utf8)
        let session = URLSession.stubbed()
        StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request, status: 200), body) }
        let log = Platform.Log.Recorder()
        let client = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: session, tokens: Tokens(),
            reachability: ManualReachability(), clock: TestClock(), log: log
        )
        let model = InviteListModel { try await client.send(Backend.Endpoints.InvitesMine()) }
        await model.load()
        #expect(try model.state == .content([InviteOffer(id: "a", link: #require(URL(string: Self.link)))]))
        #expect(!log.events.isEmpty)
        for event in log.events {
            #expect(!String(describing: event).contains(Self.code))
            #expect(!String(reflecting: event).contains(Self.code))
        }
    }

    @Test func theInvitePagesWriteNothingToAnyLog() {
        let files = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot)
            .filter { $0.path.hasPrefix("Features/Settings/Invite/") }
        #expect(files.count == 2)
        for file in files {
            let code = ReleaseRouteTableTests.stripped(file.text)
            for banned in ["print(", "NSLog", "os_log", "Logger(", ".record(", "debugPrint", "dump("] {
                #expect(!code.contains(banned), "\(file.path) uses \(banned)")
            }
        }
    }

    // MARK: - the row

    @Test func theHubOffersOneInviteRowAndTheRootPushesIt() throws {
        let files = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot)
        let hub = try #require(files.first { $0.path == "Features/Settings/Hub/SettingsHubV0Page.swift" })
        #expect(hub.text.components(separatedBy: "\"invite someone\"").count == 2)
        #expect(hub.text.contains("action: openInvite"))
        let root = try #require(files.first { $0.path == "Features/Settings/Live/LiveSettingsRoot.swift" })
        #expect(root.text.contains("LiveInvitePage { inviting = false }"))
    }

    @Test("F262: the invite row shows when the person has codes; with referrals off (never given any) it hides")
    func inviteRowWithCodes() throws {
        let link = try #require(URL(string: "https://example.invalid/i/A"))
        #expect(SettingsHubV0Page.showsInvite(.content([InviteOffer(id: "a", link: link)])), "three codes: the row")
        #expect(SettingsHubV0Page.showsInvite(.notReady))
        #expect(SettingsHubV0Page.showsInvite(.noneLeft), "all three sent: the row stays, the page says none left")
        #expect(SettingsHubV0Page.showsInvite(.offline), "offline: the row stays, the page says so")
        #expect(SettingsHubV0Page.showsInvite(.failed(nil)))
        #expect(!SettingsHubV0Page.showsInvite(.noneYet), "MEMBER_INVITES_PER_PERSON at 0: no row, never an empty '0 invites'")
        #expect(!SettingsHubV0Page.showsInvite(.loading), "no row until the door answers, so it never shows and vanishes")
    }

    @Test("F262: the three codes from the door show the row; an empty list (referrals off) hides it")
    func inviteRowFromTheDoor() throws {
        let link = try #require(URL(string: "https://example.invalid/i/A"))
        let three = InviteListState.content((1 ... 3).map { InviteOffer(id: "\($0)", link: link) })
        #expect(SettingsHubV0Page.showsInvite(three))
        #expect(!SettingsHubV0Page.showsInvite(InviteListState.from(Session.InvitesMine(invites: []))))
    }
}
