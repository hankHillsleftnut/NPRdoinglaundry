import Foundation
@testable import Retrospect
import SwiftUI
import Testing

/// O2 (7 Dec, "One way per job"): the three text inputs behind one switch, `-DemoInput today|A|B`. B (graded 8, 7 Dec)
/// is the default; A and B both draw the one field (T1's field as built).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RInputLookTests {
    // MARK: - The flag

    @Test("with no flag the input is B, the one pill at the foot")
    func bIsTheDefault() {
        #expect(RInputLook.parse([]) == .foot)
        #expect(RInputLook.parse(["Retrospect", "-DemoTab", "you"]) == .foot)
        // the tests run without the flag, so the app under test draws B
        #expect(RInputLook.current == .foot)
        #expect(!RInputLook.today.usesOneField)
        #expect(!RInputLook.today.pinsToFoot)
    }

    @Test("today, A and B exist, and anything else is B")
    func theOptionsExist() {
        #expect(RInputLook.allCases.map(\.rawValue) == ["today", "A", "B"])
        #expect(RInputLook.flag == "-DemoInput")
        #expect(RInputLook.parse(["-DemoInput", "today"]) == .today)
        #expect(RInputLook.parse(["-DemoInput", "A"]) == .one)
        #expect(RInputLook.parse(["-DemoInput", "B"]) == .foot)
        #expect(RInputLook.parse(["-DemoInput", "a"]) == .one)
        #expect(RInputLook.parse(["-DemoInput", "b"]) == .foot)
        #expect(RInputLook.parse(["-DemoInput", "C"]) == .foot)
        // the flag with nothing after it
        #expect(RInputLook.parse(["-DemoInput"]) == .foot)
        // A: the one field in each page's own place. B: the same field, pinned to the foot
        #expect(RInputLook.one.usesOneField && !RInputLook.one.pinsToFoot)
        #expect(RInputLook.foot.usesOneField && RInputLook.foot.pinsToFoot)
    }

    // MARK: - The one field's numbers (O2 standard row 1)

    @Test("raised 56, radius 28, a 40 well 8 in, the words 20 in")
    func theFieldIsT1sField() {
        #expect(RRetroField.height == 56)
        #expect(RRetroField.radius == 28)
        #expect(RRetroField.well == 40)
        #expect(RRetroField.wellInset == 8)
        #expect(RRetroField.wordsInset == 20)
        // concentric: the well's radius plus its inset is the pill's corner
        #expect(RRetroField.well / 2 + RRetroField.wellInset == RRetroField.radius)
        #expect(RRetroField.radius == RRetroField.height / 2)
        // new words come in 50 ms after the old ones have left
        #expect(RRetroField.wordsLag == 0.05)
    }

    @Test("the mini-player rests above the pill where it shows, and nowhere else")
    func thePlayerClearsThePill() {
        #expect(ShellFootInput.playerRoom(look: .foot, pushed: false, keyboardUp: false) == ShellFootPill.room)
        #expect(ShellFootInput.playerRoom(look: .foot, pushed: true, keyboardUp: false) == 0)
        #expect(ShellFootInput.playerRoom(look: .foot, pushed: false, keyboardUp: true) == 0)
        #expect(ShellFootInput.playerRoom(look: .today, pushed: false, keyboardUp: false) == 0)
        #expect(ShellFootInput.playerRoom(look: .one, pushed: false, keyboardUp: false) == 0)
    }

    @Test("a tap outside asks the pill to lower only while it has the keyboard")
    func aTapOutsideLowers() {
        let input = ShellFootInput()
        input.lowerIfFocused()
        #expect(input.lowers == 0)
        input.focused = true
        input.lowerIfFocused()
        #expect(input.lowers == 1)
    }

    @Test("B's pill sits on the page's own frame: 24 margins, 16 above the tabs")
    func thePillLines() {
        #expect(ShellFootPill.lift == RDimension.space4)
        #expect(RDimension.spaceScreenMargin == 24)
    }

    // MARK: - One control, one Return, one way down

    @Test("the well is the mic while the field is empty and the send from the first word")
    func theWell() {
        #expect(!RRetroField.hasWords(""))
        #expect(!RRetroField.hasWords("  \n"))
        #expect(RRetroField.hasWords("slept badly again"))
        #expect(RRetroField.wellTap(text: "hello", focused: true) == .submit)
        #expect(RRetroField.wellTap(text: "hello", focused: false) == .submit)
        // empty: the mic lowers a raised keyboard (the draft is kept) and raises a lowered one
        #expect(RRetroField.wellTap(text: "", focused: true) == .lower)
        #expect(RRetroField.wellTap(text: " ", focused: true) == .lower)
        #expect(RRetroField.wellTap(text: "", focused: false) == .raise)
    }

    @Test("Return is the page's verb: send keeps the keyboard, search lowers it")
    func theReturn() {
        #expect(RRetroField.keepsKeyboard(after: .send))
        #expect(!RRetroField.keepsKeyboard(after: .search))
    }

    // MARK: - Each page keeps its own words

    @Test("the journal and You keep their words")
    func theWordsStay() {
        // the journal's placeholder is left as it is (O2's question 6 is open)
        let composer = RVoiceComposer(mode: .constant(.muted), text: .constant(""))
        #expect(JournalOneField.words == composer.placeholder)
        #expect(JournalOneField.label == composer.fieldLabel)
        #expect(YouPage.askWords == "ask anything about yourself")
        #expect(ShellFootInput.plainWords == JournalOneField.words)
    }

    @Test("the journal's composer stays wherever the journal can listen")
    func theJournalFoot() {
        #expect(!JournalOneField.replacesComposer(look: .today, voice: false))
        #expect(JournalOneField.replacesComposer(look: .one, voice: false))
        #expect(JournalOneField.replacesComposer(look: .foot, voice: false))
        #expect(!JournalOneField.replacesComposer(look: .one, voice: true))
    }

    // MARK: - B: the pill at the foot

    @Test("B's pill rests 16 above the tabs and the lit button comes in from 0.6")
    func thePillAtTheFoot() {
        #expect(ShellFootPill.lift == 16)
        #expect(ShellFootPill.room == 72)
        #expect(ShellFootPill.litFrom == 0.6)
    }

    @Test("B's pill steps out over a pushed page and while another field has the keyboard")
    func thePillStepsOut() {
        #expect(ShellFootInput.shows(pushed: false, keyboardUp: false, focused: false))
        #expect(ShellFootInput.shows(pushed: false, keyboardUp: true, focused: true))
        #expect(!ShellFootInput.shows(pushed: false, keyboardUp: true, focused: false))
        #expect(!ShellFootInput.shows(pushed: true, keyboardUp: false, focused: false))
        let input = ShellFootInput()
        #expect(input.pushed.isEmpty && input.entries.isEmpty && input.carried == nil)
        input.report(.goals, pushed: true)
        #expect(input.pushed == [.goals])
        input.report(.goals, pushed: false)
        #expect(input.pushed.isEmpty)
    }

    @Test("a page says what the pill is on it")
    func aPageWritesItsEntry() {
        let input = ShellFootInput()
        var sent: [String] = []
        input.set(ShellFootInput.Entry(
            placeholder: YouPage.askWords, label: YouPage.askWords, text: .constant(""), verb: .search, submit: { sent.append($0) }
        ), for: .you)
        #expect(input.entries[.you]?.placeholder == "ask anything about yourself")
        #expect(input.entries[.you]?.verb == .search)
        // the sessions page turns the pill into a button; no other page does
        #expect(input.entries[.you]?.opens == nil)
        input.entries[.you]?.submit("when do i sleep badly?")
        #expect(sent == ["when do i sleep badly?"])
        #expect(input.entries[.goals] == nil)
    }
}
