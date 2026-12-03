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
        let step = 1.0 / 8000
        var x = -1.0
        var v = speed
        var past = 0.0
        for _ in 0 ..< 16000 {
            v += (-omega * omega * x - 2 * damping * omega * v) * step
            x += v * step
            past = max(past, x)
        }
        return past
    }

    @Test("F571: the pager's cap table is the sheet spring's own overshoot at each start speed")
    func capTableIsTheSpring() {
        for row in ShellSwipeRule.releaseOvershoots {
            #expect(abs(overshoot(speed: row.speed) - row.past) < 0.003)
        }
    }

    @Test(
        "F571: however hard the flick, a released page passes its landing by under 8 points",
        arguments: [20.0, 60, 94, 150, 200, 252, 320, 402]
    )
    func releaseNeverOvershoots(left: Double) {
        let release = ShellSwipeRule.release(pull: -(width - CGFloat(left)), from: 1, to: 2, width: width, velocity: -9000)
        #expect(release.speed == ShellSwipeRule.releaseCap(distance: CGFloat(left)))
        #expect(overshoot(speed: release.speed) * left < 8)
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

    @Test("F568: the neighbours of the page up are built at rest, the next page first, and only those not built")
    func neighboursBuiltAtRest() {
        let strip: [RTab] = [.journal, .podcasts, .goals, .you]
        #expect(ShellNeighbours.unbuilt(selection: .podcasts, strip: strip, visited: [.podcasts]) == [.goals, .journal])
        #expect(ShellNeighbours.unbuilt(selection: .journal, strip: strip, visited: [.journal]) == [.podcasts])
        #expect(ShellNeighbours.unbuilt(selection: .you, strip: strip, visited: [.you, .goals]).isEmpty)
        #expect(ShellNeighbours.unbuilt(selection: .goals, strip: [.journal], visited: []).isEmpty)
    }

    @Test("F568: a landing is finished by whoever needs the tab first, once")
    func landingIsOneValue() {
        let motion = ShellMotion()
        let landing = ShellSwipeRule.Landing(from: .podcasts, to: .goals, id: 1)
        motion.landing = landing
        #expect(motion.landing == landing)
        // a later swipe's landing is a different one: the first spring's end leaves it alone
        #expect(ShellSwipeRule.Landing(from: .podcasts, to: .goals, id: 2) != landing)
    }

    @Test("F568: a frame of a swipe changes nothing a page reads (the pull is the only thing that moves)")
    func pagesDoNotDependOnThePull() {
        let model = ShellModel(selection: .podcasts)
        let before = RTab.allCases.map { model.context(for: $0) }
        let motion = ShellMotion()
        motion.model = model
        motion.paging = true
        motion.pull = -200
        motion.landing = ShellSwipeRule.Landing(from: .podcasts, to: .goals, id: 1)
        // through the drag and the whole landing, every page is told what it was told at rest
        #expect(RTab.allCases.map { model.context(for: $0) } == before)
        #expect(model.selection == .podcasts)
    }
}
