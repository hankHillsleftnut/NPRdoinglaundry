//
//  GoalWeeks.swift
//  Goal pace (F512, F517, F518, F536): a goal card shows how much you are putting in, not how close the goal is
//  to done ("if a goal is hot or not, that is what is important"). The card draws the last four calendar weeks,
//  Monday first, one day each, shaded by how often the goal came up that day: once, twice, three times or more.
//  Days after today, and days before the goal was named, keep their place so the weeks line up, and draw nothing:
//  a goal three days old is not three weeks of skipped days (contract 04 rule 4).
//
import Foundation

struct GoalWeeks: Equatable, Sendable {
    enum Day: Equatable, Sendable {
        /// Before the goal was named: the slot is kept, nothing is drawn (it isn't a day you skipped).
        case before
        /// After today: the slot is kept, nothing is drawn.
        case later
        /// 0 nothing, 1 once, 2 twice, 3 three times or more.
        case level(Int)

        /// The goal came up that day.
        var isActive: Bool {
            if case let .level(level) = self {
                level > 0
            } else {
                false
            }
        }
    }

    static let weekCount = 4
    static let length = weekCount * 7
    static let topLevel = 3
    /// Where this week's row starts in `days`.
    static let thisWeekStart = length - 7
    /// This week stays warm while it keeps at least this share of the weeks before it (per day so far).
    static let keepingPace = 0.75

    /// The four weeks, oldest first, Monday to Sunday by row.
    let days: [Day]
    /// Where today sits in `days`: always in the last row.
    let today: Int
    /// Days since the goal was named, when that is known.
    let namedDaysAgo: Int?

    /// From the moments the goal came up: each one counts on its own day. `since` is when the goal was named, when
    /// that is known: the days before it are not days you skipped.
    init(moments: [Date], since: Date? = nil, now: Date, calendar: Calendar = .current) {
        var calendar = calendar
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: now)
        // a goal can't be named after today: a clock that disagrees must not blank the whole calendar
        let named = since.map { min(calendar.startOfDay(for: $0), today) }
        var counts: [Date: Int] = [:]
        for moment in moments {
            counts[calendar.startOfDay(for: moment), default: 0] += 1
        }
        let monday = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (Self.weekCount - 1), to: monday) ?? monday
        days = (0 ..< Self.length).map { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start), day <= today else { return .later }
            if let named, day < named {
                return .before
            }
            return .level(min(counts[day] ?? 0, Self.topLevel))
        }
        // Monday to Sunday of this week, whatever the clock or the calendar answers
        let index = calendar.dateComponents([.day], from: start, to: today).day ?? Self.length - 1
        self.today = min(max(index, Self.thisWeekStart), Self.length - 1)
        namedDaysAgo = named.flatMap { calendar.dateComponents([.day], from: $0, to: today).day }
    }

    /// From a level per day, the last one today (the demo's goals); `namedDaysAgo` is how long ago it was named.
    init(recent levels: [Int], namedDaysAgo: Int? = nil, now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let moments = levels.reversed().enumerated().flatMap { back, level -> [Date] in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return [] }
            return Array(repeating: day, count: max(level, 0))
        }
        let since = namedDaysAgo.flatMap { calendar.date(byAdding: .day, value: -max($0, 0), to: today) }
        self.init(moments: moments, since: since, now: now, calendar: calendar)
    }

    /// The days in these four weeks the goal came up, up to today.
    var activeDays: Int {
        days.count(where: \.isActive)
    }

    /// The goal's colour while this week keeps pace with the weeks before it; this week's row cools once it falls
    /// behind them or goes quiet.
    var isWarm: Bool {
        let earlier = days[..<Self.thisWeekStart].filter { $0 != .before }
        let before = earlier.isEmpty ? 0 : Double(earlier.count(where: \.isActive)) / Double(earlier.count)
        // this week starts where the goal does, when it was named this week
        let first = days[Self.thisWeekStart ... today].firstIndex { $0 != .before } ?? today
        // today counts once something has landed on it: an empty morning (or a Monday) isn't a cooling
        let last = days[today].isActive ? today : today - 1
        // nothing to judge this week by yet: the goal keeps its colour if the weeks before had any
        guard last >= first else { return before > 0 }
        let thisWeek = days[first ... last].count(where: \.isActive)
        guard thisWeek > 0 else { return false }
        let now = Double(thisWeek) / Double(last - first + 1)
        return now >= before * Self.keepingPace
    }

    /// The days drawn cooled: this week's row once it falls behind, never the weeks before it, so a slow week
    /// doesn't erase the record of the good ones (F515).
    var cooled: Range<Int> {
        isWarm ? 0 ..< 0 : Self.thisWeekStart ..< Self.length
    }

    /// What VoiceOver says for the weeks.
    var spoken: String {
        let count = activeDays
        guard count > 0 else {
            // a goal named inside these weeks hasn't been quiet for four of them
            guard let namedDaysAgo, days.contains(.before) else { return "quiet for four weeks" }
            return switch namedDaysAgo {
            case ..<1: "named today"
            case 1: "named yesterday"
            default: "named \(namedDaysAgo) days ago"
            }
        }
        let dayWords = count == 1 ? "1 day" : "\(count) days"
        return "came up on \(dayWords) in these four weeks" + (isWarm ? "" : ", less this week")
    }
}
