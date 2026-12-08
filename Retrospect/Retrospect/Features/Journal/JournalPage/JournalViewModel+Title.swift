//
//  JournalViewModel+Title.swift
//  F541 V1: when the journal's title steps small. Split out of `JournalViewModel` only for size.
//
import Foundation

extension JournalViewModel {
    /// F541 V1: the title steps small to the bar's centre when the box takes focus and stays small while a draft
    /// is in the box, focused or not (F503); it comes back once the box is empty and unfocused (after a send, or
    /// cleared). The box's own focus, not the keyboard: a search in the drawer or a field in a sheet never moves it,
    /// and a hardware keyboard does. Scrolling never changes it: that is the brief card's `collapsed`.
    var titleCollapsed: Bool {
        Self.titleCollapsed(focused: boxFocused, draft: draft)
    }

    /// A draft of only spaces still counts: the box shows its send for it too (`RVoiceComposer.cornerTap`).
    static func titleCollapsed(focused: Bool, draft: String) -> Bool {
        focused || !draft.isEmpty
    }
}
