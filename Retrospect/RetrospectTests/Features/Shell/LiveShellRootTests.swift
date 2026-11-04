import Foundation
@testable import Retrospect
import Testing

/// FR.b7b.shell: the tab shell on the release root. The live journal tab, three honest empty tabs, and two
/// new files that stay out of the debug world (no sample, no `#if DEBUG`, none of the route table's names).
@MainActor
struct LiveShellRootTests {
    @Test("the journal tab is the live journal, podcasts the live library; goals and you are empty tabs; all four are available")
    func contentTags() {
        #expect(LiveShellRoot.content(for: .journal) == .journal)
        #expect(LiveShellRoot.content(for: .podcasts) == .podcasts)
        for tab in [RTab.goals, .you] {
            #expect(LiveShellRoot.content(for: tab) == .empty(tab))
        }
        #expect(LiveShellRoot.available == Set(RTab.allCases))
    }

    @Test("an empty tab has words, never blank; the journal has none")
    func emptyCopy() {
        for tab in [RTab.podcasts, .goals, .you] {
            let copy = EmptyTabPage.copy(for: tab)
            #expect(copy?.line.isEmpty == false)
            #expect(copy?.subline.isEmpty == false)
        }
        #expect(EmptyTabPage.copy(for: .journal) == nil)
        #expect(EmptyTabPage.copy(for: .podcasts)?.line == "your episodes will land here.")
        #expect(EmptyTabPage.copy(for: .goals)?.subline == "goals grow out of what you write.")
        #expect(EmptyTabPage.copy(for: .you)?.line == "retro is still getting to know you.")
    }

    @Test("the two new files carry no #if DEBUG, name no Sample type and none of the route table's names")
    func sourceFence() throws {
        let scan = ReleaseRouteTableTests.self
        let paths = ["Features/Shell/LiveShellRoot.swift", "Features/Shell/EmptyTabPage.swift"]
        let sample = try NSRegularExpression(pattern: #"\bSample\w*"#)
        let table = try NSRegularExpression(pattern: #"\b("# + AppRouteTableTests.tableNames.joined(separator: "|") + #")\b"#)
        for path in paths {
            let url = scan.appRoot.appendingPathComponent(path)
            let raw = try String(contentsOf: url, encoding: .utf8)
            let code = scan.stripped(raw)
            let range = NSRange(code.startIndex..., in: code)
            #expect(!code.contains("#if"), "\(path) has a conditional compilation block")
            #expect(sample.firstMatch(in: code, range: range) == nil, "\(path) names a Sample type")
            #expect(table.firstMatch(in: code, range: range) == nil, "\(path) names the route table")
        }
    }
}
