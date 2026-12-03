//
//  RAlignmentPassTests.swift
//  F563 (founder, 3 Dec: "do a whole pass across the entire app for alignments like this"): the lines pages and
//  sheets share, pinned. One resting line under every bar, one line for a sheet header's circles, and bar words on
//  the page margin.
//
import Foundation
@testable import Retrospect
import SwiftUI
import Testing

@MainActor
struct RAlignmentPassTests {
    /// Every page whose rows run under a bar through `rPageEdges`, tab or pushed.
    private static let pagesUnderABar = [
        "Features/Goals/GoalsPage.swift",
        "Features/Goals/GoalsReadPage.swift",
        "Features/Goals/GoalPage.swift",
        "Features/Podcasts/PodcastsPage.swift",
        "Features/You/YouPage.swift",
        "Features/You/WhatIKnowPage.swift",
        "Features/You/YouSourcePage.swift",
        "Features/Entries/Entry/EntryPage.swift",
        "Features/Journal/JournalPage/JournalPage.swift",
    ]

    /// A file's code alone: comments and string contents blanked, so a line that is only described in a comment
    /// (or commented out) never passes for the real one.
    private static func code(_ path: String) throws -> String {
        try ReleaseRouteTableTests.stripped(String(contentsOf: ReleaseRouteTableTests.appRoot.appendingPathComponent(path), encoding: .utf8))
    }

    @Test("every page under a bar rests its first row on the one line where the top edge turns clear")
    func oneRestingLineUnderEveryBar() throws {
        for path in Self.pagesUnderABar {
            let code = try Self.code(path)
            #expect(code.contains(".padding(.top, REdgeAnchor.firstRowRest)"), "\(path) rests somewhere of its own")
            #expect(code.contains(".rPageEdges("), "\(path)")
        }
        #expect(REdgeAnchor.firstRowRest == RDimension.blurEdgeClearTop)
    }

    @Test("every tab page that lies over a neighbour leaves its canvas to the shell, the live goals tab too (F556)")
    func tabPagesShareTheShellCanvas() throws {
        for path in [
            "Features/Goals/GoalsPage.swift",
            "Features/Goals/GoalsReadPage.swift",
            "Features/Podcasts/PodcastsPage.swift",
            "Features/You/YouPage.swift",
        ] {
            let code = try Self.code(path)
            #expect(code.contains(".shellPageCanvas()"), "\(path) paints a canvas of its own over its neighbour's shadows")
        }
    }

    @Test("settings pages rest on the same line, the hub too")
    func settingsRestOnTheLine() throws {
        let frame = SettingsPageFrame(title: "settings", back: {}, content: { EmptyView() })
        #expect(frame.topPadding == REdgeAnchor.firstRowRest)
        #expect(SettingsPageFrame<EmptyView, EmptyView>.around == REdgeAnchor.firstRowRest + RDimension.space10)
        for hub in ["Features/Settings/Hub/SettingsHubPage.swift", "Features/Settings/Hub/SettingsHubV0Page.swift"] {
            #expect(try !Self.code(hub).contains("topPadding:"), "\(hub) keeps a top of its own")
        }
    }

    @Test("a sheet header's circle sits on the sheet's inset in a 34 row, on every sheet")
    func sheetHeaderCircles() throws {
        // the token the hit frame itself uses (RIconButton's face), so the test and the layout can't drift apart
        #expect(RIconButton.Role.sheetHeader.overhang == (RDimension.sizeControlDefault - RDimension.sizePlayerHeaderButton) / 2)
        #expect(RIconButton.Role.overhang(visible: RDimension.sizeControlSmall) == (RDimension.sizeControlDefault - RDimension.sizeControlSmall) / 2)
        #expect(RIconButton.Role.bubble.overhang == 0)
        for sheet in [
            "Features/Player/Components/PlayerSheetHeader.swift",
            "Features/Podcasts/Why/WhyThisIsHerePage.swift",
            "Features/You/NodeSheet.swift",
        ] {
            #expect(try Self.code(sheet).contains(".rSheetHeaderCircle(.trailing)"), "\(sheet) lays its close button on a line of its own")
        }
    }

    @Test("a sheet's content starts on the host's inset, never inset a second time")
    func sheetsAreInsetOnce() throws {
        let host = try Self.code("DesignSystemV2/Components/RSheetHost.swift")
        #expect(host.contains(".padding(.horizontal, RDimension.layoutSheetInset)"))
        for (sheet, own) in [
            ("Features/Account/SignOutSheet.swift", ".padding(.horizontal, RDimension.spaceScreenMargin)"),
            ("Features/Invite/InviteWaitlistSheet.swift", ".padding(.horizontal, RDimension.layoutSheetInset)"),
        ] {
            #expect(try !Self.code(sheet).contains(own), "\(sheet) insets itself inside the host's inset")
        }
    }

    @Test("bar words sit against their own edge of the bar, on the page margin")
    func barWordsOnTheMargin() throws {
        #expect(RBarTextStyle.alignment(.leading) == .leading)
        #expect(RBarTextStyle.alignment(.trailing) == .trailing)
        #expect(RBarTextStyle.alignment(nil) == .center)
        let bar = try Self.code("DesignSystemV2/Components/RTopBar.swift")
        #expect(bar.components(separatedBy: "edge: .trailing))").count - 1 == 2, "edit and save end on the margin")
        #expect(bar.components(separatedBy: "edge: .leading))").count - 1 == 1, "cancel starts on the margin")
    }
}
