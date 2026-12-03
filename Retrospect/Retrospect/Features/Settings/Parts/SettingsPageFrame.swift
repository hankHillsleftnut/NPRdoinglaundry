//
//  SettingsPageFrame.swift
//  V2.settings: the frame every settings page shares (Paper c:top-bar/settings/rest over a column of
//  groups; ios-handoff M9): the settings bar, the groups 32 apart (24 on a short screen), and an
//  optional danger block that sits last, at the bottom, in the thumb zone (ST-4, ST-5, ST-9). The
//  canvas runs under the status bar and home indicator; content stays inside the safe area.
//  Each page installs its own `rMenuHost()`, so a quick pick (↕, RSettingsRow `.pick`) opens its
//  menu on whichever page is pushed (a host outside the NavigationStack wouldn't hear pushed pages).
//
import SwiftUI

struct SettingsPageFrame<Content: View, Danger: View>: View {
    let title: String
    /// F563: every settings page rests on the one line under the bar where the top edge turns clear (it was 16, and 8
    /// on the hub, where the blur softened the first label).
    var topPadding = REdgeAnchor.firstRowRest
    /// Paper: 32 between groups (ST-4: 24).
    var groupSpacing = RDimension.spaceSection
    /// G.settings-order (change 25, F92): the danger block is pinned at the foot of the screen, always in reach,
    /// and the list scrolls under a soft bottom edge (the tab edge's blur) above it, never into a hard line.
    var pinsDanger = false
    let back: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let danger: Danger
    @Environment(\.rCompactHeight) private var compact
    @State private var overflows = false

    /// The padding the frame puts around its column inside the scroll view, for a centred empty state
    /// (`rEmptyPage(around:)`, change 27): the resting line under the bar and the 40 at the foot.
    static var around: CGFloat {
        REdgeAnchor.firstRowRest + RDimension.space10
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .settings(title: title, back: back))
                // F244: rows pass under the bar to the status bar, where the page's top edge softens them
                .zIndex(1)
            if pinsDanger {
                // G (F92) pins the danger block; A's edges (F241/F244) on the list between the bar and it
                list
                    .rInsetEdges(active: overflows, surface: RColor.backgroundCanvas)
                danger
                    .padding(.bottom, RDimension.space4)
            } else {
                list
                    .rPageEdges()
            }
        }
        .background(RColor.backgroundCanvas)
        .settingsPageChrome()
    }

    private var list: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space0) {
                    VStack(alignment: .leading, spacing: spacing) {
                        content
                    }
                    // the gap above the danger block only when there is one (else Paper's 40 at the foot)
                    if Danger.self != EmptyView.self, !pinsDanger {
                        Spacer(minLength: spacing)
                        danger
                    }
                }
                .padding(.top, topPadding)
                .padding(.bottom, pinsDanger ? RDimension.space6 : RDimension.space10)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > geometry.containerSize.height
            } action: { _, now in
                overflows = now
            }
        }
    }

    /// Short screens (SE) tighten the rhythm instead of shrinking anything.
    private var spacing: CGFloat {
        compact ? min(groupSpacing, RDimension.space6) : groupSpacing
    }
}

extension SettingsPageFrame where Danger == EmptyView {
    init(
        title: String,
        topPadding: CGFloat = REdgeAnchor.firstRowRest,
        groupSpacing: CGFloat = RDimension.spaceSection,
        back: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, topPadding: topPadding, groupSpacing: groupSpacing, back: back, content: content) {
            EmptyView()
        }
    }
}

extension View {
    /// What every settings page wears: the page's own menu host (quick picks) and no system bar.
    func settingsPageChrome() -> some View {
        rMenuHost()
            .rPushedPage()
    }
}

/// A labelled group: the section label inside the screen margin, 4 above its rows (Paper c:label/section).
struct SettingsLabelledGroup<Rows: View>: View {
    var label: String?
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            if let label {
                RSectionLabel(title: label)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
            }
            rows
        }
    }
}
