import CoreGraphics
@testable import Retrospect
import Testing

/// F313: the full-screen player's presentation as numbers. One value, `p` (0 with the player away, 1 with it
/// open), drives the page behind; a drag turns into `p`; a release leaves or returns by share and speed.
struct RPlayerPresentationTests {
    @Test("the page behind sits back to 0.94 with the player open and is itself with it away")
    func backgroundScale() {
        #expect(RPlayerPresentation.backgroundScale(0) == 1)
        #expect(abs(RPlayerPresentation.backgroundScale(1) - 0.94) < 0.0001)
        #expect(abs(RPlayerPresentation.backgroundScale(1) - RNumber.motionScaleBehindSheet) < 0.0001)
        // 1:1 with the drag: halfway down, halfway back to full size
        #expect(abs(RPlayerPresentation.backgroundScale(0.5) - 0.97) < 0.0001)
        // a pull past the top never pushes the page further back than its rest
        #expect(abs(RPlayerPresentation.backgroundScale(1.4) - 0.94) < 0.0001)
        #expect(RPlayerPresentation.backgroundScale(-0.2) == 1)
    }

    @Test("the dim and the corners follow the same number: full with the player open, gone with it away")
    func backgroundDimAndCorners() {
        #expect(RPlayerPresentation.backgroundDim(1) == 1)
        #expect(RPlayerPresentation.backgroundDim(0) == 0)
        #expect(abs(RPlayerPresentation.backgroundDim(0.25) - 0.25) < 0.0001)
        #expect(RPlayerPresentation.backgroundDim(2) == 1)
        #expect(RPlayerPresentation.backgroundRadius(1, display: 62) == 62)
        #expect(RPlayerPresentation.backgroundRadius(0, display: 62) == 0)
        #expect(abs(RPlayerPresentation.backgroundRadius(0.5, display: 62) - 31) < 0.0001)
    }

    @Test("the page behind sets down just under the status bar: its top a step above the player's own")
    func backgroundTop() {
        // 17 Pro: the player's card starts at the 62 safe area; the page behind shows 12 above it
        #expect(RPlayerPresentation.backgroundTop(1, safeTop: 62) == 62 - RDimension.space3)
        #expect(RPlayerPresentation.backgroundTop(0, safeTop: 62) == 0)
        // a phone with almost no status bar never lifts the page off the top
        #expect(RPlayerPresentation.backgroundTop(1, safeTop: 8) == 0)
        // scaled about the safe area's top and then shifted, the page's top edge lands exactly there
        for p in [0.0, 0.3, 1.0] {
            let scale = CGFloat(RPlayerPresentation.backgroundScale(p))
            let safeTop: CGFloat = 62
            let edge = safeTop - safeTop * scale + RPlayerPresentation.backgroundShift(p, safeTop: safeTop)
            #expect(abs(edge - RPlayerPresentation.backgroundTop(p, safeTop: safeTop)) < 0.0001)
        }
    }

    @Test("the content arrives washed out at 0.2 and is whole at rest; the bottom corners settle square")
    func arrival() {
        #expect(abs(RPlayerPresentation.contentOpacity(reveal: 0) - 0.2) < 0.0001)
        #expect(RPlayerPresentation.contentOpacity(reveal: 1) == 1)
        #expect(abs(RPlayerPresentation.contentOpacity(reveal: 0.5) - 0.6) < 0.0001)
        #expect(RPlayerPresentation.bottomCorner(display: 62, reveal: 0, lifted: false) == 62)
        #expect(RPlayerPresentation.bottomCorner(display: 62, reveal: 1, lifted: false) == 0)
        // off its rest (a drag's first point), the card has the display's corners at once
        #expect(RPlayerPresentation.bottomCorner(display: 62, reveal: 1, lifted: true) == 62)
    }

    @Test("the drag is the player's 1:1, and p is the share of its height still to go")
    func dragProgress() {
        #expect(RPlayerPresentation.progress(dragDown: 0, height: 800) == 1)
        #expect(abs(RPlayerPresentation.progress(dragDown: 200, height: 800) - 0.75) < 0.0001)
        #expect(RPlayerPresentation.progress(dragDown: 800, height: 800) == 0)
        #expect(RPlayerPresentation.progress(dragDown: 1200, height: 800) == 0)
        // before the height is measured nothing moves
        #expect(RPlayerPresentation.progress(dragDown: 50, height: 0) == 1)
        // past its top the player follows 0.15 of the pull
        #expect(abs(RPlayerPresentation.pullUp(100) - 15) < 0.0001)
        #expect(RPlayerPresentation.pullUp(-20) == 0)
    }

    @Test("a release leaves past 0.3 of the height or faster than 900 points a second; otherwise it returns")
    func releaseDecision() {
        // by distance: 0.31 of the way down leaves, 0.29 returns
        #expect(RPlayerPresentation.dismisses(progress: 0.69, velocity: 0))
        #expect(!RPlayerPresentation.dismisses(progress: 0.71, velocity: 0))
        // by speed, from any height
        #expect(RPlayerPresentation.dismisses(progress: 0.98, velocity: 901))
        #expect(!RPlayerPresentation.dismisses(progress: 0.98, velocity: 899))
        // heading back up never leaves, however fast, short of the line
        #expect(!RPlayerPresentation.dismisses(progress: 0.8, velocity: -2000))
        #expect(RPlayerPresentation.dismisses(progress: 0.5, velocity: -2000))
    }

    @Test("a touch becomes the drag only heading down, and off the words unless they are at their top")
    func dragStarts() {
        let words = CGRect(x: 28, y: 80, width: 346, height: 480)
        let header = CGPoint(x: 200, y: 30)
        let onWords = CGPoint(x: 200, y: 300)
        let down = CGSize(width: 2, height: 12)
        // anywhere off the words: the player's, wherever the words are scrolled to
        #expect(RPlayerPresentation.starts(translation: down, at: header, words: words, wordsAtTop: false))
        // on the words: they scroll first; at their top the drag is the player's
        #expect(!RPlayerPresentation.starts(translation: down, at: onWords, words: words, wordsAtTop: false))
        #expect(RPlayerPresentation.starts(translation: down, at: onWords, words: words, wordsAtTop: true))
        // a scrub (more across than down) and a move up never start it
        #expect(!RPlayerPresentation.starts(translation: CGSize(width: 30, height: 9), at: header, words: words, wordsAtTop: true))
        #expect(!RPlayerPresentation.starts(translation: CGSize(width: 0, height: -12), at: header, words: words, wordsAtTop: true))
        // no words marked: the scroll's own top decides, as on every sheet
        #expect(RPlayerPresentation.starts(translation: down, at: onWords, words: nil, wordsAtTop: true))
        #expect(!RPlayerPresentation.starts(translation: down, at: onWords, words: nil, wordsAtTop: false))
    }

    @Test("every number is a motion token")
    func tokens() {
        #expect(RNumber.motionGesturePlayerDismissShare == 0.3)
        #expect(RNumber.motionGesturePlayerDismissVelocity == 900)
        #expect(RNumber.motionGesturePlayerRubberBand == 0.15)
        #expect(RNumber.motionDurationPlayerOpenHold == 0.1)
        #expect(RNumber.motionDurationPlayerOpenFade == 0.3)
        #expect(RNumber.motionSpringPlayerDismissResponse == 0.35 && RNumber.motionSpringPlayerDismissDamping == 0.9)
        #expect(RNumber.motionSpringPlayerReturnResponse == 0.4 && RNumber.motionSpringPlayerReturnDamping == 0.82)
        #expect(RNumber.opacityPlayerContentFrom == 0.2)
        #expect(RNumber.opacityPlayerBloom == 0.35)
    }
}
