//
//  YouSourcePage.swift
//  V2.you · YO-3 "a source" (Paper 1GAS-0, slot 16IW-0), pushed from a search result. The entry bar with
//  back only (1GBJ-0 draws "edit", but your words are editable in Journal only, founder 27 Oct), then 16
//  down on the 24 margins and 32 between the two blocks: your words in the inky face (REntryWords, 1GBI-0)
//  8 above the meta line with its ✓ (1GBE-0) and "show it in the conversation" (1GBA-0), and "this
//  supports" (1GAU-0): rows in one grouped panel. Drawn controls with nothing behind them yet (the
//  conversation link, a goal row) are drawn as Paper but inert, "not available yet" to VoiceOver
//  (consistency rule 27 Oct; YO-D9, YO-D14).
//
import SwiftUI

struct YouSourcePage: View {
    let model: YouSourceModel
    let back: () -> Void
    /// What a "this supports" row opens; nil: nothing yet, so the row is inert.
    let open: (Flows.Supported) -> (() -> Void)?

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .entry(.back(back: back)))
                // F244: rows pass under the bar to the status bar, where the page's top edge softens them
                .zIndex(1)
            ScrollView {
                Group {
                    switch model.state {
                    case .loading: REmptyLine(line: "loading…")
                    case .offline: REmptyLine(
                            line: "you're offline. try again when you're connected.",
                            action: .init(title: "try again") { Task { await model.load() } }
                        )
                    case .gone: REmptyLine(line: "this isn't here any more")
                    case let .failed(failure): REmptyLine(
                            line: failure.kind == .notFound ? "this isn't here any more" : "couldn't load this. try again.",
                            action: failure.isRetryable ? .init(title: "try again") { Task { await model.load() } } : nil
                        )
                    case .content: EmptyView()
                    }
                }
                .rEmptyPage(when: model.entry == nil)
                if let entry = model.entry {
                    content(entry)
                }
            }
            .rPageEdges()
        }
        .background(RColor.backgroundCanvas)
        .task { await model.load() }
        .accessibilityIdentifier("screen.you.source")
    }

    private func content(_ entry: Flows.SourceEntry) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space8) {
            if let title = entry.title {
                document(entry, title: title)
            } else {
                VStack(alignment: .leading, spacing: RDimension.space2) {
                    REntryWords(text: entry.words, draft: .constant(entry.words))
                    MetaLine(meta: entry.meta, read: entry.read)
                    RConversationLink {}
                        .youInert()
                }
            }
            if !entry.supports.isEmpty {
                VStack(alignment: .leading, spacing: RDimension.space1) {
                    RSectionLabel(title: "this supports")
                    REvidenceGroup {
                        ForEach(entry.supports) { supported in
                            YouNavRow(title: supported.title, subline: supported.subline, action: open(supported))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, REdgeAnchor.firstRowRest) // F563: the one resting line under every bar (REdgeAnchor.firstRowRest)
        .padding(.horizontal, RDimension.spaceScreenMargin)
        .padding(.bottom, RDimension.spaceScreenMargin)
    }

    /// A document, record or saved link (Paper "5 · You and search", frame 3): what it is and when in
    /// the label face, its name in the display face, then its text as headings and text (change 23:
    /// `SourceTextView`). It is not your handwriting, so it is not set in the inky face.
    private func document(_ entry: Flows.SourceEntry, title: String) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            Text(entry.meta)
                .rText(.metaLine)
                .foregroundStyle(RColor.textLabel)
                .accessibilityLabel(entry.meta.replacingOccurrences(of: " · ", with: ", "))
            Text(title)
                .rText(.displayTitle)
                .foregroundStyle(RColor.textPrimary)
                .rBalancedLines()
                .accessibilityAddTraits(.isHeader)
            if !model.blocks.isEmpty {
                SourceTextView(blocks: model.blocks)
                    .padding(.top, RDimension.space1)
            }
        }
    }
}

/// "tue 14 oct · 7:40 · written · read" and a 12 ✓ in icon.muted, 4 apart (1GBE-0).
private struct MetaLine: View {
    let meta: String
    let read: Bool

    var body: some View {
        HStack(spacing: RDimension.space1) {
            Text(meta)
                .rText(.metaLine)
                .foregroundStyle(RColor.textLabel)
            if read {
                // Paper's ✓ is a 12 box (1GBF-0), drawn in RSymbol's 16 frame
                RSymbol(name: "checkmark", size: .small, tint: RColor.iconMuted, weight: .medium, glyphScale: 0.62) // literal-ok: 12 of 16 × 0.82
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meta.replacingOccurrences(of: " · ", with: ", "))
    }
}
