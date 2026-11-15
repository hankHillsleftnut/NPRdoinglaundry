//
//  YouTab.swift
//  V2.you · YO-1 and YO-2: what the tab page shows at rest (the question waiting for you) and what asking
//  gives back (Paper c:answer/found 1G9Y-0, c:answer/abstained K24-0, c:source-result 1G9P-0).
//  Pure values; the sample answers today.
//
import Foundation

extension Flows {
    /// YO-1 at rest: the one question Retro is waiting on, if any ("one question waiting · about sam").
    struct YouAtRest: Hashable, Sendable {
        /// "about sam"; nil hides the row.
        let questionAbout: String?
        var sources: [SourceSummary] = []
    }

    struct SourceSummary: Hashable, Sendable {
        let name: String
        let status: Backend.You.SourceStatus
    }

    enum SourceOpen: Hashable, Sendable {
        case entry(id: String)
        case source(kind: String, id: String)
        case node(NodeRef)
    }

    /// A run of an answer's words, with the source numbers it rests on ("after days you run" + 1).
    struct Cited: Hashable, Sendable {
        let text: String
        /// 1-based source numbers, drawn as small raised figures after the text (`AnswerText`).
        let sources: [Int]

        init(_ text: String, source: Int? = nil) {
            self.text = text
            sources = source.map { [$0] } ?? []
        }

        init(_ text: String, sources: [Int]) {
            self.text = text
            self.sources = sources
        }
    }

    /// One source under an answer (c:source-result/rest; changes 17 and 22): its name, what kind of
    /// thing it is and when, and, once the answer has used it, the number the answer cites it by.
    struct SourceResult: Identifiable, Hashable, Sendable {
        /// The same for a source however it was found ("entry:<id>"), so a row found while searching
        /// is the same row when the answer lands.
        let id: String
        /// 1-based, the number the answer cites; nil: found (and read), but the answer does not rest on it.
        let number: Int?
        /// The source's name: a document's title, or the first line that says something (your own
        /// words in quotes). Never empty, never "unknown".
        let title: String
        /// "doc · mar 2024"
        let meta: String
        /// The kind's glyph, shown in the row's well until the row has a number.
        let symbol: String
        /// It only backs the guess line, so "only what's certain" hides it.
        let backsGuessOnly: Bool
        /// The source's page (YO-3), when one is drawn; nil: the row opens nothing yet (YO-D7).
        let open: SourceOpen?

        init(id: String, number: Int?, title: String, meta: String, symbol: String = "doc.text", backsGuessOnly: Bool = false, open: SourceOpen? = nil) {
            self.id = id
            self.number = number
            self.title = title
            self.meta = meta
            self.symbol = symbol
            self.backsGuessOnly = backsGuessOnly
            self.open = open
        }
    }

    enum AbstainReason: String, Hashable, Sendable {
        case nothingFound, notAnswered, couldNotWrite, ownWordsOnly, unknown

        /// Provisional K24-0 copy for the founder's next batch.
        var words: String {
            switch self {
            case .nothingFound: "answers about you appear here, drawn from what you share. try writing or talking about what's on your mind."
            case .notAnswered: "the closest:"
            case .couldNotWrite, .ownWordsOnly, .unknown: "retro couldn't put that into words. try asking another way."
            }
        }
    }

    /// What asking about yourself gives back (YO-2).
    struct Answer: Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            /// Something was found: the answer, maybe a guess, and its sources.
            case found
            /// Nothing answers it: Retro says so and offers the closest thing, never a guess.
            case abstained
        }

        let kind: Kind
        /// The headline, in the inky face.
        let headline: [Cited]
        /// "a guess: …" (found) or "the closest: …" (abstained), in body/secondary.
        let secondLine: [Cited]?
        /// The second line is a guess, which "only what's certain" hides.
        let secondLineIsGuess: Bool
        let sources: [SourceResult]
        var abstainReason: AbstainReason?
    }
}
