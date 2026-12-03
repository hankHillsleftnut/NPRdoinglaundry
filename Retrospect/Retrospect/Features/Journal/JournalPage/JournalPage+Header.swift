//
//  JournalPage+Header.swift
//  F541 V1 (founder's pick, 3 Dec): the journal's title steps small to the bar's centre when the box takes focus,
//  stays small while a draft is kept, and comes back once the box is empty and unfocused. The top edge follows the
//  same value (`rPageEdges(collapse:)`): a shorter band, near-solid to just under the bar, so the small word sits on
//  the veil and the thread passes under it (F258).
//
import SwiftUI

/// Carries the model's `titleCollapsed` into the drawn state on the `sheet` spring, in a transaction of its own, so
/// the title and the top edge move as one with the keyboard and nothing else on the page is animated by it. Reduce
/// Motion: a quick cross-fade (RJournalTitle draws it), no travel.
struct JournalHeaderFollow: ViewModifier {
    let target: Bool
    @Binding var drawn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onAppear { drawn = target }
            .onChange(of: target) { _, now in
                withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) { drawn = now }
            }
    }
}
