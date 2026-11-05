//
//  StateCoverageTests.swift
//  P.state-coverage: a lit group's screens have the five canonical states, or an exemption with an owner
//  and a reason. Dark groups are listed, not failed. The rule is `StateCoverage` (shared with the
//  `ReleaseRouteTableTests` fence).
//
#if DEBUG
import Foundation
import SwiftUI
@testable import Retrospect
import Testing

@MainActor
struct StateCoverageTests {
    private static let table = StateCoverage.StateTable(
        canonical: ["loading": ["loading"], "content": ["full"], "empty": ["empty"], "offline": ["offline"], "error": ["error"]],
        perScreen: ["X": ["error": ["failed"]]]
    )
    private static let full = ["loading", "full", "empty", "offline", "error"]

    @Test("a lit group's screens have the five states or an exemption with a reason")
    func litGroupsHaveFiveStates() throws {
        var red: [String] = []
        for group in ScreenRegistry.groups {
            red += try StateCoverage.check(group: group)
        }
        let registered = Set(ScreenRegistry.groupScreens.map(\.id))
        let exemptions = try StateCoverage.load("state-exemptions.json", as: StateCoverage.Exemptions.self)
        red += StateCoverage.unknownScreens(exemptions: exemptions, registered: registered)
        let dark = try StateCoverage.darkGaps()
        #expect(red.isEmpty, """
        \(red.joined(separator: "\n"))
        (dark groups, reported only; a wire bite must add these first: \(dark.joined(separator: "; ")))
        """)
    }

    @Test("a screen missing a state is red, naming screen and state; its words count")
    func gapIsRed() {
        let screens = [StateCoverage.Screen(id: "A", states: ["full", "loading", "empty", "error"])]
        let red = StateCoverage.failures(screens: screens, table: Self.table, exemptions: [:])
        #expect(red.count == 1)
        #expect(red.first?.hasPrefix("A has no offline state") == true)
        let own = [StateCoverage.Screen(id: "X", states: Self.full.filter { $0 != "error" } + ["failed"])]
        #expect(StateCoverage.failures(screens: own, table: Self.table, exemptions: [:]).isEmpty)
    }

    @Test("an exemption covers a gap only with an owner and a reason; a stale or unknown one is red")
    func exemptionRules() {
        let screens = [StateCoverage.Screen(id: "A", states: ["full", "loading", "empty", "error"])]
        #expect(StateCoverage.failures(screens: screens, table: Self.table, exemptions: ["A": ["offline": "design: static"]]).isEmpty)
        #expect(StateCoverage.failures(screens: screens, table: Self.table, exemptions: ["A": ["offline": "static"]]).count == 1)
        #expect(StateCoverage.failures(screens: screens, table: Self.table, exemptions: ["A": ["offline": ": static"]]).count == 1)
        #expect(StateCoverage.failures(screens: screens, table: Self.table, exemptions: ["A": ["offline": "design:"]]).count == 1)
        // stale: the screen already has `error`
        let stale = StateCoverage.failures(screens: screens, table: Self.table, exemptions: ["A": ["offline": "design: x", "error": "design: x"]])
        #expect(stale.count == 1)
        #expect(stale.first?.contains("stale") == true)
        #expect(StateCoverage.unknownScreens(exemptions: ["Z": ["offline": "design: x"]], registered: ["A"]).count == 1)
    }

    @Test("a group is lit only when none of its folders is dark; a dark group's gaps do not fail")
    func darkGroupsAreReported() throws {
        let folders = ["Features/Entries": ["journal · v2"], "Features/Journal": ["journal", "journal · v2"], "Features/Goals": ["goals"]]
        let dark = ["Features/Entries", "Features/Goals"]
        #expect(StateCoverage.isLit(group: "journal", folders: folders, dark: dark))
        #expect(!StateCoverage.isLit(group: "journal · v2", folders: folders, dark: dark))
        #expect(!StateCoverage.isLit(group: "goals", folders: folders, dark: dark))
        #expect(!StateCoverage.isLit(group: "nowhere", folders: folders, dark: dark))
        // the real dark groups with their gaps: reported, and the check returns nothing for them. The journal's
        // V2 group was lit by JR.mount.drawer: its gaps are exemptions now, not dark gaps
        let gaps = try StateCoverage.darkGaps()
        #expect(!gaps.contains { $0.hasPrefix("JR-2 (journal · v2)") })
        for group in ScreenRegistry.groups where group.name == "journal · v2" {
            #expect(try StateCoverage.check(group: group).isEmpty)
        }
    }

    @Test("a group with darkFolders emptied and a screen missing offline is red (the fence hook)")
    func emptiedFenceNeedsStates() throws {
        enum FakeGroup: ScreenGroup {
            static let name = "goals"
            static var screens: [LaunchableScreen] {
                [LaunchableScreen(id: "GL-FAKE", states: ["rest"], build: { _ in AnyView(EmptyView()) })]
            }
        }
        // still dark: not failed
        #expect(try StateCoverage.check(group: FakeGroup.self, dark: ["Features/Goals"]).isEmpty)
        // emptied: red for every state it lacks
        let red = try StateCoverage.check(group: FakeGroup.self, dark: [])
        #expect(red.contains { $0.hasPrefix("GL-FAKE has no offline state") })
    }
}
#endif
