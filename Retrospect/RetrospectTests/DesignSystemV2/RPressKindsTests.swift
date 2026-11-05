@testable import Retrospect
import SwiftUI
import Testing

/// Press (interaction-patterns.md): three kinds in one style, with the tokens' own numbers.
struct RPressKindsTests {
    @Test("the kinds are equal by their values, so a style can be compared")
    func kinds() {
        #expect(RPressKind.scale() == RPressKind.scale(small: false))
        #expect(RPressKind.scale(small: true) != RPressKind.scale())
        #expect(RPressKind.dim == RPressKind.dim)
        #expect(RPressKind.wash() == RPressKind.wash(RColor.surfaceSubtle, radius: nil))
        #expect(RPressKind.wash() != RPressKind.wash(RColor.surfaceWash, radius: RDimension.radiusDefault))
    }

    @Test("a plain press style is the large scale, and the small press is the 0.94 one")
    func defaults() {
        #expect(RPressStyle().kind == .scale())
        #expect(RNumber.motionScalePress == 0.98)
        #expect(RNumber.motionScalePressSmall == 0.94)
    }

    @Test("dim uses opacity.pressed, the one token words, tabs and links dim to")
    func dimToken() {
        #expect(RNumber.opacityPressed == 0.7)
        #expect(RNumber.opacitySourcePressed == RNumber.opacityPressed)
        #expect(RNumber.opacityPending == RNumber.opacityPressed)
    }
}
