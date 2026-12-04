//
//  DrawerPage.swift
//  V2.journal (dark) · JR-3 all entries, the drawer's column (Paper 1FPO-0 and the 05 state frames
//  MW6-0, MYD-0, MZJ-0, N17-0, N2N-0): on background.underlay, 16 in from each side, the 36 journal
//  search field in its 44 tap area, the offline line, then the days (label 4 above its rows, 16
//  between days), each day's label pinned under the search while its rows scroll (build notes,
//  part 23). The foot (settings · v1.0) sits at the bottom over a fade; the list's last rows scroll
//  up past it. Empty and no-results are the shared empty line.
//
import SwiftUI

struct DrawerPage: View {
    /// Where the foot's backing turns solid (Paper 1FOR-0: underlay at 38%).
    static var footSolidFrom: CGFloat {
        0.38
    } // literal-ok: Paper's gradient stop, a fraction

    @Bindable var model: DrawerModel
    /// The screen has a home indicator (the foot sits on its safe area).
    var onHomeIndicator = true
    /// B.drawer-b3 (F211, F217): rows run on up under the search field and the status bar, where the
    /// app's page top (Soft Edge `pageTop`, edge-anchored material steps, on the drawer's own colour and
    /// the full width of the page) softens them. Day labels scroll with their rows instead of pinning,
    /// so no solid label cuts across the edge. The foot end stays clipped and the settings row sits
    /// sharp above everything. Off only where a host draws no screen-anchored page around the drawer.
    var softTop = true
    /// The foot's "settings" row: opens the account page (Log Out lives there; ST.live.mount makes it the hub).
    let openAccount: () -> Void
    /// F302: in the shell the page ends at the tab bar's top, with the bar's room under it. The foot row is handed
    /// to the shell, which draws it in that room, at the drawer's very bottom (`ShellDrawerFootRow`); the fade
    /// stays here. 0 outside the shell and while the keyboard is up: the row is this page's own.
    @Environment(\.shellBarRoom) private var barRoom

    /// Whether the shell draws the foot row (F302).
    static func footInShell(barRoom: CGFloat) -> Bool {
        barRoom > 0
    }

    /// The room the last rows keep under them: the foot's fade, and its 44 row when the row is this page's own.
    static func listFoot(inShell: Bool) -> CGFloat {
        inShell ? RDimension.space12 : RDimension.space16 + RDimension.space12
    }

    var body: some View {
        let inShell = Self.footInShell(barRoom: barRoom)
        VStack(alignment: .leading, spacing: RDimension.space4) {
            RSearchField(placeholder: "search your journal", text: $model.query, look: .journal)
                .accessibilityIdentifier("drawer.search")
                // with the soft top, rows pass under the search field
                .zIndex(1)
            if model.isOffline {
                offlineLine
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, RDimension.space4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            // Paper 1FOR-0: the foot stands on its own backing, 48 of clear easing into the underlay
            // (solid from 38%) and running to the screen's bottom edge, so the last rows fade under it
            foot(inShell: inShell)
                .padding(.top, RDimension.space12)
                .background(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: RColor.backgroundUnderlay.opacity(0), location: 0),
                            .init(color: RColor.backgroundUnderlay, location: Self.footSolidFrom),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .bottom)
                }
        }
        .background(RColor.backgroundUnderlay)
        .preference(
            key: ShellDrawerFootRowKey.self,
            value: inShell ? ShellDrawerFootRow(version: DrawerFoot.version, open: openAccount) : nil
        )
        .task { await model.load() }
    }

    /// The settings row, unless the shell draws it in the bar's room (F302): then only the fade's room is kept.
    @ViewBuilder private func foot(inShell: Bool) -> some View {
        if inShell {
            Color.clear.frame(height: RDimension.space0)
        } else {
            DrawerFoot(onHomeIndicator: onHomeIndicator, openAccount: openAccount)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            Color.clear
        case .empty:
            // a scroll, so the orb and its words can't run under the bar or the foot at accessibility sizes
            ScrollView {
                REmptyLine(
                    line: "your words, gathered by day.",
                    subline: "write or say anything in your journal to keep it here.",
                    symbol: RTab.journal.symbol,
                    look: .orb,
                    surface: RColor.backgroundUnderlay
                )
                .rEmptyPage()
                .accessibilityIdentifier("drawer.empty")
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        case .noResults:
            REmptyLine(line: "nothing with that word yet", subline: "try another word you might have said", symbol: "magnifyingglass")
                .frame(maxHeight: .infinity)
                .accessibilityIdentifier("drawer.noResults")
        case let .failed(reason):
            REmptyLine(line: reason, action: .init(title: "try again") { Task { await model.load() } })
                .frame(maxHeight: .infinity)
        case let .list(sections):
            list(sections)
        }
    }

    private func list(_ sections: [DrawerModel.Section]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: RDimension.space4, pinnedViews: softTop ? [] : .sectionHeaders) {
                ForEach(sections) { section in
                    Section {
                        VStack(alignment: .leading, spacing: RDimension.space1) {
                            ForEach(section.rows) { row in
                                REntryRow(
                                    words: row.words,
                                    meta: row.meta,
                                    matches: row.matches,
                                    status: row.status,
                                    here: row.here
                                ) { model.tap(row) }
                                    // nothing to open yet: not a dead control, it says so
                                    .disabled(!model.opens(row))
                                    .accessibilityHint(model.opens(row) ? "" : "not available yet")
                                    .accessibilityIdentifier("drawer.row.\(row.id)")
                                    .task(id: model.isLast(row)) {
                                        if model.isLast(row) {
                                            await model.loadMore()
                                        }
                                    }
                            }
                        }
                    } header: {
                        RSectionLabel(title: section.title)
                            .padding(.horizontal, RDimension.space3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RColor.backgroundUnderlay)
                    }
                }
            }
            // F656 (founder, 4 Dec: "the yesterday is blurred automatically"): with the soft top, the first header
            // rests at the band's clear end (F556's one resting line), never under the blur
            .padding(.top, softTop ? REdgeAnchor.firstRowRest : RDimension.space0)
            // the last rows clear the foot (its fade and its 44 row above the bottom edge)
            .padding(.bottom, Self.listFoot(inShell: Self.footInShell(barRoom: barRoom)))
            // with the soft top, the scroll view runs edge to edge and the rows keep their 16 in
            .padding(.horizontal, softTop ? RDimension.space4 : RDimension.space0)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollClipDisabled(softTop)
        // F217: unclipped only upward, under the search field; the foot end stays clipped, so no row
        // shows below the settings row behind the box and the tabs
        .mask(alignment: .bottom) {
            Rectangle().padding(.top, softTop ? -DrawerSoftTopReach.reach : RDimension.space0)
        }
        // F217: the soft top spans the whole page, side to side, so its warmth never stops short:
        // the edge is laid on the full-width scroll view, which then reaches out past the page's 16
        .modifier(DrawerSoftTop(on: softTop))
        // F656: the scroll view (and its band, measured above) starts that much higher, under the search field, so the first header keeps its place
        .padding(.top, softTop ? -REdgeAnchor.firstRowRest : RDimension.space0)
        .padding(.horizontal, softTop ? -RDimension.space4 : RDimension.space0)
        .rProgressiveBlur(.drawerFoot)
    }

    /// Paper N4S-0: a 14 offline glyph and the line in Geist 12, text.label, 12 in.
    private var offlineLine: some View {
        HStack(spacing: RDimension.space1) {
            RSymbol(name: "wifi.slash", size: .small, tint: RColor.iconMuted, glyphScale: 0.7) // literal-ok: Paper's 14 mark in the 16 frame
            Text("offline · new notes send when you're back")
                .rText(.metaLine)
                .foregroundStyle(RColor.textLabel)
        }
        .padding(.horizontal, RDimension.space3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("drawer.offline")
    }
}

/// The drawer's soft top (B.drawer-b3, F211): the app's page top on the drawer's own colour.
private struct DrawerSoftTop: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.rProgressiveBlur(.pageTop(tint: RColor.backgroundUnderlay))
        } else {
            content
        }
    }
}

/// How far above the scroll view the soft top lets rows run: past the search field to the screen's top.
private enum DrawerSoftTopReach {
    static let reach: CGFloat = RDimension.space16 * 4
}
