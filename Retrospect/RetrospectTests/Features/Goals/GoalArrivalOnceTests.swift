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
        #expect(card.contains(".animation(fillAnimation(index), value: filled)"))
        #expect(!card.contains("scaleEffect"))
    }
}
