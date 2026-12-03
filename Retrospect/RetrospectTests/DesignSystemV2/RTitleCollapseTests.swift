import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// F548: the tab pages' titles (podcasts, goals, you) go small as the content scrolls under the bar and come back
/// at the top, tracking the scroll point for point; a release never rests with the title part-way.
@MainActor
struct RTitleCollapseTests {
    /// The progress a page reads at an offset, as the scroll view's modifier works it out.
    private func progress(offset: CGFloat, topInset: CGFloat = 0, reach: CGFloat = 2000) -> CGFloat {
        RTitleCollapse.progress(scrolled: RTitleCollapse.scrolled(offset: offset, topInset: topInset, reach: reach))
    }

    @Test("at rest, and pulled past the top, the title stays large")
    func rest() {
        #expect(progress(offset: 0) == 0)
        #expect(progress(offset: -120) == 0, "a pull past the top reads 0")
        #expect(RTitleCollapse.scrolled(offset: -120, topInset: 0, reach: 2000) == 0)
    }

    @Test("it tracks the scroll point for point: nothing for 8, then large to small over the next 32")
    func tracks() {
        #expect(RTitleCollapse.start == 8)
        #expect(RTitleCollapse.travel == 32)
        #expect(RTitleCollapse.end == 40)
        #expect(progress(offset: 8) == 0)
        #expect(progress(offset: 16) == 0.25)
        #expect(progress(offset: 24) == 0.5)
        #expect(progress(offset: 32) == 0.75)
        #expect(progress(offset: 40) == 1)
        #expect(progress(offset: 600) == 1, "past the travel it is small and stays so")
        #expect(progress(offset: 4, topInset: 20) == 0.5, "the content inset counts toward the distance under the bar")
        // every point of scroll inside the travel moves it, the same amount each way: no steps, no thresholds
        var last: CGFloat = 0
        for offset in stride(from: CGFloat(9), through: 40, by: 1) {
            let now = progress(offset: offset)
            #expect(abs((now - last) - 1.0 / 32) < 0.0001)
            last = now
        }
    }

    @Test("a pull on a page that fits, or a bounce at the foot of a short one, isn't content under the title")
    func neverPastWhatThePageCanScroll() {
        // a page that fits has no reach: rubber-banding it up 60 pt reads nothing
        #expect(RTitleCollapse.reach(content: 500, container: 700, insets: 76) == 0)
        #expect(progress(offset: 60, reach: 0) == 0)
        // a page that can scroll 30 pt, bounced to 60 at its foot, reads its 30 and no more
        #expect(RTitleCollapse.reach(content: 654, container: 700, insets: 76) == 30)
        #expect(progress(offset: 60, reach: 30) == progress(offset: 30))
        #expect(progress(offset: 60, reach: 30) < 1)
        // a long page is unaffected
        #expect(progress(offset: 40, reach: 900) == 1)
    }

    @Test("a release never rests with the title part-way: it lands on the top or on the title fully small")
    func settles() {
        let reach: CGFloat = 900
        #expect(RTitleCollapse.rest(0, reach: reach) == 0)
        #expect(RTitleCollapse.rest(6, reach: reach) == 6, "inside the first 8 the title hasn't moved: left alone")
        #expect(RTitleCollapse.rest(12, reach: reach) == 0)
        #expect(RTitleCollapse.rest(23, reach: reach) == 0)
        #expect(RTitleCollapse.rest(24, reach: reach) == 40)
        #expect(RTitleCollapse.rest(39, reach: reach) == 40)
        #expect(RTitleCollapse.rest(40, reach: reach) == 40)
        #expect(RTitleCollapse.rest(300, reach: reach) == 300, "the rest of the page scrolls as it always did")
        #expect(RTitleCollapse.rest(-30, reach: reach) == -30, "a pull past the top is the scroll view's own")
        for stop in stride(from: CGFloat(0), through: 60, by: 1) {
            let landed = RTitleCollapse.progress(scrolled: RTitleCollapse.rest(stop, reach: reach))
            #expect(landed == 0 || landed == 1, "stopping at \(stop) lands with the title whole")
        }
        // a page too short to bring the title all the way is left where the finger put it
        #expect(RTitleCollapse.rest(20, reach: 30) == 20)
    }

    @Test("Reduce Motion: one end or the other, changing only when the scroll reaches an end")
    func reduced() {
        #expect(RTitleCollapse.reduced(0, progress: 0.4) == 0)
        #expect(RTitleCollapse.reduced(0, progress: 1) == 1)
        #expect(RTitleCollapse.reduced(1, progress: 0.4) == 1, "between the ends it keeps what it was")
        #expect(RTitleCollapse.reduced(1, progress: 0) == 0)
    }

    @Test("the title's scale follows the progress, 30 to 17")
    func scale() {
        #expect(RPageTitle.scale(at: 0) == 1)
        #expect(abs(RPageTitle.scale(at: 1) - 17.0 / 30.0) < 0.0001)
        #expect(abs(RPageTitle.scale(at: 0.5) - (1 + 17.0 / 30.0) / 2) < 0.0001)
    }

    @Test("the tab bar draws the title small, in a bar of the same height, by a transform alone")
    func titleBar() throws {
        for scheme in [ColorScheme.light, .dark] {
            func render(progress: CGFloat) throws -> UIImage {
                let bar = RTopBar(variant: .title(title: "goals", trailing: .none, collapse: RTitleProgress(progress)))
                let renderer = ImageRenderer(content: bar.frame(width: 402).environment(\.colorScheme, scheme))
                return try #require(renderer.uiImage)
            }
            let rest = try render(progress: 0)
            let half = try render(progress: 0.5)
            let small = try render(progress: 1)
            #expect(rest.pngData() != small.pngData())
            #expect(half.pngData() != rest.pngData(), "part-way is its own picture: it tracks")
            #expect(half.pngData() != small.pngData())
            #expect(rest.size == small.size, "the bar never changes height: the title moves by a transform")
            #expect(rest.size == half.size)
        }
        // a 402 bar: the word starts at the 24 margin and its centre lands on 201; the layout (and so any trailing
        // button) is untouched, the move is an offset and a scale
        let slotMinX = RDimension.spaceScreenMargin
        let slide = RPageTitle.slide(slotMinX: slotMinX, wordWidth: 60, barWidth: 402)
        #expect(slotMinX + 60 / 2 + slide == 201)
    }
}
