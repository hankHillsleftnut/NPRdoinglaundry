//
//  DrawerTurnTests.swift
//  B.drawer-b3 (change 7 · F194 F204 F209): the B3-L1 turn's numbers, from the founder's prototype.
//
import SwiftUI
import Testing
import UIKit
@testable import Retrospect

@MainActor
struct DrawerTurnTests {
    @Test("the depth is 1 at rest, open or closed, and motion.scale.behindSheet halfway")
    func depth() {
        #expect(DrawerTurn.depth(progress: 0) == 1)
        #expect(abs(DrawerTurn.depth(progress: 1) - 1) < 0.0001)
        #expect(abs(DrawerTurn.depth(progress: 0.5) - CGFloat(RNumber.motionScaleBehindSheet)) < 0.0001)
        // the rubber band past either end never deepens it
        #expect(DrawerTurn.depth(progress: -0.2) == 1)
        #expect(DrawerTurn.depth(progress: 1.2) == 1)
    }

    @Test("a page grows by what the scale takes away, so its edges stay on the screen's edges")
    func bleed() {
        let screen: CGFloat = 874
        let depth = CGFloat(RNumber.motionScaleBehindSheet)
        let bleed = DrawerTurn.bleed(screenHeight: screen, depth: depth)
        #expect(abs((screen + 2 * bleed) * depth - screen) < 0.001)
        #expect(DrawerTurn.bleed(screenHeight: screen, depth: 1) == 0)
    }

    @Test("the corner on screen is the display corner at every moment of the turn")
    func corner() {
        for progress in stride(from: CGFloat(0), through: 1, by: 0.125) {
            let depth = DrawerTurn.depth(progress: progress)
            #expect(abs(DrawerTurn.corner(display: 62, depth: depth) * depth - 62) < 0.0001)
        }
    }

    @Test("past either end the page stops within 28 pt, however far the finger goes")
    func hardStop() {
        let travel: CGFloat = 328
        #expect(DrawerTurn.overshoot == 28)
        #expect(DrawerTurn.position(isOpen: false, drag: 100, travel: travel) == 100)
        let past = DrawerTurn.position(isOpen: true, drag: 400, travel: travel)
        #expect(past > travel)
        #expect(past < travel + DrawerTurn.overshoot)
        let before = DrawerTurn.position(isOpen: false, drag: -400, travel: travel)
        #expect(before < 0)
        #expect(before > -DrawerTurn.overshoot)
    }

    @Test("a hard flick starts the spring at most 10 times the distance left per second")
    func releaseCap() {
        #expect(DrawerTurn.releaseSpeed(velocity: 9000, distance: 100) == DrawerTurn.releaseCap)
        #expect(DrawerTurn.releaseSpeed(velocity: 300, distance: 100) == 3)
        #expect(DrawerTurn.releaseCap == 10)
    }

    @Test("an outward flick is held to the same cap, so it never carries the drawer past the stop")
    func releaseCapOutward() {
        #expect(DrawerTurn.releaseSpeed(velocity: -9000, distance: 100) == -DrawerTurn.releaseCap)
        #expect(DrawerTurn.releaseSpeed(velocity: -300, distance: 100) == -3)
    }

    @Test("the settle tick plays only when the drawer comes to rest somewhere new")
    func settleTick() {
        #expect(DrawerTurn.ticks(landedOpen: true, restedOpen: false))
        #expect(DrawerTurn.ticks(landedOpen: false, restedOpen: true))
        #expect(!DrawerTurn.ticks(landedOpen: true, restedOpen: true))
        #expect(!DrawerTurn.ticks(landedOpen: false, restedOpen: false))
    }

    @Test("the gutter is the deepest tone: the F2 wash in light, #070706 in dark")
    func gutterToken() {
        func hex(_ style: UIUserInterfaceStyle) -> String {
            let colour = UIColor(RColor.backgroundGutter).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            colour.getRed(&r, green: &g, blue: &b, alpha: &a)
            return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
        }
        #expect(hex(.light) == "DEDBD7")
        #expect(hex(.dark) == "070706")
    }
}
