//
//  GoalRingTests.swift
//  G.goal-rings (change 16, F95 F105 F109): the goals read as one compact ring card (board 4C).
//
import Foundation
@testable import Retrospect
import Testing

struct GoalRingTests {
    private func read(_ lines: [(String, String, Bool)]) -> Flows.GoalsRead {
        Flows.GoalsRead(.init(asOf: .distantPast, lines: lines.map { key, text, guess in
            .init(key: key, text: text, guess: guess, basedOn: [
                .init(kind: "excerpt", at: .distantPast, text: "I want to I want I wanna help"),
            ])
        }))
    }

    @Test func namesTheGoalAndTheNextStepInTheReadsOwnWords() throws {
        let ring = try #require(GoalRing(read([
            ("wants", "You want to help people grow.", false),
            ("shootingToward", "You are heading toward your own company, and said \"I'd regret not trying now.\"", false),
            ("whereTheyAre", "You said \"two investor calls this week\".", false),
            ("couldAchieve", "You could find an investor partner.", true),
        ])))
        #expect(ring.title == "You are heading toward your own company, and said \"I'd regret not trying now.\"")
        #expect(ring.next == "You could find an investor partner.")
        #expect(GoalReadWords.next(ring.next ?? "") == "next: You could find an investor partner.")
        // the other lines wait behind a tap, whole, with their labels; no raw evidence quotes anywhere
        #expect(ring.details == [
            .init(label: "what you want", text: "You want to help people grow.", isGuess: false),
            .init(label: "where you are", text: "You said \"two investor calls this week\".", isGuess: false),
        ])
        #expect(!"\(ring)".contains("I wanna"))
    }

    @Test func fallsBackToWhatYouWantAndNeedsAGoalLine() throws {
        let ring = try #require(GoalRing(read([("wants", "You want to run a race.", false)])))
        #expect(ring.title == "You want to run a race.")
        #expect(ring.next == nil)
        #expect(ring.details.isEmpty)
        #expect(GoalRing(read([("couldAchieve", "You could run 10k.", true)])) == nil)
    }

    @Test func theRingIsARoughGuessNeverEmptyOrDone() throws {
        let all = read([("wants", "a", false), ("shootingToward", "b", false), ("whereTheyAre", "c", false), ("couldAchieve", "d", true)])
        #expect(GoalRing.guess(all) == 0.9)
        #expect(GoalRing.guess(read([("wants", "a", false), ("shootingToward", "b", false)])) == 0.7)
        #expect(GoalRing.guess(read([("wants", "a", false), ("shootingToward", "b", true)])) == 0.3)
        #expect(GoalRing.guess(read([("wants", "a", true)])) == 0.1)
        // a guessed line or the could-achieve line never moves the ring
        #expect(GoalRing.guess(read([("wants", "a", false), ("couldAchieve", "d", true)])) == 0.3)
        #expect(try #require(GoalRing(all)).spokenProgress == "well along")
        #expect(try #require(GoalRing(read([("wants", "a", true)]))).spokenProgress == "just starting")
    }

    /// G.polish (change 13): the demo's goals tab draws its goals as the same ring card (board 4C).
    @Test func aGoalOnTheTabIsARingCardWithItsNextStep() {
        let did = GoalSummary(
            id: "g", title: "ship the first version", said: GoalMeasure(fraction: 0.8, label: "6 times"),
            did: GoalMeasure(fraction: 0.6, label: "4 hours"), line: "you work on it most on tuesdays.", next: "the demo with priya"
        )
        let ring = GoalRing(did)
        #expect(ring.title == "ship the first version")
        #expect(ring.next == "the demo with priya")
        #expect(ring.progress == 0.6)
        #expect(ring.details.isEmpty)
        // too early to tell: the ring starts at its lowest, never empty; a full "did" never reads finished
        let early = GoalSummary(id: "e", title: "run", said: GoalMeasure(fraction: 0.3, label: "2 times"), did: nil, line: "9 days in.")
        #expect(GoalRing(early).progress == GoalRing.lowest)
        #expect(GoalRing(early).next == nil)
        #expect(GoalRing.rough(1) == GoalRing.highest)
        #expect(GoalRing.rough(0.16) == 0.2)
    }
}
