import Foundation
@testable import Retrospect
import Testing

@MainActor
struct LiveGoalsRootTests {
    @Test func liveDoorAndFolder() {
        #expect(LiveShellRoot.content(for: .goals) == .goals)
        #expect(GoalsRoutes.darkFolders.isEmpty)
        #expect(!ApprovedRouteGroups.darkFolders.contains("Features/Goals"))
    }

    #if DEBUG
    @Test func litGoalsRetainDocumentedLegacyPrototypeGaps() throws {
        #expect(try StateCoverage.check(group: GoalsScreens.self).isEmpty)
        let exemptions = try StateCoverage.load("state-exemptions.json", as: StateCoverage.Exemptions.self)
        let table = try StateCoverage.load("states.json", as: StateCoverage.StateTable.self)
        for screen in GoalsScreens.screens {
            let gaps = StateCoverage.gaps(.init(id: screen.id, states: screen.states), table: table)
            for kind in gaps {
                let reason = try #require(exemptions[screen.id]?[kind])
                #expect(reason.hasPrefix("GL.mount:"))
            }
        }
    }
    #endif

    @Test func sourceFence() throws {
        let scan = ReleaseRouteTableTests.self
        for name in ["LiveGoalsRoot.swift", "GoalsReadPage.swift", "GoalRingCard.swift", "GoalRing.swift"] {
            let raw = try String(contentsOf: scan.appRoot.appendingPathComponent("Features/Goals/\(name)"), encoding: .utf8)
            let code = SandboxFenceTests.releaseCode(raw)
            #expect(code.range(of: #"\bSample\w*|\b(RButton|ProgressView|Toggle|GoalBar|GoalSaidDid)\b"#, options: .regularExpression) == nil)
        }
        let callers = scan.swiftFiles(in: scan.appRoot).filter {
            !SandboxFenceTests.isSandbox($0.path)
                && SandboxFenceTests.releaseCode($0.text).contains("GoalsReadPage(")
        }
        #expect(callers.map(\.path) == ["Features/Goals/LiveGoalsRoot.swift"])
        let root = try String(contentsOf: scan.appRoot.appendingPathComponent("Features/Goals/LiveGoalsRoot.swift"), encoding: .utf8)
        #expect(root.contains(".id(ObjectIdentifier(goals))"))
        #expect(root.contains(".task(id: shellTab.isShown)"))
        #expect(root.contains("guard shellTab.isShown"))
    }

    @Test func stateViewsAndGuessAreWired() throws {
        let root = ReleaseRouteTableTests.appRoot.appendingPathComponent("Features/Goals")
        let page = try String(contentsOf: root.appendingPathComponent("GoalsReadPage.swift"), encoding: .utf8)
        for fragment in [
            "case .loading:",
            "case let .content(read):",
            "case .empty:",
            "case let .offline(kept):",
            "case .failed:",
            "REmptyLine(line: GoalReadWords.empty,",
            "REmptyLine(line: GoalReadWords.failed)",
            "REmptyLine(line: GoalReadWords.offline,",
            ".rEmptyPage(around: Self.around)",
            "RTryAgainPill {",
            "await data.refresh()",
            "GoalRingCard(ring:",
            "Text(GoalReadWords.footer)",
        ] {
            #expect(page.contains(fragment), "missing state view: \(fragment)")
        }
        // a read with no goal line to name the card by is never a blank page: it says the empty line, centred
        let fallback = try #require(page.range(of: "} else {\n            REmptyLine(line: GoalReadWords.empty, symbol: RTab.goals.symbol, look: .orb)\n"
                + "                .rEmptyPage(around: Self.around)"))
        #expect(try #require(page.range(of: "if let ring = GoalRing(read) {")).upperBound < fallback.lowerBound)
        // change 16 (board 4C): the compact ring card; a guessed line still says so when the card opens, and the raw
        // evidence quotes (speech filler, F105) are no longer printed on the page
        let card = try String(contentsOf: root.appendingPathComponent("GoalRingCard.swift"), encoding: .utf8)
        #expect(card.contains("Text(line.heading)"))
        // the card marks a guessed title and status at rest, as its open lines do; the four weeks sit under them (F536)
        #expect(card.contains("if ring.titleIsGuess {\n                    Text(GoalReadWords.guess)"))
        #expect(card.contains("if let status = ring.statusLine {"))
        #expect(card.contains("GoalWeeksGrid(weeks: ring.weeks, arrivalOrder: arrivalOrder)"))
        #expect(card.contains(".accessibilityLabel(ring.spoken(open: open))"))
        #expect(card.contains("GoalReadWords.guess"))
        #expect(!card.contains("evidence") && !page.contains("evidence"))
    }

    @Test func pagesKeepTheirOwnPersonAndRejectLateReads() async throws {
        let clientA = ScriptedBackend()
        let clientB = ScriptedBackend()
        clientA.script(Backend.Endpoints.GoalsRead.self, [.success(answer("person a")), .success(answer("person a"))])
        clientB.script(Backend.Endpoints.GoalsRead.self, [.success(answer("person b"))])
        let a = LiveGoalsData(repository: Platform.Repositories.Goals(client: clientA))
        let b = LiveGoalsData(repository: Platform.Repositories.Goals(client: clientB))
        let pageA = GoalsReadPage(data: a)
        await a.load()
        #expect(pageA.data.state.read?.lines.map(\.text) == ["person a"])
        let gate = Gate()
        clientA.hold(Backend.Endpoints.GoalsRead.self, behind: gate)
        let late = Task { await a.refresh() }
        for _ in 0 ..< 500 where gate.waiting == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(gate.waiting == 1)
        await a.stop()
        let pageB = GoalsReadPage(data: b)
        await b.load()
        #expect(ObjectIdentifier(pageA.data) != ObjectIdentifier(pageB.data))
        gate.open()
        await late.value
        #expect(pageA.data.state == .loading)
        #expect(pageB.data.state.read?.lines.map(\.text) == ["person b"])
        await b.stop()
        #expect(pageB.data.state == .loading)
    }

    @Test func emptyFailedRetryAndOfflineKeptContent() async {
        let client = ScriptedBackend()
        client.script(Backend.Endpoints.GoalsRead.self, [
            .success(.init(read: nil)), .failure(.init(.internal)), .success(answer("kept")), .failure(.init(.offline)),
        ])
        let data = LiveGoalsData(repository: Platform.Repositories.Goals(client: client))
        let page = GoalsReadPage(data: data)
        await data.load()
        #expect(page.data.state == .empty)
        let failed = LiveGoalsData(repository: Platform.Repositories.Goals(client: client))
        let failedPage = GoalsReadPage(data: failed)
        await failed.load()
        #expect(failedPage.data.state == .failed(.server))
        await failed.refresh()
        let kept = failed.state.read
        await failed.refresh()
        #expect(failedPage.data.state == .offline(kept))
        #expect(kept?.lines.map(\.text) == ["kept"])
    }

    private func answer(_ text: String) -> Backend.Goals.ReadOut {
        .init(read: .init(asOf: .distantPast, lines: [
            .init(key: "wants", text: text, guess: false, basedOn: []),
        ]))
    }
}
