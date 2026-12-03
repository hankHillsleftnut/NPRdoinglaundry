//
//  EmptyTabPage.swift
//  FR.b7b.shell: what a tab shows while its screen is not built yet (podcasts, goals, you): the tab's own
//  top bar over the design system's empty line, with the tab's bar glyph as the mark and no action. Never a
//  blank page and never a sample. The words are the founder-approved defaults of the R1 wiring (P-3); each
//  tab's real page replaces this one in its own wiring bite.
//
import SwiftUI

struct EmptyTabPage: View {
    let tab: RTab

    /// The two lines an empty tab says: what will be here, and how it fills.
    struct Copy: Equatable {
        let line: String
        let subline: String
    }

    /// The words for a tab with no screen yet; nil for the journal, which always has one.
    static func copy(for tab: RTab) -> Copy? {
        switch tab {
        case .journal: nil
        case .podcasts: Copy(line: "your episodes will land here.", subline: "the first one comes after your first week.")
        case .goals: Copy(line: "nothing here yet.", subline: "goals grow out of what you write.")
        case .you: Copy(line: "retro is still getting to know you.", subline: "what it learns shows up here.")
        }
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: tab.title, trailing: .none))
            if let copy = Self.copy(for: tab) {
                // J9: the placement every tab page uses, so the placeholder centres where the real page's empty state will
                REmptyPageScroll {
                    REmptyLine(line: copy.line, subline: copy.subline, symbol: tab.symbol, look: .orb)
                }
            } else {
                Spacer(minLength: RDimension.space0)
            }
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .accessibilityIdentifier("tab.empty.\(tab.rawValue)")
    }
}
