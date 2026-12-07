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
/// Reduce Motion: a quick cross-fade (RPageTitle draws it), no travel.
struct JournalHeaderFollow: ViewModifier {
    let target: Bool
    /// The box's own field has focus (another field's keyboard never moves the title).
    let focused: Bool
    let draftEmpty: Bool
    @Binding var drawn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onAppear { drawn = target }
            .onChange(of: target) { _, now in move(to: now) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                if let now = Self.onKeyboardLeaving(focused: focused, draftEmpty: draftEmpty) {
                    move(to: now)
                }
            }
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
