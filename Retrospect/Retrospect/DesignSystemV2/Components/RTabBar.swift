//
//  RTabBar.swift
//  V2 lane 0 · components gap #1: the tab bar (Paper 02 · components, "c · tab bar" B18-0, master
//  c:tab-bar/system/rest B3X-0; items c:tab-bar/item/selected B4A-0 and /rest B46-0, B42-0, B3Y-0;
//  spec components/tab-bar.md, approved 20 Oct, version A). The four places: journal · podcasts ·
//  goals · you. No plate and no line: the page's own progressive blur (`.rProgressiveBlur(.tabEdge)`)
//  and canvas tint sit under it, so this view is only the slots.
//
//  Paper, 1:1: four slots of 72 × 48 (`size.tabItemWidth/Height`), 12 apart (`space3`), centred; each a
//  22 icon (`size.tabIcon`) over a Geist 11 label (`.tab` / `.tabSelected`: text-xs, tracking-label,
//  leading-snug), 2 apart (`size.borderRing`). Selected: icon and label `text.primary`, label medium,
//  icon at the emphasis weight. Rest: icon `icon.muted`, label `text.label`, regular. Selection is
//  weight, never colour (rule 3). The dock sits 32 above the screen's bottom edge in Paper (B3W-0),
//  which is the home-indicator inset: the host places the bar on the bottom safe area.
//
//  Icons: SF Symbols (founder, 21 Oct: Apple's symbols for every icon) standing in for Paper's inked
//  glyphs; logged as discrepancy L0-10 (the ink icons replace them, #422; their calm select is F631).
//  Pressed dims to opacity.pressed at once and back in 240ms; a
//  tapped change plays haptic.tab (never a programmatic one) and the items cross-fade their weights;
//  tapping the selected tab again asks the page to scroll to the top (rule 4).
//  A tab with no page yet (`available` leaves it out) is inert: drawn as Paper draws a resting tab,
//  but it can't be selected, plays no haptic, reads as dimmed to VoiceOver and says why (no dead
//  controls, v2-rules 5).
//  On a small phone the slots share the width down to 64 (`size.tabItemMinWidth`); at accessibility
//  sizes the labels hide and a long press shows the large-content viewer (iOS behaviour).
//
import SwiftUI

/// The four places, in the bar's order.
enum RTab: String, CaseIterable, Identifiable, Sendable {
    case journal, podcasts, goals, you

    var id: String {
        rawValue
    }

    /// The label (lowercase, key 2).
    var title: String {
        #if RETRO_DEMO
        // Retro Demo: the podcasts tab is the sessions page (voice journal v4)
        if self == .podcasts { return "sessions" }
        #endif
        return rawValue
    }

    /// The SF Symbol standing in for Paper's glyph (B4C-0, B48-0, B44-0, B40-0).
    var symbol: String {
        switch self {
        case .journal: "text.page"
        case .podcasts: "dot.radiowaves.left.and.right"
        case .goals: "target"
        case .you: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct RTabBar: View {
    @Binding var selection: RTab
    /// The tabs that have a page. The others are drawn at rest and are inert.
    var available: Set<RTab> = Set(RTab.allCases)
    /// The selected tab was tapped again: its page scrolls to the top.
    var reselect: (RTab) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Counts taps that changed the tab, so haptic.tab answers a tap and never a programmatic change
    /// (a deep link, sign-out, state restoration).
    @State private var tapChanges = 0
    /// The tab under a finger, from the touch-down frame (F166: a tab's icon comes alive on touch-down, not
    /// on release). Only the icon reads it; the switch itself still happens on the tap, never waits for it.
    @GestureState private var touched: RTabTouch?
    @State private var press = RTabPress()

    var body: some View {
        let contact = touched ?? press.held
        HStack(spacing: RDimension.space3) {
            ForEach(RTab.allCases) { tab in
                Button {
                    choose(tab)
                } label: {
                    RTabBarItem(
                        tab: tab, selected: tab == selection, touched: contact?.tab == tab,
                        selectionAct: Self.selectContact(contact, on: tab, selection: selection), showsLabel: !typeSize.isAccessibilitySize
                    )
                }
                .rPress(kind: .dim)
                .simultaneousGesture(touchDown(tab))
                .disabled(!available.contains(tab))
                .accessibilityLabel(tab.title)
                .accessibilityHint(available.contains(tab) ? Text(verbatim: "") : Text("not built yet"))
                .accessibilityAddTraits(tab == selection ? [.isSelected] : [])
                .accessibilityShowsLargeContentViewer {
                    Label(tab.title, systemImage: tab.symbol)
                }
                .accessibilityIdentifier("tab.\(tab.rawValue)")
            }
        }
        // centred like the system bar (B3W-0: justify-content center)
        .frame(maxWidth: .infinity)
        .sensoryFeedback(RHaptic.tab, trigger: tapChanges)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .onChange(of: touched) { ended, current in
            if let current {
                press.began(current)
            } else if let ended {
                // Keep the touch-down picture through the button's action, as before. A cancelled touch
                // clears here too, and its deferred cleanup cannot clear a newer contact.
                Task { @MainActor in press.ended(ended.id, current: touched) }
            }
        }
    }

    /// GestureState clears on cancellation as well as lift. The contact identity survives movement,
    /// so each new touch triggers once even when this is already the selected tab.
    private func touchDown(_ tab: RTab) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touched) { _, state, _ in
                guard available.contains(tab) else { return }
                state = RTabTouch.contact(tab, current: state)
            }
    }

    /// F631: the contact that plays a tab's select motion, or nil. Only a finger on a tab the user is not on plays it;
    /// a touch on the current tab (it scrolls its page to the top) leaves its icon still.
    static func selectContact(_ contact: RTabTouch?, on tab: RTab, selection: RTab) -> AnyHashable? {
        guard let contact, contact.tab == tab, tab != selection else { return nil }
        return AnyHashable(contact.id)
    }

    private func choose(_ tab: RTab) {
        // an inert tab never selects (the button is disabled too; this holds for any caller)
        guard available.contains(tab) else { return }
        guard tab != selection else {
            reselect(tab)
            return
        }
        // written plainly: the bar animates its own look, the page swap is the host's business
        selection = tab
        tapChanges += 1
    }
}

/// One slot: the icon over its label, the pair centred in 72 × 48 (Paper's flex centring).
private struct RTabBarItem: View {
    let tab: RTab
    let selected: Bool
    /// A finger is on this tab: its icon comes alive now, before the tap lands (F166).
    var touched = false
    var selectionAct: AnyHashable?
    let showsLabel: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: RDimension.sizeBorderRing) {
            if DesignV2.inkIcons, let glyph = RGlyph(symbol: tab.symbol) {
                // F166: the icon plays its select motion from the touch-down frame and settles at the selected stroke,
                // 2.0; the tab it leaves only eases its stroke back. It never holds up the switch.
                // F631, calm: the icon never leaves the bar. It draws back a little and settles (journal's lines are
                // written, podcasts' arcs and goals' outer ring settle, you's outer nodes open), over
                // motion.duration.tabSelect. It plays for a finger on a tab the user is not on, and for nothing else:
                // not a touch on the current tab, not a swipe between pages, not a programmatic change.
                RIcon(
                    glyph,
                    size: RDimension.sizeTabIcon,
                    tint: selected ? RColor.textPrimary : RColor.iconMuted,
                    weight: selected || touched ? .selected : .regular,
                    selectionAct: selectionAct,
                    selectsOnContact: true
                )
            } else {
                RSymbol(
                    name: tab.symbol,
                    size: .tab,
                    tint: selected ? RColor.textPrimary : RColor.iconMuted,
                    // the emphasis outline (2.2 against 1.75) as the symbol's next weight up
                    weight: selected ? .semibold : .regular
                )
            }
            if showsLabel {
                Text(tab.title)
                    .rText(selected ? .tabSelected : .tab)
                    .foregroundStyle(selected ? RColor.textPrimary : RColor.textLabel)
                    .lineLimit(1)
            }
        }
        // shares the width on a small phone, never below 64; 48 tall (a 44 target and then some)
        .frame(minWidth: RDimension.sizeTabItemMinWidth, maxWidth: RDimension.sizeTabItemWidth)
        .frame(minHeight: RDimension.sizeTabItemHeight)
        .contentShape(Rectangle())
        // tab-bar.md "change": old weight down, new weight up over 140ms; Reduce Motion: at once
        .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationFast), value: selected)
    }
}

#if DEBUG
/// Lab page "tabbar": the master (journal selected) on Paper's bottom-240 phone crop, each tab
/// selected in turn, and a live bar to tap (the "again" count shows a reselect).
struct RTabBarGallery: View {
    @State private var live = RTab.journal
    @State private var reselects = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space6) {
                Text("tab bar · master").rText(.labelMedium).foregroundStyle(RColor.textSecondary)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                RTabBar(selection: .constant(.journal))
                Text("each selected").rText(.labelMedium).foregroundStyle(RColor.textSecondary)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                ForEach(RTab.allCases) { tab in
                    RTabBar(selection: .constant(tab))
                }
                Text("live · tapped again \(reselects)×").rText(.labelMedium).foregroundStyle(RColor.textSecondary)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                RTabBar(selection: $live) { _ in reselects += 1 }
            }
            .padding(.vertical, RDimension.spaceScreenMargin)
        }
        .background(RColor.backgroundCanvas)
    }
}

#Preview("tab bar") { RTabBarGallery() }
#endif

/// One physical contact: movement keeps its identity; GestureState end/cancel drops it.
struct RTabTouch: Equatable {
    let tab: RTab
    let id = UUID()

    static func contact(_ tab: RTab, current: Self?) -> Self {
        if let current, current.tab == tab {
            return current
        }
        return Self(tab: tab)
    }
}

/// Holds the touch-down picture through the button's release transaction, never through another contact.
struct RTabPress {
    private(set) var held: RTabTouch?

    mutating func began(_ contact: RTabTouch) {
        held = contact
    }

    mutating func ended(_ id: UUID, current: RTabTouch?) {
        guard current == nil, held?.id == id else { return }
        held = nil
    }
}
