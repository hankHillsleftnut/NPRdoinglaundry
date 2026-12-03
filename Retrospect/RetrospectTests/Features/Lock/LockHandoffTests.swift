//
//  LockHandoffTests.swift
//  F570: the hand-off from the lock into the journal. The order is the point (the journal must never be seen
//  behind the lock, and must not flash when the lock's canvas goes), so it lives in a pure struct and is checked
//  here; and the journal's own arrival is checked against the picked film's numbers (`LockMotionSamples.arrival`).
//
import CoreGraphics
import Foundation
@testable import Retrospect
import SwiftUI
import Testing

struct LockHandoffTests {
    private static let centre = CGPoint(x: 201, y: 381)

    @Test("without a lock everything is simply there, and the lock page would be opaque")
    func atRest() {
        let handoff = LockHandoff()
        #expect(handoff.canvas)
        #expect(!handoff.arrival.hidden)
        #expect(LockArrival() == handoff.arrival)
    }

    @Test("the lock going up puts the page under it at its start; the canvas stays until yes")
    func lock() {
        var handoff = LockHandoff()
        handoff.lock(staged: true, centre: Self.centre)
        #expect(handoff.arrival.hidden && handoff.arrival.staged && handoff.canvas)
        #expect(handoff.arrival.centre == Self.centre)
    }

    @Test("yes drops the canvas only over a hidden page, and the page is only released after the canvas has gone")
    func order() {
        // a yes with no lock up (the page under it is showing): the lock page never turns see-through over it
        var loose = LockHandoff()
        loose.yes(centre: Self.centre)
        #expect(loose.canvas)

        var handoff = LockHandoff()
        handoff.lock(staged: true, centre: .zero)
        // a release before yes is refused: the journal stays hidden under an opaque lock
        handoff.release(after: 0.41)
        #expect(handoff.arrival.hidden && handoff.canvas)
        handoff.yes(centre: Self.centre)
        // the same step: the canvas is gone and the page under it is still at its start, so nothing flashes
        #expect(!handoff.canvas && handoff.arrival.hidden)
        #expect(handoff.arrival.centre == Self.centre)
        handoff.release(after: 0.41)
        #expect(!handoff.arrival.hidden && handoff.arrival.delay == 0.41 && !handoff.canvas)
        // a second release (a late callback) changes nothing
        handoff.release(after: 9)
        #expect(handoff.arrival.delay == 0.41)
        handoff.end()
        #expect(handoff.canvas && !handoff.arrival.hidden && handoff.arrival.delay == 0.41)
    }

    @Test("how the page arrives follows the page while it is locked, and keeps its shape once released")
    func staging() {
        var handoff = LockHandoff()
        handoff.stage(true)
        #expect(!handoff.arrival.staged, "nothing to stage without a lock")
        handoff.lock(staged: false, centre: .zero)
        handoff.stage(true)
        #expect(handoff.arrival.staged)
        handoff.yes(centre: .zero)
        handoff.release(after: 0.4)
        handoff.stage(false)
        #expect(handoff.arrival.staged)
    }

    @Test("a lock that ends without a yes (signed out, the plain cover) shows the page at once; a negative delay is none")
    func ending() {
        var handoff = LockHandoff()
        handoff.lock(staged: true, centre: .zero)
        handoff.end()
        #expect(!handoff.arrival.hidden && handoff.arrival.delay == 0 && handoff.canvas)
        handoff.lock(staged: true, centre: .zero)
        handoff.yes(centre: .zero)
        handoff.release(after: -1)
        #expect(handoff.arrival.delay == 0)
    }

    // MARK: - The journal's arrival

    @Test("at its start a part is invisible, and at its end exactly itself: scale 1, opacity 1, blur 0")
    func ends() {
        for role in [LockArrivalRole.line(fromNewest: 0), .box, .tabs, .title, .whole] {
            for reduceMotion in [false, true] {
                #expect(LockArrivalLook(role, progress: 0, reduceMotion: reduceMotion).opacity == 0)
                #expect(LockArrivalLook(role, progress: 1, reduceMotion: reduceMotion) == LockArrivalLook(role, progress: 1.2, reduceMotion: true))
                // within 0.04% it is closed to its place, never left drifting (STABILITY 5)
                let nearly = LockArrivalLook(role, progress: 1 - LockArrivalLook.landed / 2, reduceMotion: reduceMotion)
                #expect(nearly.scale == 1 && nearly.opacity == 1 && nearly.blur == 0)
            }
        }
        #expect(LockArrivalLook(.line(fromNewest: 0), progress: 0, reduceMotion: false).scale == 0.8)
        // only lines move; nothing moves or blurs under Reduce Motion
        for role in [LockArrivalRole.box, .tabs, .title, .whole] {
            #expect(LockArrivalLook(role, progress: 0.4, reduceMotion: false).scale == 1)
        }
        let reduced = LockArrivalLook(.line(fromNewest: 2), progress: 0.4, reduceMotion: true)
        #expect(reduced.scale == 1 && reduced.blur == 0)
        #expect(LockArrivalLook(.whole, progress: 0.4, reduceMotion: false).blur == 0)
    }

    @Test("a part that is simply there measures nothing: its frame is read only while a line is actually scaled")
    func noGeometryOutsideAnArrival() {
        let centre = CGPoint(x: 201, y: 381)
        var reads = 0
        let frame: () -> CGRect = {
            reads += 1
            return CGRect(x: 24, y: 500, width: 354, height: 60)
        }
        // outside a lock every part is at 1: scrolling and swiping read no geometry for it
        for role in [LockArrivalRole.line(fromNewest: 0), .line(fromNewest: 30), .box, .tabs, .title, .whole] {
            for reduceMotion in [false, true] {
                #expect(LockArrivalLook(role, progress: 1, reduceMotion: reduceMotion).anchor(centre: centre, frame: frame) == .center)
            }
        }
        // nor does a part that only develops in place, at any progress, or anything under Reduce Motion
        for progress in [0, 0.3, 0.9] {
            for role in [LockArrivalRole.box, .tabs, .title, .whole] {
                _ = LockArrivalLook(role, progress: progress, reduceMotion: false).anchor(centre: centre, frame: frame)
            }
            _ = LockArrivalLook(.line(fromNewest: 0), progress: progress, reduceMotion: true).anchor(centre: centre, frame: frame)
        }
        #expect(reads == 0)
        // a line on its way in is the one thing that reads it, and scales about the map's centre
        let anchor = LockArrivalLook(.line(fromNewest: 0), progress: 0.5, reduceMotion: false).anchor(centre: centre, frame: frame)
        #expect(reads == 1)
        #expect(abs(anchor.x - 0.5) < 1e-12 && abs(anchor.y - (381.0 - 500) / 60) < 1e-12)
        // and a line closed to its place (within 0.04%) is there again
        _ = LockArrivalLook(.line(fromNewest: 0), progress: 1 - LockArrivalLook.landed / 2, reduceMotion: false).anchor(centre: centre, frame: frame)
        #expect(reads == 1)
    }

    @Test("newest first, 55 ms apart, then the box, the tabs and the title last; lines above the screen do not wait")
    func stagger() {
        #expect(LockArrivalRole.line(fromNewest: 0).delay == 0)
        #expect(abs(LockArrivalRole.line(fromNewest: 3).delay - 0.165) < 1e-12)
        #expect(LockArrivalRole.line(fromNewest: 400).delay == LockArrivalRole.line(fromNewest: 8).delay)
        #expect(LockArrivalRole.box.delay == 0.22 && LockArrivalRole.tabs.delay == 0.27 && LockArrivalRole.title.delay == 0.36)
        #expect(LockArrivalRole.whole.delay == LockArrivalRole.box.delay)
    }

    @Test("the journal arrives as on the picked film: 60 rows of its stability.csv, on the app's own springs")
    func matchesTheFilm() throws {
        // the film's "open" part: the page lands at 0.2 s, Face ID starts at 0.6 s, yes at 1.75 s
        var script = LockMapScript(at: 0.2, launch: true, reduceMotion: false)
        script.scan(at: 0.6)
        script.yes(at: 1.75)
        let release = try #require(script.wordsReleaseAt)
        let roles: [String: (LockArrivalRole, Double)] = [
            "row5": (.line(fromNewest: 0), RMotion.Lock.line), "row1": (.line(fromNewest: 4), RMotion.Lock.line),
            "box": (.box, RMotion.Lock.furniture), "tabs": (.tabs, RMotion.Lock.furniture), "title": (.title, RMotion.Lock.furniture),
        ]
        var checked = 0
        for row in LockMotionSamples.arrival.split(separator: "\n") {
            let cells = row.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let numbers = try [cells[0], cells[2], cells[3], cells[4]].map { try #require(Double($0)) }
            let (role, response) = try #require(roles[cells[1]])
            // what SwiftUI plays: the role's spring, started at the release plus the role's delay
            let since = numbers[0] - release - role.delay
            let progress = since <= 0 ? 0 : Spring(response: response, dampingRatio: 1).value(target: 1.0, time: since)
            let look = LockArrivalLook(role, progress: progress, reduceMotion: false)
            let place = Comment(rawValue: "\(cells[0]) \(cells[1])")
            #expect(abs(look.scale - numbers[1]) < 0.002, place)
            #expect(abs(look.opacity - numbers[2]) < 0.01, place)
            #expect(abs(look.blur - numbers[3]) < 0.1, place)
            checked += 1
        }
        #expect(checked == 60)
    }

    @Test("Reduce Motion: the journal dissolves in over 160 ms, 60 ms after yes, all at once")
    func reduced() throws {
        var script = LockMapScript(at: 0, launch: false, reduceMotion: true)
        script.scan(at: 0)
        script.yes(at: 1)
        #expect(try abs(#require(script.wordsReleaseAt) - 1 - RMotion.Lock.reducedDelay) < 1e-12)
        #expect(RMotion.Lock.reducedDelay == 0.06 && RMotion.Lock.reducedFade == 0.16)
        // one smoothstep on a straight ramp: half way at half time, for a line and for the title alike
        for role in [LockArrivalRole.line(fromNewest: 5), .title, .whole] {
            #expect(LockArrivalLook(role, progress: 0.5, reduceMotion: true).opacity == 0.5)
        }
    }
}
