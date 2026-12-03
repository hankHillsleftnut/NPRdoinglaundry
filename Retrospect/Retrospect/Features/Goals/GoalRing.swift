//
//  GoalRing.swift
//  G.goal-rings (change 16, F95 F105 F109), redrawn for pace (F512, F517, F518, F536, founder pick U1): what one
//  goal card shows. The read is one person's goal said four ways (wants, shootingToward, whereTheyAre,
//  couldAchieve). The card names the goal, says where you are in one line, and draws the last four weeks: how much
//  you have been putting in, day by day ("if a goal is hot or not, that is what is important"). It no longer guesses
//  how close the goal is to done ("the concept that you can say when a goal is achieved is not really accurate").
//  Nothing here edits the read's words: each line is shown whole or not at all, and the raw evidence quotes, full
//  of speech filler (F105), stay off the card; only their dates are used, for the weeks.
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
        weeks = GoalWeeks(moments: Self.moments(read), now: now, calendar: calendar)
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
        weeks = GoalWeeks(recent: goal.days, now: now, calendar: calendar)
        details = []
    }

    /// Every time the read's lines rest on something you wrote or did, once each (a moment two lines share counts once).
    static func moments(_ read: Flows.GoalsRead) -> [Date] {
        var seen = Set<String>()
        return read.lines.flatMap(\.evidence).compactMap { evidence in
            seen.insert("\(evidence.kind)|\(evidence.at.timeIntervalSince1970)|\(evidence.text)").inserted ? evidence.at : nil
        }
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
