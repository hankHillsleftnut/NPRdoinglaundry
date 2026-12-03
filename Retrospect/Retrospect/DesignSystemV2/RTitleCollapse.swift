//
//  RTitleCollapse.swift
//  F548 (founder, 3 Dec: "Have the journal header thing also apply to the podcasts page, as well as the goals
//  page, as well as the you page."): the tab pages have no keyboard, so their title (RPageTitle, the journal's
//  F541 V1 move) steps small to the bar's centre once the content has scrolled up under the bar by about the
//  title's own height, and comes back once the page is near its top again. A two-state flip on the `sheet` spring,
//  never scrubbed per frame: the scroll is read in 8 pt steps, and the two thresholds sit apart so a page resting
//  on one doesn't flicker. The top edge follows the same value (`rPageEdges(collapse:)`).
//
import SwiftUI

enum RTitleCollapse {
    /// The scroll is read in these steps, so the page re-renders only when a step changes (the journal's 8).
    static let step = RDimension.space2
    /// Scrolled this far, the content has passed under the title by about its own height (30 at 1.1 leading, ~33),
    /// and the title steps small.
    static let collapseAt = RDimension.space10
    /// Back above this, the title comes back large: below `collapseAt`, so a page resting near one threshold
    /// doesn't flip back and forth (hysteresis).
    static let expandBelow = RDimension.space4

    /// How far the content has scrolled up under the bar, in whole steps (a pull past the top reads 0).
    static func steps(offset: CGFloat, topInset: CGFloat) -> Int {
        max(0, Int(((offset + topInset) / step).rounded(.down)))
    }

    /// The next state for a reading: past `collapseAt` it collapses, under `expandBelow` it expands, between the
    /// two it keeps what it was.
    static func collapsed(_ current: Bool, scrolled: CGFloat) -> Bool {
        if scrolled >= collapseAt { return true }
        if scrolled < expandBelow { return false }
        return current
    }
}

/// Reads the scroll view's offset in steps and flips `collapsed` on the `sheet` spring (Reduce Motion: the 140 ms
/// cross-fade RPageTitle draws), in a transaction of its own, so the title and the top edge move as one.
private struct RTitleCollapseOnScroll: ViewModifier {
    @Binding var collapsed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Int.self) { geometry in
                RTitleCollapse.steps(offset: geometry.contentOffset.y, topInset: geometry.contentInsets.top)
            } action: { _, steps in
                let next = RTitleCollapse.collapsed(collapsed, scrolled: CGFloat(steps) * RTitleCollapse.step)
                guard next != collapsed else { return }
                withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) { collapsed = next }
            }
    }
}

extension View {
    /// F548: on a tab page's scroll view, sets `collapsed` (the bar's `.title(collapsed:)` and the page's
    /// `rPageEdges(collapse:)`) as the content passes under the title, and back at the top.
    func rCollapsesTitle(_ collapsed: Binding<Bool>) -> some View {
        modifier(RTitleCollapseOnScroll(collapsed: collapsed))
    }
}
