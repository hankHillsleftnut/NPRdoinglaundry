//
//  PrivacyDial.swift
//  Change 47 (F151, F222, F229), redone for F325 (founder, 16 Nov: "I don't want the subtitle on the privacy page
//  to change, and I don't want to have to tap the privacy lock icon ... a smooth animation that automatically
//  plays"; and, on seeing the centre become a dial face: "the icon should not change from the lock to a safe dial").
//  About a second and a half after the page is up, once, by itself:
//  - hairline rings grow out round the icon (staggered, on the pop spring) and the dial's marks show on the ring;
//  - the marks turn the safe's combination notch by notch, in the icon's own blues, with a click for each notch;
//  - the marks and rings fade, and the page is exactly as it was.
//  The lock in the centre stays the lock the whole time: only what is round it turns. Nothing else on the page
//  changes or moves: the title and the description are never touched, and there is no tap. At rest nothing is added
//  to the original icon (F229). Reduce Motion: the rings and marks fade in and out; nothing turns and nothing grows.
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

    /// F325: "a second or two" after the page is up, it plays by itself.
    static let autoplayDelay: Double = 1.5 // literal-ok: the founder's second or two
    /// How long the finished dial rests before it turns back into the lock, and how long Reduce Motion shows it.
    static let rest = RNumber.motionDurationSlow * 2
    static let stillRest = RNumber.motionDurationReveal

    /// It plays once a visit: never again after it has played, and never on a tap.
    static func autoplays(played: Bool) -> Bool {
        !played
    }

    /// How many hairline rings show: none at rest, three while the dial plays.
    static func rings(open: Bool) -> Int {
        open ? 3 : 0 // literal-ok: three rings
    }
}

/// The privacy page's orb with its moment: plays the dial once, by itself.
struct PrivacyDialOrb: View {
    var compact = false
    @State private var open = false
    @State private var angle: Double = 0
    @State private var clicks = 0
    @State private var lands = 0
    @State private var played = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // the orb itself never changes (the lock stays the lock): the dial is only what is laid round it
        PrivacyOrb(compact: compact)
            .overlay { PrivacyDialMarks(open: open, angle: angle) }
            .sensoryFeedback(RHaptic.tearTick, trigger: clicks)
            .sensoryFeedback(RHaptic.reveal, trigger: lands)
            .task {
                guard PrivacyDial.autoplays(played: played) else { return }
                try? await Task.sleep(for: .seconds(PrivacyDial.autoplayDelay))
                guard !Task.isCancelled, PrivacyDial.autoplays(played: played) else { return }
                played = true
                await play()
            }
            .accessibilityIdentifier("privacy.orb")
    }

    @MainActor
    private func play() async {
        open = true
        if reduceMotion {
            try? await Task.sleep(for: .seconds(PrivacyDial.stillRest))
        } else {
            // the rings and marks are in before they turn
            try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 2))
            for turn in PrivacyDial.turns {
                for _ in 0 ..< Int(abs(turn) / PrivacyDial.notch) {
                    guard !Task.isCancelled else { break }
                    withAnimation(RMotion.snappy) { angle += turn > 0 ? PrivacyDial.notch : -PrivacyDial.notch }
                    clicks += 1
                    try? await Task.sleep(for: .seconds(RNumber.motionDurationInstant))
                }
                try? await Task.sleep(for: .seconds(RNumber.motionDurationFast))
            }
            try? await Task.sleep(for: .seconds(PrivacyDial.rest))
        }
        // the rings and marks go: the page is exactly as it was
        lands += 1
        open = false
    }
}

/// The rings and the dial's marks, laid over the orb while the dial plays.
struct PrivacyDialMarks: View {
    let open: Bool
    let angle: Double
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
                    .animation(
                        reduceMotion
                            ? RMotion.standard(RNumber.motionDurationSlow)
                            : open ? RMotion.pop.delay(RNumber.motionStagger * Double(ring)) : RMotion.exit(RNumber.motionDurationSlow),
                        value: open
                    )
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
            .animation(RMotion.standard(RNumber.motionDurationSlow), value: open)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Each ring a little fainter than the one inside it; none at rest.
    private func ringOpacity(_ ring: Int) -> Double {
        guard ring < PrivacyDial.rings(open: open) else { return 0 }
        return 1 - Double(ring) * 0.25 // literal-ok: fainter outward
    }
}
