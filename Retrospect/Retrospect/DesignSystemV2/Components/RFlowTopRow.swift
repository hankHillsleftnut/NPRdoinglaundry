//
//  RFlowTopRow.swift
//  O.bar-row (change 37, F140): the one top of every first-run page that carries the flow's progress bar
//  (questions, privacy, connect, getting ready). The quiet back chevron and the bar share one line: the
//  chevron's 32 circle on the page margin inside its 44 hit area, the bar filling the rest to the other
//  margin, both centred on the row. With no way back (the first question, getting ready) the chevron is
//  hidden but keeps its space, so the bar is the same length in the same place on every page and never
//  jumps between them. Nothing on the right (no skip: screen-rules 6). The bar is `RProgressHairline`
//  (ink on the track, the map spring); a different bar (the checkpoint bar, change 45) replaces it here,
//  once, for every page.
//
import SwiftUI

struct RFlowTopRow: View {
    /// The row's two parts, for whoever lays out against them (and the layout tests).
    enum Part: Hashable {
        case back, bar
    }

    /// Where each part ended up, as anchors (read with `overlayPreferenceValue` and a `GeometryReader`).
    struct PartsKey: PreferenceKey {
        static var defaultValue: [Part: Anchor<CGRect>] {
            [:]
        }

        static func reduce(value: inout [Part: Anchor<CGRect>], nextValue: () -> [Part: Anchor<CGRect>]) {
            value.merge(nextValue()) { _, new in new }
        }
    }

    /// The chevron's 44 hit area reaches this far past its 32 circle on each side.
    static let hitOverhang = (RDimension.sizeTouchTarget - RDimension.sizeControlSmall) / 2
    /// Between the chevron's hit area and the bar, so the circle's edge and the bar are `space3` apart.
    static let gap = RDimension.space3 - hitOverhang

    /// The room the chevron takes before the bar: its 32 circle and the gap. Mirrored on the right (F276).
    static let chevronRoom = RDimension.sizeControlSmall + RDimension.space3

    /// B20 (founder's phone, 16 Nov, rec-1420 2:22): five quick presses on the chevron walked from connect through
    /// privacy and three questions to question 1 in one second, each new page's chevron landing under the same finger.
    /// A page's chevron takes presses only once the page has been up this long, so a burst of presses stops at the
    /// page it reaches; back between the questions of one page (one row, already armed) is as quick as ever.
    static let backArmsAfter: Duration = .milliseconds(450)

    /// Whether the chevron takes a press: there is a way back and the page has been up long enough.
    static func takesPress(hasBack: Bool, armed: Bool) -> Bool {
        hasBack && armed
    }

    @State private var armed = false

    /// 0…1: how far the whole first run's bar is filled.
    let fraction: Double
    /// The page's name in its identifiers: "<id>.back", "<id>.progress".
    let id: String
    /// The page's side margin (24; 20 on the smallest phones).
    var margin: CGFloat = RDimension.spaceScreenMargin
    /// What VoiceOver says for the bar in place of "progress" and a percentage.
    var barLabel: String?
    /// The way back; nil hides the chevron and keeps its space.
    var back: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: Self.gap) {
            chevron
            // changes 45 (F150, F220): the checkpoint bar, one shape for every first-run page
            RCheckpointBar(fraction: fraction, label: barLabel)
                .accessibilityIdentifier("\(id).progress")
                .anchorPreference(key: PartsKey.self, value: .bounds) { [.bar: $0] }
        }
        // the 44 hit area is centred on its 32 circle; the circle's edge sits on the margin, as in Paper
        .padding(.leading, margin - Self.hitOverhang)
        // F276 (change 4): the chevron's room mirrored as empty space on the right, so the bar always sits centred
        // on the page, with the chevron or without it
        .padding(.trailing, margin + Self.chevronRoom)
        .frame(height: RDimension.sizeNavBar)
    }

    /// Paper c:top-bar/onboarding: the chevron in a 32 wash circle inside a 44 hit area.
    private var chevron: some View {
        RIconButton.onboardingBack { back?() }
            .opacity(back == nil ? 0 : 1)
            .animation(RMotion.standard(RNumber.motionDurationFast), value: back == nil)
            .allowsHitTesting(Self.takesPress(hasBack: back != nil, armed: armed))
            .task {
                try? await ContinuousClock().sleep(for: Self.backArmsAfter)
                armed = !Task.isCancelled
            }
            .accessibilityHidden(back == nil)
            .accessibilityIdentifier("\(id).back")
            .anchorPreference(key: PartsKey.self, value: .bounds) { [.back: $0] }
    }
}

#if DEBUG
#Preview("flow top row") {
    VStack(spacing: RDimension.space6) {
        RFlowTopRow(fraction: 0.3, id: "preview") {}
        RFlowTopRow(fraction: 0.14, id: "preview")
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .background(RColor.backgroundCanvas)
}
#endif
