import CoreGraphics
@testable import Retrospect
import Testing

/// O1 (7 Dec): one guess card in three places. A (the dashed guess) was graded 8 and is the default; Debug can
/// still ask for today or B with `-DemoGuess`. These hold the flag, the options and the numbers (batch4-7dec/O §4).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RGuessOneTests {
    @Test("no flag, or a value it doesn't know: A, the dashed guess (graded 8, N28)")
    func aIsTheDefault() {
        #expect(RGuessLook.read([]) == .dashed)
        #expect(RGuessLook.read(["Retro", "-DemoGuess"]) == .dashed)
        #expect(RGuessLook.read(["-DemoGuess", "C"]) == .dashed)
        #expect(RGuessLook.read(["-DemoGuess", "today"]) == .today)
        #expect(!RGuessLook.today.isOne)
        // the test host is launched without the flag
        #expect(RGuessLook.current == .dashed)
    }

    @Test("the options: A the dashed guess, B the paper card, either case")
    func theOptionsExist() {
        #expect(RGuessLook.allCases == [.today, .dashed, .paper])
        #expect(RGuessLook.flag == "-DemoGuess")
        #expect(RGuessLook.read(["-DemoGuess", "A"]) == .dashed)
        #expect(RGuessLook.read(["-DemoGuess", "a"]) == .dashed)
        #expect(RGuessLook.read(["-DemoTab", "goals", "-DemoGuess", "B"]) == .paper)
        #expect(RGuessLook.dashed.isOne)
        #expect(RGuessLook.paper.isOne)
    }

    @Test("one anatomy: 16 / 20 padding, 12 to the answers, a 22 line, 102 tall for one line and 82 kept")
    func theAnatomy() {
        #expect(RGuessRule.padV == 16)
        #expect(RGuessRule.padH == 20)
        #expect(RGuessRule.gap == 12)
        #expect(RGuessRule.pair == 8)
        #expect(RGuessRule.askLine == 22)
        // the DS's medium pill is 36 (the prototype drew 34, so 100)
        let offered = RGuessRule.padV + RGuessRule.askLine + RGuessRule.gap + RDimension.sizeControlMedium + RGuessRule.padV
        #expect(offered == 102)
        #expect(RDimension.radiusCard == 20)
    }

    @Test("the motion: 140 swap after 50, a 280 dash close, the step back to 0.55, the throw's numbers")
    func theMotionNumbers() {
        #expect(RNumber.motionDurationFast == 0.14)
        #expect(RGuessRule.swapPause == 0.05)
        #expect(RGuessRule.dashClose == 0.28)
        #expect(RNumber.opacityDeclined == 0.55)
        #expect(RGuessRule.foldBlur == 8)
        #expect(RGuessRule.snapPress == 0.98)
        #expect(RGuessRule.lift == 1.01)
        #expect(RGuessRule.fall == 420)
        #expect(RGuessRule.drift == 36)
        #expect(RGuessRule.lean == 7)
        #expect(RGuessRule.fold == 0.62)
        #expect(RGuessRule.hold == 0.25)
        #expect(RGuessRule.commit == 140)
        #expect(RGuessRule.projection == 0.166)
        // the springs it borrows: sheet 0.40 · 0.86, sheetDismiss 0.32 · 0.90, the throw 0.55 · 0.84 and 0.38 · 1.0
        #expect(RNumber.motionSpringSheetResponse == 0.4)
        #expect(RNumber.motionSpringSheetDismissResponse == 0.32)
        #expect(RNumber.motionSpringThrowFlightResponse == 0.55)
        #expect(RNumber.motionSpringThrowFlightDamping == 0.84)
    }

    @Test("A: the dash and its gap always span one pair, and the gap closes to nothing")
    func theDashCloses() {
        let open = RGuessDashEdge.pattern(unit: 4, close: 0)
        #expect(open.dash == 4)
        #expect(open.gap == 4)
        let half = RGuessDashEdge.pattern(unit: 4, close: 0.5)
        #expect(half.dash + half.gap == 8)
        #expect(half.gap == 2)
        let shut = RGuessDashEdge.pattern(unit: 4, close: 1)
        #expect(shut.gap == 0)
        // a spring's overshoot never opens it again or runs past a pair
        #expect(RGuessDashEdge.pattern(unit: 4, close: 1.2).gap == 0)
        #expect(RGuessDashEdge.pattern(unit: 4, close: -0.2).gap == 4)
    }

    @Test("B: a thrown card shows whole for 180 pt, then fades over the next 200")
    func theThrowFades() {
        #expect(RGuessFlight.shows(fall: 0) == 1)
        #expect(RGuessFlight.shows(fall: 180) == 1)
        #expect(abs(RGuessFlight.shows(fall: 280) - 0.5) < 0.001)
        #expect(RGuessFlight.shows(fall: 380) == 0)
        #expect(RGuessFlight.shows(fall: 440) == 0)
    }

    @Test("B, held: let go past 140 pt (with 0.166 s of speed) going down and it is thrown; short, up or level, it isn't")
    func theHeldThrowCommits() {
        #expect(RGuessRule.commits(translation: CGSize(width: 60, height: 140), velocity: .zero))
        #expect(!RGuessRule.commits(translation: CGSize(width: 10, height: 60), velocity: .zero))
        // a short carry, flicked down
        #expect(RGuessRule.commits(translation: CGSize(width: 0, height: 40), velocity: CGSize(width: 0, height: 900)))
        // never up
        #expect(!RGuessRule.commits(translation: CGSize(width: 0, height: -200), velocity: .zero))
        #expect(abs(RGuessRule.carriedLean(CGSize(width: 60, height: 140)) - 5.2) < 0.001)
        #expect(RGuessRule.carriedLean(.zero) == 0)
    }

    @Test("what a phase means to the card: kept, declined, or still answerable")
    func thePhases() {
        #expect(RGuessOne.isKept(.confirmed))
        #expect(RGuessOne.isKept(.savedOnPhone(.yes)))
        #expect(!RGuessOne.isKept(.savedOnPhone(.no)))
        #expect(RGuessOne.isDeclined(.declined))
        #expect(RGuessOne.isDeclined(.savedOnPhone(.no)))
        #expect(RGuessOne.canAnswer(.offered))
        #expect(RGuessOne.canAnswer(.failed))
        #expect(!RGuessOne.canAnswer(.pending(.yes)))
        #expect(!RGuessOne.canAnswer(.confirmed))
    }

    @Test("VoiceOver reads a guess as a guess and a kept one as kept")
    func theCardReads() {
        func card(_ phase: RGuessCard.Phase) -> RGuessOne {
            RGuessOne(look: .dashed, question: "is that a goal?", kept: "kept · added to your goals", phase: phase, answer: { _ in true }, leave: {})
        }
        #expect(card(.offered).accessibilityText == "a guess: is that a goal?")
        #expect(card(.failed).accessibilityText == "a guess: is that a goal? couldn't save that, try again.")
        #expect(card(.confirmed).accessibilityText == "kept, added to your goals: is that a goal?")
    }

    @Test("journal: today keeps every guess; A and B drop one that left, or was declined before the page opened")
    func theJournalGuessLeaves() {
        let offered = JournalViewModel.Item.guess(SampleJournalContent.guess(.offered))
        let declined = JournalViewModel.Item.guess(SampleJournalContent.guess(.declined))
        let id = SampleJournalContent.guess(.offered).id
        var visit = JournalGuessVisit()
        #expect(!visit.gone(declined, look: .today))
        #expect(!JournalGuessVisit.holdsOne(offered, look: .today))
        #expect(JournalGuessVisit.holdsOne(offered, look: .dashed))
        #expect(!visit.gone(offered, look: .dashed))
        // declined on an earlier visit: it never shows
        #expect(visit.gone(declined, look: .paper))
        // declined just now: it stays until its card has folded or been thrown
        visit.answeredHere.insert(id)
        #expect(!visit.gone(declined, look: .dashed))
        visit.left.insert(id)
        #expect(visit.gone(declined, look: .dashed))
        #expect(!visit.gone(declined, look: .today))
        // the "not quite" was taken back: it comes back offered and shows again
        #expect(!visit.gone(offered, look: .dashed))
    }

    @Test("a kept card whose yes was taken back shows its answers again")
    func aTakenBackYesComesBack() {
        #expect(RGuessOne.takesBackKept(showing: true, phase: .offered))
        #expect(RGuessOne.takesBackKept(showing: true, phase: .failed))
        #expect(!RGuessOne.takesBackKept(showing: false, phase: .offered))
        #expect(!RGuessOne.takesBackKept(showing: true, phase: .confirmed))
    }

    @Test("goals: an answered guess stays for the visit (kept), leaves once its card has gone, and a new guess shows")
    func theGoalsGuessIsHeld() {
        let guess = GoalGuess(id: "g1", label: "a guess · a goal?", question: "is that a goal?")
        let other = GoalGuess(id: "g2", label: "a guess · a goal?", question: "and this?")
        #expect(GoalGuessOne.shown(guess: nil, answered: nil) == nil)
        #expect(GoalGuessOne.shown(guess: guess, answered: nil)?.guess == guess)
        #expect(GoalGuessOne.phase(nil) == .offered)

        let yes = GoalGuessOne.Answered(guess: guess, accepted: true)
        // the model has dropped it; the page still shows it, kept
        #expect(GoalGuessOne.shown(guess: nil, answered: yes)?.guess == guess)
        #expect(GoalGuessOne.phase(yes) == .confirmed)

        var no = GoalGuessOne.Answered(guess: guess, accepted: false)
        #expect(GoalGuessOne.phase(no) == .declined)
        #expect(GoalGuessOne.shown(guess: guess, answered: no)?.guess == guess)
        no.left = true
        #expect(GoalGuessOne.shown(guess: nil, answered: no) == nil)
        // a different guess from the model is a new card
        #expect(GoalGuessOne.shown(guess: other, answered: no)?.guess == other)
        #expect(GoalGuessOne.shown(guess: other, answered: no)?.answered == nil)
    }
}
