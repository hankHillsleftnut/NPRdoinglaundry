@testable import Retrospect
import CoreGraphics
import Testing

/// Change 57 (F193): the splash's map and words read as one composed group. The map clears the top safe
/// area, the gap to the headline is capped, and whatever room is left goes under the words.
struct SplashCompositionTests {
    @Test("on a large phone the map clears the safe area and the gap to the headline is capped")
    func largePhone() {
        let split = SplashComposition.split(free: 260)
        #expect(split.top == SplashComposition.topMax)
        #expect(split.gap == SplashComposition.gapMax)
        #expect(split.bottom == 260 - SplashComposition.topMax - SplashComposition.gapMax)
        // before 57 the whole of the free room sat between the map and the words
        #expect(split.gap < 260)
    }

    @Test("a medium amount of room is shared out evenly before the caps")
    func medium() {
        let free = SplashComposition.topMin + SplashComposition.gapMin + 30
        let split = SplashComposition.split(free: free)
        #expect(split.top == SplashComposition.topMin + 10)
        #expect(split.gap == SplashComposition.gapMin + 10)
        #expect(split.bottom == 10)
    }

    @Test("on a small phone the two minimums share what there is, and nothing goes negative")
    func smallPhone() {
        let split = SplashComposition.split(free: 20)
        #expect(split.top == 10)
        #expect(split.gap == 10)
        #expect(split.bottom == 0)
        let none = SplashComposition.split(free: -40)
        #expect(none.top == 0 && none.gap == 0 && none.bottom == 0)
    }

    @Test("every part of the split comes from the spacing tokens")
    func tokens() {
        #expect(SplashComposition.topMin == RDimension.space6)
        #expect(SplashComposition.topMax == RDimension.space16)
        #expect(SplashComposition.gapMin == RDimension.space6)
        #expect(SplashComposition.gapMax == RDimension.space12)
    }
}
