import SwiftUI

struct GoalsReadPage: View {
    let data: LiveGoalsData
    @Environment(\.shellTab) private var shellTab
    /// F548: the title as drawn, small once the content has scrolled under the bar (RTitleCollapse)
    @State private var titleCollapsed = false

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: GoalReadWords.title, trailing: .none, collapsed: titleCollapsed))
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
                .padding(.top, REdgeAnchor.firstRowRest) // F563: the one resting line under every bar (REdgeAnchor.firstRowRest)
                .padding(.bottom, RDimension.space8)
            }
            .scrollIndicators(.hidden)
            .rCollapsesTitle($titleCollapsed)
            .rPageEdges(collapse: titleCollapsed ? 1 : 0)
        }
        // F563: the live goals tab too (F556 reached the sample page only): the shell's canvas in the shell, so the
        // podcasts cards' shadows aren't cut square at this page's seam
        .shellPageCanvas()
        .accessibilityIdentifier("goals.read")
    }

    /// The padding the page puts around its column inside the scroll view (top and bottom).
    static let around = REdgeAnchor.firstRowRest + RDimension.space8

    /// A read with no goal or want to name the card by (GoalRing is nil) is the empty page, never a blank one.
    @ViewBuilder
    private func cards(_ read: Flows.GoalsRead) -> some View {
        if let ring = GoalRing(read) {
            GoalRingCard(ring: ring)
            Text(GoalReadWords.footer)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
        } else {
            REmptyLine(line: GoalReadWords.empty, symbol: RTab.goals.symbol, look: .orb)
                .rEmptyPage(around: Self.around)
        }
    }
}
