//
//  GoalWeeks.swift
//  Goal pace (F512, F517, F518, F536): a goal card shows how much you are putting in, not how close the goal is
//  to done ("if a goal is hot or not, that is what is important"). The card draws the last four calendar weeks,
//  Monday first, one day each, shaded by how often the goal came up that day: once, twice, three times or more.
//  Days after today keep their place so the weeks line up, and draw nothing.
//
import Foundation

struct GoalWeeks: Equatable, Sendable {
    enum Day: Equatable, Sendable {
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
    /// This week stays warm while it keeps at least this share of the three weeks before it (per day so far).
    static let keepingPace = 0.75

    /// The four weeks, oldest first, Monday to Sunday by row.
    let days: [Day]
    /// Where today sits in `days`.
    let today: Int

    /// From the moments the goal came up: each one counts on its own day.
    init(moments: [Date], now: Date, calendar: Calendar = .current) {
        var calendar = calendar
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: now)
        var counts: [Date: Int] = [:]
        for moment in moments {
            counts[calendar.startOfDay(for: moment), default: 0] += 1
        }
        let monday = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (Self.weekCount - 1), to: monday) ?? monday
        days = (0 ..< Self.length).map { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start), day <= today else { return .later }
            return .level(min(counts[day] ?? 0, Self.topLevel))
        }
        self.today = calendar.dateComponents([.day], from: start, to: today).day ?? Self.length - 1
    }

    /// From a level per day, the last one today (the demo's goals).
    init(recent levels: [Int], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let moments = levels.reversed().enumerated().flatMap { back, level -> [Date] in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return [] }
            return Array(repeating: day, count: max(level, 0))
        }
        self.init(moments: moments, now: now, calendar: calendar)
    }

    /// The days in these four weeks the goal came up, up to today.
    var activeDays: Int {
        days.count(where: \.isActive)
    }

    /// The goal's colour while this week keeps pace with the three before it; grey once it cools or goes quiet.
    var isWarm: Bool {
        let thisWeekStart = Self.length - 7
        let thisWeek = active(in: thisWeekStart ... today)
        guard thisWeek > 0 else { return false }
        let before = Double(active(in: 0 ... thisWeekStart - 1)) / Double(thisWeekStart)
        let now = Double(thisWeek) / Double(today - thisWeekStart + 1)
        return now >= before * Self.keepingPace
    }

    /// What VoiceOver says for the weeks.
    var spoken: String {
        let count = activeDays
        guard count > 0 else { return "quiet for four weeks" }
        let days = count == 1 ? "1 day" : "\(count) days"
        return "came up on \(days) in the last four weeks" + (isWarm ? "" : ", less this week")
    }

    private func active(in range: ClosedRange<Int>) -> Int {
        days[range].count(where: \.isActive)
    }
}
