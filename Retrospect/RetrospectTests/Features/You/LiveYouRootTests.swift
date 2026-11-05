import Foundation
@testable import Retrospect
import Testing

@MainActor
struct LiveYouRootTests {
    #if DEBUG
    @Test func liveYouStatesMeetTheCoverageGate() throws {
        #expect(YouRoutes.darkFolders.isEmpty)
        #expect(try StateCoverage.check(group: YouScreens.self).isEmpty)
        let table = try StateCoverage.load("states.json", as: StateCoverage.StateTable.self)
        #expect(table.words("error", screen: "YO-5").contains("failed"))
    }
    #endif

    @Test func allTabsAreLive() {
        #expect(LiveShellRoot.content(for: .journal) == .journal)
        #expect(LiveShellRoot.content(for: .you) == .you)
        #expect(LiveShellRoot.content(for: .podcasts) == .podcasts)
        #expect(LiveShellRoot.content(for: .goals) == .goals)
        #expect(YouRoutes.darkFolders.isEmpty)
        #expect(!ApprovedRouteGroups.darkFolders.contains("Features/You"))
    }

    @Test func restRowsHaveInformationAndOnlyRealQuestions() {
        let sources: [Flows.SourceSummary] = [
            .init(name: "fixture one", status: .connected),
            .init(name: "fixture two", status: .connected),
        ]
        #expect(YouPage.restRows(for: .init(questionAbout: nil, sources: sources)) == [
            .whatIKnow, .sources("2 connected"),
        ])
        #expect(YouPage.restRows(for: .init(questionAbout: nil)) == [
            .whatIKnow, .sources("retro reads only what you write here"),
        ])
        #expect(YouPage.restRows(for: .init(questionAbout: "fixture")) == [
            .whatIKnow, .sources("retro reads only what you write here"), .question("fixture"),
        ])
        let row = YouNavRow(title: "your sources", subline: "2 connected", information: true)
        #expect(row.information)
        #expect(row.action == nil)
    }

    @Test func sourcesLineCountsLikeTheSourcesPage() {
        let sources: [Flows.SourceSummary] = [
            .init(name: "a", status: .connected), .init(name: "b", status: .syncing),
            .init(name: "c", status: .needsYou), .init(name: "d", status: .notConnected),
            .init(name: "e", status: .notConnected), .init(name: "f", status: .unknown),
        ]
        #expect(YouPage.sourcesLine(sources) == "2 connected · 1 needs you")
        #expect(YouPage.sourcesLine(Array(sources.prefix(2))) == "2 connected")
        #expect(YouPage.sourcesLine(Array(sources.suffix(3))) == "retro reads only what you write here")
        #expect(YouPage.sourcesLine([.init(name: "c", status: .needsYou), .init(name: "g", status: .needsYou)]) == "0 connected · 2 need you")
    }

    @Test func liveShowsAskAndKeepsRealNodeRefsOnly() {
        let data = SampleYou()
        #expect(LiveYouRoot.makeModel(data: data).showsAsk)
        #expect(LiveYouRoot.makeModel(data: data).nodeRefs.isEmpty)
        #expect(YouModel(data: data).showsAsk)
    }

    @Test func liveSourceFence() throws {
        let scan = ReleaseRouteTableTests.self
        let path = "Features/You/LiveYouRoot.swift"
        let raw = try String(contentsOf: scan.appRoot.appendingPathComponent(path), encoding: .utf8)
        let code = scan.stripped(raw)
        #expect(code.range(of: #"\bSample\w*"#, options: .regularExpression) == nil)
        let mounts = scan.swiftFiles(in: scan.appRoot).filter {
            !SandboxFenceTests.isSandbox($0.path) && scan.stripped($0.text).contains("YouStack(")
        }.map(\.path)
        #expect(mounts == [path])
        let youFiles = scan.swiftFiles(in: scan.appRoot.appendingPathComponent("Features/You"))
        for file in youFiles {
            #expect(file.text.range(of: #"RYouMapRest\([^)]*labels:\s*true"#, options: .regularExpression) == nil)
        }
        let page = try String(contentsOf: scan.appRoot.appendingPathComponent("Features/You/YouPage.swift"), encoding: .utf8)
        #expect(page.contains("labels: false"))
        #expect(code.contains(".id(ObjectIdentifier(you))"))
        #expect(code.contains("guard shellTab.isShown"))
        #expect(code.contains("joinsApp: true"))
    }
}
