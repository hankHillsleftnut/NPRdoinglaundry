//
//  GoalRingTests.swift
//  G.goal-rings (change 16, F95 F105 F109): the goals read as one compact ring card (board 4C).
//
import Foundation
@testable import Retrospect
import SwiftUI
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
        #expect(!ring.titleIsGuess)
        #expect(ring.nextIsGuess)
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

    @Test func aBlankGoalLineDoesNotHideAUsableWant() throws {
        let ring = try #require(GoalRing(read([("shootingToward", "  \n", false), ("wants", "You want to run a race.", false)])))
        #expect(ring.title == "You want to run a race.")
        #expect(GoalRing(read([("shootingToward", " ", false), ("wants", "", false)])) == nil)
    }

    @Test func aGuessedTitleAndNextStepAreFlaggedOnTheCardAndInSpeech() throws {
        let guessed = try #require(GoalRing(read([
            ("wants", "You want to help people grow.", false),
            ("shootingToward", "You are heading toward your own company.", true),
            ("couldAchieve", "You could find an investor partner.", true),
        ])))
        #expect(guessed.titleIsGuess)
        #expect(guessed.nextIsGuess)
        #expect(guessed.nextLine == "next · retro thinks: You could find an investor partner.")
        #expect(guessed.spoken(open: false) == [
            "Retro thinks", "You are heading toward your own company.", "about halfway",
            "next · retro thinks: You could find an investor partner.",
        ].joined(separator: ". "))

        // your own words carry no marker
        let said = try #require(GoalRing(read([
            ("shootingToward", "You are heading toward your own company.", false),
            ("whereTheyAre", "You have a pitch draft.", true),
            ("couldAchieve", "You could find an investor partner.", false),
        ])))
        #expect(!said.titleIsGuess)
        #expect(!said.nextIsGuess)
        #expect(said.nextLine == "next: You could find an investor partner.")
        #expect(!said.spoken(open: false).contains(GoalReadWords.guess))
        // an open card speaks its other lines, and says which of them are guesses
        #expect(said.spoken(open: true).hasSuffix("where you are · retro thinks: You have a pitch draft."))
        // the title falls back to a guessed want, still flagged
        #expect(try #require(GoalRing(read([("wants", "a", true)]))).titleIsGuess)
        #expect(try #require(GoalRing(read([("wants", "a", false)]))).nextLine == nil)
    }

    @MainActor
    @Test(arguments: [false, true])
    func partialReadsKeepTheirWholeTextWithoutAnExpansionRoute(includeNext: Bool) throws {
        let title = "You want to make enough room in your week to build your own company while staying present for your family, "
            + "keeping time for your closest friends, and protecting the quiet mornings that help you decide what matters before the day fills up."
        let next = "You could protect one quiet morning each week to work through the first customer interviews, write down what you learn, "
            + "and choose a small experiment you can finish before adding anything else to the plan."
        var lines = [("wants", title, false)]
        if includeNext {
            lines.append(("couldAchieve", next, true))
        }
        let ring = try #require(GoalRing(read(lines)))
        #expect(ring.title == title)
        #expect(ring.next == (includeNext ? next : nil))
        #expect(ring.details.isEmpty, "these valid partial reads have no expansion route")

        let limits = GoalRingCard.lineLimits(for: ring, open: false, typeSize: .large)

        #expect(limits.title == nil, "a disabled card must show the whole goal")
        #expect(limits.next == nil, "the next step must also remain fully available without a tap")
    }

    @MainActor
    @Test func expandableCardsKeepTheirCompactLimitsUntilOpenedOrAccessibilityNeedsFullText() throws {
        let ring = try #require(GoalRing(read([
            ("wants", "You want to help people grow.", false),
            ("shootingToward", "You are heading toward your own company.", false),
            ("couldAchieve", "You could find an investor partner.", true),
        ])))
        #expect(!ring.details.isEmpty)
        let compact = GoalRingCard.lineLimits(for: ring, open: false, typeSize: .large)
        #expect(compact.title == 3)
        #expect(compact.next == 2)

        for (open, typeSize) in [(true, DynamicTypeSize.large), (false, .accessibility3)] {
            let limits = GoalRingCard.lineLimits(for: ring, open: open, typeSize: typeSize)
            #expect(limits.title == nil)
            #expect(limits.next == nil)
        }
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
        #expect(GoalRing(early).isEarly)
        #expect(GoalRing(early).spokenProgress == "too early to tell")
        #expect(GoalRing(early).spoken(open: false) == "run. too early to tell")
        #expect(!ring.isEarly)
        #expect(ring.spokenProgress == "about halfway")
        #expect(GoalRing(early).next == nil)
        #expect(GoalRing.rough(1) == GoalRing.highest)
        #expect(GoalRing.rough(0.16) == 0.2)
    }
}
