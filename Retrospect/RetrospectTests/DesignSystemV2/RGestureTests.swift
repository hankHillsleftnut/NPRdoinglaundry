@testable import Retrospect
import SwiftUI
import Testing

/// The shared gesture math (interaction-patterns.md, "The shared engine"): the release hands the
/// finger's speed to the spring, the pull stiffens past an edge, one rule decides go or spring back.
struct RGestureTests {
    @Test("a release carries speed as a share of the distance left, per second")
    func releaseVelocity() {
        // 600 pt/s toward a target 300 pt away is two distances per second
        #expect(abs(RGesture.release(velocity: 600, distance: 300) - 2) < 0.0001)
        // a faster flick covers more of it per second
        #expect(RGesture.release(velocity: 1200, distance: 300) > RGesture.release(velocity: 600, distance: 300))
        // the distance's sign does not matter: the speed is already signed toward the target
        #expect(RGesture.release(velocity: 600, distance: -300) == RGesture.release(velocity: 600, distance: 300))
        // heading away from the target is negative: the object carries on a little, then comes back
        #expect(RGesture.release(velocity: -600, distance: 300) < 0)
    }

    @Test("a target under a point away has nothing to carry")
    func releaseNothingToCarry() {
        #expect(RGesture.release(velocity: 5000, distance: 0.5) == 0)
        #expect(RGesture.release(velocity: 5000, distance: 0) == 0)
    }

    @Test("the pull starts at motion.gesture.rubberBand of the finger")
    func rubberBandStartsAtToken() {
        let band = RGesture.rubberBand(overshoot: 1, range: 800)
        #expect(abs(band - CGFloat(RNumber.motionGestureRubberBand)) < 0.01)
    }

    @Test("the pull stiffens: each extra point moves it less, and it never passes the range")
    func rubberBandStiffens() {
        let a = RGesture.rubberBand(overshoot: 100, range: 400)
        let b = RGesture.rubberBand(overshoot: 200, range: 400)
        let c = RGesture.rubberBand(overshoot: 300, range: 400)
        #expect(b - a < a)
        #expect(c - b < b - a)
        #expect(RGesture.rubberBand(overshoot: 1_000_000, range: 400) < 400)
        #expect(RGesture.rubberBand(overshoot: 50, range: 400) < 50 * CGFloat(RNumber.motionGestureRubberBand))
    }

    @Test("it keeps the sign of the pull and gives nothing for no pull or no range")
    func rubberBandEdges() {
        #expect(RGesture.rubberBand(overshoot: -100, range: 400) == -RGesture.rubberBand(overshoot: 100, range: 400))
        #expect(RGesture.rubberBand(overshoot: 0, range: 400) == 0)
        #expect(RGesture.rubberBand(overshoot: 100, range: 0) == 0)
    }

    @Test("a drag commits when its projected end passes the share of the travel")
    func commitsRule() {
        #expect(RGesture.commits(projected: 101, travel: 300, share: 0.3333))
        #expect(!RGesture.commits(projected: 99, travel: 300, share: 0.3333))
        #expect(!RGesture.commits(projected: 500, travel: 0, share: 0.3333))
        #expect(!RGesture.commits(projected: -500, travel: 300, share: 0.3333))
    }

    @Test("the drawer: closed it opens on a third of the travel, open it closes on a third back")
    func drawerCommit() {
        let travel: CGFloat = 328
        #expect(DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: false, projected: 120, travel: travel))
        #expect(!DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: false, projected: 100, travel: travel))
        #expect(!DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: true, projected: -120, travel: travel))
        #expect(DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: true, projected: -100, travel: travel))
        // a drag the wrong way never flips it
        #expect(!DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: false, projected: -400, travel: travel))
        #expect(DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: true, projected: 400, travel: travel))
    }

    @Test("the drawer follows the finger 1:1 inside its travel and gives past either end")
    func drawerPosition() {
        typealias Host = DrawerHost<EmptyView, EmptyView>
        #expect(Host.position(isOpen: false, drag: 100, travel: 328) == 100)
        #expect(Host.position(isOpen: true, drag: -100, travel: 328) == 228)
        // past fully open: less than the finger, but still moving
        let past = Host.position(isOpen: true, drag: 100, travel: 328)
        #expect(past > 328)
        #expect(past < 428)
        // past closed (a left pull on the closed journal)
        let before = Host.position(isOpen: false, drag: -100, travel: 328)
        #expect(before < 0)
        #expect(before > -100)
    }

    @Test("the one Reduce Motion gate swaps any animation for the 140ms fade")
    func gate() {
        #expect(RMotion.gated(RMotion.sheet, reduceMotion: false) == RMotion.sheet)
        #expect(RMotion.gated(RMotion.sheet, reduceMotion: true) == RMotion.standard(RNumber.motionDurationFast))
    }

    @Test("a sheet settling from a drag down carries an upward flick toward its rest")
    func snapAfterDragDown() {
        #expect(RSheetProgress.snapRelease(velocity: -600, progress: 0.8, stretch: 0, height: 500) > 0)
        #expect(RSheetProgress.snapRelease(velocity: 600, progress: 0.8, stretch: 0, height: 500) < 0)
    }

    @Test("a sheet settling from a pull past the top carries a downward flick toward its rest")
    func snapAfterStretch() {
        let down = RSheetProgress.snapRelease(velocity: 600, progress: 1, stretch: 40, height: 500)
        #expect(down > 0)
        #expect(RSheetProgress.snapRelease(velocity: -600, progress: 1, stretch: 40, height: 500) < 0)
        #expect(abs(down - 15) < 0.0001)
    }

    @Test("the drawer uses a release's spring only while it settles, and the sheet spring after")
    func drawerMotionScopedToTheRelease() {
        typealias Host = DrawerHost<EmptyView, EmptyView>
        let flick = RMotion.sheetReleased(velocity: 5)
        #expect(Host.motion(releasing: flick, reduceMotion: false) == flick)
        #expect(Host.motion(releasing: nil, reduceMotion: false) == RMotion.sheet)
        #expect(Host.motion(releasing: flick, reduceMotion: true) == RMotion.standard(RNumber.motionDurationFast))
    }
}
