//
//  RTopBar.swift
//  M14 C17: the top bar (Paper "c · top bar" B19-0; instances JR-1 1FM0-0, JR-3 1FPD-0,
//  JR-4 1FRR-0, ST-1 1GJ1-0; collapsed B5B-0; editing G8L-0). A 44 bar under the status bar,
//  16 in from the sides, 8 between parts, no background of its own (the page draws its edge).
//  The journal's large inky title steps to the bar's centre at 17 while the person writes (F541 V1): the same
//  glyphs, one transform, on the page's `sheet` spring; it stays large as the thread scrolls. F548: the tab pages'
//  titles (podcasts, goals, you) make the same move with the scroll, point for point (RTitleCollapse).
//
//  V2 lane 0 · components gap #2: `.title`, the tab pages' bar (c:top-bar/title/rest on PC-1 FZM-0,
//  GL-1 1G3J-0, YO-1 1G7X-0, the 02 · components variant H0D-0): no leading button, the inky title from
//  the screen margin (24), and an optional trailing slot. Paper's insets follow the trailing part: none
//  or a 44 icon button keep 16 on the trailing side (the button's 36 sits 20 in, like the drawer
//  button opposite); 36-tall content (YO-1's "list" pill and picture, 12 apart) sits 24 in.
//
//  V2.goals.parts (GL-D9): `.entry(.back(back:))`, the entry bar with back only, for pages whose "edit" has
//  nothing drawn behind it yet (GL-2's rename mode). The same bar as `.rest` without the word.
//
import SwiftUI

extension RTextStyle {
    /// The small centred name (settings and the drawer): Geist 14 medium,
    /// --tracking-label, 18 line (B5B-0, 1GJ1-0).
    static let barTitle = RTextStyle(
        family: .label,
        size: RDimension.fontSizeMd,
        weight: .medium,
        tracking: RNumber.fontTrackingLabel,
        leading: RTextStyle.textMd.leading,
        relativeTo: .subheadline
    )

    /// "cancel · edit this entry · save": Geist 14 medium, leading snug, no tracking (G8L-0).
    static let barEditing = RTextStyle(
        family: .label,
        size: RDimension.fontSizeMd,
        weight: .medium,
        tracking: RNumber.fontTrackingNone,
        leading: RTextStyle.textMd.leading,
        relativeTo: .subheadline
    )
}

struct RTopBar: View {
    enum Variant {
        /// JR-1: the drawer button, then the inky title; `collapsed` moves the title, small, to the bar's centre
        /// (F541 V1; the caller animates it). A nil `openDrawer` draws the button inert ("not available yet":
        /// ON-13 first home, FH-Q6 A).
        case journal(title: String, collapsed: Bool, openDrawer: (() -> Void)?)
        /// JR-3: the drawer button and a small centred name.
        case label(title: String, openDrawer: () -> Void)
        /// Settings pages: back and a small centred name.
        case settings(title: String, back: () -> Void)
        /// JR-4 (and other single-item pages): back and a trailing action; never a title.
        case entry(Entry)
        /// Tab pages (podcasts, goals, you): the inky title with no leading button, and a trailing part.
        /// `collapse` moves the title toward small at the bar's centre as the page scrolls (F548; the page's scroll
        /// view writes it, `rCollapsesTitle`); nil keeps it large. The trailing part never moves.
        case title(title: String, trailing: TitleTrailing, collapse: RTitleProgress? = nil)
    }

    /// What sits at a tab page's trailing edge (Paper draws three).
    enum TitleTrailing {
        /// PC-1: nothing.
        case none
        /// GL-1: one wash icon button in its 44 frame ("+", add).
        case iconButton(symbol: String, label: String, action: () -> Void)
        /// YO-1: 36-tall parts the page builds ("list", the picture), laid 12 apart by the bar, 24 from the edge.
        case content([AnyView])
    }

    enum Entry {
        case rest(back: () -> Void, edit: () -> Void)
        /// Back only: "edit" has no drawn destination yet (GL-2), so it isn't there at all.
        case back(back: () -> Void)
        /// "cancel · edit this entry · save"; save is plain ink, dimmed until there's a change.
        case editing(canSave: Bool, cancel: () -> Void, save: () -> Void)
    }

    let variant: Variant
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: RDimension.sizeNavBar)
    }

    @ViewBuilder private var content: some View {
        switch variant {
        case let .journal(title, collapsed, openDrawer):
            HStack(spacing: RDimension.space2) {
                // F541: the drawer button never moves
                drawerButton(openDrawer)
                // B.drawer-b3 (F194): a new title blurs in after the old one has gone, never over it
                ZStack(alignment: .leading) {
                    RPageTitle(title: title, progress: collapsed ? 1 : 0)
                        .id(title)
                        .transition(.rTitleSwap(reduceMotion: reduceMotion))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, RDimension.space4)
            .coordinateSpace(.named(RPageTitle.barSpace))
        case let .label(title, openDrawer):
            HStack(spacing: RDimension.space2) {
                drawerButton(openDrawer)
                smallTitle(title)
                keylineSpacer
            }
            .padding(.horizontal, RDimension.space4)
        case let .settings(title, back):
            HStack(spacing: RDimension.space2) {
                backButton(back)
                smallTitle(title)
                keylineSpacer
            }
            .padding(.horizontal, RDimension.space4)
        case let .entry(.rest(back, edit)):
            HStack(spacing: RDimension.space2) {
                backButton(back)
                Spacer(minLength: RDimension.space0)
                Button("edit", action: edit)
                    // F563: the word ends on the page's trailing margin (24), not centred in its 44 frame 10 further in
                    .rButtonStyle(RBarTextStyle(style: .barTitle, color: RColor.textPrimary, edge: .trailing))
                    .padding(.horizontal, RDimension.space2)
            }
            .padding(.horizontal, RDimension.space4)
            .rBlurReplace()
        case let .entry(.back(back)):
            HStack(spacing: RDimension.space2) {
                backButton(back)
                Spacer(minLength: RDimension.space0)
            }
            .padding(.horizontal, RDimension.space4)
            .rBlurReplace()
        case let .entry(.editing(canSave, cancel, save)):
            HStack(spacing: RDimension.space2) {
                Button("cancel", action: cancel)
                    .rButtonStyle(RBarTextStyle(style: .barEditing, color: RColor.textSecondary, edge: .leading))
                Spacer(minLength: RDimension.space0)
                Text("edit this entry")
                    .rText(.barEditing)
                    .foregroundStyle(RColor.textPrimary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: RDimension.space0)
                Button("save", action: save)
                    .rButtonStyle(RBarTextStyle(style: .barEditing, color: canSave ? RColor.textPrimary : RColor.textTertiary, edge: .trailing))
                    .disabled(!canSave)
                    .animation(RMotion.standard(RNumber.motionDurationFast), value: canSave)
            }
            .padding(.horizontal, RDimension.space6)
            .rBlurReplace()
        case let .title(title, trailing, collapse):
            HStack(spacing: RDimension.space2) {
                // F548: the journal's title (F541 V1), following the scroll; the trailing part never moves
                RScrolledTitle(title: title, collapse: collapse)
                titleTrailing(trailing)
            }
            .padding(.leading, RDimension.spaceScreenMargin)
            .padding(.trailing, Self.trailingInset(trailing))
            .coordinateSpace(.named(RPageTitle.barSpace))
        }
    }

    @ViewBuilder private func titleTrailing(_ trailing: TitleTrailing) -> some View {
        switch trailing {
        case .none:
            EmptyView()
        case let .iconButton(symbol, label, action):
            RIconButton(symbol: symbol, label: label, action: action)
        case let .content(parts):
            HStack(spacing: RDimension.space3) {
                ForEach(parts.indices, id: \.self) { parts[$0] }
            }
        }
    }

    /// 16 beside nothing or a 44-framed button; 24 beside 36-tall content (FZM-0, 1G3J-0, 1G7X-0).
    static func trailingInset(_ trailing: TitleTrailing) -> CGFloat {
        switch trailing {
        case .none, .iconButton: RDimension.space4
        case .content: RDimension.spaceScreenMargin
        }
    }

    /// The small centred name; Increase Contrast lifts it to text.primary.
    private func smallTitle(_ title: String) -> some View {
        RBarSmallTitle(title: title)
    }

    @ViewBuilder
    private func drawerButton(_ action: (() -> Void)?) -> some View {
        if let action {
            RIconButton(symbol: "sidebar.left", label: "all journals", action: action)
        } else {
            // drawn as Paper draws it, but nothing to open yet: no press, no button trait
            RIconButton(symbol: "sidebar.left", label: "all journals") {}
                .allowsHitTesting(false)
                .accessibilityRemoveTraits(.isButton)
                .accessibilityValue("not available yet")
        }
    }

    /// The back chevron at Paper's size, the same 11.3pt glyph as onboarding's back (ST-1 1GJ7-0, JR-4 1FRX-0
    /// and ON-6 21CA-0 draw one path in a 20 frame; founder, 27 Oct). Only the circle differs: 36 here.
    static let backGlyphScale = RIconButton.backChevronGlyphScale

    /// The bar's back button: the top-bar circle with the chevron at `backGlyphScale`.
    static func back(_ action: @escaping () -> Void) -> RIconButton {
        RIconButton(symbol: "chevron.left", label: "back", glyphScale: backGlyphScale, action: action)
    }

    private func backButton(_ action: @escaping () -> Void) -> some View {
        Self.back(action)
    }

    /// The 44 slot opposite the leading button, so the centred name sits on the bar's centre.
    private var keylineSpacer: some View {
        Color.clear
            .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
            .accessibilityHidden(true)
    }
}

/// A tab page's title, following its scroll. A view of its own so only it reads the progress: the bar and the page
/// around it don't run again as the page scrolls.
private struct RScrolledTitle: View {
    let title: String
    let collapse: RTitleProgress?

    var body: some View {
        RPageTitle(title: title, progress: collapse?.value ?? 0)
    }
}

/// F541 V1: the journal's inky title, large at the leading edge at rest, 17 on the bar's centre while the person
/// writes; F548: the tab pages' titles, going small as their content scrolls under the bar.
/// One transform (uniform scale about the word's centre plus a slide), so the same glyphs travel: nothing
/// swaps, nothing fades. `progress` is 0 large to 1 small: the journal's caller flips it inside its spring's
/// transaction; a tab page writes it from the scroll, with no animation. Reduce Motion: no travel, the two ends
/// cross-fade.
struct RPageTitle: View {
    let title: String
    let progress: CGFloat

    static let barSpace = "RTopBar.title"
    /// 30 to 17: the ink title's size to the body size (Exposure 17 in the prototype).
    static let smallScale = RDimension.fontSizeBody / RDimension.fontSize3xl

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The word's scale part-way: 1 large, `smallScale` small, straight in between (a spring may pass either end).
    static func scale(at progress: CGFloat) -> CGFloat {
        1 - (1 - smallScale) * progress
    }

    /// How far the word's centre slides to land on the bar's centre. Pure, so tests pin it.
    nonisolated static func slide(slotMinX: CGFloat, wordWidth: CGFloat, barWidth: CGFloat) -> CGFloat {
        barWidth / 2 - (slotMinX + wordWidth / 2)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if reduceMotion {
                word.opacity(1 - progress)
                placed(scale: Self.smallScale, travel: 1)
                    .opacity(progress)
                    .accessibilityHidden(true)
            } else {
                placed(scale: Self.scale(at: progress), travel: progress)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The word scaled about its centre and slid `travel` (0 to 1) of the way to the bar's centre. Where it sits is
    /// read from the layout as it is drawn, never from a measurement a pass behind: a title that appears already
    /// small (the page coming back with a kept draft, a new title mid-write) is in place on its first frame.
    private func placed(scale: CGFloat, travel: CGFloat) -> some View {
        let bar = Self.barSpace
        return word.visualEffect { content, proxy in
            let barWidth = proxy.bounds(of: .named(bar))?.width ?? 0
            let slot = proxy.frame(in: .named(bar))
            let slide = barWidth > 0 ? Self.slide(slotMinX: slot.minX, wordWidth: slot.width, barWidth: barWidth) : 0
            return content.scaleEffect(scale).offset(x: slide * travel)
        }
    }

    private var word: some View {
        Text(title)
            .rText(.inkTitle)
            .foregroundStyle(RColor.textPrimary)
            .lineLimit(2)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RBarSmallTitle: View {
    let title: String
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(title)
            .rText(.barTitle)
            .foregroundStyle(contrast == .increased ? RColor.textPrimary : RColor.textSecondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Words-only bar buttons ("edit", "cancel", "save"): the words dim to opacity.pressed while
/// held, in 80 and out over 240. A 44 hit area at every size.
/// F563: a word shorter than its 44 frame sits against the bar's edge it belongs to (`edge`), so "cancel", "edit" and
/// "save" all start or end on the page margin; the hit frame is unchanged.
struct RBarTextStyle: ButtonStyle {
    let style: RTextStyle
    let color: Color
    var edge: HorizontalEdge?

    /// Where the word sits in its hit frame. Pure, so tests pin it.
    static func alignment(_ edge: HorizontalEdge?) -> Alignment {
        switch edge {
        case .leading: .leading
        case .trailing: .trailing
        case nil: .center
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .rText(style)
            .foregroundStyle(color)
            .lineLimit(1)
            .modifier(RPressEffect(kind: .dim, pressed: configuration.isPressed))
            .frame(minWidth: RDimension.sizeTouchTarget, minHeight: RDimension.sizeTouchTarget, alignment: Self.alignment(edge))
            .contentShape(Rectangle())
    }
}

#if DEBUG
/// Lab page "topbar": every variant at rest, and the journal title small while writing (F541).
/// `-DesignLabAutoplay` collapses and expands it (once mid-move), and toggles editing.
struct RTopBarGallery: View {
    @State private var collapsed = false
    @State private var editing = false
    @State private var changed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space6) {
                section("journal · rest") { RTopBar(variant: .journal(title: "journal", collapsed: false) {}) }
                section("journal · writing") { RTopBar(variant: .journal(title: "journal", collapsed: true) {}) }
                section("journal · live") {
                    RTopBar(variant: .journal(title: "journal", collapsed: collapsed) {})
                    RPill(title: collapsed ? "done writing" : "write", style: .raised) { withAnimation(RMotion.sheet) { collapsed.toggle() } }
                        .padding(.horizontal, RDimension.space4)
                }
                section("drawer · label") { RTopBar(variant: .label(title: "journal") {}) }
                section("settings") { RTopBar(variant: .settings(title: "settings") {}) }
                section("entry · live") {
                    RTopBar(variant: .entry(editing
                            ? .editing(canSave: changed, cancel: { editing = false }, save: { editing = false })
                            : .rest(back: {}, edit: { editing = true })))
                }
                section("entry · back only") { RTopBar(variant: .entry(.back {})) }
                section("entry · editing, changed") {
                    RTopBar(variant: .entry(.editing(canSave: true, cancel: {}, save: {})))
                }
                section("title · podcasts") { RTopBar(variant: .title(title: "podcasts", trailing: .none)) }
                section("title · goals, add") {
                    RTopBar(variant: .title(title: "goals", trailing: .iconButton(symbol: "plus", label: "add a goal") {}))
                }
                section("title · you, content") {
                    RTopBar(variant: .title(title: "you", trailing: .content([
                        AnyView(RPill(title: "list", style: .neutral) {}),
                        // stands in for YO-1's 36 picture (1G80-0) so the gap and inset show
                        AnyView(Circle().fill(RColor.surfaceWash)
                            .frame(width: RDimension.sizeControlIcon, height: RDimension.sizeControlIcon)
                            .accessibilityHidden(true)),
                    ])))
                }
            }
            .padding(.vertical, RDimension.space6)
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-DesignLabAutoplay") else { return }
            // the third change lands mid-move, to show it retargets without a jump
            for (pause, step) in [(2.0, 0), (2.0, 0), (0.12, 0), (2.0, 1), (2.0, 2), (2.0, 1)] {
                do { try await Task.sleep(for: .seconds(pause)) } catch { return }
                switch step {
                case 0: collapsed.toggle()
                case 1: editing.toggle()
                default: changed.toggle()
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            Text(title).rText(.label).foregroundStyle(RColor.textLabel)
                .padding(.horizontal, RDimension.spaceScreenMargin)
            content()
        }
    }
}

#Preview("top bar") { RTopBarGallery() }
#endif
