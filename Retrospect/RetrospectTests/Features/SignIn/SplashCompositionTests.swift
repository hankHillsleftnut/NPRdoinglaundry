@testable import Retrospect
import CoreGraphics
import Testing

/// Change 57 (F193): the splash's map and words read as one composed group. The map clears the top safe
/// area, the gap to the headline is capped, and whatever room is left goes under the words.
struct SplashCompositionTests {
    @Test("F314, a large phone: the map and the headline sit close, and the group is balanced, the same room above and below")
    func largePhone() {
        let split = SplashComposition.split(free: 200)
        #expect(split.gap == SplashComposition.gapMax)
        #expect(split.top == 92)
        #expect(split.bottom == 92)
        // before F314 (top 64, gap 48, bottom 88): the illustration is lower now, and the words are higher
        #expect(split.top > 64)
        #expect(split.bottom > 88)
        #expect(split.top + split.gap + split.bottom == 200)
    }

    @Test("a medium amount of room: the gap grows to its cap first, the rest is the group's margin, half each")
    func medium() {
        let free = SplashComposition.topMin + SplashComposition.gapMin + 60
        let split = SplashComposition.split(free: free)
        #expect(split.gap == SplashComposition.gapMax)
        #expect(split.top == (free - SplashComposition.gapMax) / 2)
        #expect(split.bottom == split.top)
    }

    @Test("just past the minimums the map keeps its clearance and the words take what is left")
    func tight() {
        let free = SplashComposition.topMin + SplashComposition.gapMin + 6
        let split = SplashComposition.split(free: free)
        #expect(split.top == SplashComposition.topMin)
        #expect(split.gap == SplashComposition.gapMin + 2)
        #expect(split.bottom == 4)
    }

    @Test("on a small phone the two minimums share what there is, and nothing goes negative")
    func smallPhone() {
        let split = SplashComposition.split(free: 16)
        #expect(split.top == 12)
        #expect(split.gap == 4)
        #expect(split.bottom == 0)
        let none = SplashComposition.split(free: -40)
        #expect(none.top == 0 && none.gap == 0 && none.bottom == 0)
    }

    @Test("every part of the split comes from the spacing tokens")
    func tokens() {
        #expect(SplashComposition.topMin == RDimension.space6)
        #expect(SplashComposition.gapMin == RDimension.space2)
        #expect(SplashComposition.gapMax == RDimension.space4)
    }
}

/// F531: the anchored page. The words end on the buttons, the map is centred in the room above them, and the
/// page grows (and scrolls) when the map and the words need more than the screen has.
struct AnchoredCompositionTests {
    @Test("with room to spare the map is centred: the same above it and between it and the words")
    func centred() {
        let split = AnchoredComposition.split(free: 120)
        #expect(split == AnchoredComposition.Split(top: 60, gap: 60))
    }

    @Test("with little room the gap to the words keeps its minimum, and the top takes what is left")
    func tight() {
        let free = AnchoredComposition.topMin + AnchoredComposition.gapMin + 4
        let split = AnchoredComposition.split(free: free)
        #expect(split.gap == AnchoredComposition.gapMin)
        #expect(split.top == AnchoredComposition.topMin + 4)
        #expect(split.top + split.gap == free)
    }

    @Test("content that fits takes exactly the screen's height; taller content grows the page, so it scrolls")
    func grows() {
        #expect(AnchoredComposition.fitted(height: 600, content: 400) == 600)
        let needed = 580 + AnchoredComposition.topMin + AnchoredComposition.gapMin
        #expect(AnchoredComposition.fitted(height: 600, content: 580) == needed)
        #expect(needed > 600, "an SE at xLarge with a two-line title: the words no longer spill under the buttons")
        // at its own grown height the page has exactly its minimum room, never less
        let split = AnchoredComposition.split(free: needed - 580)
        #expect(split == AnchoredComposition.Split(top: AnchoredComposition.topMin, gap: AnchoredComposition.gapMin))
    }
}
