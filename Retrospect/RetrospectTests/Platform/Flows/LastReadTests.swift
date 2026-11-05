import Foundation
@testable import Retrospect
import Testing

struct LastReadTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test func relativeWordsAndDates() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2024-10-19T12:00:00Z"))
        for (seconds, words) in [
            (20.0, "last read just now"), (120, "last read 2 min ago"), (10800, "last read 3 h ago"),
            (86400, "last read yesterday"), (432_000, "last read mon 14 oct"), (-120, "last read just now"),
        ] {
            #expect(LastRead.words(from: now.addingTimeInterval(-seconds), now: now, calendar: calendar) == words)
        }
        #expect(LastRead.words(from: nil, now: now, calendar: calendar) == nil)
    }

    @Test func calendarOwnsYesterdayAndWeekday() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2024-10-19T02:00:00Z"))
        let read = try #require(ISO8601DateFormatter().date(from: "2024-10-18T23:00:00Z"))
        #expect(LastRead.words(from: read, now: now, calendar: calendar) == "last read yesterday")
        var pacific = calendar
        pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(LastRead.words(from: read, now: now, calendar: pacific) == "last read 3 h ago")
        let old = try #require(ISO8601DateFormatter().date(from: "2024-10-14T02:00:00Z"))
        #expect(LastRead.words(from: old, now: now, calendar: pacific) == "last read sun 13 oct")
    }
}
