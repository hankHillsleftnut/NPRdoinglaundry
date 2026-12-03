//
//  GoalRing.swift
//  G.goal-rings (change 16, F95 F105 F109), redrawn for pace (F512, F517, F518, F536, founder pick U1): what one
//  goal card shows. The read is one person's goal said four ways (wants, shootingToward, whereTheyAre,
//  couldAchieve). The card names the goal, says where you are in one line, and draws the last four weeks: how much
//  you have been putting in, day by day ("if a goal is hot or not, that is what is important"). It no longer guesses
//  how close the goal is to done ("the concept that you can say when a goal is achieved is not really accurate").
//  Nothing here edits the read's words: each line is shown whole or not at all, and the raw evidence quotes, full
//  of speech filler (F105), stay off the card; only the dates of your own words are used, for the weeks.
//
import Foundation

struct GoalRing: Equatable {
    /// One of the read's other lines, shown when the card opens.
    struct Detail: Equatable {
        let label: String
        let text: String
        let isGuess: Bool

        /// The label over the line, marked when the line is Retro's guess.
        var heading: String {
            GoalReadWords.marked(label, isGuess: isGuess)
        }
    }

    /// The goal, in the read's words: what you're shooting towards, else what you want.
    let title: String
    /// The title is Retro's guess, not your words: the card says so wherever it shows the title.
    let titleIsGuess: Bool
    /// Where you are, in one line under the goal; nil shows no line.
    let status: String?
    /// The status line is Retro's guess: the card says so.
    let statusIsGuess: Bool
    /// The last four weeks, shaded by how often the goal came up each day.
    let weeks: GoalWeeks
    /// The lines the card doesn't show at rest, in the read's order.
    let details: [Detail]

    /// Nil when the read has neither a goal line nor a want to name the card by.
    init?(_ read: Flows.GoalsRead, now: Date = .now, calendar: Calendar = .current) {
        let byKey = Dictionary(read.lines.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        // the first line with words in it: a blank goal line doesn't hide a usable want
        let named = ["shootingToward", "wants"].compactMap { byKey[$0] }.first { $0.text.contains { !$0.isWhitespace } }
        guard let titleLine = named else { return nil }
        title = titleLine.text
        titleIsGuess = titleLine.isGuess
        let statusLine = byKey["whereTheyAre"].flatMap { $0.text.contains { !$0.isWhitespace } ? $0 : nil }
        status = statusLine?.text
        statusIsGuess = statusLine?.isGuess ?? false
        weeks = GoalWeeks(moments: Self.moments(read), since: Self.named(read), now: now, calendar: calendar)
        details = read.lines
            .filter { $0.key != titleLine.key && $0.key != statusLine?.key }
            .compactMap { line in
                GoalReadWords.label(for: line.key).map { Detail(label: $0, text: line.text, isGuess: line.isGuess) }
            }
    }

    /// A goal on GL-1 (the demo's sample goals, G.polish change 13): the same card as the live read, with Retro's
    /// line under the goal. It opens to GL-2, not in place, so no details.
    init(_ goal: GoalSummary, now: Date = .now, calendar: Calendar = .current) {
        title = goal.title
        titleIsGuess = false
        status = goal.line
        statusIsGuess = false
        weeks = GoalWeeks(recent: goal.days, namedDaysAgo: goal.namedDaysAgo, now: now, calendar: calendar)
        details = []
    }

    /// The evidence kind that is your own words (the door's `excerpt`, contract 04 "what `at` means to the app").
    static let ownWords = "excerpt"
    /// The evidence kind that is the goal itself: its `at` is when you named it.
    static let goalNamed = "goal_title"

    /// Every time the read's lines rest on something you said or wrote, once each (a moment two lines share counts
    /// once). Only your own words count: a stored fact, an onboarding answer that moved, a guess you answered and
    /// the goal's own row are dated by when Retro handled them, not by when you worked on the goal.
    static func moments(_ read: Flows.GoalsRead) -> [Date] {
        var seen = Set<String>()
        return read.lines.flatMap(\.evidence).filter { $0.kind == ownWords }.compactMap { evidence in
            seen.insert("\(evidence.at.timeIntervalSince1970)|\(evidence.text)").inserted ? evidence.at : nil
        }
    }

    /// When the goal was named, when the read cites the goal itself: the calendar draws nothing before it.
    static func named(_ read: Flows.GoalsRead) -> Date? {
        read.lines.flatMap(\.evidence).filter { $0.kind == goalNamed }.map(\.at).min()
    }

    /// The status as the card prints it, marked when it's Retro's guess.
    var statusLine: String? {
        status.map { GoalReadWords.status($0, isGuess: statusIsGuess) }
    }

    /// What VoiceOver says for the card: every guess is said as one, as the card shows it.
    func spoken(open: Bool) -> String {
        var parts = titleIsGuess ? [GoalReadWords.guess] : []
        parts.append(title)
        if let statusLine {
            parts.append(statusLine)
        }
        parts.append(weeks.spoken)
        if open {
            parts += details.map { "\($0.heading): \($0.text)" }
        }
        return parts.joined(separator: ". ")
    }
}
