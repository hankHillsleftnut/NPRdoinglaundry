//
//  TabSwipe120Tests.swift
//  F568, F571: the rules behind a swipe between pages that holds its frame rate. The finger's pull is a transform
//  layout never sees; the tab changes when the strip is at rest, not at the lift; the neighbours are built while
//  the app is quiet; the strip starts from where it is when the swipe is recognised; and a release keeps the
//  finger's speed up to the speed at which the sheet spring would pass its landing by more than a few points.
//
import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

@MainActor
struct TabSwipe120Tests {
    private let width: CGFloat = 402

    @Test("F568: the pull is a translation of the page's layer and nothing else; the resting place stays layout's")
    func pullIsATransform() {
        let effect = ShellPull(x: -120)
        #expect(effect.effectValue(size: CGSize(width: width, height: 874)) == ProjectionTransform(CGAffineTransform(translationX: -120, y: 0)))
        #expect(effect.animatableData == -120)
        // the place and the pull animate apart: a landing (pull) never animates the layout offset (place)
        var place = ShellPagePlace(place: width, pull: -120, width: width)
        #expect(place.animatableData == AnimatablePair(width, -120))
        place.animatableData = AnimatablePair(0, -402)
        #expect(place.place == 0 && place.pull == -402)
        // what draws follows the two together, as it followed the one offset
        #expect(ShellPagePlace.draws(offset: width - 120, width: width))
        #expect(!ShellPagePlace.draws(offset: width + 0, width: width))
    }

    @Test("F568: a release springs on to the landing page's place; the same start speed as when the tab changed at the lift")
    func releaseRestsOnTheLandingPage() {
        // on to the next page: the strip goes one page-width left, from where the finger left it
        let on = ShellSwipeRule.release(pull: -150, from: 1, to: 2, width: width, velocity: -600)
        #expect(on.rest == -width)
        // as before: the pull rebased on the new page is 252 to go, the finger heading there at 600 pt/s
        #expect(on.speed == DrawerTurn.releaseSpeed(velocity: 600, distance: -252))
        // back a page
        let back = ShellSwipeRule.release(pull: 150, from: 1, to: 0, width: width, velocity: 600)
        #expect(back.rest == width && back.speed == on.speed)
        // not far enough: back to rest, the finger still moving away counts against it
        let home = ShellSwipeRule.release(pull: -60, from: 1, to: 1, width: width, velocity: -120)
        #expect(home.rest == 0 && home.speed == -2)
        // nothing left to go: nothing to carry
        #expect(ShellSwipeRule.release(pull: 0, from: 1, to: 1, width: width, velocity: 900).speed == 0)
    }

    /// The sheet spring, solved: the furthest it runs past its landing, as a share of the way it had to go.
    private func overshoot(speed: Double) -> Double {
        let omega = 2 * Double.pi / RNumber.motionSpringSheetResponse
        let damping = RNumber.motionSpringSheetDamping
        let step = 1.0 / 64000
        var x = -1.0
        var v = speed
        var past = 0.0
        for _ in 0 ..< 128_000 {
            v += (-omega * omega * x - 2 * damping * omega * v) * step
            x += v * step
            past = max(past, x)
        }
        return past
    }

    @Test("F571: the pager's cap table is the sheet spring's own overshoot at each start speed")
    func capTableIsTheSpring() {
        for row in ShellSwipeRule.releaseOvershoots {
            // relative, so a stale table is caught on its small rows too if the sheet token ever changes
            #expect(abs(overshoot(speed: row.speed) - row.past) < row.past * 0.03)
        }
    }

    @Test(
        "F571: on a phone's width, however hard the flick, a released page passes its landing by 6 points and no more",
        arguments: [20.0, 60, 94, 150, 200, 252, 320, 402, 440]
    )
    func releaseNeverOvershoots(left: Double) {
        let release = ShellSwipeRule.release(pull: -(width - CGFloat(left)), from: 1, to: 2, width: width, velocity: -9000)
        #expect(release.speed == ShellSwipeRule.releaseCap(distance: CGFloat(left)))
        #expect(overshoot(speed: release.speed) * left < 6.1)
    }

    @Test("F571: on an iPad's width the cap is the drawer's 10, as it was: the spring passes by 0.8% of the way", arguments: [1032.0, 1376])
    func releaseOnAWidePageIsUnchanged(left: Double) {
        #expect(ShellSwipeRule.releaseCap(distance: CGFloat(left)) == DrawerTurn.releaseCap)
        // what the page did before this cap, and still does: over 8 pt on the widest pages, by the spring's own nature
        let past = overshoot(speed: DrawerTurn.releaseCap) * left
        #expect(past > 8 && past < 0.0082 * left)
    }

    @Test("F571: a flick away from the rest keeps the drawer's cap, so the last page is never thrown past its band")
    func outwardFlickKeepsTheDrawersCap() {
        // the last page pulled 40 pt into its rubber band, let go still moving out at 2,000 pt/s
        let release = ShellSwipeRule.release(pull: -40, from: 3, to: 3, width: width, velocity: -2000)
        #expect(release.rest == 0)
        #expect(release.speed == -DrawerTurn.releaseCap)
        // and toward the rest, the same pull keeps the forward allowance
        #expect(ShellSwipeRule.release(pull: -40, from: 3, to: 3, width: width, velocity: 2000).speed > DrawerTurn.releaseCap)
    }

    @Test("F571: a flick near its landing keeps its speed (2,880 pt/s with 94 pt to go was cut to 940)")
    func releaseKeepsTheFlick() {
        let release = ShellSwipeRule.release(pull: -(width - 94), from: 1, to: 2, width: width, velocity: -2880)
        #expect(release.speed * 94 > 1800)
        // an ordinary release is under every cap: the finger's own speed
        #expect(ShellSwipeRule.release(pull: -100, from: 1, to: 2, width: width, velocity: -900).speed == 900.0 / 302)
        // and the cap never falls under the drawer's
        #expect(ShellSwipeRule.releaseCap(distance: 5000) == DrawerTurn.releaseCap)
    }

    @Test("F571: the strip starts from where it is when the swipe is recognised, then follows 1:1")
    func caughtFromRest() {
        #expect(ShellSwipeRule.caught(-26, slop: -26) == 0)
        #expect(ShellSwipeRule.caught(-126, slop: -26) == -100)
        #expect(ShellSwipeRule.caught(40, slop: 24) == 16)
    }

    @Test("F571: where a release lands is judged on the caught travel, the frame the person sees")
    func landingReadsTheCaughtFrame() {
        // a third of 402 is 134. The finger's raw projection passes it; what the strip followed (26 less) does not
        let raw: CGFloat = -150
        #expect(ShellSwipeRule.landing(from: 1, projected: raw, width: width, count: 4) == 2)
        #expect(ShellSwipeRule.landing(from: 1, projected: ShellSwipeRule.caught(raw, slop: -26), width: width, count: 4) == 1)
        // further on, both agree
        #expect(ShellSwipeRule.landing(from: 1, projected: ShellSwipeRule.caught(-170, slop: -26), width: width, count: 4) == 2)
        // the drawer the same way: 328 of travel, a third is 109
        let travel: CGFloat = 328
        #expect(DrawerHost<EmptyView, EmptyView>.opensAfterRelease(isOpen: false, projected: 130, travel: travel))
        #expect(!DrawerHost<EmptyView, EmptyView>.opensAfterRelease(
            isOpen: false, projected: ShellSwipeRule.caught(130, slop: 36), travel: travel
        ))
    }

    @Test("F568: the neighbours of the page up are built at rest, the next page first, and only those not built")
    func neighboursBuiltAtRest() {
        let strip: [RTab] = [.journal, .podcasts, .goals, .you]
        #expect(ShellNeighbours.unbuilt(selection: .podcasts, strip: strip, visited: [.podcasts]) == [.goals, .journal])
        #expect(ShellNeighbours.unbuilt(selection: .journal, strip: strip, visited: [.journal]) == [.podcasts])
        #expect(ShellNeighbours.unbuilt(selection: .you, strip: strip, visited: [.you, .goals]).isEmpty)
        #expect(ShellNeighbours.unbuilt(selection: .goals, strip: [.journal], visited: []).isEmpty)
    }

    @Test("F568: a landing is finished once, by whoever needs the tab first (the spring's end, a new swipe, a tap)")
    func landingFinishedOnce() {
        let motion = ShellMotion()
        motion.pull = -150
        let landing = motion.land(from: .podcasts, to: .goals)
        // from the lift the landing page takes the touches; the tab has not changed
        #expect(motion.settlingTo == .goals && motion.landing == landing)
        motion.pull = -402
        // a new swipe catches it: the tab is asked for once, and the pull is given up with it
        #expect(motion.commitLanding(selection: .podcasts) == ShellMotion.Landed(select: .goals))
        #expect(motion.pull == 0 && motion.settlingTo == nil && motion.landing == nil)
        // the spring's own end, later: nothing left to finish, so no second tab change and no second tick
        #expect(motion.commitLanding(selection: .goals) == nil)
    }

    @Test("F568: a landing overtaken by a later one is not finished by its own late timer")
    func staleLandingIsNotCommitted() {
        let motion = ShellMotion()
        let first = motion.land(from: .podcasts, to: .goals)
        _ = motion.commitLanding(selection: .podcasts)
        let second = motion.land(from: .goals, to: .you)
        // the first spring's timer checks it is still the landing on its way: it is not
        #expect(motion.landing != first && motion.landing == second)
        #expect(first != second, "the same pages again would still be a different landing")
    }

    @Test("F568: a tab change from outside mid-landing rests the strip on that tab, the landing's own or another")
    func outsideSelectDropsTheLanding() {
        let motion = ShellMotion()
        // another tab (a link opens the journal while the strip lands on goals)
        _ = motion.land(from: .podcasts, to: .goals)
        motion.pull = -300
        motion.dropLanding()
        #expect(motion.pull == 0 && motion.settlingTo == nil && motion.landing == nil)
        #expect(motion.commitLanding(selection: .journal) == nil, "the late timer finds nothing to finish")
        // the landing's own tab, chosen by something else first: finishing it changes no tab, and the pull still goes
        _ = motion.land(from: .podcasts, to: .goals)
        motion.pull = -300
        #expect(motion.commitLanding(selection: .goals) == ShellMotion.Landed(select: nil))
        #expect(motion.pull == 0 && motion.settlingTo == nil)
        // nothing on its way: dropping is nothing
        motion.pull = -40
        motion.dropLanding()
        #expect(motion.pull == -40)
    }

    @Test("F568: a neighbour is built only when no finger is down and nothing is scrolling or coasting")
    func neighboursWaitForQuiet() {
        #expect(ShellNeighbours.isQuiet(touching: false, mode: RunLoop.Mode.default))
        #expect(ShellNeighbours.isQuiet(touching: false, mode: nil))
        #expect(!ShellNeighbours.isQuiet(touching: true, mode: RunLoop.Mode.default))
        // a flick still slowing down after the lift, or a scroll the system took from the shell's gesture
        #expect(!ShellNeighbours.isQuiet(touching: false, mode: RunLoop.Mode.tracking))
    }

    @Test("F568: a podcasts page built ahead reads its library when it is first shown, and once")
    func podcastsReadWhenShown() {
        #expect(!PodcastsPage.loadsNow(shown: false, asked: false))
        #expect(PodcastsPage.loadsNow(shown: true, asked: false))
        #expect(!PodcastsPage.loadsNow(shown: true, asked: true))
    }

    @Test("C4: a page is cut at its own sides only, so a goal's back move never shows in the next tab's place")
    func pageIsCutAtItsSidesOnly() {
        let page = CGRect(x: 0, y: 0, width: width, height: 874)
        let cut = ShellSideClip().path(in: page).boundingRect
        #expect(cut.minX == page.minX)
        #expect(cut.maxX == page.maxX)
        #expect(cut.minY < page.minY)
        #expect(cut.maxY > page.maxY)
        let source = (try? String(contentsOfFile: #filePath.replacingOccurrences(
            of: "RetrospectTests/Features/Shell/TabSwipe120Tests.swift",
            with: "Retrospect/Features/Shell/ShellEnvironment.swift"
        ), encoding: .utf8)) ?? ""
        #expect(source.contains(".clipShape(ShellSideClip())\n            .modifier(ShellPagePlace("))
    }
}
