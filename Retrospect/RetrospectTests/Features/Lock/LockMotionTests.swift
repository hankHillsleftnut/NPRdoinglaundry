//
//  LockMotionTests.swift
//  F570 (founder: "make sure everything is stable as it animates ... frame by frame"): the lock's motion as numbers.
//  The springs are pure functions of time, so every rule of the stability pass is checked here with no display link:
//  a re-aimed spring keeps its position and speed, the camera's start has no kick, the app's curves are the picked
//  film's (`LockMotionSamples`, rows of the film's own stability.csv), no orb touches a screen edge while it can be
//  seen, and nothing fades faster than 100 ms.
//
//  Tolerances against the film: the film stepped its springs at 1,920 Hz (semi-implicit Euler), the app solves them
//  exactly, so they differ by the film's own stepping error. Over all 44,170 rows of stability.csv the largest
//  differences are 0.0027 of camera travel, 1.0 pt of position (an outer orb at its fastest, a tenth of one 120 fps
//  frame's move), 0.7% of opacity and 0.1 pt of blur; the limits below are those, with a little room.
//
import CoreGraphics
import Foundation
@testable import Retrospect
import SwiftUI
import Testing

struct LockMotionTests {
    private static let frame120 = 1.0 / 120
    private static let film = LockMapLayout(size: CGSize(width: 393, height: 852))

    // MARK: - The springs

    @Test("a track is the app's own spring: the same curve as SwiftUI's Spring, critical and under-damped")
    func trackMatchesSwiftUI() {
        for (response, damping) in [(0.2, 1.0), (0.85, 1.0), (1.9, 1.0), (0.35, 0.6)] {
            var track = RSpringTrack(at: 0)
            track.aim(at: 1, response: response, damping: damping, time: 0)
            let spring = Spring(response: response, dampingRatio: damping)
            for step in 0 ... 240 {
                let time = Double(step) * Self.frame120
                #expect(abs(track.value(at: time) - spring.value(target: 1.0, time: time)) < 1e-9)
                #expect(abs(track.velocity(at: time) - spring.velocity(target: 1.0, time: time)) < 1e-7)
            }
        }
    }

    @Test("re-aiming a track keeps its position and its speed, and a critical track never overshoots")
    func trackReaims() {
        var track = RSpringTrack(at: 0)
        track.aim(at: 0.28, response: RMotion.Lock.wake, time: 0.6)
        let before = track.state(at: 0.9)
        #expect(before.velocity > 0)
        track.aim(at: 1, response: RMotion.Lock.wakeYes, time: 0.9)
        let after = track.state(at: 0.9)
        #expect(abs(after.value - before.value) < 1e-12)
        #expect(abs(after.velocity - before.velocity) < 1e-12)
        var last = after.value
        for step in 1 ... 600 {
            let value = track.value(at: 0.9 + Double(step) * Self.frame120)
            #expect(value >= last - 1e-12 && value <= 1 + 1e-12)
            last = value
        }
        #expect(track.isSettled(at: 5))
        #expect(!track.isSettled(at: 1))
        // before it was aimed, it is where it was
        #expect(RSpringTrack(at: 3).value(at: -1) == 3)
    }

    @Test("the chase solves its own equation: x'' + 2w x' + w² x = w² lead, checked by differences")
    func chaseSolvesItsEquation() {
        var chase = RSpringChase(at: LockMapScript.back, response: RMotion.Lock.follow)
        chase.aim(at: 0, response: RMotion.Lock.leadLand, time: 0)
        chase.aim(at: LockMapScript.creep, response: RMotion.Lock.leadCreep, time: 0.4)
        chase.aim(at: LockMapScript.through, response: RMotion.Lock.leadYes, follower: RMotion.Lock.followYes, time: 1.1)
        let omega = 2 * Double.pi / RMotion.Lock.followYes
        let step = 1e-4
        for sample in 1 ... 40 {
            let time = 1.1 + Double(sample) * 0.05
            let acceleration = (chase.velocity(at: time + step) - chase.velocity(at: time - step)) / (2 * step)
            let wanted = omega * omega * (chase.lead.value(at: time) - chase.value(at: time)) - 2 * omega * chase.velocity(at: time)
            #expect(abs(acceleration - wanted) < 1e-3 * max(1, abs(wanted)))
            // and its speed is the slope of its position
            let slope = (chase.value(at: time + step) - chase.value(at: time - step)) / (2 * step)
            #expect(abs(slope - chase.velocity(at: time)) < 1e-6)
        }
    }

    @Test("the camera's start has no kick: at every re-aim position, speed and acceleration are continuous")
    func chaseStartsSoft() {
        var chase = RSpringChase(at: 0, response: RMotion.Lock.follow)
        chase.aim(at: LockMapScript.creep, response: RMotion.Lock.leadCreep, time: 0)
        let before = chase.state(at: 0.3)
        let step = 1e-5
        let accelerationBefore = (chase.velocity(at: 0.3) - chase.velocity(at: 0.3 - step)) / step
        chase.aim(at: LockMapScript.through, response: RMotion.Lock.leadYes, time: 0.3)
        let after = chase.state(at: 0.3)
        let accelerationAfter = (chase.velocity(at: 0.3 + step) - chase.velocity(at: 0.3)) / step
        #expect(abs(after.value - before.value) < 1e-12)
        #expect(abs(after.velocity - before.velocity) < 1e-12)
        // a single spring re-aimed here would start at w² × 2 (about 2,000 a second squared); the chase does not step
        #expect(abs(accelerationAfter - accelerationBefore) < 0.01)
    }

    @Test("two springs that answer alike are solved too, and agree with a pair a hair apart")
    func chaseWithEqualResponses() {
        var same = RSpringChase(at: 0, response: 0.5)
        same.aim(at: 1, response: 0.5, time: 0)
        var near = RSpringChase(at: 0, response: 0.5)
        near.aim(at: 1, response: 0.5001, time: 0)
        for step in 0 ... 240 {
            let time = Double(step) * Self.frame120
            #expect(abs(same.value(at: time) - near.value(at: time)) < 1e-3)
            #expect(same.value(at: time).isFinite && same.velocity(at: time).isFinite)
        }
        #expect(abs(same.value(at: 5) - 1) < 1e-6)
    }

    @Test("crossing finds the moment the follower reaches a value, and says so when it never does")
    func chaseCrossing() throws {
        var chase = RSpringChase(at: 0, response: RMotion.Lock.follow)
        chase.aim(at: LockMapScript.through, response: RMotion.Lock.leadYes, follower: RMotion.Lock.followYes, time: 2)
        let moment = try #require(chase.crossing(of: 1.5, after: 2))
        #expect(abs(chase.value(at: moment) - 1.5) < 1e-3)
        #expect(chase.value(at: moment - 0.001) < 1.5)
        #expect(chase.crossing(of: 3, after: 2) == nil)
        #expect(chase.crossing(of: -1, after: 2) == 2)
    }

    // MARK: - The story

    /// The film's two parts, moment by moment, as the app plays them.
    private static func script(part: String, at time: Double) -> LockMapScript {
        if part == "open" {
            var script = LockMapScript(at: 0.2, launch: true, reduceMotion: false)
            if time >= 0.6 {
                script.scan(at: 0.6)
            }
            if time >= 1.75 {
                script.yes(at: 1.75)
            }
            return script
        }
        var script = LockMapScript(at: 0, launch: false, reduceMotion: false)
        if time >= 0.4 {
            script.scan(at: 0.4)
        }
        if time >= 1.6 {
            script.miss(at: 1.6)
        }
        if time >= 3.35 {
            script.scan(at: 3.35)
        }
        if time >= 4.4 {
            script.yes(at: 4.4)
        }
        return script
    }

    @Test("the app's curves are the picked film's: 210 rows of its stability.csv, within the film's own stepping error")
    func matchesTheFilm() throws {
        let layout = Self.film
        var frame = LockMapFrame(layout: layout)
        var checked = 0
        for row in LockMotionSamples.rows.split(separator: "\n") {
            let cells = row.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let numbers = try cells.dropFirst(3).map { try #require(Double($0)) }
            let time = try #require(Double(cells[1]))
            let (x, y, scale, opacity, blur) = (numbers[0], numbers[1], numbers[2], numbers[3], numbers[4])
            frame.update(Self.script(part: cells[0], at: time).sample(at: time), layout: layout)
            let seen = opacity > 0.003
            let place = Comment(rawValue: "\(cells[0]) \(cells[1]) \(cells[2])")
            switch cells[2] {
            case "you":
                // the camera's travel, read back from "you"'s size
                #expect(abs(frame.sample.travel - LockMapLayout.selfDepth * (1 - 1 / scale)) < 0.004, place)
                #expect(abs(frame.body - opacity) < 0.01, place)
                #expect(abs(frame.bodyBlur - blur) < 0.15, place)
            case "orb0", "far5":
                let orb = frame.orbs[cells[2] == "orb0" ? 0 : 5]
                #expect(abs(orb.opacity - opacity) < 0.01, place)
                if seen {
                    #expect(abs(Double(orb.centre.x) - x) < 1.2 && abs(Double(orb.centre.y) - y) < 1.2, place)
                    #expect(abs(orb.scale - scale) < 0.01, place)
                    #expect(abs(orb.blur - blur) < 0.15, place)
                }
            case "line0":
                let line = frame.lines[0]
                let direction = layout.orbs[0].direction
                #expect(abs(line.opacity - opacity) < 0.01, place)
                if seen {
                    #expect(abs(Double(line.start.x) + Double(direction.x) * line.length - x) < 1.2, place)
                    #expect(abs(Double(line.start.y) + Double(direction.y) * line.length - y) < 1.2, place)
                }
            case "ring92":
                #expect(abs(frame.rings[0].opacity - opacity) < 0.01, place)
                if seen {
                    #expect(abs(frame.rings[0].scale - scale) < 0.01, place)
                }
            case "light":
                #expect(abs(frame.light - opacity) < 0.01, place)
            default:
                Issue.record("a row for an element this test does not know: \(cells[2])")
            }
            checked += 1
        }
        #expect(checked == 210)
    }

    @Test("every moment of the story re-aims from where the map is: travel, speed, colour and light do not step")
    func momentsDoNotStep() {
        for (part, moments) in [("open", [0.2, 0.6, 1.75]), ("miss", [0.4, 1.6, 3.35, 4.4])] {
            for moment in moments {
                let before = Self.script(part: part, at: moment - 1e-9)
                let after = Self.script(part: part, at: moment)
                let was = before.sample(at: moment)
                let now = after.sample(at: moment)
                #expect(abs(was.travel - now.travel) < 1e-9)
                #expect(abs(before.speed(at: moment) - after.speed(at: moment)) < 1e-9)
                #expect(abs(was.waking - now.waking) < 1e-9)
                #expect(abs(was.lit - now.lit) < 1e-9)
                #expect(abs(was.shackle - now.shackle) < 1e-9)
                #expect(abs(was.presence - now.presence) < 1e-9)
            }
        }
    }

    @Test("yes: the words are released 0.41 s later as the inner ring passes, and the map is gone at 0.61 s")
    func yesTimings() throws {
        let script = Self.script(part: "open", at: 2)
        let words = try #require(script.wordsReleaseAt)
        let gone = try #require(script.goneAt)
        #expect(abs(words - 1.75 - 0.414) < 0.005)
        #expect(abs(gone - 1.75 - 0.614) < 0.005)
        #expect(Self.script(part: "open", at: 1).wordsReleaseAt == nil)
        // nothing of the map is left to draw when the window goes
        var frame = LockMapFrame(layout: Self.film)
        frame.update(script.sample(at: gone), layout: Self.film)
        #expect(frame.light < 0.005 && frame.body < 0.005 && frame.glyph == 0)
        #expect(frame.orbs.allSatisfy { $0.opacity == 0 } && frame.lines.allSatisfy { $0.opacity == 0 })
        #expect(frame.rings.allSatisfy { $0.opacity == 0 })
        // and the link can stop once the camera has landed
        #expect(!script.isAtRest(at: 2.5))
        #expect(script.isAtRest(at: 6))
    }

    /// The largest step in opacity between two 120 fps frames, of anything in the map, over six seconds of a
    /// launch with Face ID starting at 0.2 s and yes `wait` seconds later. Also checks the camera never goes back.
    private static func largestFadeStep(yesAfter wait: Double) -> Double {
        let layout = LockMapLayout(size: CGSize(width: 402, height: 874))
        var script = LockMapScript(at: 0, launch: true, reduceMotion: false)
        script.scan(at: 0.2)
        script.yes(at: 0.2 + wait)
        var frame = LockMapFrame(layout: layout)
        frame.update(script.sample(at: 0), layout: layout)
        var last = frame
        var largest = 0.0
        for step in 1 ... 720 {
            frame.update(script.sample(at: Double(step) * frame120), layout: layout)
            for index in frame.orbs.indices {
                largest = max(largest, abs(frame.orbs[index].opacity - last.orbs[index].opacity), abs(frame.lines[index].opacity - last.lines[index].opacity))
            }
            for index in frame.rings.indices {
                largest = max(largest, abs(frame.rings[index].opacity - last.rings[index].opacity))
            }
            largest = max(largest, abs(frame.body - last.body), abs(frame.light - last.light), abs(frame.glyph - last.glyph), abs(frame.rim - last.rim))
            // the camera only ever goes forward
            #expect(frame.sample.travel >= last.sample.travel - 1e-9)
            last = frame
        }
        return largest
    }

    @Test("yes whenever it comes, from 0.3 s after Face ID starts: nothing fades faster than 100 ms (12.5% a frame)")
    func yesAtAnyMoment() {
        for wait in [0.3, 0.45, 0.6, 1.15, 2, 3] {
            #expect(Self.largestFadeStep(yesAfter: wait) < 0.125)
        }
    }

    @Test("a yes inside the first 0.35 s of a cold launch (faster than Face ID answers) stays within 14% a frame")
    func yesBeforeThePageHasLanded() {
        // the camera is still drifting forward from the landing, so it crosses the outer ring's short fade
        // (travel 0.07 to 0.24) a little quicker than the film's 100 ms rule allows: 13.4% in the worst frame
        for wait in [0, 0.05, 0.15] {
            #expect(Self.largestFadeStep(yesAfter: wait) < 0.14)
        }
    }

    @Test("asleep and at rest: the map is the sign-in map at 0.9, colourless, lit lock, nothing moving")
    func asleep() {
        let script = LockMapScript(at: 0, launch: false, reduceMotion: false)
        #expect(script.isAtRest(at: 0))
        let layout = Self.film
        var frame = LockMapFrame(layout: layout)
        frame.update(script.sample(at: 10), layout: layout)
        #expect(frame.sample == LockMapScript.Sample(travel: 0, waking: 0, lit: 1, shackle: 0, presence: 1))
        #expect(frame.selfScale == 1 && frame.body == 1 && frame.bodyBlur == 0 && frame.light == 0)
        #expect(frame.rings.allSatisfy { $0.scale == 1 })
        #expect(abs(frame.rings[0].opacity - 0.5) < 1e-9 && abs(frame.rings[1].opacity - 0.35) < 1e-9)
        // the first inner orb (maya): 44 at (93, 112) in a drawing centred on (195, 180), at 0.9 about the map's centre
        #expect(abs(Double(frame.orbs[0].centre.x) - (196.5 + (93 + 22 - 195) * 0.9)) < 1e-9)
        #expect(abs(Double(frame.orbs[0].centre.y) - (372 + (112 + 22 - 180) * 0.9)) < 1e-9)
        #expect(frame.orbs.prefix(4).allSatisfy { abs($0.opacity - 0.55) < 1e-9 && $0.blur == 0 })
        #expect(frame.orbs.suffix(5).allSatisfy { abs($0.opacity - 0.22) < 1e-9 && $0.blur == 1.5 })
        // the lines are always there, faint (STABILITY 3)
        #expect(frame.lines.prefix(4).allSatisfy { abs($0.opacity - 0.3) < 1e-9 && $0.length > 0 })
    }

    @Test("a miss puts the map back to sleep where it is; it never travels back, and \"try again\" relights it")
    func miss() {
        var script = LockMapScript(at: 0, launch: false, reduceMotion: false)
        script.scan(at: 0)
        script.miss(at: 1.2)
        let missed = script.sample(at: 4)
        #expect(missed.waking < 1e-3 && missed.lit < 1e-3)
        #expect(abs(missed.travel - LockMapScript.creep) < 1e-3)
        var last = script.sample(at: 1.2).travel
        for step in 1 ... 240 {
            let travel = script.sample(at: 1.2 + Double(step) * Self.frame120).travel
            #expect(travel >= last - 1e-12)
            last = travel
        }
        script.scan(at: 4)
        let again = script.sample(at: 8)
        #expect(abs(again.waking - LockMapScript.stirring) < 1e-3 && again.lit > 0.999)
        // after yes nothing re-aims the map
        script.yes(at: 8)
        let opened = script
        script.miss(at: 8.1)
        script.scan(at: 8.2)
        #expect(script == opened)
    }

    @Test("Reduce Motion: no drift, no creep, no travel; colour still changes; at yes the map dissolves in 160 ms")
    func reduceMotion() throws {
        var script = LockMapScript(at: 0, launch: true, reduceMotion: true)
        #expect(script.sample(at: 0).travel == 0)
        script.scan(at: 0.5)
        #expect(script.sample(at: 3).travel == 0)
        #expect(abs(script.sample(at: 6).waking - LockMapScript.stirring) < 1e-3)
        script.yes(at: 6)
        #expect(script.sample(at: 7).travel == 0)
        #expect(script.sample(at: 6).presence == 1)
        #expect(abs(script.sample(at: 6.08).presence - 0.5) < 1e-9)
        #expect(script.sample(at: 6.16).presence == 0)
        #expect(try #require(script.wordsReleaseAt) == 6 + RMotion.Lock.reducedDelay)
        #expect(try #require(script.goneAt) == 6 + RMotion.Lock.reducedFade)
        // the shackle lifts with no overshoot
        for step in 0 ... 120 {
            #expect(script.sample(at: 6 + Double(step) * Self.frame120).shackle <= 1 + 1e-12)
        }
        // with no travel the light never shows
        var frame = LockMapFrame(layout: Self.film)
        frame.update(script.sample(at: 6.05), layout: Self.film)
        #expect(frame.light == 0 && frame.selfScale == 1)
    }

    @Test("a phone that asks with the passcode: the orbs stir but the camera does not creep")
    func passcodeDoesNotCreep() {
        var script = LockMapScript(at: 0, launch: false, reduceMotion: false)
        script.scan(at: 0, creeps: false)
        #expect(script.sample(at: 5).travel == 0)
        #expect(script.sample(at: 5).waking > 0.27)
    }

    // MARK: - The screen's edges

    @Test("the fade ends are the stability pass's on the film's screen")
    func fadeEnds() {
        let ends = Self.film.orbs.map { ($0.fadeEnd * 1000).rounded() / 1000 }
        #expect(ends == [0.787, 0.856, 0.787, 0.856, 0.5, 0.228, 0.5, 0.5, 0.264])
        #expect(Self.film.orbs.map(\.fadeStart) == [0.07, 0.07, 0.07, 0.07, 0, 0, 0, 0, 0])
    }

    @Test(
        "on every phone, no orb, ring or line end reaches a screen edge while it can be seen (under 5%)",
        arguments: [
            CGSize(width: 375, height: 667),
            CGSize(width: 393, height: 852),
            CGSize(width: 402, height: 874),
            CGSize(width: 430, height: 932),
            CGSize(width: 440, height: 956)
        ]
    )
    func edges(size: CGSize) {
        let width = Double(size.width)
        let height = Double(size.height)
        for contrast in [false, true] {
            let layout = LockMapLayout(size: size, contrast: contrast)
            var frame = LockMapFrame(layout: layout)
            for waking in [0, LockMapScript.stirring, 1] {
                for step in 0 ... 2290 {
                    let travel = LockMapScript.back + Double(step) * 0.001
                    frame.update(.init(travel: travel, waking: waking, lit: 1, shackle: 0, presence: 1), layout: layout)
                    for index in frame.orbs.indices where frame.orbs[index].scale > 0 {
                        let orb = frame.orbs[index]
                        let radius = layout.orbs[index].diameter * orb.scale / 2
                        let room = min(
                            Double(orb.centre.x) - radius,
                            width - Double(orb.centre.x) - radius,
                            Double(orb.centre.y) - radius,
                            height - Double(orb.centre.y) - radius
                        )
                        #expect(room > 0 || orb.opacity < 0.05)
                        let line = frame.lines[index]
                        let endX = Double(line.start.x) + Double(layout.orbs[index].direction.x) * line.length
                        let endY = Double(line.start.y) + Double(layout.orbs[index].direction.y) * line.length
                        #expect((endX > 0 && endX < width && endY > 0 && endY < height) || line.opacity < 0.05)
                    }
                    #expect(layout.innerRadius * frame.rings[0].scale < width / 2 || frame.rings[0].opacity < 0.05)
                    #expect(layout.outerRadius * frame.rings[1].scale < width / 2 || frame.rings[1].opacity < 0.05)
                }
            }
        }
    }

    @Test("Increase Contrast: rings and lines 1.6 times as strong, asleep orbs at 0.8, never past 1")
    func contrast() {
        let plain = Self.film
        let strong = LockMapLayout(size: plain.size, contrast: true)
        var one = LockMapFrame(layout: plain)
        var two = LockMapFrame(layout: strong)
        let asleep = LockMapScript.Sample()
        one.update(asleep, layout: plain)
        two.update(asleep, layout: strong)
        #expect(abs(two.rings[0].opacity - one.rings[0].opacity * 1.6) < 1e-9)
        #expect(abs(two.lines[0].opacity - one.lines[0].opacity * 1.6) < 1e-9)
        #expect(abs(two.orbs[0].opacity - 0.8) < 1e-9)
        two.update(.init(travel: 0, waking: 1, lit: 1, shackle: 0, presence: 1), layout: strong)
        #expect(two.lines.allSatisfy { $0.opacity <= 1 } && two.orbs.allSatisfy { $0.opacity <= 1 })
    }
}
