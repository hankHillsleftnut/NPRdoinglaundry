//
//  ShellDrawerFoot.swift
//  F259 (founder, on the B3-L1 turn): the tab bar must never be drawn over the journals drawer. The drawer
//  covers the full height, as the Claude and ChatGPT side lists do; the tab bar belongs to the conversation
//  page and slides aside with it, under the gutter, following the finger, and comes back with it on close.
//  The journal sits in a NavigationStack that clips what it holds at the bar's top (f194), so the shell
//  draws the two pages' feet in the bar's own room, from where the drawer says the pages are
//  (`\.shellDrawerFoot`): the desk (`background.gutter`), the drawer page's foot on background.underlay,
//  and the conversation page's foot on the canvas carrying the bar, all at the turn's depth about the
//  screen's centre, so they meet the pages above them edge to edge. Corners at the screen's foot are the
//  display's own.
//
import SwiftUI

/// Where the journal's two pages are during the drawer's turn, in screen points (`DrawerHost`).
struct ShellDrawerFoot: Equatable {
    /// The conversation page's leading edge before the depth (0 closed, `travel` open).
    var offset: CGFloat
    /// How far it goes when open.
    var travel: CGFloat
    /// The turn's depth (1 at rest).
    var depth: CGFloat
    /// The display corner, on screen.
    var corner: CGFloat

    /// A page's span after the depth, which scales about the screen's centre (`width / 2`).
    static func span(from start: CGFloat, width pageWidth: CGFloat, screenWidth: CGFloat, depth: CGFloat) -> ClosedRange<CGFloat> {
        let centre = screenWidth / 2
        let lead = centre + (start - centre) * depth
        return lead ... lead + pageWidth * depth
    }
}

extension EnvironmentValues {
    /// The drawer's word to the shell while its pages turn; nil when they are flat and closed. Outside the shell: nothing.
    @Entry var shellDrawerFoot: (ShellDrawerFoot?) -> Void = { _ in }
}

/// The two pages' feet in the bar's room, beneath the pages and the bar (the bar rides the conversation page's
/// foot). Never over the pages: the journal box's shadow falls past the page's end onto them (f281).
struct ShellDrawerFootLayer: View {
    let foot: ShellDrawerFoot
    let screenWidth: CGFloat

    var body: some View {
        let drawer = ShellDrawerFoot.span(
            from: foot.offset - foot.travel, width: max(foot.travel - DrawerTurn.gap, RDimension.space0),
            screenWidth: screenWidth, depth: foot.depth
        )
        let page = ShellDrawerFoot.span(from: foot.offset, width: screenWidth, screenWidth: screenWidth, depth: foot.depth)
        let shape = RShape.bottom(foot.corner)
        ZStack(alignment: .topLeading) {
            RColor.backgroundGutter
            shape.fill(RColor.backgroundUnderlay)
                .frame(width: drawer.upperBound - drawer.lowerBound)
                .offset(x: drawer.lowerBound)
            shape.fill(RColor.backgroundCanvas)
                .frame(width: page.upperBound - page.lowerBound)
                .offset(x: page.lowerBound)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
