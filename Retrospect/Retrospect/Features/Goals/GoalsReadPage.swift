import SwiftUI

struct GoalsReadPage: View {
    let data: LiveGoalsData
    @Environment(\.shellTab) private var shellTab

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: GoalReadWords.title, trailing: .none))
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
                        REmptyLine(line: GoalReadWords.empty)
                    case let .offline(kept):
                        if let kept {
                            cards(kept)
                        } else {
                            REmptyLine(line: GoalReadWords.offline)
                        }
                    case .failed:
                        REmptyLine(line: GoalReadWords.failed)
                        RTryAgainPill {
                            Task {
                                guard shellTab.isShown else { return }
                                await data.refresh()
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.top, RDimension.space3)
                .padding(.bottom, RDimension.space8)
            }
            .scrollIndicators(.hidden)
            .rPageEdges()
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .accessibilityIdentifier("goals.read")
    }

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
