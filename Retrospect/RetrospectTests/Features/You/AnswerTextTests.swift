import Foundation
@testable import Retrospect
import SwiftUI
import Testing

/// Change 21 (F100): a source number sits after the full stop with a gap, never against the next word.
@Suite(.timeLimit(.minutes(1)))
struct AnswerTextTests {
    /// The shape of the reported case (a date, a full stop, an 8, then "A later…"), with made-up words.
    static let jammed: [Flows.Cited] = [
        .init("You signed the studio lease on 2025-03-14.", sources: [8]),
        .init("A later note says the work ran through the spring.", sources: [1, 4]),
        .init("Nothing after May mentions it."),
        .init("Your packing list has it too.", sources: [12]),
    ]

    @Test("a number has a no-break gap before it and a space or the end after it; no letter touches one")
    func neverJammed() {
        let text = AnswerText.plain(Self.jammed)
        #expect(text == "You signed the studio lease on 2025-03-14.\u{00A0}8 A later note says the work ran through the spring.\u{00A0}1,\u{00A0}4 "
            + "Nothing after May mentions it. Your packing list has it too.\u{00A0}12")
        #expect(!text.contains("⁸"))
        #expect(text.firstMatch(of: /[0-9]\p{L}/) == nil)
        // every mark: gap, digits, then a plain space or the end
        for mark in text.matches(of: /\u{00A0}([0-9]+)(.?)/) where !mark.output.2.isEmpty {
            #expect(mark.output.2 == " " || mark.output.2 == ",")
        }
        // the gap is always after closing punctuation or another number, never after a letter
        for gap in text.matches(of: /(.)\u{00A0}/) {
            #expect(!gap.output.1.first!.isLetter)
        }
        // two numbers never read as one: "1, 4", not "14"
        #expect(text.contains("1,\u{00A0}4"))
    }

    @Test("a number in the middle of a sentence moves past the punctuation that follows it")
    func afterPunctuation() {
        #expect(AnswerText.pieces(SampleYou.sleepAnswer.headline) == [
            .words("after days you run,"), .cites([1]), .words("and when work stops before 9."), .cites([2]),
        ])
        #expect(AnswerText.pieces([.init("it helped", source: 3), .init(".\" she said")]) == [.words("it helped.\""), .cites([3]), .words("she said")])
    }

    @Test("sentences with no number between them are a space apart; a repeated number is written once")
    func joins() {
        #expect(AnswerText.plain([.init("One."), .init("Two."), .init(" Three.")]) == "One. Two. Three.")
        #expect(AnswerText.plain([.init("One.", sources: [2, 2, 3])]) == "One.\u{00A0}2,\u{00A0}3")
        #expect(AnswerText.plain([]).isEmpty)
        #expect(AnswerText.plain([.init("", sources: [1])]) == "\u{00A0}1")
    }

    @Test("drawn: the words keep the reading face; each mark is the label face in accent.text, lifted with the size")
    func drawn() {
        let text = AnswerText.attributed(Self.jammed, readingSize: 20)
        #expect(String(text.characters) == AnswerText.plain(Self.jammed))
        var marks = 0
        for run in text.runs {
            let characters = String(text[run.range].characters)
            if characters.hasPrefix("\u{00A0}") {
                marks += 1
                #expect(run.foregroundColor == RColor.accentText)
                #expect(run.baselineOffset == AnswerText.lift * 20)
                #expect(run.font != nil)
            } else {
                #expect(run.foregroundColor == nil)
                #expect(run.font == nil)
                #expect(run.baselineOffset == nil)
            }
        }
        #expect(marks == 3)
        #expect(AnswerText.attributed(Self.jammed, readingSize: 40).runs.contains { $0.baselineOffset == AnswerText.lift * 40 })
    }

    @Test("VoiceOver: the number is said before the full stop, two as 'sources 1 and 4'")
    func spoken() {
        #expect(AnswerText.spoken(Self.jammed) == "You signed the studio lease on 2025-03-14, source 8. A later note says the work ran through the spring, sources 1 and 4. "
            + "Nothing after May mentions it. Your packing list has it too, source 12.")
    }
}
