//
//  WelcomeLook.swift
//  W1 (6 Dec audit; 03 "Less text. One line where a paragraph is tempting. The welcome card is the warning case";
//  founder, 16 Nov, F345: "needs to be better built. It's getting in the way"): the welcome card carries a header, a
//  welcome, a sentence, a second header and a two-paragraph letter. Two shorter cards, and today's for comparison,
//  chosen only by `-DemoWelcome today|B|C` in a debug build (default today, until he picks; a release build is
//  always today). batch4-7dec/D1W1/NOTES §4, §6.
//  Every way keeps the card, its seal, its entrance and the tap to You. Only the words change.
//  W1 / N24 (founder's pick, B, with his note: "It should be a pretty detailed insight or have some access to other
//  insights. It should be like, "Welcome, here's what we know about you.""): three richer B's beside it, `B1` one
//  detailed insight, `B2` one insight and the others to flip through, `B3` a short digest. Each is headed "here's
//  what we know about you", says only what was learned, and asks C's question when nothing was.
//
import Foundation

enum WelcomeLook: String, CaseIterable {
    /// Today: the header, the welcome and its sentence, then "who you are" and the letter (about two paragraphs).
    case today
    /// W1 B (the recommendation): "welcome, sam." and one thing Retro noticed, the letter's first short sentence.
    /// With nothing learned yet it is C's question (the switch the card already makes, F658). The letter is on You.
    case noticed = "B"
    /// W1 C: "welcome, sam." and one question.
    case question = "C"
    /// W1 / N24 B1: the header, the welcome, the one insight that says the most in two or three sentences, where it
    /// came from, and a row counting the other things noticed, which opens You.
    case detailed = "B1"
    /// W1 / N24 B2: the header, the welcome, one insight in a sentence or two, and a chip for each thing noticed;
    /// a chip swaps the insight in place.
    case flip = "B2"
    /// W1 / N24 B3: the header, the welcome, and up to three insights, a line each under its area, then the row to You.
    case digest = "B3"

    static let flag = "-DemoWelcome"

    static let current = read(ProcessInfo.processInfo.arguments)

    /// The look a launch asked for; anything missing or unknown is today, and so is every release build.
    static func read(_ args: [String]) -> WelcomeLook {
        #if DEBUG
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return .today }
        let asked = args[index + 1].lowercased()
        return allCases.first { $0.rawValue.lowercased() == asked } ?? .today
        #else
        return .today
        #endif
    }

    /// W1 C: the one question (F658's empty-day question, cut to one line).
    static let questionLine = "what's taking up most of your head lately?"
    /// W1's standard: a title and one line, the line about this many words at most.
    static let lineWords = 12 // literal-ok: NOTES §4, "at most about 12 words on the card"
    /// A noticed sentence longer than that is held to this many lines; the whole letter is one tap away on You.
    static let longLineLimit = 2 // literal-ok: 12 words of body text are two lines on the card

    /// W1 / N24: the header of the three richer cards (the founder's own words for it).
    static let knowHeader = "here's what we know about you"
    /// W1 / N24 B1: where an insight came from, after its area. True on the first day and on a later empty day.
    static let sourceLine = "from what you've told us"
    /// W1 / N24: the row to You when the card already shows everything noticed.
    static let allRow = "see it all on you"
    /// B1 says its insight in at most this many sentences, B2 in this many, B3 in one line each.
    static let detailSentences = 3 // literal-ok: N24, "a pretty detailed insight", two to three sentences
    static let flipSentences = 2 // literal-ok: N24 B2, one to two sentences, so a swap barely moves the card
    static let digestSentences = 1 // literal-ok: N24 B3, one line each
    /// B3 shows at most this many insights; the rest are counted on its row.
    static let digestMost = 3 // literal-ok: N24 B3, "up to three insights"

    /// W1 / N24: one thing Retro noticed, as the richer cards show it. Nothing here is written by the phone: the
    /// area is the area's own title and the sentences are the letter's, lowercased as the card writes.
    struct Insight: Equatable, Identifiable {
        /// Its place among everything noticed.
        let id: Int
        /// The area it was learned in ("who you are", "work").
        let area: String
        let sentences: [String]
        /// Its chip on B2: the area, numbered when the area holds more than one ("who you are 2").
        let chip: String

        /// Its first `most` sentences.
        func said(_ most: Int) -> String {
            sentences.prefix(most).joined(separator: " ")
        }
    }

    /// How the card is laid out under the welcome.
    enum Shape: Equatable {
        /// Today, B and C: one line, with or without the letter.
        case line
        /// B1, B2, B3.
        case detailed, flip, digest
    }

    /// What the card says in one look.
    struct Copy: Equatable {
        /// The small header above the welcome; nil when the card is a title and one line.
        let header: String?
        /// The one line under the welcome.
        let line: String
        /// The most lines that line takes; nil for as many as it needs.
        let lineLimit: Int?
        /// Whether the letter ("who you are" and its paragraphs) is on the card.
        let letter: Bool
        /// W1 / N24: the layout under the welcome (one line unless a richer B was asked for).
        var shape = Shape.line
        /// W1 / N24: the insights the card shows. B1: the one. B2: all of them, a chip each. B3: the first three.
        var insights: [Insight] = []
        /// B2: which insight is shown first.
        var lead = 0
        /// B1: the quiet line under the insight, its area and where it came from.
        var source: String?
        /// B1, B3: the last row, which opens You ("3 more things we noticed").
        var row: String?
    }

    /// The card's words. Today passes the caller's header and line through, with the letter. B says one thing
    /// noticed, or C's question when nothing is learned. C always asks.
    func copy(header: String, line: String, areas: [FirstDayLearned.Area]) -> Copy {
        switch self {
        case .today:
            return Copy(header: header, line: line, lineLimit: nil, letter: true)
        case .noticed:
            guard let noticed = Self.oneThing(areas) else { return WelcomeLook.question.copy(header: header, line: line, areas: areas) }
            return Copy(header: nil, line: noticed, lineLimit: Self.words(noticed) > Self.lineWords ? Self.longLineLimit : nil, letter: false)
        case .question:
            return Copy(header: nil, line: Self.questionLine, lineLimit: nil, letter: false)
        case .detailed, .flip, .digest:
            // W1 / N24: nothing learned is C's question, exactly as B falls back
            let all = Self.insights(areas)
            guard !all.isEmpty else { return WelcomeLook.question.copy(header: header, line: line, areas: areas) }
            return rich(all)
        }
    }

    /// W1 / N24: a richer card's words from everything noticed (never empty here). The welcome's own line is not
    /// shown: the insights stand in its place.
    private func rich(_ all: [Insight]) -> Copy {
        var copy = Copy(header: Self.knowHeader, line: "", lineLimit: nil, letter: false)
        switch self {
        case .flip:
            copy.shape = .flip
            copy.insights = all
            copy.lead = Self.lead(all)
        case .digest:
            copy.shape = .digest
            copy.insights = Array(all.prefix(Self.digestMost))
            copy.row = Self.moreRow(all.count - copy.insights.count)
        default:
            let one = all[Self.lead(all)]
            copy.shape = .detailed
            copy.insights = [one]
            copy.source = "\(one.area) · \(Self.sourceLine)"
            copy.row = Self.moreRow(all.count - 1)
        }
        return copy
    }

    /// The row to You, with the real count of what the card does not show: "3 more things we noticed".
    static func moreRow(_ more: Int) -> String {
        switch more {
        case ..<1: allRow
        case 1: "1 more thing we noticed"
        default: "\(more) more things we noticed"
        }
    }

    /// A paragraph's sentences, trimmed, the empty ones left out.
    static func sentences(_ text: String) -> [String] {
        var found: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            let trimmed = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty {
                found.append(trimmed)
            }
        }
        return found
    }

    /// W1 / N24: everything noticed, one insight a paragraph, in the letter's order. Each area is read as the card's
    /// letter reads it (`FirstDayLetter.condensed`: repeats dropped, about two paragraphs an area), and a paragraph
    /// that mostly says an earlier area's again is left out. Empty when nothing has been learned.
    static func insights(_ areas: [FirstDayLearned.Area]) -> [Insight] {
        var kept: [(area: String, line: String)] = []
        for area in areas {
            for line in FirstDayLetter.condensed([area]).flatMap(\.lines) {
                let again = kept.contains { FirstDayLetter.overlap($0.line, line) >= FirstDayLetter.sameShare }
                if !again, !sentences(line).isEmpty {
                    kept.append((area.title.lowercased(with: .current), line))
                }
            }
        }
        var seen: [String: Int] = [:]
        return kept.enumerated().map { index, item in
            let shared = kept.filter { $0.area == item.area }.count > 1
            let number = seen[item.area, default: 0] + 1
            seen[item.area] = number
            return Insight(
                id: index,
                area: item.area,
                sentences: sentences(item.line).map { $0.lowercased(with: .current) },
                chip: shared ? "\(item.area) \(number)" : item.area
            )
        }
    }

    /// W1 / N24 ("a pretty detailed insight"): the insight that says the most, by the words that carry meaning in
    /// what B1 would show of it (`FirstDayLetter.words`); the earlier one when two say as much.
    static func lead(_ insights: [Insight]) -> Int {
        func weight(_ index: Int) -> Int {
            FirstDayLetter.words(insights[index].said(detailSentences)).count
        }
        return insights.indices.max { weight($0) < weight($1) || (weight($0) == weight($1) && $0 > $1) } ?? 0
    }

    static func words(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// W1 B: the one thing noticed. The letter as the card would show it (repeats dropped, `FirstDayLetter`), read
    /// sentence by sentence: the first that fits the line, or the letter's first sentence when none does. Lowercase,
    /// as the card writes. Nil when nothing has been learned.
    static func oneThing(_ areas: [FirstDayLearned.Area]) -> String? {
        var sentences: [String] = []
        for line in FirstDayLetter.condensed(areas).flatMap(\.lines) {
            line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, _, _, _ in
                let trimmed = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmed.isEmpty {
                    sentences.append(trimmed)
                }
            }
        }
        let pick = sentences.first { words($0) <= lineWords } ?? sentences.first
        return pick?.lowercased(with: .current)
    }
}
