#if DEBUG
import Foundation
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// D1 (prints are the brightest thing in dark) and W1 (the welcome card has too much text): both are switchable
/// looks behind launch flags, and today's behaviour is the default until he picks.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct D1W1LookTests {
    /// BT.601 luma, 0...255, as NOTES §2 measures brightness.
    private static func luma(_ color: Color, dark: Bool) -> Double {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return 255 * (0.299 * Double(red) + 0.587 * Double(green) + 0.114 * Double(blue))
    }

    private static let photo = V4Show(kind: .image, label: "photo", why: "why", scene: .path)
    private static let episode = V4Show(kind: .episode, label: "your episode", title: "title", why: "why", scene: .dusk)
    private static let article = V4Show(kind: .article, label: "article", title: "title", why: "why")

    // MARK: D1

    @Test func thePrintFlagDefaultsToTodayAndReadsEveryOption() {
        #expect(V4PrintLook.current == .today)
        #expect(V4PrintLook.flag == "-DemoPrint")
        #expect(V4PrintLook.allCases.map(\.rawValue) == ["today", "A", "B", "C", "D", "E"])
        #expect(V4PrintLook.read([]) == .today)
        #expect(V4PrintLook.read(["-DemoPrint"]) == .today)
        #expect(V4PrintLook.read(["-DemoPrint", "nope"]) == .today)
        #expect(V4PrintLook.read(["-DemoPrint", "today"]) == .today)
        #expect(V4PrintLook.read(["-DemoPrint", "A"]) == .mat)
        #expect(V4PrintLook.read(["-DemoPrint", "B"]) == .dimmed)
        #expect(V4PrintLook.read(["-DemoPrint", "C"]) == .edge)
        #expect(V4PrintLook.read(["-DemoPrint", "c"]) == .edge)
        // N25: 76 A with no D1 asked draws dark paper in dark (the mat); an asked D1 still wins
        #expect(V4PrintLook.read(["-DemoContainer", "A"]) == .mat)
        #expect(V4PrintLook.read(["-DemoContainer", "A", "-DemoPrint", "B"]) == .dimmed)
        #expect(V4PrintLook.read(["-DemoContainer", "today"]) == .today)
    }

    /// Today is untouched: white paper in both modes, forced light, the print's own ink, the words on the paper.
    @Test func todayIsWhitePaperForcedLight() {
        let today = V4PrintLook.today
        #expect(today.forcedLight)
        #expect(!today.topLight)
        #expect(today.paper(dark: true) == V4Look.paper)
        #expect(today.paper(dark: false) == V4Look.paper)
        #expect(!today.wordsOnPage(Self.photo))
        #expect(today.words(dark: true, onPage: false) == .init(label: V4Look.printLabel, title: V4Look.printInk, why: V4Look.printInk))
        #expect(!today.darkWell(dark: true, onPicture: false))
        #expect(Self.luma(today.paper(dark: true), dark: true) > 234, "today's paper is brighter than the dark page's text: the issue")
    }

    /// S1: in dark, every new way's paper is dimmer than the page's text (luma 234). S4: light paper does not move.
    @Test func everyNewPaperIsDimmerThanTheTextInDark() {
        let text = Self.luma(V4Look.text, dark: true)
        #expect(abs(text - 234) < 2)
        for look in V4PrintLook.allCases where look != .today {
            #expect(!look.forcedLight)
            #expect(Self.luma(look.paper(dark: true), dark: true) < text)
            #expect(look.paper(dark: false) == V4Look.paper)
        }
        #expect(abs(Self.luma(V4Look.paperDim, dark: true) - 180) < 2, "print.paper dark is #B9B4AB, luma 180")
        #expect(V4PrintLook.mat.paper(dark: true) == V4Look.raised)
        #expect(V4PrintLook.dimmed.paper(dark: true) == V4Look.paperDim)
        #expect(V4PrintLook.edge.paper(dark: true) == V4Look.paperDim)
    }

    /// A: the dark mat takes the page's text colours and a top light. B: the ink stays dark on the dimmed paper.
    @Test func theWordsFollowThePaper() {
        #expect(V4PrintLook.mat.topLight)
        #expect(V4PrintLook.mat.words(dark: true, onPage: false) == .init(label: V4Look.label, title: V4Look.text, why: V4Look.text))
        #expect(V4PrintLook.mat.words(dark: false, onPage: false) == V4PrintLook.today.words(dark: false, onPage: false))
        #expect(V4PrintLook.dimmed.words(dark: true, onPage: false) == .init(label: V4Look.printLabelDim, title: V4Look.printInk, why: V4Look.printInk))
        #expect(V4PrintLook.dimmed.words(dark: false, onPage: false) == V4PrintLook.today.words(dark: false, onPage: false))
        #expect(!V4PrintLook.dimmed.darkWell(dark: true, onPicture: false))
        #expect(V4PrintLook.mat.darkWell(dark: true, onPicture: false))
        #expect(!V4PrintLook.mat.darkWell(dark: true, onPicture: true), "a well over a picture stays white")
        #expect(!V4PrintLook.mat.darkWell(dark: false, onPicture: false))
    }

    /// C: with a picture the words sit on the page in the page's text tokens (S7); a print of only words keeps its paper.
    @Test func theThinEdgePutsTheWordsOnThePage() {
        let edge = V4PrintLook.edge
        #expect(edge.wordsOnPage(Self.photo))
        #expect(edge.wordsOnPage(Self.episode))
        #expect(!edge.wordsOnPage(Self.article))
        #expect(!V4PrintLook.mat.wordsOnPage(Self.photo))
        #expect(!V4PrintLook.dimmed.wordsOnPage(Self.photo))
        #expect(edge.words(dark: true, onPage: true) == .init(label: V4Look.label, title: V4Look.text, why: RColor.textSecondary))
        #expect(edge.words(dark: false, onPage: true) == edge.words(dark: true, onPage: true), "tokens, so both modes")
        #expect(edge.darkWell(dark: true, onPicture: false))
        // S3: the print's geometry is unchanged (F636), and the episode's small print nests its corners
        #expect(V4Look.printEdge == 6)
        #expect(V4Look.figureRadius == 10)
        #expect(V4Look.figureRadius - V4Look.printEdge == V4Look.printRadius)
        #expect(V4Look.printFrame == 5)
        #expect(V4Look.episodeEdge == 3)
        #expect(V4Look.episodeRadius - V4Look.episodeEdge == 3)
        #expect(V4Look.washTuck == 28)
        // the arrival is today's in every way
        #expect(V4Look.lineArrive == 0.4)
    }

    // MARK: W1

    private static let long = [
        "You're building your own product, a small studio's first app, and you're at the point of deciding when to stop "
            + "building and start showing it to people.",
        "You're in london for now, but the life you picture a year out has more room in it.",
    ]

    private static func areas(_ lines: [String]) -> [FirstDayLearned.Area] {
        [FirstDayLearned.Area(title: FirstDayLearned.letterTitle, lines: lines)]
    }

    @Test func theWelcomeFlagDefaultsToTodayAndReadsEveryOption() {
        #expect(WelcomeLook.current == .today)
        #expect(WelcomeLook.flag == "-DemoWelcome")
        #expect(WelcomeLook.allCases.map(\.rawValue) == ["today", "B", "C", "B1", "B2", "B3"])
        #expect(WelcomeLook.read([]) == .today)
        #expect(WelcomeLook.read(["-DemoWelcome", "A"]) == .today, "A was not asked for")
        #expect(WelcomeLook.read(["-DemoWelcome", "B"]) == .noticed)
        #expect(WelcomeLook.read(["-DemoWelcome", "C"]) == .question)
        #expect(WelcomeLook.read(["-DemoWelcome", "b"]) == .noticed)
        // W1 / N24: the three richer B's, in either case; a B that was never made is today
        #expect(WelcomeLook.read(["-DemoWelcome", "B1"]) == .detailed)
        #expect(WelcomeLook.read(["-DemoWelcome", "B2"]) == .flip)
        #expect(WelcomeLook.read(["-DemoWelcome", "B3"]) == .digest)
        #expect(WelcomeLook.read(["-DemoWelcome", "b1"]) == .detailed)
        #expect(WelcomeLook.read(["-DemoWelcome", "b2"]) == .flip)
        #expect(WelcomeLook.read(["-DemoWelcome", "b3"]) == .digest)
        #expect(WelcomeLook.read(["-DemoWelcome", "B4"]) == .today)
    }

    /// Today passes the card's own header, line and letter through, on the first day and on an empty later day.
    @Test func todayKeepsTheHeaderTheLineAndTheLetter() {
        let copy = WelcomeLook.today.copy(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, areas: Self.areas(Self.long))
        #expect(copy == .init(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, lineLimit: nil, letter: true))
        let later = WelcomeLook.today.copy(header: JournalWelcome.questionHeader, line: JournalWelcome.question, areas: [])
        #expect(later.header == JournalWelcome.questionHeader && later.line == JournalWelcome.question)
    }

    /// B: a title and one thing noticed (the letter's first sentence that fits the line), no header, no letter.
    @Test func noticedSaysOneThingTheLetterSays() {
        let short = Self.areas(["You're deciding when to stop building and start showing it. It's your own product."] + Self.long)
        let copy = WelcomeLook.noticed.copy(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, areas: short)
        #expect(copy == .init(header: nil, line: "you're deciding when to stop building and start showing it.", lineLimit: nil, letter: false))
        #expect(WelcomeLook.words(copy.line) <= WelcomeLook.lineWords)
        // a later sentence that fits is preferred to a first one that does not
        let later = Self.areas([Self.long[0] + " Sleep is the thing you keep trading away."])
        #expect(WelcomeLook.oneThing(later) == "sleep is the thing you keep trading away.")
        // none fits: the letter's first sentence, held to two lines
        let none = WelcomeLook.noticed.copy(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, areas: Self.areas(Self.long))
        #expect(none.line == Self.long[0].lowercased())
        #expect(none.lineLimit == WelcomeLook.longLineLimit)
        #expect(!none.letter && none.header == nil)
    }

    /// B falls back to C's question when nothing is learned (F658's switch); C always asks.
    @Test func nothingLearnedAsksTheOneQuestion() {
        let question = WelcomeLook.Copy(header: nil, line: WelcomeLook.questionLine, lineLimit: nil, letter: false)
        #expect(WelcomeLook.oneThing([]) == nil)
        #expect(WelcomeLook.noticed.copy(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, areas: []) == question)
        #expect(WelcomeLook.question.copy(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, areas: Self.areas(Self.long)) == question)
        #expect(WelcomeLook.questionLine == "what's taking up most of your head lately?")
        #expect(WelcomeLook.lineWords == 12)
        #expect(WelcomeLook.words(WelcomeLook.questionLine) <= WelcomeLook.lineWords)
        #expect(WelcomeLook.words(FirstDay.welcome(name: "sam") + " " + WelcomeLook.questionLine) <= WelcomeLook.lineWords)
    }

    // MARK: W1 / N24 (B1, B2, B3)

    private static let rich: [WelcomeLook] = [.detailed, .flip, .digest]

    private static func copy(_ look: WelcomeLook, _ areas: [FirstDayLearned.Area]) -> WelcomeLook.Copy {
        look.copy(header: FirstDay.recapTitle, line: FirstDay.welcomeLine, areas: areas)
    }

    /// The older looks carry none of the richer card's parts.
    @Test func theOlderLooksStayOneLine() {
        for look in [WelcomeLook.today, .noticed, .question] {
            let copy = Self.copy(look, FirstHomeScenario.firstHomeAreas.learned.areas)
            #expect(copy.shape == .line)
            #expect(copy.insights.isEmpty && copy.source == nil && copy.row == nil && copy.lead == 0)
        }
    }

    /// Nothing learned: all three ask C's question, exactly as B does.
    @Test func theRicherLooksAskTheQuestionWhenNothingIsLearned() {
        let question = WelcomeLook.Copy(header: nil, line: WelcomeLook.questionLine, lineLimit: nil, letter: false)
        #expect(WelcomeLook.insights([]).isEmpty)
        for look in Self.rich {
            #expect(Self.copy(look, []) == question)
            #expect(Self.copy(look, []) == Self.copy(.noticed, []))
            // an area with nothing in it is nothing learned
            #expect(Self.copy(look, Self.areas(["  "])) == question)
        }
    }

    /// Every insight is the letter's own words under the area's own title; repeats are dropped as the letter drops them.
    @Test func theInsightsAreOnlyWhatWasLearned() {
        let letter = WelcomeLook.insights(Self.areas(Self.long))
        #expect(letter.map(\.area) == [FirstDayLearned.letterTitle, FirstDayLearned.letterTitle])
        #expect(letter.map(\.sentences) == Self.long.map { [$0.lowercased()] })
        #expect(letter.map(\.chip) == ["who you are 1", "who you are 2"], "one area, so its chips are numbered")
        #expect(letter.map(\.id) == [0, 1])
        let again = [
            FirstDayLearned.Area(title: "Work", lines: [Self.long[0]]),
            FirstDayLearned.Area(title: "work again", lines: [Self.long[0]]),
            FirstDayLearned.Area(title: "place", lines: [Self.long[1]]),
        ]
        #expect(WelcomeLook.insights(again).map(\.chip) == ["work", "place"])
        #expect(WelcomeLook.sentences(" One. Two?  Three! ") == ["One.", "Two?", "Three!"])
        #expect(WelcomeLook.moreRow(0) == "see it all on you")
        #expect(WelcomeLook.moreRow(1) == "1 more thing we noticed")
        #expect(WelcomeLook.moreRow(3) == "3 more things we noticed")
    }

    /// B1: the header, the insight that says the most in up to three sentences, where it came from, the real count.
    @Test func detailedTellsOneInsightAndCountsTheRest() {
        let sample = FirstHomeScenario.firstHomeAreas.learned.areas
        let copy = Self.copy(.detailed, sample)
        #expect(copy.header == "here's what we know about you")
        #expect(copy.shape == .detailed && !copy.letter && copy.line.isEmpty)
        #expect(copy.insights.count == 1)
        #expect(copy.insights[0].area == "work")
        #expect(copy.insights[0].sentences.count == 3)
        #expect(copy.insights[0].said(WelcomeLook.detailSentences) == sample[0].lines[0].lowercased())
        #expect(copy.source == "work · from what you've told us")
        #expect(copy.row == "3 more things we noticed")
        // the one that says the most leads, wherever it is in the letter
        let later = [FirstDayLearned.Area(title: "place", lines: ["You're in london."]), sample[0]]
        #expect(Self.copy(.detailed, later).insights[0].area == "work")
        #expect(Self.copy(.detailed, later).row == "1 more thing we noticed")
        // one thing learned: the row still opens You, and counts nothing
        let one = Self.copy(.detailed, Self.areas([Self.long[1]]))
        #expect(one.insights.map(\.chip) == ["who you are"])
        #expect(one.row == WelcomeLook.allRow)
    }

    /// B2: every insight, a chip each, opening on the one that says the most; a sentence or two is shown.
    @Test func flipCarriesEveryInsightAsAChip() {
        let sample = FirstHomeScenario.firstHomeAreas.learned.areas
        let copy = Self.copy(.flip, sample)
        #expect(copy.header == WelcomeLook.knowHeader)
        #expect(copy.shape == .flip && copy.row == nil && copy.source == nil)
        #expect(copy.insights.map(\.chip) == ["work", "place", "rest", "people"])
        #expect(copy.insights.map(\.id) == [0, 1, 2, 3])
        #expect(copy.lead == 0)
        // two of the work paragraph's three sentences (counted on the words as written: the lowercased card text
        // does not split at "app. right")
        #expect(copy.insights[0].said(WelcomeLook.flipSentences)
            == "you're building your own product, a small studio's first app. "
            + "right now you're deciding when to stop building and start showing it to people.")
        #expect(copy.insights[2].said(WelcomeLook.flipSentences) == sample[2].lines[0].lowercased())
        #expect(Self.copy(.flip, [sample[1], sample[0]]).lead == 1)
    }

    /// B3: up to three insights in the letter's order, one sentence each, and the rest counted on the row.
    @Test func digestShowsUpToThreeAndCountsTheRest() {
        let sample = FirstHomeScenario.firstHomeAreas.learned.areas
        let copy = Self.copy(.digest, sample)
        #expect(copy.header == WelcomeLook.knowHeader)
        #expect(copy.shape == .digest && copy.source == nil)
        #expect(WelcomeLook.digestMost == 3)
        #expect(copy.insights.map(\.area) == ["work", "place", "rest"])
        #expect(copy.insights[0].said(WelcomeLook.digestSentences) == "you're building your own product, a small studio's first app.")
        #expect(copy.insights[2].said(WelcomeLook.digestSentences) == "sleep is the thing you keep trading away.")
        #expect(copy.row == "1 more thing we noticed")
        let two = Self.copy(.digest, Self.areas(Self.long))
        #expect(two.insights.count == 2 && two.row == WelcomeLook.allRow)
    }

    /// The launcher's sample for filming B opens with a sentence that fits the line.
    @Test func theNoticedSampleFitsItsLine() {
        let line = WelcomeLook.oneThing(FirstHomeScenario.firstHomeNoticed.learned.areas)
        #expect(line == "you're deciding when to stop building and start showing it.")
        #expect(FirstHomeScenario.firstHome.learned.areas.isEmpty)
    }
}
#endif
