//
//  GoalRingTests.swift
//  G.goal-rings (change 16, F95 F105 F109), redrawn for pace (F536, U1): the goal, where you are, and four weeks.
//
import Foundation
@testable import Retrospect
import SwiftUI
import Testing

struct GoalRingTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Wednesday 2 December 2026, noon UTC.
    private static let now = Date(timeIntervalSince1970: 1_796_212_800)

    private func read(_ lines: [(String, String, Bool)], at moments: [Date] = []) -> Flows.GoalsRead {
        Flows.GoalsRead(.init(asOf: .distantPast, lines: lines.map { key, text, guess in
            .init(key: key, text: text, guess: guess, basedOn: [
                .init(kind: "excerpt", at: .distantPast, text: "I want to I want I wanna help"),
            ] + moments.map { .init(kind: "entry", at: $0, text: "\(key)") })
        }))
    }

    private func ring(_ read: Flows.GoalsRead) -> GoalRing? {
        GoalRing(read, now: Self.now, calendar: Self.calendar)
    }

    @Test func namesTheGoalAndWhereYouAreInTheReadsOwnWords() throws {
        let ring = try #require(ring(read([
            ("wants", "You want to help people grow.", false),
            ("shootingToward", "You are heading toward your own company, and said \"I'd regret not trying now.\"", false),
            ("whereTheyAre", "You said \"two investor calls this week\".", false),
            ("couldAchieve", "You could find an investor partner.", true),
        ])))
        #expect(ring.title == "You are heading toward your own company, and said \"I'd regret not trying now.\"")
        #expect(ring.status == "You said \"two investor calls this week\".")
        #expect(ring.statusLine == "You said \"two investor calls this week\".")
        #expect(!ring.titleIsGuess)
        // the other lines wait behind a tap, whole, with their labels; no raw evidence quotes anywhere
        #expect(ring.details == [
            .init(label: "what you want", text: "You want to help people grow.", isGuess: false),
            .init(label: "what you could achieve", text: "You could find an investor partner.", isGuess: true),
        ])
        #expect(!"\(ring.title)\(ring.status ?? "")\(ring.details)".contains("I wanna"))
    }

    @Test func fallsBackToWhatYouWantAndNeedsAGoalLine() throws {
        let ring = try #require(ring(read([("wants", "You want to run a race.", false)])))
        #expect(ring.title == "You want to run a race.")
        #expect(ring.status == nil)
        #expect(ring.details.isEmpty)
        #expect(self.ring(read([("couldAchieve", "You could run 10k.", true)])) == nil)
    }

    @Test func aBlankGoalLineDoesNotHideAUsableWant() throws {
        let ring = try #require(ring(read([("shootingToward", "  \n", false), ("wants", "You want to run a race.", false)])))
        #expect(ring.title == "You want to run a race.")
        #expect(self.ring(read([("shootingToward", " ", false), ("wants", "", false)])) == nil)
        // a blank status line shows no line
        #expect(try #require(self.ring(read([("wants", "a", false), ("whereTheyAre", " ", false)]))).status == nil)
    }

    @Test func aGuessedTitleAndStatusAreFlaggedOnTheCardAndInSpeech() throws {
        let guessed = try #require(ring(read([
            ("shootingToward", "You are heading toward your own company.", true),
            ("whereTheyAre", "You have a pitch draft.", true),
        ])))
        #expect(guessed.titleIsGuess)
        #expect(guessed.statusLine == "retro thinks: You have a pitch draft.")
        #expect(guessed.spoken(open: false) == [
            "Retro thinks", "You are heading toward your own company.", "retro thinks: You have a pitch draft.",
            "quiet for four weeks",
        ].joined(separator: ". "))

        let said = try #require(ring(read([
            ("shootingToward", "You are heading toward your own company.", false),
            ("whereTheyAre", "You have a pitch draft.", false),
            ("couldAchieve", "You could find an investor partner.", true),
        ])))
        #expect(!said.spoken(open: false).contains(GoalReadWords.guess))
        // an open card speaks its other lines, and says which of them are guesses
        #expect(said.spoken(open: true).hasSuffix("what you could achieve · retro thinks: You could find an investor partner."))
    }

    @Test func theWeeksCountEachMomentOnceOnItsOwnDay() throws {
        let day = 86400.0
        let yesterday = Self.now.addingTimeInterval(-day)
        // two lines resting on the same entry count it once; two entries on one day make it darker
        let shared = Flows.GoalsRead(.init(asOf: .distantPast, lines: [
            .init(key: "shootingToward", text: "a", guess: false, basedOn: [.init(kind: "entry", at: yesterday, text: "x")]),
            .init(key: "whereTheyAre", text: "b", guess: false, basedOn: [
                .init(kind: "entry", at: yesterday, text: "x"), .init(kind: "entry", at: Self.now, text: "y"),
                .init(kind: "entry", at: Self.now.addingTimeInterval(60), text: "z"),
            ]),
        ]))
        let ring = try #require(ring(shared))
        #expect(GoalRing.moments(shared).count == 3)
        #expect(ring.weeks.days[ring.weeks.today] == .level(2))
        #expect(ring.weeks.days[ring.weeks.today - 1] == .level(1))
        #expect(ring.weeks.activeDays == 2)
        #expect(ring.spoken(open: false).hasSuffix("came up on 2 days in the last four weeks"))
    }

    @MainActor
    @Test func partialReadsKeepTheirWholeTextWithoutAnExpansionRoute() throws {
        let title = "You want to make enough room in your week to build your own company while staying present for your family, "
            + "keeping time for your closest friends, and protecting the quiet mornings that help you decide what matters."
        let ring = try #require(ring(read([("wants", title, false), ("whereTheyAre", "You have started.", false)])))
        #expect(ring.details.isEmpty, "this partial read has no expansion route")
        let limits = GoalRingCard.lineLimits(for: ring, open: false, typeSize: .large)
        #expect(limits.title == nil, "a disabled card must show the whole goal")
        #expect(limits.status == nil)
    }

    @MainActor
    @Test func expandableCardsKeepTheirCompactLimitsUntilOpenedOrAccessibilityNeedsFullText() throws {
        let ring = try #require(ring(read([
            ("wants", "You want to help people grow.", false),
            ("shootingToward", "You are heading toward your own company.", false),
            ("couldAchieve", "You could find an investor partner.", true),
        ])))
        #expect(!ring.details.isEmpty)
        let compact = GoalRingCard.lineLimits(for: ring, open: false, typeSize: .large)
        #expect(compact.title == 2)
        #expect(compact.status == 2)
        for (open, typeSize) in [(true, DynamicTypeSize.large), (false, .accessibility3)] {
            let limits = GoalRingCard.lineLimits(for: ring, open: open, typeSize: typeSize)
            #expect(limits.title == nil)
            #expect(limits.status == nil)
        }
    }

    /// The demo's goals tab draws its goals as the same card, with Retro's line and the goal's own four weeks.
    @Test func aGoalOnTheTabShowsItsLineAndItsWeeks() {
        let goal = GoalSummary(
            id: "g", title: "ship the first version", said: GoalMeasure(fraction: 0.8, label: "6 times"),
            did: GoalMeasure(fraction: 0.6, label: "4 hours"), line: "you work on it most on tuesdays.",
            next: "the demo with priya", days: [1, 0, 2, 3]
        )
        let ring = GoalRing(goal, now: Self.now, calendar: Self.calendar)
        #expect(ring.title == "ship the first version")
        #expect(ring.statusLine == "you work on it most on tuesdays.")
        #expect(ring.details.isEmpty)
        #expect(ring.weeks.days[ring.weeks.today] == .level(3))
        #expect(ring.weeks.days[ring.weeks.today - 1] == .level(2))
        #expect(ring.weeks.activeDays == 3)
    }
}
