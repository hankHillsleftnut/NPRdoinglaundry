@testable import Retrospect
import SwiftUI
import Testing

/// Change 50 (F155, F231): first home's welcome card gets the lit-blue seal, a dotted stretchy arrow points
/// to the journal box ("tell us something new"), and the first episode's card is no longer clipped.
@MainActor
struct FirstHomeSealTests {
    @Test("the pointer says what the box is for")
    func pointerLine() {
        #expect(FirstDay.pointerLine == "tell us something new")
    }

    @Test("the seal's scalloped edge stays inside its frame and follows an inset")
    func sealShape() {
        let rect = CGRect(x: 0, y: 0, width: 48, height: 48)
        let outer = RSealShape().path(in: rect).boundingRect
        let inner = RSealShape().inset(by: 4).path(in: rect).boundingRect
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(outer))
        #expect(inner.width < outer.width - 7)
    }

    @Test("the arrow reaches further as it stretches")
    func arrowStretch() {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 84)
        let rest = RStretchArrow(stretch: 0).path(in: rect).boundingRect
        let reach = RStretchArrow(stretch: 1).path(in: rect).boundingRect
        #expect(reach.maxY > rest.maxY + 15)
        #expect(reach.maxY <= rect.maxY + 0.5)
    }

    @Test("the first episode's card keeps room for its shadow and draws above the thread")
    func briefNotClipped() {
        #expect(JournalPage.briefBottomPadding == RDimension.space3)
        #expect(JournalPage.briefLayer > 0)
    }
}

/// F332 (founder, 16 Nov): the "tell us something new" arrow starts at a small circle on the words' line, curves to
/// the left and then back down, and ends in a solid filled head; it fades while you type (F276).
@MainActor
struct FirstHomePointerTests {
    private let room = CGRect(x: 0, y: 0, width: FirstDayPointer.width, height: FirstDayPointer.height)

    @Test("it starts at the circle on the right, beside the words, and ends lower and to the left")
    func mirrored() {
        for stretch in [CGFloat(0), 1] {
            let start = RStretchArrow.start(in: room)
            let tip = RStretchArrow.tip(in: room, stretch: stretch)
            #expect(start.x > room.midX, "the circle is on the words' side")
            #expect(start.y == RStretchArrow.startY, "on the words' line")
            #expect(tip.x < start.x && tip.y > start.y)
            #expect(room.insetBy(dx: -0.5, dy: -0.5).contains(tip))
        }
    }

    @Test("it curves to the left first, then comes back down: it leaves the circle level, and arrives from above")
    func curvesLeftThenDown() {
        for stretch in [CGFloat(0), 1] {
            let start = RStretchArrow.start(in: room)
            let tip = RStretchArrow.tip(in: room, stretch: stretch)
            let pulls = RStretchArrow.pulls(in: room, stretch: stretch)
            #expect(pulls.out.y == start.y && pulls.out.x < tip.x, "leaves to the left, past the tip")
            // the head's last direction: down far more than across
            #expect(tip.y - pulls.over.y > 3 * abs(tip.x - pulls.over.x))
            // the furthest left the line goes is left of where it ends: it bows out and comes back
            let xs = (0 ... 100).map { step -> CGFloat in
                let t = CGFloat(step) / 100
                let u = 1 - t
                return u * u * u * start.x + 3 * u * u * t * pulls.out.x + 3 * u * t * t * pulls.over.x + t * t * t * tip.x
            }
            let leftmost = xs.min() ?? 0
            #expect(leftmost < tip.x - 1)
            #expect(leftmost >= room.minX - 0.5, "and stays in its room")
        }
    }

    @Test("the head is one closed, filled triangle with its point at the tip")
    func solidHead() {
        let corners = RStretchArrowHead.corners(in: room, stretch: 0)
        let tip = RStretchArrow.tip(in: room, stretch: 0)
        #expect(corners.count == 3)
        #expect(corners[0] == tip)
        #expect(corners[1].y < tip.y && corners[2].y < tip.y, "the base is above the point: it points down")
        let head = RStretchArrowHead(stretch: 0).path(in: room)
        // filled: a point inside the triangle is inside the path
        let inside = CGPoint(x: (corners[0].x + corners[1].x + corners[2].x) / 3, y: (corners[0].y + corners[1].y + corners[2].y) / 3)
        #expect(head.contains(inside))
    }

    @Test("the circle sits where the line starts")
    func circleAtTheStart() {
        let dot = RStretchArrowDot().path(in: room).boundingRect
        let start = RStretchArrow.start(in: room)
        #expect(abs(dot.midX - start.x) < 0.01 && abs(dot.midY - start.y) < 0.01)
        #expect(abs(dot.width - RStretchArrow.dot) < 0.01)
        #expect(dot.maxX <= room.maxX + 0.01)
    }

    @Test("it fades while you type")
    func hidesWhileTyping() {
        #expect(FirstDayPointer.opacity(typing: true) == 0)
        #expect(FirstDayPointer.opacity(typing: false) == 1)
        #expect(JournalPage.pointerSteps(aside: true, draft: ""))
        #expect(JournalPage.pointerSteps(aside: false, draft: "hi"))
        #expect(!JournalPage.pointerSteps(aside: false, draft: ""))
    }
}

/// F331 (founder, 16 Nov: "the welcome card should have some beautiful animation that comes in"): the card rises
/// and settles, its lines follow, then the seal is stamped on. Once, on the hand-off from the first run.
@MainActor
struct FirstDayEntranceTests {
    @Test("it plays on the hand-off from the first run, once")
    func once() {
        #expect(FirstDayEntrance.plays(arrives: true, already: false))
        #expect(!FirstDayEntrance.plays(arrives: true, already: true), "a tab change or a rebuilt page: the card is already there")
        #expect(!FirstDayEntrance.plays(arrives: false, already: false), "a later launch")
        let learned = FirstDayLearned()
        #expect(!learned.welcomed)
    }

    @Test("the card comes up from a step below, faint and a little small, with no blur to recompute, and rests exactly in place")
    func poses() {
        #expect(FirstDayEntrance.pose(waiting: false, reduceMotion: false) == .rest)
        let below = FirstDayEntrance.pose(waiting: true, reduceMotion: false)
        #expect(below.offsetY > 0 && below.opacity == 0 && below.blur == 0)
        #expect(below.scale < 1 && below.scale >= 0.95, "it grows the last few percent as it lands; it never shrinks")
    }

    @Test("Reduce Motion: it only fades in where it rests")
    func reduceMotion() {
        let waiting = FirstDayEntrance.pose(waiting: true, reduceMotion: true)
        #expect(waiting.offsetY == 0 && waiting.scale == 1 && waiting.blur == 0 && waiting.opacity == 0)
        #expect(FirstDayEntrance.pose(waiting: false, reduceMotion: true) == .rest)
    }

    @Test("the lines follow the card top to bottom, and the seal is stamped after they are in")
    func order() {
        let lines = (0 ..< 3).map(FirstDayEntrance.lineDelay)
        #expect(zip(lines.dropFirst(), lines).allSatisfy { $0 > $1 })
        #expect(FirstDayEntrance.sealAfter > FirstDayEntrance.beat + (lines.last ?? 0))
        #expect(FirstDayEntrance.sealWait(entering: true) == FirstDayEntrance.sealAfter)
        #expect(FirstDayEntrance.sealWait(entering: false) == FirstDayEntrance.sealAtRest)
        #expect(FirstDayEntrance.sealAtRest < FirstDayEntrance.sealAfter)
    }
}

/// F345 (founder, 16 Nov): the welcome card is a short letter with nothing said twice; when it is long the arrow
/// goes and the box types its own prompts until it is focused.
@MainActor
struct FirstDayLetterTests {
    private let building = "You're building your own product, one meant to help people learn about themselves and figure out what they want. "
        + "You're at the point of deciding when to stop building and start getting capital."
    private let startup = "You're building a startup: a product that helps people learn about themselves and use that to work out what they "
        + "want in life. Right now you're deciding when to stop building and start raising capital."
    private let place = "You're based in San Francisco right now, but the life you picture a year out is in New York, where you want to build "
        + "a stronger community."

    @Test("a paragraph that says an earlier one again is dropped; one that says something new stays")
    func dropsNearDuplicates() {
        let areas = [FirstDayLearned.Area(title: "who you are", lines: [building, startup, place])]
        let letter = FirstDayLetter.condensed(areas)
        #expect(letter.count == 1)
        #expect(letter.first?.lines == [building, place])
        #expect(FirstDayLetter.overlap(building, startup) >= FirstDayLetter.sameShare)
        #expect(FirstDayLetter.overlap(building, place) < FirstDayLetter.sameShare)
    }

    @Test("an exact repeat is dropped across areas, a repeated sentence is dropped from a line that stays, and an emptied area goes")
    func dropsRepeatsEverywhere() {
        let days = "You run long days."
        let areas = [
            FirstDayLearned.Area(title: "work", lines: [days]),
            FirstDayLearned.Area(title: "work again", lines: [days]),
            FirstDayLearned.Area(title: "rest", lines: ["\(days) Sleep comes late and mornings start slow for you lately."]),
        ]
        let letter = FirstDayLetter.condensed(areas)
        #expect(letter.map(\.title) == ["work", "rest"])
        #expect(letter.last?.lines == ["Sleep comes late and mornings start slow for you lately."])
    }

    @Test("F345, F348: the letter is about two paragraphs: the first two that say something new; fewer come through as they are")
    func twoParagraphs() {
        let sleep = "Sleep is the thing you keep trading away, and you notice it the day after."
        let areas = [FirstDayLearned.Area(title: "who you are", lines: [building, startup, place, sleep])]
        #expect(FirstDayLetter.maxParagraphs == 2)
        #expect(FirstDayLetter.condensed(areas).flatMap(\.lines) == [building, place])
        let short = [FirstDayLearned.Area(title: "who you are", lines: [building]), FirstDayLearned.Area(title: "place", lines: [place])]
        #expect(FirstDayLetter.condensed(short) == short)
        #expect(FirstDayLetter.condensed([]).isEmpty)
    }

    @Test("the card is long when the arrow would not fit under it with room to spare; then there is no arrow")
    func longCardHidesTheArrow() {
        #expect(!JournalPage.recapIsLong(card: 150, room: 500))
        #expect(JournalPage.recapIsLong(card: 400, room: 500))
        #expect(!JournalPage.recapIsLong(card: 0, room: 500), "not measured yet")
        #expect(JournalPage.pointerAtTheBox(rows: 0, failed: false, loading: false, firstDay: true, long: false))
        #expect(!JournalPage.pointerAtTheBox(rows: 0, failed: false, loading: false, firstDay: true, long: true))
        #expect(!JournalPage.pointerAtTheBox(rows: 0, failed: false, loading: false, firstDay: false, long: false))
    }

    @Test("with no arrow the box types its prompts, on the first day, until something has been said")
    func boxPrompts() {
        #expect(JournalPage.boxPrompts(firstDay: true, long: true, rows: 0) == FirstDay.prompts)
        #expect(JournalPage.boxPrompts(firstDay: true, long: false, rows: 0).isEmpty)
        #expect(JournalPage.boxPrompts(firstDay: false, long: true, rows: 0).isEmpty)
        #expect(JournalPage.boxPrompts(firstDay: true, long: true, rows: 1).isEmpty)
        #expect(FirstDay.prompts.first == "start journaling here")
        #expect(FirstDay.prompts.count >= 4)
        #expect(FirstDay.prompts.allSatisfy { $0 == $0.lowercased() })
    }
}

/// F345, F350: the self-writing placeholder types a prompt letter by letter, holds it, deletes it and types the next;
/// smoothly: an even pace with slight variance, letters that fade as they land and leave, an eased delete quicker
/// than the typing, a caret that pulses and never switches, and nothing that jumps.
struct RTypingPromptTests {
    private let prompts = ["start journaling here", "tell us what you're thinking about"]

    @Test("F350: the writing line is one line tall, as the plain placeholder is (it stood three lines high with the caret above the words)")
    @MainActor
    func theLineIsOneLineTall() {
        let room = CGSize(width: 320, height: 1000)
        let typing = UIHostingController(rootView: RTypingPromptText(prompts: prompts, style: .textMd, color: RColor.textPlaceholder))
        let plain = UIHostingController(rootView: Text(verbatim: "start").rText(.textMd))
        let line = plain.sizeThatFits(in: room).height
        #expect(line > 0)
        #expect(typing.sizeThatFits(in: room).height <= line + 1)
    }

    @Test("it types the whole prompt, holds it, deletes it back, rests empty, then types the next, and round again")
    func loop() {
        let first = prompts[0]
        let typed = RTypingPrompt.typing(first)
        #expect(RTypingPrompt.frame(at: 0, prompts: prompts).text == "s")
        #expect(RTypingPrompt.frame(at: typed + 0.01, prompts: prompts).text == first)
        #expect(RTypingPrompt.frame(at: typed + RTypingPrompt.hold - 0.01, prompts: prompts).text == first)
        let deleting = RTypingPrompt.frame(at: typed + RTypingPrompt.hold + RTypingPrompt.deleting(first) / 2, prompts: prompts)
        #expect(deleting.text.count < first.count && !deleting.text.isEmpty)
        let rest = RTypingPrompt.frame(at: RTypingPrompt.turn(first) - 0.01, prompts: prompts)
        #expect(rest.text.isEmpty && rest.index == 0)
        let next = RTypingPrompt.frame(at: RTypingPrompt.turn(first) + RTypingPrompt.typing(prompts[1]) / 2, prompts: prompts)
        #expect(next.index == 1 && prompts[1].hasPrefix(next.text) && !next.text.isEmpty)
        let total = RTypingPrompt.turn(prompts[0]) + RTypingPrompt.turn(prompts[1])
        #expect(RTypingPrompt.frame(at: total + 0.001, prompts: prompts).text == "s")
        #expect(RTypingPrompt.turn(first) > 3, "it loops slowly")
        #expect(RTypingPrompt.frame(at: 5, prompts: []).text.isEmpty)
    }

    @Test("F350: an even pace with slight, natural variance, the same every time")
    func evenPaceWithVariance() {
        for prompt in prompts {
            let landings = RTypingPrompt.landings(prompt)
            let gaps = zip(landings, [0] + landings).map { $0 - $1 }
            #expect(gaps.count == prompt.count)
            // every beat stays near the average, and they are not all the same
            #expect(gaps.allSatisfy { $0 >= RTypingPrompt.typeStep * 0.69 && $0 <= RTypingPrompt.typeStep * 1.46 })
            #expect(Set(gaps.map { Int(($0 * 10000).rounded()) }).count > 3)
            let mean = gaps.reduce(0, +) / Double(gaps.count)
            #expect(abs(mean - RTypingPrompt.typeStep) < RTypingPrompt.typeStep * 0.2, "even on average")
            #expect(RTypingPrompt.landings(prompt) == landings, "no randomness: the same loop every time")
        }
    }

    @Test("F350: nothing pops or jumps at 120 frames a second: one letter at a time, fading in and out, the caret a smooth pulse")
    func smoothAtOneTwenty() {
        let total = RTypingPrompt.turn(prompts[0]) + RTypingPrompt.turn(prompts[1])
        var before = RTypingPrompt.frame(at: 0, prompts: prompts)
        var time = 1.0 / 120
        while time < total {
            let now = RTypingPrompt.frame(at: time, prompts: prompts)
            #expect(prompts[now.index].hasPrefix(now.text))
            if now.index == before.index {
                // typing adds one letter at a time; the eased delete never takes more than two in a frame
                #expect(abs(now.text.count - before.text.count) <= 2, "at \(time)")
                if now.text == before.text {
                    #expect(abs(now.last - before.last) < 0.5, "a letter never pops in or out, at \(time)")
                }
            }
            #expect(now.caret >= 0 && now.caret <= 1)
            #expect(abs(now.caret - before.caret) < 0.7 || now.text != before.text, "the caret never switches, at \(time)")
            before = now
            time += 1.0 / 120
        }
    }

    @Test("F350: deleting is quicker than typing, and eased at both ends")
    func softDelete() {
        for prompt in prompts {
            #expect(RTypingPrompt.deleting(prompt) < RTypingPrompt.typing(prompt))
        }
        #expect(RTypingPrompt.ease(0) == 0 && RTypingPrompt.ease(1) == 1)
        #expect(RTypingPrompt.ease(0.1) < 0.1 && RTypingPrompt.ease(0.9) > 0.9, "gentle at both ends")
        #expect(RTypingPrompt.ease(0.5) == 0.5)
        // the caret's pulse never reaches nothing, and comes back to full
        #expect(RTypingPrompt.pulse(0) == 1)
        #expect(RTypingPrompt.pulse(RTypingPrompt.blink / 2) > 0.3)
    }

    @Test("Reduce Motion: whole prompts take turns, nothing is typed")
    func still() {
        #expect(RTypingPrompt.still(at: 0, prompts: prompts) == prompts[0])
        #expect(RTypingPrompt.still(at: RTypingPrompt.hold * 2 + 0.1, prompts: prompts) == prompts[1])
        #expect(RTypingPrompt.still(at: RTypingPrompt.hold * 4 + 0.1, prompts: prompts) == prompts[0])
    }

    @Test("the field stops writing the instant it is focused, and never writes over words")
    @MainActor
    func stopsOnFocus() {
        #expect(RGrowingField.typesPrompts(prompts, empty: true, focused: false))
        #expect(!RGrowingField.typesPrompts(prompts, empty: true, focused: true))
        #expect(!RGrowingField.typesPrompts(prompts, empty: false, focused: false))
        #expect(!RGrowingField.typesPrompts([], empty: true, focused: false))
    }
}
