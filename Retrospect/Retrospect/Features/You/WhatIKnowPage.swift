//
//  WhatIKnowPage.swift
//  V2.you · YO-5 "what i know about you" (Paper 1SZX-0, slot 16J8-0): pushed from YO-1. A settings bar
//  (back + the small centred name, 1T1K-0), then 16 down and 32 between blocks on the 24 margins: the
//  "moved this week" wash row (1T1E-0), and one block per area (1T0J-0, 1T02-0, 1SZZ-0): the area's name
//  in the inky card face, 12 above its answers in one grouped panel, or Retro's quiet line when it
//  knows little. Rows open nothing yet (DISCREPANCIES YO-D10). Dark: launcher only.
//
import SwiftUI

struct WhatIKnowPage: View {
    let model: WhatIKnowModel
    let back: () -> Void
    /// Opens a row's belief (live); nil leaves the rows as drawn.
    var open: ((Flows.NodeRef) -> Void)?

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .settings(title: "what i know about you", back: back))
                // F244: rows pass under the bar to the status bar, where the page's top edge softens them
                .zIndex(1)
            ScrollView {
                switch model.state {
                case .loading: REmptyLine(line: "loading…").rEmptyPage()
                case let .content(known): content(known)
                case let .offline(known):
                    VStack(spacing: RDimension.space0) {
                        REmptyLine(line: "you're offline. try again when you're connected.")
                        RTryAgainPill { Task { await model.load() } }
                    }
                    .rEmptyPage(when: known == nil)
                    if let known {
                        content(known)
                    }
                case let .failed(failure):
                    VStack(spacing: RDimension.space0) {
                        REmptyLine(line: "couldn't load this. try again.")
                        if failure.isRetryable {
                            RTryAgainPill { Task { await model.load() } }
                        }
                    }
                    .rEmptyPage()
                }
            }
            .rPageEdges()
        }
        .background(RColor.backgroundCanvas)
        .task { await model.load() }
        .accessibilityIdentifier("screen.you.whatIKnow")
    }

    private func content(_ known: Flows.WhatIKnow) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space8) {
            if let line = WhatIKnowModel.changedLine(known.changedThisWeek) {
                MovedThisWeekRow(subline: line)
            }
            // an area with nothing to say is left out, never an orphan title
            ForEach(known.areas.filter { !$0.answers.isEmpty || $0.quietLine != nil }) { area in
                AreaBlock(area: area, open: open)
            }
        }
        .padding(.top, REdgeAnchor.firstRowRest) // F563: the one resting line under every bar (REdgeAnchor.firstRowRest)
        .padding(.horizontal, RDimension.spaceScreenMargin)
        .padding(.bottom, RDimension.spaceScreenMargin)
    }
}

/// "moved this week" (1T1E-0): a wash row, radius.panel, min 56, padding 8 / 16, ›. What it opens is not
/// drawn, so it is drawn as Paper but inert (YO-D10, DECISIONS 27 Oct).
private struct MovedThisWeekRow: View {
    let subline: String

    var body: some View {
        HStack(spacing: RDimension.space3) {
            VStack(alignment: .leading, spacing: RDimension.sizeBorderRing) {
                Text("moved this week")
                    .rText(.textMdMedium)
                    .foregroundStyle(RColor.textPrimary)
                Text(subline)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            YouChevron()
        }
        // padding first, then the 56 minimum, so the row is 56 overall as Paper draws it (not 56 + 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, RDimension.space2)
        .padding(.horizontal, RDimension.space4)
        .frame(minHeight: RDimension.sizeRowDefault)
        .background(RColor.surfaceWash, in: RShape.rect(RDimension.radiusPanel))
        .accessibilityElement(children: .combine)
        .youInert()
    }
}

/// One area: its name in the inky card face, 12 above its answers or its quiet line (1T0J-0, 1SZZ-0).
private struct AreaBlock: View {
    let area: Flows.KnownArea
    let open: ((Flows.NodeRef) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            Text(area.title)
                .rText(.inkCard)
                .foregroundStyle(RColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if area.answers.isEmpty {
                if let quiet = area.quietLine {
                    Text(quiet)
                        .rText(.body)
                        .foregroundStyle(RColor.textSecondary)
                        .rBalancedLines()
                }
            } else {
                REvidenceGroup {
                    ForEach(area.answers) { AnswerRow(answer: $0, open: open) }
                }
            }
        }
    }
}
