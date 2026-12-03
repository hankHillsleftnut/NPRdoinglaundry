//
//  GoalWeeksTests.swift
//  Goal pace (F517, F518, F536, U1): the last four calendar weeks, Monday first, shaded by how often the goal came up.
//
import Foundation
@testable import Retrospect
import Testing

struct GoalWeeksTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        // the weeks start on Monday whatever the person's calendar says
        calendar.firstWeekday = 1
        return calendar
    }

    /// Wednesday 2 December 2026, noon UTC.
    private static let wednesday = Date(timeIntervalSince1970: 1_796_212_800)
    private static let day = 86400.0

    @Test func fourWeeksMondayFirstWithTodayInThisWeeksRow() {
        let weeks = GoalWeeks(moments: [], now: Self.wednesday, calendar: Self.calendar)
        #expect(weeks.days.count == 28)
        // Wednesday is the third day of the last row; the four days after it keep their place and draw nothing
        #expect(weeks.today == 23)
        #expect(weeks.days[24 ... 27].allSatisfy { $0 == .later })
        #expect(weeks.days[0 ... 23].allSatisfy { $0 == .level(0) })
        #expect(weeks.activeDays == 0)
        #expect(!weeks.isWarm)
        #expect(weeks.spoken == "quiet for four weeks")
    }

    @Test func eachDayIsShadedByHowOftenItCameUpUpToThree() {
        let moments = [Self.wednesday, Self.wednesday, Self.wednesday, Self.wednesday, Self.wednesday.addingTimeInterval(-Self.day)]
            + [Self.wednesday.addingTimeInterval(-2 * Self.day), Self.wednesday.addingTimeInterval(-2 * Self.day + 60)]
        let weeks = GoalWeeks(moments: moments, now: Self.wednesday, calendar: Self.calendar)
        #expect(weeks.days[23] == .level(3), "four times today is the full colour")
        #expect(weeks.days[22] == .level(1))
        #expect(weeks.days[21] == .level(2))
        // older than four weeks, or later than today, never lands on the calendar
        let outside = GoalWeeks(
            moments: [Self.wednesday.addingTimeInterval(-40 * Self.day), Self.wednesday.addingTimeInterval(3 * Self.day)],
            now: Self.wednesday,
            calendar: Self.calendar
        )
        #expect(outside.activeDays == 0)
    }

    @Test func warmWhileThisWeekKeepsPaceGreyOnceItCools() {
        // every day, this week too
        let warm = GoalWeeks(recent: Array(repeating: 1, count: 28), now: Self.wednesday, calendar: Self.calendar)
        #expect(warm.isWarm)
        #expect(warm.spoken == "came up on 24 days in the last four weeks")
        // cooling: every day until this week, then only Monday
        var levels = Array(repeating: 2, count: 28)
        levels[26] = 0
        levels[27] = 0
        let cooling = GoalWeeks(recent: levels, now: Self.wednesday, calendar: Self.calendar)
        #expect(!cooling.isWarm)
        #expect(cooling.spoken.hasSuffix(", less this week"))
        // quiet weeks before, one day this week: warm, it picked up
        var picked = Array(repeating: 0, count: 28)
        picked[27] = 1
        #expect(GoalWeeks(recent: picked, now: Self.wednesday, calendar: Self.calendar).isWarm)
    }
}
