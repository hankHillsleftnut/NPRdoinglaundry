import Foundation
@testable import Retrospect
import Testing

struct GoalReadWordsTests {
    @Test func labelsAndUnknownKey() {
        #expect(GoalReadWords.label(for: "wants") == "what you want")
        #expect(GoalReadWords.label(for: "shootingToward") == "what you're shooting towards")
        #expect(GoalReadWords.label(for: "whereTheyAre") == "where you are")
        #expect(GoalReadWords.label(for: "couldAchieve") == "what you could achieve")
        #expect(GoalReadWords.label(for: "future") == nil)
        #expect(GoalReadWords.guess == "Retro thinks")
        #expect(GoalReadWords.footer == "This is what Retro is noticing so far. It can be wrong.")
        #expect(GoalReadWords.empty == "What you want and what you're working towards will appear here. Retro looks for these in what you write or say.")
        #expect(GoalReadWords.offline == "you're offline")
        #expect(GoalReadWords.failed == "retro couldn't load this. try again.")
        #expect(GoalReadWords.retry == "try again")
    }

    @Test func evidenceDateWords() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2025-10-14T12:00:00Z"))
        #expect(try GoalReadWords.date(date, timeZone: #require(TimeZone(secondsFromGMT: 0))) == "tue 14 oct")
        let midnight = try #require(ISO8601DateFormatter().date(from: "2025-10-15T00:00:00Z"))
        #expect(try GoalReadWords.date(midnight, timeZone: #require(TimeZone(secondsFromGMT: -3600))) == "tue 14 oct")
    }
}
