@testable import Retrospect
import SwiftUI
import Testing

/// Question Rise (interaction-patterns 7b): the old question and the new one scroll up together.
struct RQuestionRiseTests {
    @Test("the new line starts one step below and the old one ends one step above, both small, soft and faint")
    func poses() {
        #expect(RRisePose.below.offsetY == RDimension.space8)
        #expect(RRisePose.above.offsetY == -RDimension.space8)
        for pose in [RRisePose.below, RRisePose.above] {
            #expect(pose.scale < 1)
            #expect(pose.blur > 0)
            #expect(pose.opacity == 0)
        }
        // the same shrink and blur both ways, only the direction differs: that is what makes it one scroll
        #expect(RRisePose.below.scale == RRisePose.above.scale)
        #expect(RRisePose.below.blur == RRisePose.above.blur)
        #expect(RRisePose.below.offsetY == -RRisePose.above.offsetY)
    }

    @Test("at rest nothing is moved, scaled, blurred or faded")
    func rest() {
        #expect(RRisePose.rest == RRisePose(offsetY: 0, scale: 1, blur: 0, opacity: 1))
    }

    @Test("Reduce Motion drops the movement, scale and blur and keeps the fade")
    func reduceMotion() {
        for pose in [RRisePose.below, RRisePose.above] {
            let calm = pose.withoutMotion
            #expect(calm.offsetY == 0)
            #expect(calm.scale == 1)
            #expect(calm.blur == 0)
            #expect(calm.opacity == pose.opacity)
        }
    }

    @Test("the transitions build both ways, with and without Reduce Motion")
    func transitions() {
        _ = AnyTransition.rQuestionRise(reduceMotion: false)
        _ = AnyTransition.rQuestionRise(reduceMotion: true)
        #expect(RNumber.motionDurationFast == 0.14)
    }
}
