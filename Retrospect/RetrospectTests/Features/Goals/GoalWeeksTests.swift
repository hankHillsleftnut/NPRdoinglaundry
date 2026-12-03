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
        #expect(warm.spoken == "came up on 24 days in these four weeks")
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

    @Test func onlyThisWeeksRowCoolsTheWeeksBeforeKeepTheirColour() {
        var levels = Array(repeating: 2, count: 28)
        levels[26] = 0
        levels[27] = 0
        let cooling = GoalWeeks(recent: levels, now: Self.wednesday, calendar: Self.calendar)
        #expect(!cooling.isWarm)
        #expect(cooling.cooled == 21 ..< 28, "a slow week doesn't grey the three before it")
        let warm = GoalWeeks(recent: Array(repeating: 1, count: 28), now: Self.wednesday, calendar: Self.calendar)
        #expect(warm.cooled.isEmpty)
    }

    @Test func anEmptyMorningIsNotACooling() {
        // Monday, nothing today yet: a steady goal keeps its colour, and VoiceOver doesn't say "less this week"
        let monday = Self.wednesday.addingTimeInterval(-2 * Self.day)
        var steady = Array(repeating: 1, count: 28)
        steady[27] = 0
        let weeks = GoalWeeks(recent: steady, now: monday, calendar: Self.calendar)
        #expect(weeks.today == 21)
        #expect(weeks.days[21] == .level(0))
        #expect(weeks.isWarm)
        #expect(weeks.spoken == "came up on 21 days in these four weeks")
        // nothing in the weeks before either: there is no colour to keep
        #expect(!GoalWeeks(moments: [], now: monday, calendar: Self.calendar).isWarm)
        // midweek, today still empty: judged on Monday and Tuesday only
        let midweek = GoalWeeks(recent: steady, now: Self.wednesday, calendar: Self.calendar)
        #expect(midweek.isWarm)
    }

    @Test func sundayFillsTheLastRow() {
        let sunday = Self.wednesday.addingTimeInterval(4 * Self.day)
        let full = GoalWeeks(recent: Array(repeating: 1, count: 28), now: sunday, calendar: Self.calendar)
        #expect(full.today == 27)
        #expect(!full.days.contains(.later))
        #expect(full.activeDays == 28)
        #expect(full.isWarm)
        // every day before, then only Monday this week: cooled by Sunday
        var levels = Array(repeating: 1, count: 28)
        for index in 22 ... 27 {
            levels[index] = 0
        }
        let slow = GoalWeeks(recent: levels, now: sunday, calendar: Self.calendar)
        #expect(slow.days[21] == .level(1))
        #expect(!slow.isWarm)
    }

    @Test func aMomentCountsOnItsOwnLocalDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        // Wednesday 2 December 2026, noon in Los Angeles; Tuesday 23:30 there is already Wednesday in UTC
        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12)))
        let lateTuesday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 30)))
        let weeks = GoalWeeks(moments: [lateTuesday], now: noon, calendar: calendar)
        #expect(weeks.today == 23)
        #expect(weeks.days[22] == .level(1))
        #expect(weeks.days[23] == .level(0))
    }

    @Test func theRowsStayAlignedAcrossAClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        // Wednesday 4 November 2026: the clocks went back on Sunday 1 November, inside the four weeks
        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12)))
        let changeNight = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23, minute: 30)))
        let nextMorning = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 0, minute: 30)))
        let firstMonday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 9)))
        let weeks = GoalWeeks(moments: [changeNight, nextMorning, firstMonday], now: noon, calendar: calendar)
        #expect(weeks.today == 23)
        #expect(weeks.days[0] == .level(1), "Monday 12 October opens the four weeks")
        #expect(weeks.days[20] == .level(1), "Sunday 1 November, the 25-hour day")
        #expect(weeks.days[21] == .level(1), "Monday 2 November")
        #expect(weeks.activeDays == 3)
        #expect(weeks.days[24 ... 27].allSatisfy { $0 == .later })
    }

    @Test func daysBeforeTheGoalWasNamedAreNotSkippedDays() {
        // named three days ago, on Sunday: nothing is drawn before it, and it isn't "quiet for four weeks"
        let fresh = GoalWeeks(recent: [], namedDaysAgo: 3, now: Self.wednesday, calendar: Self.calendar)
        #expect(fresh.days[0 ... 19].allSatisfy { $0 == .before })
        #expect(fresh.days[20 ... 23].allSatisfy { $0 == .level(0) })
        #expect(fresh.spoken == "named 3 days ago")
        #expect(GoalWeeks(recent: [], namedDaysAgo: 1, now: Self.wednesday, calendar: Self.calendar).spoken == "named yesterday")
        #expect(GoalWeeks(recent: [], namedDaysAgo: 0, now: Self.wednesday, calendar: Self.calendar).spoken == "named today")
        // named this week: the week is judged from the day it was named, not from Monday
        let tuesday = GoalWeeks(recent: [1, 1], namedDaysAgo: 1, now: Self.wednesday, calendar: Self.calendar)
        #expect(tuesday.days[21] == .before)
        #expect(tuesday.isWarm)
        #expect(tuesday.spoken == "came up on 2 days in these four weeks")
        // named before the four weeks began, or on a clock ahead of this one: the calendar is whole
        let old = GoalWeeks(recent: [], namedDaysAgo: 60, now: Self.wednesday, calendar: Self.calendar)
        #expect(!old.days.contains(.before))
        #expect(old.spoken == "quiet for four weeks")
        let ahead = GoalWeeks(moments: [], since: Self.wednesday.addingTimeInterval(2 * Self.day), now: Self.wednesday, calendar: Self.calendar)
        #expect(ahead.days[23] == .level(0))
        #expect(ahead.spoken == "named today")
    }
}
