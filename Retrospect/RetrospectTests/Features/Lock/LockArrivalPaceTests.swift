//
//  LockArrivalPaceTests.swift
//  F614: the arrival after Face ID on every tab, and its quick path. The calibration is a pure decision
//  (`LockQuickRule`), checked here rule by rule; so are the touch that finishes an arrival (`LockHandoff.hurry`),
//  the quick path's look (the Reduce Motion dissolve, for every part) and what makes each tab stage its own arrival.
//
import CoreGraphics
import Foundation
@testable import Retrospect
import SwiftUI
import Testing

struct LockArrivalPaceTests {
    // MARK: - The quick path's rules

    @Test("the whoosh is the default: a launch, and any return after the same-visit window, with nothing asked and nothing playing")
    func whooshByDefault() {
        #expect(LockArrivalPace.pace(for: LockArrivalCue()) == .full)
        #expect(LockQuickRule.rule(for: LockArrivalCue(away: nil)) == nil)
        for away in [LockQuickRule.sameVisitWindow, 11, 60, 3600, 86400] {
            #expect(LockArrivalPace.pace(for: LockArrivalCue(away: away)) == .full, "\(away) s away")
        }
    }

    @Test("back within ten seconds of leaving is the same visit: the quick path, up to but not at the limit")
    func sameVisit() {
        #expect(LockQuickRule.sameVisitWindow == 10)
        for away in [0, 0.4, 3, 9.99] {
            #expect(LockQuickRule.rule(for: LockArrivalCue(away: away)) == .sameVisit, "\(away) s away")
            #expect(LockArrivalPace.pace(for: LockArrivalCue(away: away)) == .short)
        }
        #expect(LockQuickRule.rule(for: LockArrivalCue(away: 10)) == nil)
    }

    @Test("asked for from outside (a notification, a widget, a Live Activity, a link): the quick path, on a launch too, however long away")
    func asked() {
        for away: TimeInterval? in [nil, 2, 3600] {
            let cue = LockArrivalCue(asked: true, away: away)
            #expect(LockQuickRule.rule(for: cue) == .asked)
            #expect(LockArrivalPace.pace(for: cue) == .short)
        }
    }

    @Test("something playing or being recorded: the quick path, however long away")
    func soundLive() {
        for away: TimeInterval? in [nil, 2, 3600] {
            #expect(LockQuickRule.rule(for: LockArrivalCue(soundLive: true, away: away)) == .soundLive)
        }
        // the first rule that holds is the reason
        #expect(LockQuickRule.rule(for: LockArrivalCue(asked: true, soundLive: true, away: 1)) == .asked)
        #expect(LockQuickRule.rule(for: LockArrivalCue(soundLive: true, away: 1)) == .soundLive)
        #expect(LockQuickRule.allCases == [.asked, .soundLive, .sameVisit])
    }

    @Test("what counts as sound: playing or about to, or a recording that has not finished; a paused or ended player does not")
    func soundLiveSources() {
        #expect(AppLockModel.soundLive(playback: .playing, capture: .idle))
        #expect(AppLockModel.soundLive(playback: .buffering, capture: .idle))
        #expect(AppLockModel.soundLive(playback: nil, capture: .finishing))
        #expect(AppLockModel.soundLive(playback: .paused, capture: .recording(startedAt: .distantPast, route: .inApp)))
        for quiet: Flows.PlaybackState? in [nil, .idle, .paused, .ended, .offline] {
            #expect(!AppLockModel.soundLive(playback: quiet, capture: .idle))
        }
    }

    @Test("the gate remembers how long the app was away, and still locks every time (F590)")
    func away() {
        var gate = AppLock.Gate()
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        #expect(gate.lastAway == nil, "a launch has not been away")
        gate.unlocked()
        let left = ContinuousClock.now
        gate.background(at: left, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: left + .seconds(4), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && gate.lastAway == 4)
        #expect(AppLock.gracePeriod == 0)
    }

    // MARK: - The hand-off on the quick path

    @Test("the pace is set at yes and kept through the arrival; the next lock starts on the whoosh again")
    func paceAtYes() {
        var handoff = LockHandoff()
        handoff.lock(staged: true, centre: .zero)
        #expect(handoff.arrival.pace == .full && !handoff.arriving)
        handoff.yes(centre: .zero, pace: .short)
        #expect(handoff.arrival.pace == .short && handoff.arriving && handoff.arrival.hidden)
        // nothing waits for the map's ring: the dissolve starts as under Reduce Motion, 60 ms after yes
        handoff.release(after: 0.41)
        #expect(handoff.arrival.delay == RMotion.Lock.reducedDelay && !handoff.arrival.hidden)
        handoff.end()
        handoff.lock(staged: true, centre: .zero)
        #expect(handoff.arrival.pace == .full && !handoff.arrival.hurried && !handoff.arriving)
        // the whoosh keeps the map's own delay
        handoff.yes(centre: .zero)
        handoff.release(after: 0.41)
        #expect(handoff.arrival.delay == 0.41 && handoff.arrival.pace == .full)
    }

    @Test("a touch finishes the arrival: a page still waiting for the map is released at once, one under way is hurried")
    func touch() {
        // no arrival: a touch is only a touch
        var idle = LockHandoff()
        idle.hurry()
        #expect(idle.arrival == LockArrival())
        // locked, before yes: the page stays hidden under the lock whatever is touched
        var locked = LockHandoff()
        locked.lock(staged: true, centre: .zero)
        locked.hurry()
        #expect(locked.arrival.hidden && !locked.arrival.hurried && locked.canvas)

        // between yes and the release: released now, with no wait
        var waiting = LockHandoff()
        waiting.lock(staged: true, centre: .zero)
        waiting.yes(centre: .zero)
        waiting.hurry()
        #expect(!waiting.arrival.hidden && waiting.arrival.delay == 0 && waiting.arrival.hurried)
        // the map's late word changes nothing
        waiting.release(after: 0.41)
        #expect(waiting.arrival.delay == 0)

        // under way, and after the lock page has gone (`end`): hurried, and it keeps its shape
        var underWay = LockHandoff()
        underWay.lock(staged: true, centre: .zero)
        underWay.yes(centre: .zero)
        underWay.release(after: 0.41)
        underWay.end()
        #expect(underWay.arriving)
        underWay.hurry()
        #expect(underWay.arrival.hurried && underWay.arrival.delay == 0.41 && underWay.arrival.staged)
        // landed: a later touch does nothing
        var landed = LockHandoff()
        landed.lock(staged: true, centre: .zero)
        landed.yes(centre: .zero)
        landed.landed()
        #expect(landed.arriving, "a page still hidden has not landed")
        landed.release(after: 0)
        landed.landed()
        landed.hurry()
        #expect(!landed.arriving && !landed.arrival.hurried)
    }

    @Test("a hurry closes what is left of a part's way, from wherever it is: no jump, never back, there at the end")
    func hurriedProgress() {
        for progress in [0, 0.2, 0.7, 1] {
            #expect(LockArrivalLook.hurried(progress, by: 0) == progress)
            #expect(LockArrivalLook.hurried(progress, by: 1) == 1)
            #expect(LockArrivalLook.hurried(progress, by: 7) == 1)
            var last = progress
            for step in 1 ... 10 {
                let now = LockArrivalLook.hurried(progress, by: Double(step) / 10)
                #expect(now >= last && now <= 1)
                last = now
            }
        }
        #expect(abs(LockArrivalLook.hurried(0.5, by: 0.5) - 0.75) < 1e-12)
    }

    @Test("when the last part lands: the whoosh's last line and two of its spring's responses; the quick path's one dissolve")
    func lands() {
        let last = RMotion.Lock.lineStagger * Double(RMotion.Lock.lineStaggerCap)
        #expect(abs(LockArrivalPace.full.lands(after: 0.41) - (0.41 + last + 2 * RMotion.Lock.line)) < 1e-12)
        #expect(abs(LockArrivalPace.short.lands(after: RMotion.Lock.reducedDelay) - 0.22) < 1e-12)
        #expect(LockArrivalPace.full.lands(after: -3) == LockArrivalPace.full.lands(after: 0))
        // by then every part of the whoosh is within `landed` of its place, on its own spring and delay
        let end = LockArrivalPace.full.lands(after: 0)
        let parts: [(LockArrivalRole, Double)] = [
            (.line(fromNewest: 0), RMotion.Lock.line), (.line(fromNewest: RMotion.Lock.lineStaggerCap), RMotion.Lock.line),
            (.line(fromNewest: 90), RMotion.Lock.line),
            (.box, RMotion.Lock.furniture), (.tabs, RMotion.Lock.furniture), (.title, RMotion.Lock.furniture),
        ]
        for (role, response) in parts {
            let progress = Spring(response: response, dampingRatio: 1).value(target: 1.0, time: end - role.delay)
            #expect(1 - progress < LockArrivalLook.landed, "\(role)")
        }
        // the quick path is usable long before the whoosh has landed
        #expect(LockArrivalPace.short.lands(after: RMotion.Lock.reducedDelay) < 0.25)
    }

    @Test("on the quick path every part only dissolves: no scale and no blur for a piece, the furniture or a whole page")
    func quickLook() {
        // the views pass `reduceMotion || pace == .short` as the look's plain flag
        for role in [LockArrivalRole.line(fromNewest: 0), .line(fromNewest: 6), .box, .tabs, .title, .whole] {
            for progress in [0, 0.3, 0.8, 1] {
                let look = LockArrivalLook(role, progress: progress, reduceMotion: true)
                #expect(look.scale == 1 && look.blur == 0)
            }
        }
    }

    @Test("the time away is the trip and the wait on the lock page: a prompt put away and left is not a flick back")
    func awayCountsTheWait() {
        #expect(LockQuickRule.away(nil, waitedOnLock: 30) == nil, "a launch has not been away")
        #expect(LockQuickRule.away(5, waitedOnLock: 1) == 6)
        #expect(LockQuickRule.away(5, waitedOnLock: -2) == 5)
        // back after 5 s and in at once: the same visit; the lock page left for two minutes, then "try again": not
        #expect(LockArrivalPace.pace(for: LockArrivalCue(away: LockQuickRule.away(5, waitedOnLock: 0.8))) == .short)
        #expect(LockArrivalPace.pace(for: LockArrivalCue(away: LockQuickRule.away(5, waitedOnLock: 120))) == .full)
    }

    @Test("an intent that brings the app forward to record (the shortcut, the Control's fallback) is an ask: the quick path")
    @MainActor
    func intentsAsk() async throws {
        let (begin, forward) = (CaptureBridge.begin, CaptureBridge.broughtForward)
        defer { (CaptureBridge.begin, CaptureBridge.broughtForward) = (begin, forward) }
        var asks = 0
        CaptureBridge.begin = { _ in }
        CaptureBridge.broughtForward = { asks += 1 }
        // "record a thought in the app" (`OpenCaptureIntent`) and the dynamic intent's fallback
        try await CaptureBridge.startInApp(.app)
        #expect(asks == 1)
        #expect(LockArrivalPace.pace(for: LockArrivalCue(asked: asks > 0, away: 3600)) == .short)
        // a press that records in the background never brings the app forward, and asks for nothing
        try await CaptureBridge.pressed(.control) { Issue.record("the background start worked: no foreground") }
        #expect(asks == 1)
    }

    @Test("on the quick path the lock's map dissolves where it is, as under Reduce Motion: gone as the page arrives")
    func quickExit() throws {
        var quick = LockMapScript(at: 0, launch: false, reduceMotion: false)
        quick.scan(at: 0)
        quick.yes(at: 1, quick: true)
        // the page is released 60 ms after yes and the map is gone 160 ms after yes: no map over a page that is there
        #expect(try abs(#require(quick.wordsReleaseAt) - 1 - RMotion.Lock.reducedDelay) < 1e-12)
        #expect(try abs(#require(quick.goneAt) - 1 - RMotion.Lock.reducedFade) < 1e-12)
        #expect(quick.sample(at: 1).presence == 1 && quick.sample(at: 1 + RMotion.Lock.reducedFade).presence == 0)
        // it does not travel through: the camera stays within its creep
        #expect(quick.sample(at: 1.5).travel <= LockMapScript.creep + 1e-9)
        #expect(quick.isAtRest(at: 1.05) == false)
        // the whoosh is untouched: the camera goes through, and the words wait for the inner ring
        var full = LockMapScript(at: 0, launch: false, reduceMotion: false)
        full.scan(at: 0)
        full.yes(at: 1)
        #expect(full.sample(at: 1.1).presence == 1)
        #expect(try #require(full.wordsReleaseAt) - 1 > 0.3)
        #expect(full.sample(at: 2.5).travel > 1.9)
    }

    // MARK: - Every tab's arrival is the journal's

    @Test("a piece of another tab is the journal's line: the same role, so the same spring, stagger and settle from depth")
    func pieces() {
        for order in [0, 1, 5, 40] {
            #expect(LockArrivalRole.piece(order) == .line(fromNewest: order))
            #expect(LockArrivalRole.piece(order).delay == LockArrivalRole.line(fromNewest: order).delay)
        }
        #expect(LockArrivalLook(.piece(0), progress: 0, reduceMotion: false).scale == 0.8)
        // nothing goes back on the Z axis: a piece only ever grows to its size, and never past it
        var last = 0.0
        for step in 0 ... 20 {
            let scale = LockArrivalLook(.piece(2), progress: Double(step) / 20, reduceMotion: false).scale
            #expect(scale >= last && scale <= 1)
            last = scale
        }
    }

    @Test("podcasts: this week's card first, then earlier, then the squares a row at a time")
    func podcastsOrder() {
        #expect((0 ..< 6).map { PodcastsPage.arrivalOrder(square: $0, columns: 2, hasHero: true) } == [2, 2, 3, 3, 4, 4])
        #expect((0 ..< 3).map { PodcastsPage.arrivalOrder(square: $0, columns: 1, hasHero: true) } == [2, 3, 4])
        #expect((0 ..< 4).map { PodcastsPage.arrivalOrder(square: $0, columns: 2, hasHero: false) } == [1, 1, 2, 2])
        #expect(PodcastsPage.arrivalOrder(square: 3, columns: 0, hasHero: false) == 4)
    }

    @Test("a tab stages its own arrival only when it is the page up with its content at rest")
    func staging() {
        #expect(YouPage.stagesLockArrival(shown: true, phase: .rest, showsResults: false, sheetOpen: false))
        #expect(!YouPage.stagesLockArrival(shown: false, phase: .rest, showsResults: false, sheetOpen: false))
        #expect(!YouPage.stagesLockArrival(shown: true, phase: .asking(previous: nil), showsResults: true, sheetOpen: false))
        #expect(!YouPage.stagesLockArrival(shown: true, phase: .rest, showsResults: false, sheetOpen: true))
        for state: PodcastsModel.ViewState in [.loading, .empty, .offline(nil)] {
            #expect(!PodcastsPage.stagesLockArrival(shown: true, state: state))
        }
        let overview = GoalsOverview(guess: nil, goals: [], turnedOff: 0, merged: 0)
        #expect(GoalsPage.stagesLockArrival(shown: true, overview: overview))
        #expect(!GoalsPage.stagesLockArrival(shown: false, overview: overview))
        #expect(!GoalsPage.stagesLockArrival(shown: true, overview: nil))
    }
}
