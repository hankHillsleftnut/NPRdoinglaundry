//
//  GoalMorphTests.swift
//  Goals B, "slide then rise" (N24; interaction-canvas/batch3-7dec/GO/NOTES.md §3 to §5): the pure parts. The
//  switch, the order the days go in, the way home as a function of how far home the card is, and the standard's
//  two numbers that can be checked without a screen: no day ever overlaps another, and no bar passes its true
//  height by more than 1.5 pt.
//
import CoreGraphics
import Foundation
@testable import Retrospect
import Testing

struct GoalMorphTests {
    /// The prototype's phone: a 345 card on a 393 by 852 page, the name resting on 126.
    private static let layout = GoalMorphLayout(
        cardWidth: 345,
        page: CGSize(width: 393, height: 852),
        pageTop: 126,
        headHeight: 45,
        trendHeight: 50
    )

    /// The sample goal's four weeks, ending on a three.
    private static let levels = [1, 0, 1, 0, 2, 0, 1, 1, 0, 2, 0, 1, 0, 1, 1, 0, 2, 0, 1, 0, 2, 1, 0, 2, 0, 1, 0, 3]

    private static func tiles(k: Double, openElapsed: Double, m: Double) -> [CGRect] {
        levels.indices.map { index in
            layout.tile(index, level: levels[index], k: k, day: GoalMorphMath.day(index, openElapsed: openElapsed, m: m)).rect
        }
    }

    /// Pairs that overlap by more than a quarter point both ways (NOTES §3 row 2).
    private static func crossings(_ rects: [CGRect]) -> Int {
        var count = 0
        for first in rects.indices {
            for second in rects.indices where second > first {
                let overlap = rects[first].intersection(rects[second])
                if !overlap.isNull, overlap.width > 0.25, overlap.height > 0.25 {
                    count += 1
                }
            }
        }
        return count
    }

    // MARK: the switch

    @Test func theSwitchDefaultsToTodayAndReadsB() {
        #expect(GoalMorphLook.current == .today)
        #expect(GoalMorphLook.flag == "-DemoGoalMorph")
        #expect(GoalMorphLook.allCases.map(\.rawValue) == ["today", "B"])
        #expect(GoalMorphLook.read([]) == .today)
        #expect(GoalMorphLook.read(["-DemoGoalMorph"]) == .today)
        #expect(GoalMorphLook.read(["-DemoGoalMorph", "nope"]) == .today)
        #expect(GoalMorphLook.read(["-DemoGoalMorph", "today"]) == .today)
        #expect(GoalMorphLook.read(["-DemoGoalMorph", "B"]) == .slideThenRise)
        #expect(GoalMorphLook.read(["-DemoGoalMorph", "b"]) == .slideThenRise)
        #expect(!GoalMorphLook.today.isMorph)
        #expect(GoalMorphLook.slideThenRise.isMorph)
    }

    // MARK: the order

    @Test func theDaysGoOldestFirstTwelveMillisecondsApartFrom160() {
        #expect(abs(GoalMorphMath.dayDelay(0) - 0.16) < 1e-9)
        for index in 1 ..< GoalWeeks.length {
            #expect(abs(GoalMorphMath.dayDelay(index) - GoalMorphMath.dayDelay(index - 1) - 0.012) < 1e-9)
        }
        // a later day is never further along than an earlier one, at any moment of the way out
        for frame in 0 ..< 90 {
            let time = Double(frame) / 60
            for index in 1 ..< GoalWeeks.length {
                let earlier = GoalMorphMath.day(index - 1, openElapsed: time, m: 1)
                let later = GoalMorphMath.day(index, openElapsed: time, m: 1)
                #expect(later.drop <= earlier.drop + 1e-9)
            }
        }
    }

    @Test func aDayIsItsSquareAtRestAndItsBarOnThePage() {
        let rest = GoalMorphMath.day(5, openElapsed: 0, m: 1)
        #expect(rest == GoalMorphMath.Day(narrow: 0, drop: 0, grow: 0))
        let page = GoalMorphMath.day(5, openElapsed: .infinity, m: 1)
        #expect(page == GoalMorphMath.Day(narrow: 1, drop: 1, grow: 1))
        // the weeks narrow at once; a day waits its turn to drop
        let early = GoalMorphMath.day(27, openElapsed: 0.15, m: 1)
        #expect(early.narrow > 0.5)
        #expect(early.drop == 0)
    }

    // MARK: the way home

    @Test func theWayHomeIsHowFarHomeTheCardIs() {
        #expect(GoalMorphMath.reversal(k: 0, kRelease: 0) == 1)
        #expect(GoalMorphMath.reversal(k: 1, kRelease: 0) == 0)
        #expect(abs(GoalMorphMath.reversal(k: 0.5, kRelease: 0) - 0.5) < 1e-9)
        // let go part folded (a pull): 1 where it was let go, 0 at the card
        #expect(GoalMorphMath.reversal(k: 0.24, kRelease: 0.24) == 1)
        #expect(abs(GoalMorphMath.reversal(k: 0.62, kRelease: 0.24) - 0.5) < 1e-9)
        #expect(GoalMorphMath.reversal(k: 1, kRelease: 0.24) == 0)
        // never outside 0 to 1, and a card let go already home has nowhere to go
        #expect(GoalMorphMath.reversal(k: 0.1, kRelease: 0.24) == 1)
        #expect(GoalMorphMath.reversal(k: 1, kRelease: 1) == 0)
    }

    @Test func homeSinksTheBarsThenWidensTheWeeks() {
        // at m 1 nothing has moved; at 0.5 the bars are nearly down while the weeks are still nearly narrow
        #expect(GoalMorphMath.day(3, openElapsed: .infinity, m: 1) == GoalMorphMath.Day(narrow: 1, drop: 1, grow: 1))
        let half = GoalMorphMath.day(3, openElapsed: .infinity, m: 0.5)
        #expect(half.drop < 0.05)
        #expect(half.narrow > 0.95)
        #expect(GoalMorphMath.day(3, openElapsed: .infinity, m: 0) == GoalMorphMath.Day(narrow: 0, drop: 0, grow: 0))
    }

    @Test func aPullGoesHomePast140PointsPlusItsSpeed() {
        #expect(!GoalMorphMath.goesHome(translation: CGSize(width: 0, height: 100), velocity: .zero))
        #expect(GoalMorphMath.goesHome(translation: CGSize(width: 0, height: 141), velocity: .zero))
        // the prototype's throw: 170 pt at 567 pt a second
        #expect(GoalMorphMath.goesHome(translation: CGSize(width: 0, height: 170), velocity: CGSize(width: 0, height: 567)))
        // a short flick still goes; a long pull being pushed back does not
        #expect(GoalMorphMath.goesHome(translation: CGSize(width: 0, height: 40), velocity: CGSize(width: 0, height: 700)))
        #expect(!GoalMorphMath.goesHome(translation: CGSize(width: 0, height: 150), velocity: CGSize(width: 0, height: -600)))
        #expect(abs(GoalMorphMath.fold(distance: 300) - 0.42) < 1e-9)
        #expect(abs(GoalMorphMath.fold(distance: 900) - 0.42) < 1e-9)
    }

    // MARK: the standard

    @Test func theCardAtRestIsTheGridAndThePageIsTheBarRow() {
        #expect(abs(Self.layout.cardHeight - 277.7) < 0.1)
        let rest = Self.tiles(k: 1, openElapsed: 0, m: 1)
        #expect(abs(rest[0].width - rest[0].height) < 1e-6)
        #expect(abs(rest[0].minX - 20) < 1e-6)
        #expect(abs(rest[8].minX - rest[1].minX) < 1e-6)
        #expect(abs(rest[7].minY - rest[0].maxY - 6) < 1e-6)
        let page = Self.tiles(k: 0, openElapsed: .infinity, m: 1)
        for index in page.indices {
            #expect(abs(page[index].width - 8) < 1e-6)
            #expect(abs(page[index].maxY - page[0].maxY) < 1e-6)
            #expect(abs(page[index].height - GoalMorphMath.barHeight(level: Self.levels[index])) < 1e-6)
        }
        #expect(abs(page[0].minX - 24) < 1e-6)
        #expect(abs(page[27].maxX - (393 - 24)) < 1e-6)
        #expect(GoalMorphMath.barHeight(level: 0) == 4)
        #expect(abs(GoalMorphMath.barHeight(level: 1) - 40) < 1e-6)
        #expect(GoalMorphMath.barHeight(level: 9) == 96)
    }

    @Test func noDayEverOverlapsAnotherOnTheWayOutOrHome() {
        var count = 0
        for frame in 0 ..< 100 {
            let time = Double(frame) / 60
            let k = 1 - GoalMorphMath.travel(GoalMorphSpec.lift, time)
            count += Self.crossings(Self.tiles(k: k, openElapsed: time, m: 1))
        }
        #expect(count == 0)
        // home from the page, from a pull, and from a close part way through the way out
        for (kRelease, openElapsed) in [(0.0, Double.infinity), (0.3, Double.infinity), (0.42, 0.2)] {
            for step in 0 ... 60 {
                let k = kRelease + (1 - kRelease) * Double(step) / 60
                let m = GoalMorphMath.reversal(k: k, kRelease: kRelease)
                count += Self.crossings(Self.tiles(k: k, openElapsed: openElapsed, m: m))
            }
        }
        #expect(count == 0)
    }

    @Test func noBarPassesItsTrueHeightByMoreThanOneAndAHalfPoints() {
        for frame in 0 ..< 120 {
            let time = Double(frame) / 60
            let rects = Self.tiles(k: 0, openElapsed: time, m: 1)
            // once a day's growth passes 1 it is in its bounce: past its true height (taller or shorter), never by much
            for index in rects.indices where GoalMorphMath.day(index, openElapsed: time, m: 1).grow > 1 {
                let truth = GoalMorphMath.barHeight(level: Self.levels[index])
                #expect(abs(rects[index].height - truth) <= 1.5 + 1e-6)
            }
        }
        // the bounce is kept, only scaled: a tall bar does pass its height a little
        #expect(GoalMorphMath.height(from: 8, to: 96, grow: 1.05) > 96)
        #expect(GoalMorphMath.height(from: 8, to: 96, grow: 1 + GoalMorphMath.risePeak) <= 97.5 + 1e-6)
    }

    // MARK: the words

    @Test func theCountLineAndWhatVoiceOverSays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        // Wednesday 2 December 2026, noon UTC
        let now = Date(timeIntervalSince1970: 1_796_212_800)
        let quiet = GoalWeeks(moments: [], now: now, calendar: calendar)
        #expect(quiet.countLine == "nothing yet · listening for it")
        #expect(quiet.spokenCounts == "the last four weeks: nothing yet")
        // today, yesterday, and one day last week
        let day = 86400.0
        let some = GoalWeeks(moments: [now, now.addingTimeInterval(-day), now.addingTimeInterval(-7 * day)], now: now, calendar: calendar)
        #expect(some.countLine == "2 days so far this week · 1 last week")
        #expect(some.spokenCounts == "the last four weeks: three weeks ago, 0 days; two weeks ago, 0 days; last week, 1 day; this week so far, 2 days")
        #expect(some.level(some.today) == 1)
        #expect(some.level(GoalWeeks.length - 1) == nil)
    }
}
