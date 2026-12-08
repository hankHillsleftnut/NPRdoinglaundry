//
//  GoalsPage.swift
//  V2.goals · GL-1 goals (Paper 1FZO-0, slot 16I1-0). The tab page: the title bar (RTopBar `.title`,
//  "goals"), then one scrolling column 24 from the edges, 12 under the bar, 16 between: Retro's guess
//  first ("questions lead"), the goals, and the quiet ended row. The column fades into the progressive
//  blur above the tab bar (1G0A-0 / 1G09-0: RProgressBlur `.tabEdge`). The tab bar itself is the
//  shell's (or the launcher's stand-in): this page ends at its top.
//
//  Hidden until drawn (no dead controls): the bar's "+" (GL-D1) and the ended row's › (GL-D2).
//
//  G.polish (change 13, F276): the goals are board 4C's ring cards (GoalRingCard), the same card as the live
//  tab, 20 apart as the board draws them; the said/did cards are gone from the page. The guess card stays
//  as it is (the demo's "is that a goal?"). Change 14: the stack lets the column run on behind the tab bar
//  (`shellStackUnclipped`), so it dissolves into the shell's tab edge (F241) instead of stopping at a line.
//
import SwiftUI

struct GoalsPage: View {
    @Bindable var model: GoalsModel
    /// Opens a goal (GL-2); nil while there is nowhere to open it.
    var openGoal: ((GoalSummary) -> Void)?
    /// Which goals have a GL-2 to open; the others are plain cards. No by default (GL-D11).
    var canOpen: (GoalSummary) -> Bool = { _ in false }
    /// Goals B (`-DemoGoalMorph B`): the cards keep the four-week grid and lift into the goal's page in place
    /// (`GoalMorphShell`, drawn by the stack); nil is today's ring card and push.
    var morph: GoalMorphModel?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// F548: how far the title has gone small as the content scrolls under the bar (RTitleCollapse)
    @State private var titleCollapse = RTitleProgress()
    @Environment(\.shellTab) private var shellTab

    var body: some View {
        VStack(spacing: RDimension.space0) {
            // Paper's "+" (1G3K-0) opens an add sheet that isn't drawn: hidden (GL-D1)
            RTopBar(variant: .title(title: "goals", trailing: .none, collapse: titleCollapse))
                // F614: after the lock the title develops in place, last
                .rLockArrival(.title)
                // rows pass under the title on their way to the status bar's edge
                .zIndex(1)
            ScrollView {
                if let overview = model.overview {
                    column(overview)
                }
            }
            .scrollIndicators(.hidden)
            // O2 B: the last card rests clear of the pill at the foot
            .shellFootRoom()
            // F659 (founder, 4 Dec: "the same kind of loading animation for the goals page and the you page"): the
            // cards whoosh in on load, on a swipe in and on coming back to the app, as the podcasts' do
            .rArrivalReplay(shown: shellTab.isShown, ready: model.overview != nil)
            .rCollapsesTitle(titleCollapse)
            // cards run on under the title and the tabs, where the page's edges soften them
            // F241 page edges, the bottom anchored to the screen's foot, behind the tabs in or out of the shell
            .rPageEdges()
        }
        .shellPageCanvas() // F556: the shell's canvas, so a neighbour's shadow is never cut at the seam
        // F614: under the Face ID lock this page arrives card by card when it is the page up with its goals on it;
        // in any other state (and with a goal pushed over it, `GoalsStack`) the root dissolves it in whole
        .preference(key: LockArrivalStagedKey.self, value: Self.stagesLockArrival(shown: shellTab.isShown, overview: model.overview))
        .task { await model.load() }
        .accessibilityIdentifier("goals")
    }

    /// F614: the page as it arrives after the lock: up, with its goals read.
    static func stagesLockArrival(shown: Bool, overview: GoalsOverview?) -> Bool {
        shown && overview != nil
    }

    private func column(_ overview: GoalsOverview) -> some View {
        LazyVStack(alignment: .leading, spacing: RDimension.space5) {
            if RGuessLook.current.isOne {
                // O1 A / B: the one shared guess card; a "yes" stays as "kept", a "not quite" folds or is thrown
                GoalGuessOne(guess: overview.guess, kept: "kept · added to your goals") { guess, accepted in
                    await model.answer(guess, accepted: accepted)
                    // the card says "kept" itself; a guess that left says so here
                    if !accepted {
                        AccessibilityNotification.Announcement("guess removed").post()
                    }
                }
                .rLockArrival(.piece(0))
            } else if let guess = overview.guess {
                GoalGuessCard(guess: guess) { accepted in
                    Task { await answer(guess, accepted: accepted) }
                }
                .transition(.opacity)
                .rLockArrival(.piece(0))
            }
            // F614: after the lock the cards settle in from the top, one after another
            let first = overview.guess == nil ? 0 : 1
            ForEach(Array(overview.goals.enumerated()), id: \.element.id) { index, goal in
                Group {
                    if let morph {
                        GoalMorphCard(
                            goal: goal,
                            lifted: morph.isLifted(goal.id),
                            open: canOpen(goal) ? { opened in morph.open(opened, reduceMotion: reduceMotion) } : nil,
                            moved: { frame in morph.slotMoved(goal.id, to: frame) }
                        )
                    } else {
                        GoalRingCard(ring: GoalRing(goal), opens: canOpen(goal) ? openGoal.map { open in { open(goal) } } : nil, arrivalOrder: first + index)
                    }
                }
                .transition(.opacity)
                .rLockArrival(.piece(first + index))
            }
            if let ended = overview.endedLine {
                GoalEndedRow(line: ended)
                    .rLockArrival(.piece(first + overview.goals.count))
            }
        }
        .padding(.horizontal, RDimension.spaceScreenMargin)
        .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
        .padding(.bottom, RDimension.space8)
        // an answer or a turn-off lands: the guess leaves, a goal joins or leaves, on the settle spring
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.settle, value: overview)
    }

    private func answer(_ guess: GoalGuess, accepted: Bool) async {
        await model.answer(guess, accepted: accepted)
        AccessibilityNotification.Announcement(accepted ? "added to your goals" : "guess removed").post()
    }
}
