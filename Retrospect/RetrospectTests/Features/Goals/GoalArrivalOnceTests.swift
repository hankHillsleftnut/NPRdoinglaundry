//
//  GoalArrivalOnceTests.swift
//  G1 (N4.1, 7 Dec: "1. A"): goal cards arrive like the podcasts' cards and their month fills in, once per
//  opening; a card built later (below the fold) is simply full. The live tab plays the same arrival as the sample.
//
import Foundation
@testable import Retrospect
import Testing

struct GoalArrivalOnceTests {
    private func read(_ lines: [(String, String)]) -> Flows.GoalsRead {
        Flows.GoalsRead(.init(asOf: .distantPast, lines: lines.map { key, text in
            .init(key: key, text: text, guess: false, basedOn: [.init(kind: "excerpt", at: .distantPast, text: key)])
        }))
    }

    @Test func theLivePageStagesOnlyWhenItsCardIsDrawn() {
        let named = read([("shootingToward", "You are heading toward your own company.")])
        #expect(GoalsReadPage.hasCards(.content(named)))
        #expect(GoalsReadPage.hasCards(.offline(named)))
        #expect(!GoalsReadPage.hasCards(.offline(nil)))
        #expect(!GoalsReadPage.hasCards(.loading))
        #expect(!GoalsReadPage.hasCards(.empty))
        #expect(!GoalsReadPage.hasCards(.failed(Flows.Failure(.server))))
        // a read with nothing to name the card by is the empty page: nothing arrives
        #expect(!GoalsReadPage.hasCards(.content(read([]))))
    }

    @Test func theFillTimingIsTheRoundTwoPick() {
        #expect(RNumber.motionDurationGoalFillLead == 0.12)
        #expect(RNumber.motionDurationGoalFillStep == 0.01)
        // the whole month has filled by the time the card is sharp: 28 steps after the lead, each 140 ms
        let last = RNumber.motionDurationGoalFillLead + RNumber.motionDurationGoalFillStep * Double(GoalWeeks.length - 1)
            + RNumber.motionDurationFast
        #expect(last < 0.6)
    }

    @Test func bothPagesPlayTheArrivalAndTheFillReadsIt() throws {
        let root = ReleaseRouteTableTests.appRoot.appendingPathComponent("Features/Goals")
        let live = try String(contentsOf: root.appendingPathComponent("GoalsReadPage.swift"), encoding: .utf8)
        #expect(live.contains(".rArrivalReplay(shown: shellTab.isShown, ready: Self.hasCards(data.state))"))
        #expect(live.contains("GoalRingCard(ring: ring)\n                .rLockArrival(.piece(0))"))
        #expect(live.contains("LockArrivalStagedKey.self"))
        let sample = try String(contentsOf: root.appendingPathComponent("GoalsPage.swift"), encoding: .utf8)
        #expect(sample.contains("arrivalOrder: first + index"))
        let card = try String(contentsOf: root.appendingPathComponent("GoalRingCard.swift"), encoding: .utf8)
        // the fill reads the page's arrival (so it plays once, with the card) and never moves or scales a day
        #expect(card.contains("@Environment(\\.lockArrival) private var arrival"))
        #expect(card.contains("value: filled)"))
        // a touch mid-arrival finishes the fill with everything else, as the lock's parts do
        #expect(card.contains(".animation(arrival.hidden ? nil : RMotion.lockArrivalHurry, value: arrival.hurried)"))
        #expect(card.contains("LockArrivalLook.hurried(progress, by: hurry)"))
        #expect(!card.contains("scaleEffect"))
    }

    @Test func theMonthIsFilledExceptAtAStagedArrivalsStart() {
        let start = LockArrival(hidden: true, delay: 0, staged: true)
        #expect(!GoalWeeksGrid.filled(start, reduceMotion: false))
        #expect(GoalWeeksGrid.filled(start, reduceMotion: true), "Reduce Motion: simply full")
        var quick = start
        quick.pace = .short
        #expect(GoalWeeksGrid.filled(quick, reduceMotion: false), "the quick path: simply full")
        #expect(GoalWeeksGrid.filled(LockArrival(hidden: true, staged: false), reduceMotion: false), "a dissolve: the page fades whole")
        #expect(GoalWeeksGrid.filled(LockArrival(), reduceMotion: false), "no lock: simply full")
    }

    @Test func eachDayFillsOnItsStepAndATouchHurriesTheRest() {
        let released = LockArrival(hidden: false, delay: 0.3, staged: true)
        let lead = 0.3 + LockArrivalRole.piece(1).delay + RNumber.motionDurationGoalFillLead
        #expect(GoalWeeksGrid.fillMotion(0, arrival: released, arrivalOrder: 1, reduceMotion: false) == .step(after: lead))
        guard case let .step(last) = GoalWeeksGrid.fillMotion(27, arrival: released, arrivalOrder: 1, reduceMotion: false) else {
            Issue.record("the last day has its own step")
            return
        }
        #expect(abs(last - (lead + RNumber.motionDurationGoalFillStep * 27)) < 1e-9, "oldest first, today last")
        var hurried = released
        hurried.hurried = true
        for index in [0, 13, 27] {
            #expect(GoalWeeksGrid.fillMotion(index, arrival: hurried, arrivalOrder: 1, reduceMotion: false) == .hurry)
        }
        #expect(GoalWeeksGrid.FillMotion.hurry.animation == RMotion.lockArrivalHurry)
        #expect(GoalWeeksGrid.fillMotion(5, arrival: released, arrivalOrder: 1, reduceMotion: true) == .instant)
        var quick = released
        quick.pace = .short
        #expect(GoalWeeksGrid.fillMotion(5, arrival: quick, arrivalOrder: 1, reduceMotion: false) == .instant)
        #expect(GoalWeeksGrid.fillMotion(5, arrival: LockArrival(hidden: true, staged: true), arrivalOrder: 1, reduceMotion: false) == .instant)
        // a hurry closes what is left of a day's own fill from wherever it is: done when the hurry is
        #expect(LockArrivalLook.hurried(0, by: 1) == 1)
        #expect(abs(LockArrivalLook.hurried(0.4, by: 0.5) - 0.7) < 1e-9)
    }

    @Test func aDayOnlyDarkensTowardItsColourAsItFills() {
        // one channel, light mode's paper card over a mid track, the goal's colour at each strength
        let card = 1.0, track = 0.9, colour = 0.3
        for strength in [RNumber.opacityGoalDayLight, RNumber.opacityGoalDayMid, 1] {
            let filled = colour * strength + card * (1 - strength)
            var previous = track
            for step in 0 ... 20 {
                let shown = Double(step) / 20
                let under = GoalWeeksGrid.trackOpacity(shown: shown, strength: strength)
                let drawn = colour * strength * shown + (1 - strength * shown) * (track * under + card * (1 - under))
                // the straight blend from the track to the filled day: no dip lighter on the way
                #expect(abs(drawn - (track + (filled - track) * shown)) < 1e-9)
                #expect(drawn <= previous + 1e-9)
                previous = drawn
            }
        }
        #expect(GoalWeeksGrid.trackOpacity(shown: 0, strength: 0.4) == 1, "starts as the empty track")
        #expect(GoalWeeksGrid.trackOpacity(shown: 1, strength: 0.4) == 0, "rests as the still grid draws it")
    }
}
