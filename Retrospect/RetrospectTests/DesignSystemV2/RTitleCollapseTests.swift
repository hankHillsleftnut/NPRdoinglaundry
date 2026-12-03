import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// F548: the tab pages' titles (podcasts, goals, you) collapse once the content has scrolled under the bar and come
/// back at the top, as a two-state flip with hysteresis, read in 8 pt steps.
@MainActor
struct RTitleCollapseTests {
    /// Steps the reading as the page would, then flips from `current`.
    private func next(_ current: Bool, offset: CGFloat, topInset: CGFloat = 0) -> Bool {
        let steps = RTitleCollapse.steps(offset: offset, topInset: topInset)
        return RTitleCollapse.collapsed(current, scrolled: CGFloat(steps) * RTitleCollapse.step)
    }

    @Test("at rest, and pulled past the top, the title stays large")
    func rest() {
        #expect(!next(false, offset: 0))
        #expect(!next(false, offset: -120), "a pull past the top reads 0")
        #expect(RTitleCollapse.steps(offset: -120, topInset: 0) == 0)
    }

    @Test("scrolled past about the title's height, it collapses")
    func pastThreshold() {
        #expect(RTitleCollapse.collapseAt == 40)
        #expect(!next(false, offset: 39), "39 reads as 32: not yet")
        #expect(next(false, offset: 40))
        #expect(next(false, offset: 600))
        #expect(next(false, offset: 20, topInset: 24), "the content inset counts toward the distance under the bar")
    }

    @Test("back at the top, it expands")
    func backToTop() {
        #expect(!next(true, offset: 0))
        #expect(!next(true, offset: 15), "15 reads as 8, under 16")
        #expect(!next(true, offset: -40))
    }

    @Test("between the two thresholds it keeps what it was, so it never flickers")
    func hysteresis() {
        for offset in stride(from: CGFloat(16), to: 40, by: 1) {
            #expect(next(true, offset: offset), "collapsed stays collapsed at \(offset)")
            #expect(!next(false, offset: offset), "large stays large at \(offset)")
        }
        #expect(RTitleCollapse.expandBelow < RTitleCollapse.collapseAt)
    }

    @Test("the reading moves in 8 pt steps, so a scroll frame inside a step changes nothing")
    func quantised() {
        #expect(RTitleCollapse.step == 8)
        #expect(RTitleCollapse.steps(offset: 40, topInset: 0) == 5)
        #expect(RTitleCollapse.steps(offset: 47.9, topInset: 0) == 5)
        #expect(RTitleCollapse.steps(offset: 48, topInset: 0) == 6)
    }

    @Test("the tab bar draws the title small, in a bar of the same height, by a transform alone")
    func titleBar() throws {
        for scheme in [ColorScheme.light, .dark] {
            func render(collapsed: Bool) throws -> UIImage {
                let bar = RTopBar(variant: .title(title: "goals", trailing: .none, collapsed: collapsed))
                let renderer = ImageRenderer(content: bar.frame(width: 402).environment(\.colorScheme, scheme))
                return try #require(renderer.uiImage)
            }
            let rest = try render(collapsed: false)
            let small = try render(collapsed: true)
            #expect(rest.pngData() != small.pngData())
            #expect(rest.size == small.size, "the bar never changes height: the title moves by a transform")
        }
        // a 402 bar: the word starts at the 24 margin and its centre lands on 201; the layout (and so any trailing
        // button) is untouched, the move is an offset and a scale
        let slotMinX = RDimension.spaceScreenMargin
        let slide = RPageTitle.slide(slotMinX: slotMinX, wordWidth: 60, barWidth: 402)
        #expect(slotMinX + 60 / 2 + slide == 201)
    }
}
