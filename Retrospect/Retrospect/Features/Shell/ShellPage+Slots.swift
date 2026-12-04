//
//  ShellPage+Slots.swift
//  The parts of the shell that follow the finger (PERF-AUDIT-1 A1, A2; moved out of ShellPage.swift, which had
//  outgrown its length): the bar, the mini-player, the pages' feet and the drawer's foot row. Each reads the pull or
//  the drawer's turn from `ShellMotion` itself, so a frame of a swipe runs these small bodies and never the shell's.
//
import SwiftUI

// MARK: - What follows the finger (A1, A2)

/// The bar (F259, F300, F315). It reads the finger's pull for its highlight and the drawer's turn for its ride, so
/// neither runs the shell's body; the bar itself is built again only when its highlight changes.
struct ShellBarSlot: View {
    let motion: ShellMotion
    let model: ShellModel
    let turn: ShellSwipeRule.Turn
    /// F315: a tapped tab lights at once, while its page slides in.
    let tapped: RTab?
    let rides: Bool
    let bottomInset: CGFloat

    var body: some View {
        shellPerfBody("ShellBarSlot")
        // F656: every value is read on every run, never behind a condition, so the body always tracks all three
        let turning = motion.turning, drawerFoot = motion.drawerFoot, pull = motion.pull
        let foot = rides && !turning ? drawerFoot : nil
        var turn = turn
        turn.pull += pull
        // F300: the highlight is the page mostly on screen, through a swipe and its landing
        return ShellBar(model: model, shown: tapped ?? turn.shown, select: motion.selectTab, bottomInset: bottomInset)
            // F259: the bar rides the conversation page aside as the drawer opens, never over the drawer
            .scaleEffect(foot?.depth ?? 1)
            .offset(x: (foot?.offset ?? 0) * (foot?.depth ?? 1))
    }
}

/// The bar on the bottom safe area (Paper: the dock 32 above the screen edge), on the shell's canvas: the page's edge
/// reaches full canvas at the bar's top, so the two meet with no line.
private struct ShellBar: View {
    let model: ShellModel
    let shown: RTab
    let select: (RTab) -> Void
    let bottomInset: CGFloat

    var body: some View {
        shellPerfBody("ShellBar")
        return RTabBar(
            selection: Binding(get: { shown }, set: { select($0) }),
            available: model.available
        ) { tab in
            model.reselect(tab)
        }
        .padding(.bottom, max(RDimension.space0, RDimension.space3 - bottomInset))
    }
}

/// The mini-player over the pages' end (F305, F308): lifted to its rest as a swipe carries one page to the next, and
/// riding the conversation page aside with the drawer.
struct ShellPlayerSlot<Player: View>: View {
    let motion: ShellMotion
    let player: Player
    let turn: ShellSwipeRule.Turn
    /// The tab whose rest the mini-player is at.
    let rest: RTab
    /// The journal's box lifts the player (not while the keyboard is up).
    let journalLifts: Bool
    let rides: Bool
    let centreAbove: CGFloat

    var body: some View {
        shellPerfBody("ShellPlayerSlot")
        let turning = motion.turning, drawerFoot = motion.drawerFoot, pull = motion.pull
        var turn = turn
        turn.pull += pull
        // F308: how far above the bar's own gap the mini-player rests: the journal's box on the journal, nothing on
        // the other tabs, and in between while a swipe carries one page to the next
        let lift = turn.lift(rest: rest) { $0 == .journal && journalLifts ? motion.journalLift : RDimension.space0 }
        return player
            // the page's edge runs under the player's room: it floats over the dissolving content
            .padding(.bottom, RDimension.space3 + lift)
            .modifier(ShellDrawerRide(foot: rides && !turning ? drawerFoot : nil, centreAbove: centreAbove))
    }
}

/// The pages' feet in the bar's room during the drawer's turn (F259).
struct ShellFeetSlot: View {
    let motion: ShellMotion
    let barHeight: CGFloat
    let bottomInset: CGFloat

    var body: some View {
        let turning = motion.turning, drawerFoot = motion.drawerFoot
        if !turning, let foot = drawerFoot {
            Color.clear
                .frame(height: barHeight)
                .background(alignment: .top) {
                    GeometryReader { proxy in
                        ShellDrawerFootLayer(foot: foot, screenWidth: proxy.size.width)
                    }
                    .padding(.bottom, -bottomInset)
                }
                .allowsHitTesting(false)
        }
    }
}

/// F302: settings at the drawer's very bottom, in the bar's room, moving with the drawer page.
struct ShellFootRowSlot: View {
    let motion: ShellMotion
    let row: ShellDrawerFootRow
    let barHeight: CGFloat

    var body: some View {
        let turning = motion.turning, drawerFoot = motion.drawerFoot
        if !turning, let foot = drawerFoot {
            GeometryReader { proxy in
                ShellDrawerFootRowLayer(row: row, foot: foot, screenWidth: proxy.size.width)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: barHeight)
        }
    }
}
