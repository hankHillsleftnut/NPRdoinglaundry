//
//  FeatherMotionTests.swift
//  F369: the dreaming quill's motion options, as poses in time. The rules every option keeps: it arrives from
//  nothing, never jumps between frames (also across its loop), stays inside the dot, and the shipped pick is one line.
//
import Foundation
@testable import Retrospect
import Testing

struct FeatherMotionTests {
    private let posed: [FeatherMotion] = [.drift, .stroke, .settle]

    @Test("the pick is one line, and today it is still the current motion (the founder has not picked)")
    func pick() {
        #expect(FeatherMotion.picked == .tick)
        #expect(FeatherMotion.allCases.map(\.rawValue) == [0, 1, 2, 3])
        #expect(FeatherMotion.tick.pose(at: 3) == .rest)
    }

    @Test("every option fades in from nothing and is fully there within a second")
    func arrives() {
        for motion in posed {
            #expect(motion.pose(at: 0).opacity == 0)
            #expect(motion.pose(at: 0).inkOpacity == 0)
            #expect(motion.pose(at: 1).opacity == 1)
        }
    }

    @Test("no option jumps: frame to frame at 120 fps over 30 s, the quill moves under a fifth of a point and a third of a degree")
    func continuous() {
        for motion in posed {
            var last = motion.pose(at: 0)
            for frame in 1 ... 3600 {
                let pose = motion.pose(at: Double(frame) / 120)
                #expect(abs(pose.x - last.x) < 0.2, "\(motion) x at frame \(frame)")
                #expect(abs(pose.y - last.y) < 0.2, "\(motion) y at frame \(frame)")
                #expect(abs(pose.turn - last.turn) < 0.34, "\(motion) turn at frame \(frame)")
                // the line is only ever cut short while it cannot be seen
                if abs(pose.ink - last.ink) > 0.05 {
                    #expect(pose.inkOpacity < 0.02 || last.inkOpacity < 0.02, "\(motion) ink at frame \(frame)")
                }
                last = pose
            }
        }
    }

    @Test("every option stays inside the dot, with values in range")
    func inRange() {
        for motion in posed {
            for frame in 0 ... 900 {
                let pose = motion.pose(at: Double(frame) / 30)
                #expect(abs(pose.x) <= 12 && abs(pose.y) <= 12)
                #expect(abs(pose.turn) <= 10)
                #expect((0 ... 1).contains(pose.ink))
                #expect((0 ... 1).contains(pose.inkOpacity))
                #expect((0 ... 1).contains(pose.opacity))
            }
        }
    }

    @Test("the curves: ease starts and ends at rest; the spring settles on 1 without running far past it")
    func curves() {
        #expect(FeatherMotion.ease(0) == 0)
        #expect(FeatherMotion.ease(1) == 1)
        #expect(FeatherMotion.ease(0.5) == 0.5)
        #expect(FeatherMotion.ease(0.01) < 0.0001)
        #expect(FeatherMotion.speed(0) == 0)
        #expect(FeatherMotion.speed(0.5) == 1)
        #expect(FeatherMotion.spring(0, response: 0.6, damping: 0.85) == 0)
        #expect(abs(FeatherMotion.spring(2, response: 0.6, damping: 0.85) - 1) < 0.001)
        let peak = (0 ... 200).map { FeatherMotion.spring(Double($0) / 100, response: 0.6, damping: 0.85) }.max() ?? 0
        #expect(peak < 1.02)
    }
}
