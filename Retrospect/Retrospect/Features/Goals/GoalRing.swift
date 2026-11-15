//
//  GoalRing.swift
//  G.goal-rings (change 16, F95 F105 F109; Paper "4 · Goal cards", option C, the founder's pick): what one compact
//  ring card shows for the goals read. The read is one person's goal said four ways (wants, shootingToward,
//  whereTheyAre, couldAchieve); the card names the goal once, says the next step, and shows a ring for how far
//  along it looks. Nothing here edits the read's words: each line is shown whole or not at all (your words are
//  never edited), and the raw evidence quotes, full of speech filler (F105), stay off the card.
//
//  The ring is a rough guess, never a measurement (board 4C's own cost: "a percentage claims a precision we don't
//  really have"), so the card shows no number. The read carries no progress figure, so the guess comes from the
//  read itself: how far along the path from what you want to where you are Retro can follow in your own words.
//  Each of those three lines, backed by your words (not a guess), is a third of the way; the ring never reads
//  empty or finished, and moves in tenths.
//
import Foundation

struct GoalRing: Equatable {
    /// One of the read's other lines, shown when the card opens.
    struct Detail: Equatable {
        let label: String
        let text: String
        let isGuess: Bool
    }

    /// The goal, in the read's words: what you're shooting towards, else what you want.
    let title: String
    /// The next step: what you could achieve (always Retro's guess), when the read has one.
    let next: String?
    /// 0.1...0.9, in tenths: the rough guess the ring draws.
    let progress: Double
    /// The lines the card doesn't show at rest, in the read's order.
    let details: [Detail]

    /// The keys that are the path from wanting to being there; each backed line is a third of the ring.
    static let pathKeys = ["wants", "shootingToward", "whereTheyAre"]
    static let lowest = 0.1
    static let highest = 0.9

    /// Nil when the read has neither a goal line nor a want to name the card by.
    init?(_ read: Flows.GoalsRead) {
        let byKey = Dictionary(read.lines.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        guard let titleLine = byKey["shootingToward"] ?? byKey["wants"] else { return nil }
        title = titleLine.text
        let nextLine = byKey["couldAchieve"]
        next = nextLine?.text
        progress = Self.guess(read)
        details = read.lines
            .filter { $0.key != titleLine.key && $0.key != nextLine?.key }
            .compactMap { line in
                GoalReadWords.label(for: line.key).map { Detail(label: $0, text: line.text, isGuess: line.isGuess) }
            }
    }

    /// A goal on GL-1 (the demo's sample goals, G.polish change 13): the same card as the live read. The ring is
    /// how far its "did" reaches, in the same rough tenths (too early to tell: the lowest); the line
    /// under the goal is its next step, when it has one. It opens to GL-2, not in place, so no details.
    init(_ goal: GoalSummary) {
        title = goal.title
        next = goal.next
        progress = Self.rough(goal.did?.fraction ?? 0)
        details = []
    }

    /// A share kept off 0 and 1, in tenths: never empty, never finished.
    static func rough(_ share: Double) -> Double {
        let tenths = (share * 10).rounded() / 10
        return min(max(tenths, lowest), highest)
    }

    /// The rough guess: the share of the path lines the read backs with your own words, kept off 0 and 1, in tenths.
    static func guess(_ read: Flows.GoalsRead) -> Double {
        let backed = read.lines.filter { pathKeys.contains($0.key) && !$0.isGuess }.map(\.key)
        return rough(Double(Set(backed).count) / Double(pathKeys.count))
    }

    /// What VoiceOver says for the ring: words, not a number (the ring is a guess).
    var spokenProgress: String {
        switch progress {
        case ..<0.3: "just starting"
        case ..<0.6: "about halfway"
        default: "well along"
        }
    }
}
