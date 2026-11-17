import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing

/// C19.1: one progress value drives the page behind, the scrim and the sheet; a release
/// dismisses by distance or velocity and otherwise snaps back.
struct RSheetHostTests {
    @Test("at rest the page behind scales to 0.94 and rounds to 12; closed, it is untouched")
    func behindFollowsProgress() {
        #expect(abs(RSheetProgress.behindScale(1) - RNumber.motionScaleBehindSheet) < 0.0001)
        #expect(abs(RSheetProgress.behindRadius(1) - RDimension.radiusBehindSheet) < 0.0001)
        #expect(RSheetProgress.behindScale(0) == 1)
        #expect(RSheetProgress.behindRadius(0) == 0)
        #expect(RSheetProgress.scrimOpacity(0.5) == 0.5)
    }

    @Test("F351, F352: the card's top corners take the sheet's radius, and its edge has faded out a step below them")
    @MainActor
    func cardEdge() {
        #expect(RSheetCard<EmptyView>.radius == RDimension.radiusSheet)
        #expect(RSheetCard<EmptyView>.radius > RDimension.radiusCard)
        #expect(RSheetCard<EmptyView>.edgeFade == RDimension.radiusSheet + RDimension.space16)
    }

    @Test("F346: the card page is as tall as a page, and its pull starts anywhere off the scrolling words, heading down")
    func cardPull() {
        #expect(RSheetDetent.card.height(in: 812) == 812)
        let words = CGRect(x: 28, y: 90, width: 346, height: 480)
        let grabber = CGPoint(x: 200, y: 12)
        let transport = CGPoint(x: 200, y: 700)
        let onWords = CGPoint(x: 200, y: 300)
        let down = CGSize(width: 2, height: 12)
        // the grabber, the header, the transport: the card's, wherever the words are scrolled to
        #expect(RSheetCardDrag.starts(translation: down, at: grabber, words: words, wordsAtTop: false))
        #expect(RSheetCardDrag.starts(translation: down, at: transport, words: words, wordsAtTop: false))
        // on the words: they scroll first; at their top the pull is the card's
        #expect(!RSheetCardDrag.starts(translation: down, at: onWords, words: words, wordsAtTop: false))
        #expect(RSheetCardDrag.starts(translation: down, at: onWords, words: words, wordsAtTop: true))
        // a scrub (more across than down) and a move up never start it
        #expect(!RSheetCardDrag.starts(translation: CGSize(width: 30, height: 9), at: transport, words: words, wordsAtTop: true))
        #expect(!RSheetCardDrag.starts(translation: CGSize(width: 0, height: -12), at: grabber, words: words, wordsAtTop: true))
        // no words marked: the scroll's own top decides, as on every sheet
        #expect(RSheetCardDrag.starts(translation: down, at: onWords, words: nil, wordsAtTop: true))
        #expect(!RSheetCardDrag.starts(translation: down, at: onWords, words: nil, wordsAtTop: false))
    }

    @Test("rubber-banding past the top never moves the page further than at rest")
    func behindClamped() {
        #expect(abs(RSheetProgress.behindScale(1.2) - RNumber.motionScaleBehindSheet) < 0.0001)
        #expect(RSheetProgress.scrimOpacity(1.2) == 1)
    }

    @Test("a release at 141 dismisses and at 139 snaps back")
    func dismissByDistance() {
        #expect(RSheetProgress.dismisses(dragDown: 141, velocity: 0))
        #expect(!RSheetProgress.dismisses(dragDown: 139, velocity: 0))
    }

    @Test("a flick at 801 points a second dismisses from any height")
    func dismissByVelocity() {
        #expect(RSheetProgress.dismisses(dragDown: 10, velocity: 801))
        #expect(!RSheetProgress.dismisses(dragDown: 10, velocity: 799))
    }

    @Test("past the top the pull starts at 0.55 of the finger and stiffens, never passing the sheet's height")
    func rubberBand() {
        // a small pull is almost 0.55 of the finger (the old flat rule), a long one is much less
        let small = RSheetProgress.rubberBanded(overshoot: -1, range: 800)
        #expect(abs(small - -0.55) < 0.01)
        let long = RSheetProgress.rubberBanded(overshoot: -400, range: 800)
        #expect(long > -400 * 0.55)
        #expect(long < 0)
        #expect(RSheetProgress.rubberBanded(overshoot: -100_000, range: 800) > -800)
    }

    @Test("the sheet's offset follows the drag one to one")
    func offsetFollowsDrag() {
        let p = RSheetProgress.progress(dragDown: 100, height: 400)
        #expect(abs(p - 0.75) < 0.0001)
        #expect(abs(RSheetProgress.offset(p, height: 400) - 100) < 0.0001)
        #expect(RSheetProgress.offset(1, height: 400) == 0)
    }

    @Test("detents: medium is half the host, full leaves the strip of the page above")
    func detents() {
        #expect(abs(RSheetDetent.medium.height(in: 800) - 400) < 0.0001)
        // Tolerance, not `==`: under Xcode 26.6 `#expect`'s operand rewrite types `800 - token` as Double
        // against a CGFloat and fails on bit-identical 790.0 == 790.0 (P.xcode266).
        #expect(abs(RSheetDetent.full.height(in: 800) - (800 - RDimension.layoutSheetTop)) < 0.0001)
    }
}
