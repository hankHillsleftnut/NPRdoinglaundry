import SwiftUI

struct GoalsReadPage: View {
    let data: LiveGoalsData
    @Environment(\.shellTab) private var shellTab

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: GoalReadWords.title, trailing: .none))
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space4) {
                    switch data.state {
                    case .loading:
                        EmptyView()
                    case let .content(read):
                        cards(read)
                    case .empty:
                        REmptyLine(line: GoalReadWords.empty, symbol: RTab.goals.symbol)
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
                .padding(.top, RDimension.space3)
                .padding(.bottom, RDimension.space8)
            }
            .scrollIndicators(.hidden)
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .accessibilityIdentifier("goals.read")
    }

    /// The padding the page puts around its column inside the scroll view (top and bottom).
    static let around = RDimension.space3 + RDimension.space8

    @ViewBuilder
    private func cards(_ read: Flows.GoalsRead) -> some View {
        ForEach(read.lines.indices, id: \.self) { index in
            GoalReadCard(line: read.lines[index])
        }
        Text(GoalReadWords.footer)
            .rText(.textMd)
            .foregroundStyle(RColor.textSecondary)
    }
}
