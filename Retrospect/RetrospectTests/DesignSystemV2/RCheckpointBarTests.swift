@testable import Retrospect
import SwiftUI
import Testing

/// Changes 45 and 46 (F150, F152, F220, F221, F228): the first run's progress is one line with checkpoint circles
/// fused into it, filled like a liquid; each circle swells as a continuous function of where the liquid's front
/// is, and the "knows you" meter is the same bar, bouncier.
@MainActor
struct RCheckpointBarTests {
    @Test("the flow's checkpoints are evenly spaced: connect, your episode, home")
    func evenStops() {
        // Compared with a tolerance: exact equality on thirds failed on CI though both sides printed the same.
        let stops = RCheckpointBar.flowStops
        let thirds: [CGFloat] = [1, 2, 3].map { $0 / 3 }
        #expect(stops.count == thirds.count)
        for (stop, third) in zip(stops, thirds) {
            #expect(abs(stop - third) < 0.000_1)
        }
    }

    @Test("a circle starts swelling the instant the front reaches its edge, crests while filling, and rests full")
    func swellFollowsTheFront() {
        let small = RCheckpointBar.small
        let big = RCheckpointBar.big
        let centre: CGFloat = 100
        #expect(RCheckpointBar.radius(tip: centre - big - 1, centre: centre) == small, "not reached: the small circle")
        #expect(RCheckpointBar.radius(tip: centre - big, centre: centre) == small, "touching: still small, the swell starts here")
        #expect(RCheckpointBar.radius(tip: centre - big + 2, centre: centre) > small, "a little in: already growing, no wait")
        #expect(RCheckpointBar.radius(tip: centre, centre: centre) > big, "half filled: the crest")
        #expect(RCheckpointBar.radius(tip: centre + big, centre: centre) == big, "full: rests at full size")
        #expect(RCheckpointBar.radius(tip: centre + 50, centre: centre) == big)
    }

    @Test("the front never pokes past a reached circle: it rests on the circle's far edge")
    func frontStopsAtTheCircle() {
        let width: CGFloat = 300
        let stop: CGFloat = 1.0 / 3
        let centre = RCheckpointShape.centre(stop, width: width)
        let tip = RCheckpointBar.tip(progress: stop, width: width)
        #expect(tip <= centre + RCheckpointBar.big + 0.01)
        #expect(tip >= centre + RCheckpointBar.big - 0.5)
        #expect(RCheckpointBar.tip(progress: 0, width: width) == 0, "nothing shows before the first answer")
    }

    @Test("F326: a front resting on a checkpoint has filled the whole circle, its far side and fillet too")
    func restingFrontFillsTheCircle() {
        let width: CGFloat = 266
        let height = RCheckpointBar.big * 2
        for stop in RCheckpointBar.flowStops.dropLast() {
            let centre = RCheckpointShape.centre(stop, width: width)
            let swelling = centre + RCheckpointShape.reach(radius: RCheckpointBar.big)
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let ink = RLiquidMask(progress: stop, lean: 0, stops: RCheckpointBar.flowStops).path(in: rect)
            // every point of the swelling is inside the ink: its far edge at the top, the middle and the bottom
            for y in [0.5, height / 2, height - 0.5] {
                #expect(ink.contains(CGPoint(x: swelling - 0.5, y: y)), "stop \(stop), y \(y)")
            }
            // and the plain line a little further on is still empty
            #expect(!ink.contains(CGPoint(x: swelling + height, y: height / 2)))
        }
        // connect's arrival carries the ink across the first checkpoint, so its circle fills (29 Dec: privacy, which
        // used to land exactly on it, moved before the first question)
        let first = Double(RCheckpointBar.flowStops[0])
        #expect(ConnectModel.progress.from < first && ConnectModel.progress.to > first)
    }

    @Test("F326: the front only ever moves forward, touches a circle at the same moment as before, and is the plain tip on the line")
    func frontIsMonotonic() {
        let width: CGFloat = 266
        let height = RCheckpointBar.big * 2
        let stops = RCheckpointBar.flowStops
        var last: CGFloat = -1
        for step in 0 ... 1000 {
            let progress = CGFloat(step) / 1000
            let front = RCheckpointBar.front(progress: progress, width: width, height: height, stops: stops)
            #expect(front >= last, "at \(progress)")
            #expect(front >= RCheckpointBar.tip(progress: progress, width: width))
            last = front
        }
        // on the plain line (question two's 26%, connect's 40%) nothing changes
        for progress in [CGFloat(0), 0.1, 0.26, 0.45, 0.55] {
            let tip = RCheckpointBar.tip(progress: progress, width: width)
            #expect(RCheckpointBar.front(progress: progress, width: width, height: height, stops: stops) == tip, "at \(progress)")
        }
    }

    @Test("F322: nothing is filled on the first question")
    func emptyAtTheStart() {
        #expect(QuestionsModel.firstProgress.lowerBound == 0)
        #expect(QuestionsModel.flowProgress.lowerBound == 0)
        let rect = CGRect(x: 0, y: 0, width: 266, height: RCheckpointBar.big * 2)
        let ink = RLiquidMask(progress: 0, lean: 0, stops: RCheckpointBar.flowStops).path(in: rect)
        #expect(ink.boundingRect.width < 0.01)
    }

    @Test("the shape is one path whose height swells round each circle")
    func oneFusedPath() {
        let shape = RCheckpointShape(stops: [0.5], radii: RCheckpointRadii(values: [RCheckpointBar.big]))
        let box = shape.path(in: CGRect(x: 0, y: 0, width: 200, height: RCheckpointBar.big * 2)).boundingRect
        #expect(abs(box.height - RCheckpointBar.big * 2) < 0.6)
        let thin = RCheckpointShape(stops: [0.5], radii: RCheckpointRadii(values: [RCheckpointBar.small]))
            .path(in: CGRect(x: 0, y: 0, width: 200, height: RCheckpointBar.big * 2)).boundingRect
        #expect(thin.height < box.height)
    }
}
