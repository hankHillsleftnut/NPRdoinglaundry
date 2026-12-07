//
//  WelcomeLook.swift
//  W1 (6 Dec audit; 03 "Less text. One line where a paragraph is tempting. The welcome card is the warning case";
//  founder, 16 Nov, F345: "needs to be better built. It's getting in the way"): the welcome card carries a header, a
//  welcome, a sentence, a second header and a two-paragraph letter. Two shorter cards, and today's for comparison,
//  chosen only by `-DemoWelcome today|B|C` in a debug build (default today, until he picks; a release build is
//  always today). batch4-7dec/D1W1/NOTES §4, §6.
//  Every way keeps the card, its seal, its entrance and the tap to You. Only the words change.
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
        }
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
