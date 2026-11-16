//
//  ShellDrawerFootTests.swift
//  F259: the tab bar is never over the drawer. The shell draws the pages' feet under the bar from where the
//  drawer says the pages are, and the bar rides the conversation page.
//
import CoreGraphics
import SwiftUI
import Testing
@testable import Retrospect

@MainActor
struct ShellDrawerFootTests {
    @Test("the drawer reports the pages flat, turning and open, so the feet settle with them")
    func reports() {
        let screen = CGSize(width: 402, height: 874)
        #expect(DrawerHost<EmptyView, EmptyView>.foot(offset: 0, travel: 328, depth: 1, screen: screen).offset == 0)
        let open = DrawerHost<EmptyView, EmptyView>.foot(offset: 328, travel: 328, depth: 1, screen: screen)
        #expect(open.offset == 328)
        #expect(open.corner == 62)
        #expect(DrawerHost<EmptyView, EmptyView>.foot(offset: 164, travel: 328, depth: 0.94, screen: screen).depth == 0.94)
    }

    @Test("a foot spans what its page spans after the depth, about the screen's centre")
    func spans() {
        // at rest: the page itself
        #expect(ShellDrawerFoot.span(from: 100, width: 402, screenWidth: 402, depth: 1) == 100 ... 502)
        // halfway: scaled about x = 201
        let half = ShellDrawerFoot.span(from: 164, width: 402, screenWidth: 402, depth: 0.94)
        #expect(abs(half.lowerBound - (201 + (164 - 201) * 0.94)) < 0.001)
        #expect(abs(half.upperBound - half.lowerBound - 402 * 0.94) < 0.001)
    }

    @Test("open, the conversation page's foot (and the bar on it) sits beside the drawer's, never over it")
    func neverOver() {
        let travel: CGFloat = 328
        let drawer = ShellDrawerFoot.span(from: 0, width: travel - DrawerTurn.gap, screenWidth: 402, depth: 1)
        let page = ShellDrawerFoot.span(from: travel, width: 402, screenWidth: 402, depth: 1)
        #expect(drawer.upperBound <= page.lowerBound)
    }
}
