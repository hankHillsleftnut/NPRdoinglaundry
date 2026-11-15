//
//  AnswerText.swift
//  V2.you · how an answer's words and its source numbers are set (change 21, F100; Paper "5 · You and
//  search", frame 2). A number is a footnote mark: it comes after the full stop, a small gap before it,
//  a space after it, as a small raised figure in the accent's text colour. It never touches the next
//  word, and the gap before it does not break, so a number never starts a line by itself.
//  - A number in the middle of a sentence ("after days you run¹, and…") moves past the punctuation
//    that follows it: "after days you run, ¹ and…".
//  - Two sentences with no number between them are set a space apart (they used to run together).
//  - The figure is the label face (Geist 12 medium, `labelMedium`), not a unicode superscript: the
//    reading faces don't all draw those, and a fallback face showed.
//  Pure: `pieces` and `plain` are tested without rendering.
//
import SwiftUI

enum AnswerText {
    enum Piece: Equatable {
        case words(String)
        /// The source numbers set after the words before them, in the order given.
        case cites([Int])
    }

    /// Before a number (and between two numbers): a space that does not break.
    static let gap = "\u{00A0}"
    /// Punctuation that closes what was just said; a number waits until after it.
    private static let closing: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "\"", "'", "”", "’", "…"]

    /// The runs as words and numbers: every number after the punctuation that follows its words.
    static func pieces(_ runs: [Flows.Cited]) -> [Piece] {
        var pieces: [Piece] = []
        var words = ""
        var waiting: [Int] = []
        func flush() {
            if !words.isEmpty {
                pieces.append(.words(words))
                words = ""
            }
            if !waiting.isEmpty {
                pieces.append(.cites(waiting))
                waiting = []
            }
        }
        for run in runs {
            var text = Substring(run.text)
            if !waiting.isEmpty {
                // "…you run" [1] ", and…": the comma belongs with the words before the number
                let hoisted = text.prefix { closing.contains($0) }
                words += hoisted
                text = text.dropFirst(hoisted.count)
                if text.contains(where: { !$0.isWhitespace }) {
                    flush()
                }
            }
            let trimmed = text.drop { $0.isWhitespace }
            if !trimmed.isEmpty {
                let joins = words.isEmpty || words.last?.isWhitespace == true || trimmed.first.map(closing.contains) == true
                words += (joins ? "" : " ") + trimmed
            }
            for number in run.sources where !waiting.contains(number) {
                waiting.append(number)
            }
        }
        flush()
        return pieces.map { piece in
            if case let .words(text) = piece {
                return .words(text.trimmingCharacters(in: .whitespaces))
            }
            return piece
        }
    }

    /// The numbers of one mark as they are written: "1" or "1, 4" (a comma, so 1 and 4 never read as
    /// 14; no break between them).
    static func figures(_ numbers: [Int]) -> String {
        numbers.map(String.init).joined(separator: "," + gap)
    }

    /// The text as plain characters: "…on 14 March.<gap>8 A later note…".
    static func plain(_ runs: [Flows.Cited]) -> String {
        var text = ""
        for piece in pieces(runs) {
            switch piece {
            case let .words(words): text += (text.isEmpty ? "" : " ") + words
            case let .cites(numbers): text += gap + figures(numbers)
            }
        }
        return text
    }

    /// How far a figure is lifted, as a share of the reading size: its top meets the capitals'.
    static let lift: CGFloat = 0.3 // literal-ok: a proportion of the type size, not a size

    /// The text as it is drawn: the words in the reading face the `Text` is given, each mark in the
    /// label face and `accent.text`, lifted by `lift` × `readingSize` (already scaled for Dynamic Type).
    static func attributed(_ runs: [Flows.Cited], readingSize: CGFloat) -> AttributedString {
        var text = AttributedString()
        for piece in pieces(runs) {
            switch piece {
            case let .words(words):
                text += AttributedString((text.characters.isEmpty ? "" : " ") + words)
            case let .cites(numbers):
                var mark = AttributedString(gap + figures(numbers))
                mark.font = RTextStyle.labelMedium.font
                mark.foregroundColor = RColor.accentText
                mark.baselineOffset = lift * readingSize
                text += mark
            }
        }
        return text
    }

    /// What VoiceOver reads: "…on 2024-02-09, source 8. a later note…, sources 1 and 4." The number is
    /// said before the punctuation it is drawn after, so the pause falls where the sentence ends.
    static func spoken(_ runs: [Flows.Cited]) -> String {
        var text = ""
        var close = ""
        for piece in pieces(runs) {
            switch piece {
            case let .words(words):
                let tail = words.reversed().prefix { closing.contains($0) }.count
                text += close + (text.isEmpty ? "" : " ") + words.dropLast(tail)
                close = String(words.suffix(tail))
            case let .cites(numbers):
                let list = numbers.map(String.init).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
                text += ", \(numbers.count == 1 ? "source" : "sources") \(list)"
            }
        }
        return text + close
    }
}
