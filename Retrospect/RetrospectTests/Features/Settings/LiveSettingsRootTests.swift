import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveSettingsRootTests {
    @Test func accountAndSheetNameTheActualProvider() {
        for provider in [Backend.Account.SignedInWith.google, .apple] {
            let flow = SampleSignOutFlow(unsent: 0)
            let page = AccountSettingsPage(plan: nil, signedInWith: provider, flow: flow, deletion: nil, back: {})
            let sheet = SignOutSheet(flow: flow, provider: page.provider, dismiss: {})
            #expect(page.signOutCaption.contains(provider.rawValue))
            #expect(sheet.body(for: .asking(unsent: 0)).contains(provider.rawValue))
            #expect(page.signOutCaption.contains("apple") == (provider == .apple))
            #expect(sheet.body(for: .asking(unsent: 0)).contains("apple") == (provider == .apple))
            let account = Flows.Account(Backend.Account(
                signedInWith: provider, plan: nil, deletion: .init(needsAppleConfirmation: false),
                memberSince: nil, briefEnabled: nil
            ))
            let live = AccountSettingsPage(account: account, flow: flow, back: {})
            #expect(live.provider == page.provider)
            let fallback = AccountSettingsPage(account: nil, signedInWith: provider, flow: flow, back: {})
            #expect(fallback.signOutCaption == live.signOutCaption)
        }
        let unknown = AccountSettingsPage(plan: nil, flow: SampleSignOutFlow(unsent: 0), deletion: nil, back: {})
        #expect(!unknown.signOutCaption.contains("apple"))
    }

    @Test func briefSourcesAndAccountAreLive() {
        #expect(SettingsHubV0Page.rows == [.dailyBrief, .sources, .account])
        for page in SettingsHubV0Page.rows {
            #expect(SettingsHubV0Page.row(for: page) != nil)
        }
        #expect(SettingsHubV0Page.row(for: .dailyBrief)?.identifier == "settings.row.dailyBrief")
        #expect(SettingsHubV0Page.row(for: .sources)?.identifier == "settings.row.sources")
        #expect(SettingsHubV0Page.row(for: .account)?.identifier == "settings.row.account")
        #expect(!AccountSettingsPage.showsPlan(account: nil))
        #expect(!AccountSettingsPage.showsDelete(deletion: nil))
        #expect(AccountSettingsPage.showsDelete(deletion: .sample()))
        #expect(AccountSettingsPage.provider(for: .apple) == "apple")
        #expect(AccountSettingsPage.provider(for: .unknown) == nil)
        #expect(SettingsRoutes.darkFolders.isEmpty)
        #expect(!ApprovedRouteGroups.darkFolders.contains("Features/Settings"))
    }

    @Test func unknownAccountProviderUsesStoredProvider() {
        let flow = SampleSignOutFlow(unsent: 0)
        let account = Flows.Account(Backend.Account(
            signedInWith: .unknown, plan: nil, deletion: .init(needsAppleConfirmation: false),
            memberSince: nil, briefEnabled: nil
        ))
        for stored in [Backend.Account.SignedInWith.google, .apple] {
            let page = AccountSettingsPage(account: account, signedInWith: stored, flow: flow, back: {})
            #expect(page.provider == stored.rawValue)
            #expect(page.signOutCaption == "signed in with \(stored.rawValue). your entries stay; sign back in any time.")
            let sheet = SignOutSheet(flow: flow, provider: page.provider, dismiss: {})
            #expect(sheet.body(for: .asking(unsent: 0)).contains("sign back in with \(stored.rawValue) any time."))
        }
        for loaded in [Backend.Account.SignedInWith.google, .apple] {
            let known = Flows.Account(Backend.Account(
                signedInWith: loaded, plan: nil, deletion: .init(needsAppleConfirmation: false),
                memberSince: nil, briefEnabled: nil
            ))
            let page = AccountSettingsPage(account: known, signedInWith: .google, flow: flow, back: {})
            #expect(page.provider == loaded.rawValue)
        }
    }

    @Test func unknownProviderOmitsTheProviderClause() {
        let flow = SampleSignOutFlow(unsent: 0)
        let account = Flows.Account(Backend.Account(
            signedInWith: .unknown, plan: nil, deletion: .init(needsAppleConfirmation: false),
            memberSince: nil, briefEnabled: nil
        ))
        let pages = [
            AccountSettingsPage(account: nil, flow: flow, back: {}),
            AccountSettingsPage(account: account, flow: flow, back: {}),
            AccountSettingsPage(plan: nil, flow: flow, deletion: nil, back: {}),
        ]
        for page in pages {
            #expect(page.provider == nil)
            #expect(page.signOutCaption == "your entries stay; sign back in any time.")
            let sheet = SignOutSheet(flow: flow, provider: page.provider, dismiss: {})
            #expect(sheet.body(for: .asking(unsent: 0)) == "your entries, episodes and everything retro knows stay safe. sign back in any time.")
            #expect(sheet.body(for: .stuck(remaining: 1, reason: .offline)) == "some of what you wrote hasn't reached retrospect yet.")
        }
        let sheet = SignOutSheet(flow: flow, dismiss: {})
        #expect(sheet.body(for: .asking(unsent: 0)) == "your entries, episodes and everything retro knows stay safe. sign back in any time.")
    }

    @Test func oneSettingsMountAndNoOldPage() throws {
        typealias Scan = ReleaseRouteTableTests
        let files = Scan.swiftFiles(in: Scan.appRoot).filter { file in
            !SandboxFenceTests.isSandbox(file.path)
                && !file.path.hasPrefix("Features/Launcher/")
                && !file.path.hasPrefix("Sandbox/")
                && !file.path.contains("DesignSystemV2/RLab")
                && !ApprovedRouteGroups.darkFolders.contains { file.path.hasPrefix($0 + "/") }
        }.map { (path: $0.path, text: Scan.stripped($0.text)) }
        let mounts = files.filter {
            $0.path != "Features/Settings/Live/LiveSettingsRoot.swift" && Self.namesSettingsRoot($0.text)
        }
        #expect(mounts.map(\.path) == ["Features/Journal/LiveJournalRoot.swift"])
        let oldPage = #/\bAccountPage\s*\(/#
        #expect(files.filter { $0.text.firstMatch(of: oldPage) != nil }.isEmpty)
        let foot = try #require(files.first { $0.path == "Features/Entries/Drawer/Components/DrawerFoot.swift" })
        #expect(foot.text.contains("openAccount"))
    }

    private static func namesSettingsRoot(_ text: String) -> Bool {
        text.firstMatch(of: #/\bLiveSettingsRoot\b/#) != nil
    }

    @Test func mountCheckRecognizesBothInitializerForms() {
        #expect(Self.namesSettingsRoot("LiveSettingsRoot { leave() }"))
        #expect(Self.namesSettingsRoot("LiveSettingsRoot(leave: leave)"))
        #expect(!Self.namesSettingsRoot("OtherLiveSettingsRoot(leave: leave)"))
    }

    @Test func accountBackRemainsSafeWhenThePathIsAlreadyEmpty() throws {
        let file = try #require(ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot).first {
            $0.path == "Features/Settings/Live/LiveSettingsRoot.swift"
        })
        let code = ReleaseRouteTableTests.stripped(file.text)
        // popLast is safe after an edge swipe has already popped, including a second back tap.
        #expect(code.contains("LiveAccountPage { _ = path.popLast() }"))
        #expect(!code.contains("path.removeLast()"))
    }

    @Test func accountLoadingCanvasHidesTheSystemNavigationBar() throws {
        let file = try #require(ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot).first {
            $0.path == "Features/Account/LiveAccountPage.swift"
        })
        let code = ReleaseRouteTableTests.stripped(file.text)
        let outerModifier = #/\}\s*\}\s*\.toolbar\(\.hidden, for: \.navigationBar\)/#
        #expect(code.firstMatch(of: outerModifier) != nil)
    }

    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private func open(_ userID: String, session: URLSession) throws -> Platform.PersonStack {
        let network = ManualReachability()
        let log = Platform.Log.Recorder()
        let client = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: session, tokens: Tokens(),
            reachability: network, clock: TestClock(), log: log
        )
        let environment = Platform.AppEnvironment.preview()
        return try Platform.PersonStack.open(
            database: Store.LocalDatabase.inMemory(ownerUserID: userID), userID: userID,
            using: .init(client: client, session: environment.session, reachability: network, log: log)
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func pageFollowsThePersonAndRejectsALateAnswer() async throws {
        let bodyA = try Fixtures.data("06", "account.apple")
        let (sessionA, holdA) = HoldingProtocol.session(answering: bodyA)
        defer { HoldingProtocol.release(holdA) }
        let stackA = try open("person-a", session: sessionA)
        let firstLoad = Task { await stackA.accountData.load() }
        try await waitUntil { HoldingProtocol.held(holdA) == 1 }
        HoldingProtocol.release(holdA)
        await firstLoad.value
        let accountA = try #require(stackA.accountData.state.account)
        let pageA = AccountSettingsPage(account: accountA, flow: SampleSignOutFlow(unsent: 0), back: {})
        #expect(pageA.account?.memberSince == accountA.memberSince)
        #expect(pageA.account?.memberSince != nil)
        #expect(!AccountSettingsPage.showsPlan(account: accountA))
        let lateA = Task { await stackA.accountData.refresh() }
        try await waitUntil { HoldingProtocol.held(holdA) == 1 }
        await stackA.close()

        var envelope = try #require(JSONSerialization.jsonObject(with: bodyA) as? [String: Any])
        var payload = try #require(envelope["data"] as? [String: Any])
        let dateB = try #require(accountA.memberSince).addingTimeInterval(86400)
        payload["memberSince"] = dateB.ISO8601Format()
        envelope["data"] = payload
        let bodyB = try JSONSerialization.data(withJSONObject: envelope)
        let sessionB = URLSession.stubbed()
        StubProtocol.register(on: sessionB) { request in
            (HTTPURLResponse.stub(request, status: 200), bodyB)
        }
        let stackB = try open("person-b", session: sessionB)
        await stackB.accountData.load()
        let pageB = AccountSettingsPage(account: stackB.accountData.state.account, flow: SampleSignOutFlow(unsent: 0), back: {})
        #expect(pageB.account?.memberSince == dateB)
        HoldingProtocol.release(holdA)
        await lateA.value
        #expect(stackA.accountData.state == .loading)
        #expect(stackB.accountData.state.account?.memberSince == dateB)
        #expect(AccountSettingsPage.memberSince(dateB).hasPrefix("member since "))
        await stackB.close()
    }

    private final class HoldingProtocol: URLProtocol, @unchecked Sendable {
        private static let lock = NSLock()
        private static var parked: [String: [HoldingProtocol]] = [:]
        private static var bodies: [String: Data] = [:]

        static func session(answering body: Data) -> (session: URLSession, id: String) {
            let id = UUID().uuidString
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [HoldingProtocol.self]
            configuration.httpAdditionalHeaders = [StubProtocol.sessionHeader: id]
            configuration.urlCache = nil
            lock.withLock { bodies[id] = body }
            return (URLSession(configuration: configuration), id)
        }

        static func held(_ id: String) -> Int {
            lock.withLock { parked[id]?.count ?? 0 }
        }

        static func release(_ id: String) {
            let (waiting, body) = lock.withLock { (parked.removeValue(forKey: id) ?? [], bodies[id] ?? Data()) }
            for item in waiting {
                DispatchQueue.global().async {
                    item.client?.urlProtocol(item, didReceive: HTTPURLResponse.stub(item.request), cacheStoragePolicy: .notAllowed)
                    item.client?.urlProtocol(item, didLoad: body)
                    item.client?.urlProtocolDidFinishLoading(item)
                }
            }
        }

        override static func canInit(with _: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let id = request.value(forHTTPHeaderField: StubProtocol.sessionHeader) else { return }
            Self.lock.withLock { Self.parked[id, default: []].append(self) }
        }

        override func stopLoading() {}
    }
}
