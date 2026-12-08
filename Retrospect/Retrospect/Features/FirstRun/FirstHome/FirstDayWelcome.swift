//
//  FirstDayWelcome.swift
//  FH.home: the welcome inside the first home card (Paper ON-13 1FJH-0): the inky
//  "welcome, sam." (display-inky text-3xl, ink title, tracking title, leading tight, text.primary) over
//  one line (font-text text-body, leading normal, text.secondary), spacing-2 apart.
//
import SwiftUI

extension RTextStyle {
    /// The welcome's line (Paper 1FJI-0: --font-text, --text-body, --leading-normal, no tracking).
    static let welcomeLine = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: RTextStyle.bodyReading.leading,
        relativeTo: .body
    )
}

struct FirstDayWelcome: View {
    let name: String?
    /// F658: the journal's welcome on a later day says its own line under the name.
    var line = FirstDay.welcomeLine
    /// W1 B: a noticed sentence longer than the card's one line is held to two; nil lets the line run.
    var lineLimit: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            Text(FirstDay.welcome(name: name))
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(line)
                .rText(.welcomeLine)
                .foregroundStyle(RColor.textSecondary)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("firstHome.welcome")
    }
}

extension FirstDay {
    /// Change 50 (F155): the words beside the arrow that points to the journal box.
    static let pointerLine = "tell us something new"
}

/// Change 50 (F231): the seal, pressed onto the welcome card's corner once, as the card arrives: it comes
/// down large and turned, and settles small and straight on the pop spring. Reduce Motion: it is just there.
struct FirstDaySeal: View {
    /// How long after it appears the seal is pressed on (F331: after the card has risen and settled).
    var after = FirstDayEntrance.sealAtRest
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size = RDimension.space12

    var body: some View {
        let on = pressed || reduceMotion
        RSeal()
            .frame(width: Self.size, height: Self.size)
            .rotationEffect(.degrees(on ? 12 : -30)) // literal-ok: pressed at a slight turn, from a quarter turn
            .scaleEffect(on ? 1 : 1.6) // literal-ok: comes down from larger, as if pressed
            .opacity(on ? 1 : 0)
            .offset(x: RDimension.space3, y: -RDimension.space4)
            .sensoryFeedback(RHaptic.reveal, trigger: pressed)
            .task {
                guard !reduceMotion else { return }
                try? await Task.sleep(for: .seconds(after))
                withAnimation(RMotion.pop) { pressed = true }
            }
            .allowsHitTesting(false)
    }
}

/// Change 50 (F155, F231): a dotted, stretchy arrow from "tell us something new" down to the journal box.
/// F332 (founder, 16 Nov): the words sit a little higher, with a small circle beside them on their own line; the
/// dotted line leaves the circle, curves to the left and then back down to the box, and ends in a solid, filled
/// head. The circle and the words come first, the line draws itself from the circle, the head lands, and it reaches
/// for the box three times and rests. It fades away while you type (F276). Reduce Motion: it is just there.
struct FirstDayPointer: View {
    /// The box has the keyboard, or words in it: the pointer has done its job for now.
    var typing = false
    @State private var tied = false
    @State private var drawn: CGFloat = 0
    @State private var headed = false
    @State private var stretch: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The arrow's room, and so the pointer's height.
    static let height = RDimension.space16 + RDimension.space5
    static let width = RDimension.space10 + RDimension.space1
    /// F297 (founder, 16 Nov: "dont remove tell us something new, just have it closer to the message area"): how far
    /// above the journal's box the arrow's head rests.
    static let restGap = RDimension.space2

    static func opacity(typing: Bool) -> Double {
        typing ? 0 : 1
    }

    var body: some View {
        let still = reduceMotion
        // the circle is on the words' own line: the row is lined up on the circle's centre, not the arrow's
        HStack(alignment: .center, spacing: RDimension.space2) {
            arrow(still: still)
                .frame(width: Self.width, height: Self.height)
                .alignmentGuide(VerticalAlignment.center) { _ in RStretchArrow.startY }
            Text(FirstDay.pointerLine)
                .rText(.welcomeLine)
                .foregroundStyle(RColor.textSecondary)
                .opacity(still || tied ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, RDimension.space8)
        .opacity(Self.opacity(typing: typing))
        .animation(RMotion.standard(RNumber.motionDurationBase), value: typing)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(typing)
        .accessibilityIdentifier("firstHome.pointer")
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 4))
            withAnimation(RMotion.pop) { tied = true }
            try? await Task.sleep(for: .seconds(RNumber.motionDurationBase))
            withAnimation(RMotion.standard(RNumber.motionDurationReveal)) { drawn = 1 }
            try? await Task.sleep(for: .seconds(RNumber.motionDurationReveal - RNumber.motionDurationFast))
            withAnimation(RMotion.pop) { headed = true }
            try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 2))
            for _ in 0 ..< 3 { // literal-ok: reaches three times, then rests
                withAnimation(RMotion.snappy) { stretch = 1 }
                try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow))
                withAnimation(RMotion.pop) { stretch = 0 }
                try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 4))
            }
        }
    }

    /// The circle, the dotted line leaving it, and the solid head.
    private func arrow(still: Bool) -> some View {
        ZStack {
            RStretchArrow(stretch: stretch)
                .trim(from: 0, to: still ? 1 : drawn)
                .stroke(RColor.textSecondary, style: StrokeStyle(
                    lineWidth: RDimension.sizeBorderRing, lineCap: .round, lineJoin: .round,
                    dash: [RDimension.sizeBorderDefault, RDimension.space1 + 2] // literal-ok: dots 6 apart
                ))
            RStretchArrowDot()
                .fill(RColor.textSecondary)
                .opacity(still || tied ? 1 : 0)
            // solid and filled, never dashed, its three corners rounded
            RStretchArrowHead(stretch: stretch)
                .fill(RColor.textSecondary)
                .opacity(still || headed ? 1 : 0)
        }
    }
}
