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

    /// Alignment pass J9 (3 Dec): the goals empty state sat 53 pt above the podcasts one, because one was placed by
    /// `rEmptyPage` inside the page's scroll and the other by a bare `maxHeight` frame. A page whose empty state is
    /// all it shows now uses REmptyPageScroll, which is the goals page's own scroll, margins and placement.
    @Test func tabPagesShareOneCentreLine() throws {
        #expect(GoalsReadPage.around == REmptyPageInsets.around)
        #expect(REmptyPageInsets.around == REmptyPageInsets.top + REmptyPageInsets.bottom)
        let line = try String(contentsOf: ReleaseRouteTableTests.appRoot.appendingPathComponent("DesignSystemV2/Components/REmptyLine.swift"), encoding: .utf8)
        let host = try #require(line.range(of: "struct REmptyPageScroll"))
        let body = line[host.lowerBound...].prefix(700)
        for piece in [
            ".rEmptyPage(around: REmptyPageInsets.around)",
            ".padding(.horizontal, RDimension.spaceScreenMargin)",
            ".padding(.top, REmptyPageInsets.top)",
            ".padding(.bottom, REmptyPageInsets.bottom)",
        ] {
            #expect(body.contains(piece), "REmptyPageScroll lost \(piece)")
        }
        let goals = try String(contentsOf: ReleaseRouteTableTests.appRoot.appendingPathComponent("Features/Goals/GoalsReadPage.swift"), encoding: .utf8)
        // the goals page writes its top as the resting line itself (F556, PerfP4Tests.oneRestingLine reads it there);
        // it is the same number as the empty pages' top
        #expect(REmptyPageInsets.top == REdgeAnchor.firstRowRest)
        #expect(goals.contains(".padding(.top, REdgeAnchor.firstRowRest)"))
        #expect(goals.contains(".padding(.bottom, REmptyPageInsets.bottom)"))
        // the pages that are only an empty state: hosted by the one scroll, never floated in a frame of their own
        let hosted = ["Features/Podcasts/PodcastsPage.swift", "Features/Podcasts/Debug/PodcastsUndrawnStates.swift", "Features/Shell/EmptyTabPage.swift"]
        for path in hosted {
            let code = try String(contentsOf: ReleaseRouteTableTests.appRoot.appendingPathComponent(path), encoding: .utf8)
            #expect(code.components(separatedBy: "REmptyPageScroll {").count - 1 == 1, "\(path)")
            #expect(!code.contains(".frame(maxHeight: .infinity)\n"), "\(path) floats something in its own frame")
        }
    }

    /// The text of a call's arguments, given what follows its opening paren (up to the paren that closes it).
    private static func arguments(of call: String) -> Substring {
        var depth = 1
        for index in call.indices {
            switch call[index] {
            case "(": depth += 1
            case ")": depth -= 1
            default: break
            }
            if depth == 0 {
                return call[..<index]
            }
        }
        return call[...]
    }

    /// F537: a page that is empty because it hasn't filled yet gets the paper orb; offline, no results and a
    /// failure's line keep the small mark. These are all the orb's call sites; a new one is a decision, added here.
    @Test func onlyPagesNotFilledYetGetTheOrb() {
        let orbs: [String: Int] = [
            "Features/Goals/GoalsReadPage.swift": 2,
            "Features/Journal/JournalPage/JournalPage.swift": 1,
            "Features/Entries/Drawer/DrawerPage.swift": 1,
            "Features/Podcasts/PodcastsPage.swift": 1,
            "Features/Podcasts/Debug/PodcastsUndrawnStates.swift": 1,
            "Features/Shell/EmptyTabPage.swift": 1,
        ]
        let features = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot.appendingPathComponent("Features"))
        var found: [String: Int] = [:]
        for file in features {
            let uses = file.text.components(separatedBy: "look: .orb").count - 1
            if uses > 0 {
                found[file.path] = uses
            }
            // one REmptyLine call, on one line or split over several, never pairs the orb with these
            for call in file.text.components(separatedBy: "REmptyLine(").dropFirst() {
                let arguments = Self.arguments(of: call)
                guard arguments.contains("look: .orb") else { continue }
                for quiet in ["wifi.slash", "magnifyingglass", "GoalReadWords.failed", "GoalReadWords.offline"] {
                    #expect(!arguments.contains(quiet), "\(file.path): \(quiet) takes the mark, not the orb")
                }
            }
        }
        #expect(found == orbs)
    }
}
