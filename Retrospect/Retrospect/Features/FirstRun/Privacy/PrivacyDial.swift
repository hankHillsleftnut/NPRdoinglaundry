//
//  PrivacyDial.swift
//  Change 47 (F151, F222, F229): the privacy page's moment. F276 (change 2): it plays by itself once the page is up
//  (after the page's own arrival), and a tap on the lock plays it again. The lock becomes a safe's dial:
//  hairline rings grow out round the icon (staggered, on the pop spring), the dial's marks turn notch by notch
//  in the icon's own blues, with a click for each notch, "locked." shows under the title, and then the rings
//  fade and the page is exactly as it was. By default nothing is added to the original icon. Reduce Motion:
//  the rings and the line appear and go with a short cross-fade; nothing turns.
//
import SwiftUI

enum PrivacyDial {
    /// The dial's three turns, in degrees: right, back left, then right again.
    static let turns: [Double] = [140, -90, 50] // literal-ok: a safe's combination
    /// One notch, in degrees: one click.
    static let notch: Double = 10 // literal-ok: 36 marks round the dial
    static var notchCount: Int {
        turns.reduce(0) { $0 + Int(abs($1) / notch) }
    }

    static let line = "locked. it stays yours."

    /// F276 (change 2): it plays by itself once the page has arrived (its staggered rise and the progress line),
    /// so nobody has to find it behind a tap.
    static let autoplayDelay = RNumber.motionDurationSlow * 3 // literal-ok: three slow beats, once the page is up

    /// How many hairline rings show: none at rest, three while the surprise plays.
    static func rings(open: Bool) -> Int {
        open ? 3 : 0 // literal-ok: three rings
    }
}

/// The rings and the dial's marks, laid over the orb. Plays when `trigger` changes.
struct PrivacyDialOverlay: View {
    let trigger: Int
    @Binding var saying: Bool
    @State private var open = false
    @State private var angle: Double = 0
    @State private var clicks = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let marks = 36 // literal-ok: one per notch
    private static let ringBase: CGFloat = 96 // literal-ok: just outside the orb's ring
    private static let ringStep: CGFloat = 30 // literal-ok: ring spacing
    private static let markRadius: CGFloat = 74 // literal-ok: on the orb's ring

    var body: some View {
        ZStack {
            ForEach(0 ..< 3, id: \.self) { ring in // literal-ok: three rings
                Circle()
                    .strokeBorder(RColor.orbRingEdge, lineWidth: RDimension.sizeBorderHairline)
                    .frame(width: Self.ringBase + CGFloat(ring) * Self.ringStep, height: Self.ringBase + CGFloat(ring) * Self.ringStep)
                    .scaleEffect(open || reduceMotion ? 1 : RNumber.motionScalePopoverFrom)
                    .opacity(ringOpacity(ring))
                    .animation(open ? RMotion.pop.delay(RNumber.motionStagger * Double(ring)) : RMotion.exit(RNumber.motionDurationBase), value: open)
            }
            ForEach(0 ..< Self.marks, id: \.self) { mark in
                RShape.pill
                    .fill(mark % 9 == 0 ? RColor.glowPrimaryGradientBottom : RColor.glowPrimaryGradientTop.opacity(RNumber.opacityDimmed * 2))
                    .frame(width: RDimension.sizeBorderRing, height: mark % 9 == 0 ? RDimension.space2 : RDimension.space1) // literal-ok: a long mark every 90°
                    .offset(y: -Self.markRadius)
                    .rotationEffect(.degrees(Double(mark) * PrivacyDial.notch))
            }
            .rotationEffect(.degrees(angle))
            .opacity(open ? 1 : 0)
            .animation(RMotion.standard(RNumber.motionDurationFast), value: open)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(RHaptic.tearTick, trigger: clicks)
        .task(id: trigger) {
            guard trigger > 0 else { return }
            await play()
        }
    }

    /// Each ring a little fainter than the one inside it; none at rest.
    private func ringOpacity(_ ring: Int) -> Double {
        guard ring < PrivacyDial.rings(open: open) else { return 0 }
        return 1 - Double(ring) * 0.25 // literal-ok: fainter outward
    }

    @MainActor
    private func play() async {
        open = true
        if !reduceMotion {
            try? await Task.sleep(for: .seconds(RNumber.motionDurationBase))
            for turn in PrivacyDial.turns {
                for _ in 0 ..< Int(abs(turn) / PrivacyDial.notch) {
                    withAnimation(RMotion.snappy) { angle += turn > 0 ? PrivacyDial.notch : -PrivacyDial.notch }
                    clicks += 1
                    try? await Task.sleep(for: .seconds(RNumber.motionDurationInstant))
                }
                try? await Task.sleep(for: .seconds(RNumber.motionDurationFast))
            }
        }
        saying = true
        try? await Task.sleep(for: .seconds(RNumber.motionDurationReveal))
        saying = false
        open = false
    }
}
