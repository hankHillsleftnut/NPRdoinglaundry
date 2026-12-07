#if DEBUG
import CoreGraphics
import Foundation
@testable import Retrospect
import Testing

/// C3 A (7 Dec, N4.2: default A, tuned to his recording): a session page thrown closed into its tile.
@MainActor
struct V4ThrowTests {
    @Test func sidewaysAtAnyDepthDownOnlyAtTheTop() {
        #expect(V4ThrowRule.takesTouch(dx: 20, dy: 4, atTop: false))
        #expect(V4ThrowRule.takesTouch(dx: -20, dy: 10, atTop: false))
        #expect(!V4ThrowRule.takesTouch(dx: 2, dy: 20, atTop: false))
        #expect(V4ThrowRule.takesTouch(dx: 2, dy: 20, atTop: true))
        // up always scrolls, even at the top
        #expect(!V4ThrowRule.takesTouch(dx: 2, dy: -20, atTop: true))
    }

    @Test func commitsPastTheMeasuredDistanceOrOnAFlick() {
        #expect(!V4ThrowRule.commits(translation: CGSize(width: 200, height: 0), velocity: .zero))
        #expect(V4ThrowRule.commits(translation: CGSize(width: 270, height: 0), velocity: .zero))
        // short, but flicked past it
        #expect(V4ThrowRule.commits(translation: CGSize(width: 120, height: 0), velocity: CGSize(width: 1000, height: 0)))
        // a flick back toward home doesn't count
        #expect(!V4ThrowRule.commits(translation: CGSize(width: 150, height: 0), velocity: CGSize(width: -1000, height: 0)))
    }

    @Test func leanIsCappedAndFollowsTheGrip() {
        let size = CGSize(width: 402, height: 874)
        let right = CGPoint(x: 350, y: 437)
        #expect(V4ThrowRule.tilt(translation: CGSize(width: 0, height: 200), grip: right, size: size) > 0)
        let left = CGPoint(x: 50, y: 437)
        #expect(V4ThrowRule.tilt(translation: CGSize(width: 0, height: 200), grip: left, size: size) < 0)
        let far = V4ThrowRule.tilt(translation: CGSize(width: -2000, height: 4000), grip: CGPoint(x: 402, y: 0), size: size)
        #expect(abs(far) <= V4ThrowRule.tiltCap)
        #expect(V4ThrowRule.tilt(translation: .zero, grip: right, size: size) == 0)
    }

    @Test func speedAtTheTileIsCappedSideSpeedKept() {
        let from = CGPoint.zero
        let to = CGPoint(x: 100, y: 0)
        let v = V4ThrowRule.capped(velocity: CGVector(dx: 5000, dy: 300), from: from, to: to)
        #expect(abs(v.dx - V4ThrowRule.towardCap * 100) < 0.001)
        #expect(v.dy == 300)
        // a slow throw is untouched
        let slow = V4ThrowRule.capped(velocity: CGVector(dx: 500, dy: 0), from: from, to: to)
        #expect(slow.dx == 500)
        #expect(V4ThrowRule.capped(velocity: CGVector(dx: 500, dy: 0), from: from, to: from) == .zero)
    }

    @Test func measuredNumbersAndTokens() {
        #expect(V4ThrowRule.lift == 1.01 && V4ThrowRule.commitDistance == 260 && V4ThrowRule.landed == 0.45)
        #expect(RNumber.motionSpringThrowFlightResponse == 0.55 && RNumber.motionSpringThrowFlightDamping == 0.84)
        #expect(RNumber.motionSpringThrowShrinkDamping == 1.0)
    }

    @Test func gridUsesTheThrowNotTheZoom() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo")
        let home = try String(contentsOf: root.appendingPathComponent("V4Home.swift"), encoding: .utf8)
        #expect(home.contains("V4ThrowHost("))
        #expect(!home.contains("matchedTransitionSource"))
        let page = try String(contentsOf: root.appendingPathComponent("V4SessionPage.swift"), encoding: .utf8)
        #expect(page.contains(".scrollDisabled(lifted)"))
    }
}
#endif
