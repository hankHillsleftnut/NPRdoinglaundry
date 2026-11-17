//
//  JournalPage+FirstDay.swift
//  The first day's rules on the journal page, apart from the view so they are tested: where the "tell us something
//  new" pointer stands (F297), when it steps aside (F276), when the welcome card is too long for it (F345), and the
//  prompts the box then types to itself (F345).
//
import SwiftUI

extension JournalPage {
    /// F297: on a first day with nothing said yet, the pointer stands over the thread's foot, just above the box,
    /// not up under the welcome card. Not while the day is loading or failed (the thread shows that instead).
    static func pointerAtTheBox(rows: Int, failed: Bool, loading: Bool) -> Bool {
        rows == 0 && !failed && !loading
    }

    /// F345 (founder, 16 Nov: "when the welcome card is this long, maybe we shouldn't have the arrow"): the card is
    /// long when the arrow and its words would not fit under it with room to spare.
    static func recapIsLong(card: CGFloat, room: CGFloat) -> Bool {
        guard card > 0, room > 0 else { return false }
        let pointer = FirstDayPointer.height + FirstDayPointer.restGap
        // the thread's own padding above and below the card, and a clear gap between the card and the arrow
        return card + 2 * RDimension.space6 + RDimension.space8 + pointer > room
    }

    /// F345: with no room for the arrow, the box itself invites the first words: it types its prompts while it is
    /// empty (it stops the moment it is focused). Only on the first day, before anything has been said.
    static func boxPrompts(firstDay: Bool, long: Bool, rows: Int) -> [String] {
        firstDay && long && rows == 0 ? FirstDay.prompts : []
    }

    /// F276: the pointer steps aside while the box has the keyboard or words in it.
    static func pointerSteps(aside composing: Bool, draft: String) -> Bool {
        composing || !draft.isEmpty
    }

    /// The pointer at the box: on a first day, with room for it under the welcome card (F345).
    static func pointerAtTheBox(rows: Int, failed: Bool, loading: Bool, firstDay: Bool, long: Bool) -> Bool {
        firstDay && !long && pointerAtTheBox(rows: rows, failed: failed, loading: loading)
    }
}
