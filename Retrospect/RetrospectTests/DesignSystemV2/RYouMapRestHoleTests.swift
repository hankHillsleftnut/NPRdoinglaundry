import CoreGraphics
@testable import Retrospect
import Testing

/// F508: no line shows through an orb. Each hole in the lines is centred on its orb and reaches 2 pt past
/// what the orb draws: its disc, a far orb's blurred edge, or the self orb's glow ring.
@MainActor
struct RYouMapRestHoleTests {
    @Test("a frosted 44 orb's hole is the orb plus 2 pt all round")
    func frostedHole() {
        let hole = RYouMapRest.hole(reach: 44, orb: 44, corner: CGPoint(x: 93, y: 112))
        #expect(hole == CGRect(x: 91, y: 110, width: 48, height: 48))
    }

    @Test("a far orb's hole starts from its blurred edge, 1.5 pt past the 20 disc, and stays centred on it")
    func farHole() {
        #expect(RYouMapRest.farReach == 23)
        let hole = RYouMapRest.hole(reach: RYouMapRest.farReach, orb: 20, corner: CGPoint(x: 158, y: 14))
        #expect(hole == CGRect(x: 154.5, y: 10.5, width: 27, height: 27))
        #expect(CGPoint(x: hole.midX, y: hole.midY) == CGPoint(x: 168, y: 24))
    }

    @Test("the self orb's hole clears its 74 glow ring and sits on the drawing's centre")
    func selfHole() {
        #expect(RYouMapRest.selfReach == 74)
        let hole = RYouMapRest.hole(reach: RYouMapRest.selfReach, orb: 64, corner: CGPoint(x: 163, y: 148))
        #expect(hole == CGRect(x: 156, y: 141, width: 78, height: 78))
        #expect(CGPoint(x: hole.midX, y: hole.midY) == CGPoint(x: 195, y: 180))
    }
}
