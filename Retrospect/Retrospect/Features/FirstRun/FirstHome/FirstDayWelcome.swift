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

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            Text(FirstDay.welcome(name: name))
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(FirstDay.welcomeLine)
                .rText(.welcomeLine)
                .foregroundStyle(RColor.textSecondary)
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
                try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 2))
                withAnimation(RMotion.pop) { pressed = true }
            }
            .allowsHitTesting(false)
    }
}

/// Change 50 (F155, F231): a dotted, stretchy arrow from the first day's card down to the journal box,
/// with "tell us something new". It draws itself in, then reaches for the box three times and rests.
struct FirstDayPointer: View {
    @State private var drawn: CGFloat = 0
    @State private var stretch: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The arrow's room, and so the pointer's height.
    static let height = RDimension.space16 + RDimension.space5
    /// F297 (founder, 16 Nov: "dont remove tell us something new, just have it closer to the message area"): how far
    /// above the journal's box the arrow's head rests.
    static let restGap = RDimension.space2

    var body: some View {
        HStack(alignment: .top, spacing: RDimension.space2) {
            RStretchArrow(stretch: stretch)
                .trim(from: 0, to: reduceMotion ? 1 : drawn)
                .stroke(RColor.textSecondary, style: StrokeStyle(
                    lineWidth: RDimension.sizeBorderRing, lineCap: .round, lineJoin: .round,
                    dash: [RDimension.sizeBorderDefault, RDimension.space1 + 2] // literal-ok: dots 6 apart
                ))
                .frame(width: RDimension.space10, height: Self.height)
            Text(FirstDay.pointerLine)
                .rText(.welcomeLine)
                .foregroundStyle(RColor.textSecondary)
                .padding(.top, RDimension.space4)
                .opacity(reduceMotion || drawn > 0.5 ? 1 : 0) // literal-ok: the words come once the arrow is half drawn
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, RDimension.space8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("firstHome.pointer")
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 4))
            withAnimation(RMotion.standard(RNumber.motionDurationReveal)) { drawn = 1 }
            try? await Task.sleep(for: .seconds(RNumber.motionDurationReveal + RNumber.motionDurationSlow))
            for _ in 0 ..< 3 { // literal-ok: reaches three times, then rests
                withAnimation(RMotion.snappy) { stretch = 1 }
                try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow))
                withAnimation(RMotion.pop) { stretch = 0 }
                try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 4))
            }
        }
    }
}
