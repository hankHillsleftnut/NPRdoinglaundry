import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing

/// Change 42 (F149): "you're in" sat almost on the torn stub. The page's gap was measured from the stage's
/// layout box, but the fallen stub is tilted, so its low corner hangs below that box. The words now start a
/// fixed gap (a token) below the stub's lowest point, at any ticket width.
@MainActor
struct TicketGapTests {
    private static let phones: [TicketGeometry] = [
        TicketGeometry(width: 354, compact: false), // iPhone 17 Pro: 402 wide, 24 margins
        TicketGeometry(width: 335, compact: true), // SE: 375 wide, 20 margins
        TicketGeometry(width: 382, compact: false), // a 430-wide phone
    ]

    /// The real stub shape, tilted as the stage tilts it: how far its lowest point is below the layout box.
    private func drawnOverhang(_ geometry: TicketGeometry) -> CGFloat {
        let frame = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        let centre = CGPoint(x: geometry.width / 2, y: (geometry.perforationY + geometry.height) / 2)
        let tilt = CGAffineTransform(translationX: centre.x, y: centre.y)
            .rotated(by: TicketStage.fallenAngle * .pi / 180)
            .translatedBy(x: -centre.x, y: -centre.y)
        let stub = RTicketShape(part: .stub, geometry: geometry).path(in: frame).applying(tilt)
        return stub.cgPath.boundingBoxOfPath.maxY - geometry.height
    }

    @Test("the tilted stub's lowest point is where the stage says, at every width", arguments: phones)
    func lowestPoint(_ geometry: TicketGeometry) {
        let drawn = drawnOverhang(geometry)
        #expect(drawn > RDimension.space8, "the corner hangs further than the old gap: \(drawn)")
        #expect(abs(TicketStage.fallenOverhang(geometry) - drawn) < 0.5)
    }

    @Test("the corner that hangs is the left one, as drawn on the board")
    func leftCornerHangs() {
        #expect(TicketStage.fallenAngle < 0)
    }

    @Test("the words start a full gap below the stub's lowest point", arguments: phones)
    func wordsClearTheStub(_ geometry: TicketGeometry) {
        let gap = geometry.compact ? RDimension.spaceUnderStubCompact : RDimension.spaceUnderStub
        let clear = TicketStage.wordsGap(geometry) - drawnOverhang(geometry)
        #expect(clear >= gap - 0.5, "only \(clear) pt under the stub")
        #expect(clear <= gap + 0.5, "the gap is the token, no more")
    }

    @Test("a wider ticket hangs lower, and the words follow it")
    func widerHangsLower() {
        let narrow = TicketGeometry(width: 335, compact: false)
        let wide = TicketGeometry(width: 382, compact: false)
        #expect(TicketStage.fallenOverhang(wide) > TicketStage.fallenOverhang(narrow))
        #expect(TicketStage.wordsGap(wide) > TicketStage.wordsGap(narrow))
    }
}
