//
//  JournalPage+Header.swift
//  F541 V1 (founder's pick, 3 Dec): the journal's title steps small to the bar's centre when the box takes focus,
//  stays small while a draft is kept, and comes back once the box is empty and unfocused. The top edge is the same
//  either way (F553): the thread passes under the title, softened, whether the word is large or small (F258).
//
//  HD title A (N4.8, 7 Dec): the title moves on its own spring (motion.spring.titleFollow, 0.38 · 1.0, critically
//  damped), starting on the keyboard's first frame both ways. Measured on the simulator before this change: going
//  small after a warm focus already started one frame after the keyboard; on the way back the title waited about
//  130 ms for the box to report it had lost focus, then jumped. It now leaves when the keyboard says it is leaving.
//  The first focus after launch still holds about 70 ms mid-move: the page's own work as the keyboard comes up
//  (the brief docking, the thread re-measured). Loading the keyboard early did not remove it and jolted the page,
//  so it was dropped; that work is its own fix (HD NOTES, C2).
//
import SwiftUI
import UIKit

/// Carries the model's `titleCollapsed` into the drawn state on `titleFollow`, in a transaction of its own, so the
/// title and the top edge move as one with the keyboard and nothing else on the page is animated by it. When the
/// box's keyboard starts to leave with nothing written, the title starts back with it, not after the focus report.
/// The keyboard is read from the page model's `composing` (one observer for the page, change 55). If the box keeps
/// its focus after its keyboard left (a hardware keyboard, the app in the background, a sheet over it), the title
/// follows the model again as soon as the keyboard returns, the focus moves or a word is written.
/// Reduce Motion: a quick cross-fade (RPageTitle draws it), no travel.
struct JournalHeaderFollow: ViewModifier {
    let target: Bool
    /// The box's own field has focus (another field's keyboard never moves the title).
    let focused: Bool
    let draftEmpty: Bool
    /// The page model's `composing`: a keyboard is up (keyboardWillShow) or has started to leave (keyboardWillHide).
    let keyboardUp: Bool
    @Binding var drawn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The box's keyboard left with nothing written while the box kept its focus: the title is large until the
    /// keyboard comes back, the focus moves or a word is written.
    @State private var keyboardGone = false

    func body(content: Content) -> some View {
        content
            .onAppear { drawn = Self.wanted(target: target, keyboardGone: keyboardGone) }
            .onChange(of: keyboardUp) { _, up in
                keyboardGone = Self.latch(on: up ? .keyboardShown : .keyboardLeaving, focused: focused, draftEmpty: draftEmpty)
            }
            .onChange(of: focused) { keyboardGone = Self.latch(on: .focusMoved, focused: focused, draftEmpty: draftEmpty) }
            .onChange(of: draftEmpty) { keyboardGone = Self.latch(on: .draftChanged, focused: focused, draftEmpty: draftEmpty) }
            .onChange(of: Self.wanted(target: target, keyboardGone: keyboardGone)) { _, now in move(to: now) }
    }

    /// What happened to the box: the decision below is pure, so tests pin it.
    enum Event: Equatable {
        case keyboardShown
        case keyboardLeaving
        case focusMoved
        case draftChanged
    }

    /// Whether the title holds large for a keyboard that left while the box kept its focus. Only the box's own
    /// keyboard leaving with nothing written sets it; anything that re-syncs the title with the model clears it.
    static func latch(on event: Event, focused: Bool, draftEmpty: Bool) -> Bool {
        switch event {
        case .keyboardLeaving:
            onKeyboardLeaving(focused: focused, draftEmpty: draftEmpty) == false
        case .keyboardShown, .focusMoved, .draftChanged:
            false
        }
    }

    /// Where the title is drawn: the model's state, or large while the box's keyboard is gone.
    static func wanted(target: Bool, keyboardGone: Bool) -> Bool {
        keyboardGone ? false : target
    }

    /// What the title does when a keyboard starts to leave: back to large if it was the box's and nothing is
    /// written; nil leaves it where it is (a kept draft, another field's keyboard).
    static func onKeyboardLeaving(focused: Bool, draftEmpty: Bool) -> Bool? {
        focused && draftEmpty ? false : nil
    }

    private func move(to now: Bool) {
        guard drawn != now else { return }
        withAnimation(RMotion.gated(RMotion.titleFollow, reduceMotion: reduceMotion)) { drawn = now }
    }
}
