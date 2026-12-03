//
//  REmptyPageTests.swift
//  G.empty-centred (change 27, F91; Paper "6 · Settings" frame 3, "empty states sit dead centre on every page"):
//  every page whose empty state is all it has to say centres it through the one placement rule, `rEmptyPage`.
//
import Foundation
@testable import Retrospect
import SwiftUI
import Testing

@MainActor
struct REmptyPageTests {
    /// Each page, and how many of its empty states sit in the page through `rEmptyPage`.
    private static let pages: [(path: String, centred: Int)] = [
        ("Features/Goals/GoalsReadPage.swift", 4),
        ("Features/Settings/Invite/InviteSettingsPage.swift", 5),
        ("Features/You/WhatIKnowPage.swift", 3),
        ("Features/You/YouSourcePage.swift", 1),
    ]

    @Test func everyPageCentresItsEmptyStateTheSameWay() throws {
        for page in Self.pages {
            let url = ReleaseRouteTableTests.appRoot.appendingPathComponent(page.path)
            let code = try ReleaseRouteTableTests.stripped(String(contentsOf: url, encoding: .utf8))
            let uses = code.components(separatedBy: ".rEmptyPage(").count - 1
            #expect(uses == page.centred, "\(page.path) centres \(uses) empty states, expected \(page.centred)")
            // no page floats its own: no ad hoc Spacer or maxHeight around an empty line
            #expect(!code.contains("REmptyLine(") || !code.contains(".frame(maxHeight: .infinity)"), "\(page.path)")
        }
    }

    @Test func thePlacementTakesThePageHeightLessItsPadding() throws {
        let url = ReleaseRouteTableTests.appRoot.appendingPathComponent("DesignSystemV2/Components/REmptyLine.swift")
        let code = try String(contentsOf: url, encoding: .utf8)
        #expect(code.contains(".containerRelativeFrame(.vertical, alignment: .center)"))
        #expect(code.contains("max(length - around, RDimension.space0)"))
        #expect(SettingsPageFrame<EmptyView, EmptyView>.around == REdgeAnchor.firstRowRest + RDimension.space10)
        #expect(GoalsReadPage.around == REdgeAnchor.firstRowRest + RDimension.space8)
    }
}
