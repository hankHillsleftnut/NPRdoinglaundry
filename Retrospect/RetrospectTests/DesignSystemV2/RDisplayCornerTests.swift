@testable import Retrospect
import CoreGraphics
import Testing

/// The display corner read per screen size: known phones get their own radius, anything else a safe default.
struct RDisplayCornerTests {
    @Test("known phones get their own corner, in either orientation")
    func knownPhones() {
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 402, height: 874)) == 62)
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 874, height: 402)) == 62)
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 393, height: 852)) == 55)
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 390, height: 844)) == 47)
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 375, height: 812)) == 39)
    }

    @Test("a size just off a known one still counts as it")
    func nearSize() {
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 393.4, height: 852.3)) == 55)
    }

    @Test("a size far from every phone, or unreadable, gets radius.display")
    func fallback() {
        let fallback = RDimension.radiusDisplay
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: 820, height: 1180)) == fallback) // an iPad
        #expect(RDisplayCorner.radius(forScreenSize: .zero) == fallback)
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: CGFloat.nan, height: 800)) == fallback)
        #expect(RDisplayCorner.radius(forScreenSize: CGSize(width: -1, height: 800)) == fallback)
    }

    @Test("every radius is positive and none passes the largest phone's")
    func sane() {
        for size in [CGSize(width: 440, height: 956), CGSize(width: 414, height: 896), CGSize(width: 1, height: 1)] {
            let r = RDisplayCorner.radius(forScreenSize: size)
            #expect(r > 0 && r <= 62)
        }
    }
}
