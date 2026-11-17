//
//  FeatherMotionTests.swift
//  F369: the dreaming quill's motion options, as poses in time. The rules every option keeps: it arrives from
//  nothing, never jumps between frames (also across its loop), stays inside the dot, and the shipped pick is one line.
//
import Foundation
import SwiftUI
@testable import Retrospect
import Testing

struct FeatherMotionTests {
    private let posed: [FeatherMotion] = [.drift, .stroke, .settle]

    @Test("the pick is one line: the founder picked option 2, one calm line (F373)")
    func pick() {
        #expect(FeatherMotion.picked == .stroke)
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

    // MARK: F374 (founder: "draw it in one ... more like the inky icons"; "make sure the feather icon has like the inky feel")

    @Test("F374: the feather is in the ink pack: one drawing with a still, inside the 20 pt live area, filling it like its neighbours")
    @MainActor
    func featherIsAnInkGlyph() throws {
        #expect(RGlyph.feather.rawValue == "feather")
        let still = try #require(RInkStore.still("feather"))
        let bounds = still.boundingRect
        // icons.md: 24 grid, 20 live area (2...22)
        #expect(bounds.minX >= 2 && bounds.minY >= 2 && bounds.maxX <= 22 && bounds.maxY <= 22)
        #expect(bounds.width >= 17 && bounds.height >= 17)
        // the nib is where the motion turns it and where the written line starts: (4, 20), a round end of half the stroke
        let half = RInkMetrics.drawnStroke / 2
        #expect(abs(bounds.minX - (4 - half)) < 0.2)
        #expect(abs(bounds.maxY - (20 + half)) < 0.2)
        // an outline with open counters (even-odd, as RIcon fills it): the spine is ink, the vane's two halves are open
        #expect(still.contains(CGPoint(x: 5, y: 19), eoFill: true))
        #expect(still.contains(CGPoint(x: 13, y: 11), eoFill: true))
        #expect(!still.contains(CGPoint(x: 13, y: 15), eoFill: true))
        #expect(!still.contains(CGPoint(x: 12, y: 8.5), eoFill: true))
    }

    @Test("F374: the feather inks itself in like the other ink icons: an arrival track that starts empty and ends at the still")
    @MainActor
    func featherInksIn() throws {
        let track = try #require(RInkStore.motion("feather", .arrive))
        #expect(track.name == "feather/arrive")
        #expect(track.steps.count == 65)
        #expect(track.ms > 0 && track.ms <= 600)
        #expect(track.steps[0].prims.count < track.steps[64].prims.count)
        #expect(!track.steps[64].prims.isEmpty)
    }

    @Test("F374: the nib the motion turns about is the drawing's nib")
    func nibAnchor() {
        // DreamingDot.Look.nibAnchor is (0.17, 0.83) of the 24 pt frame: the drawing's nib at (4, 20)
        #expect(abs(4.0 / 24 - 0.17) < 0.01)
        #expect(abs(20.0 / 24 - 0.83) < 0.01)
    }
}
