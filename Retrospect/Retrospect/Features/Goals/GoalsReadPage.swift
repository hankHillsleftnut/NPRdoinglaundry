import SwiftUI

struct GoalsReadPage: View {
    let data: LiveGoalsData
    @Environment(\.shellTab) private var shellTab
    /// F548: how far the title has gone small as the content scrolls under the bar (RTitleCollapse)
    @State private var titleCollapse = RTitleProgress()

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: GoalReadWords.title, trailing: .none, collapse: titleCollapse))
                // F614: after the lock the title develops in place, last (as the sample shell's GoalsPage)
                .rLockArrival(.title)
                // F244: rows pass under the title to the status bar, where the page's top edge softens them
                .zIndex(1)
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space4) {
                    switch data.state {
                    case .loading:
                        EmptyView()
                    case let .content(read):
                        cards(read)
                    case .empty:
                        REmptyLine(line: GoalReadWords.empty, symbol: RTab.goals.symbol, look: .orb)
                            .rEmptyPage(around: Self.around)
                    case let .offline(kept):
                        if let kept {
                            cards(kept)
                        } else {
                            REmptyLine(line: GoalReadWords.offline, symbol: "wifi.slash")
                                .rEmptyPage(around: Self.around)
                        }
                    case .failed:
                        VStack(spacing: RDimension.space0) {
                            REmptyLine(line: GoalReadWords.failed)
                            RTryAgainPill {
                                Task {
                                    guard shellTab.isShown else { return }
                                    await data.refresh()
                                }
                            }
                        }
                        .rEmptyPage(around: Self.around)
                    }
                }
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
                .padding(.bottom, REmptyPageInsets.bottom)
            }
            .scrollIndicators(.hidden)
            // G1 (N4.1, "1. A") and F659: the live tab's card arrives like the podcasts' cards, and its month fills,
            // once per opening: on load while it is up, the first swipe or tap that brings it in, or a return to the app
            .rArrivalReplay(shown: shellTab.isShown, ready: Self.hasCards(data.state))
            .rCollapsesTitle(titleCollapse)
            .rPageEdges()
        }
        // F556: the live goals tab is this page (the sample shell's is GoalsPage): the shell's canvas in the shell,
        // so the podcasts cards' shadows aren't cut square at its seam
        .shellPageCanvas()
        // F614: under the lock this page arrives card by card when it is up with its card on it; otherwise whole
        .preference(key: LockArrivalStagedKey.self, value: shellTab.isShown && Self.hasCards(data.state))
        .accessibilityIdentifier("goals.read")
    }

    /// The padding the page puts around its column inside the scroll view (top and bottom): the tab pages' own,
    /// so an empty goals page and an empty podcasts page centre on one line (J9). Its top is the resting line (F556).
    static let around = REmptyPageInsets.around

    /// The page has its card drawn (a read, or one kept offline): the parts that arrive are there.
    static func hasCards(_ state: LiveGoalsData.State) -> Bool {
        switch state {
        case let .content(read): GoalRing(read) != nil
        case let .offline(kept): kept.flatMap { GoalRing($0) } != nil
        case .loading, .empty, .failed: false
        }
    }

    /// A read with no goal or want to name the card by (GoalRing is nil) is the empty page, never a blank one.
    @ViewBuilder
    private func cards(_ read: Flows.GoalsRead) -> some View {
        if let ring = GoalRing(read) {
            GoalRingCard(ring: ring)
                .rLockArrival(.piece(0))
            Text(GoalReadWords.footer)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .rLockArrival(.piece(1))
        } else {
            REmptyLine(line: GoalReadWords.empty, symbol: RTab.goals.symbol, look: .orb)
                .rEmptyPage(around: Self.around)
        }
    }
}
