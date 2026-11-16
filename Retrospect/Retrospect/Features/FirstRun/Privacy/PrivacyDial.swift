//
//  PrivacyDial.swift
//  Change 47 (F151, F222, F229), redone for F325 (founder, 16 Nov: "I don't want the subtitle on the privacy page
//  to change, and I don't want to have to tap the privacy lock icon ... it should take a second or two, and then the
//  privacy icon should turn into a safe dial, and then it should revert back ... a smooth animation that
//  automatically plays").
//  About a second and a half after the page is up, once, by itself:
//  - the lock turns out of the lit disc as a safe's dial turns into it (one object changing, never two at once);
//  - hairline rings grow out round the icon (staggered, on the pop spring) and the dial's marks show on the ring;
//  - the dial turns its combination notch by notch, in the icon's own blues, with a click for each notch;
//  - the dial turns back into the lock, the rings fade, and the page is exactly as it was.
//  Nothing else on the page changes or moves: the title and the description are never touched, and there is no tap.
//  At rest nothing is added to the original icon (F229). Reduce Motion: the lock cross-fades to the dial and back;
//  nothing turns and nothing grows.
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

    /// What the lit disc shows: the lock, or the dial's face.
    struct Face: Equatable {
        var lockOpacity: Double
        var dialOpacity: Double
        /// The lock turns away as the dial turns in, a quarter turn, so one becomes the other.
        var lockTurn: Double
        var dialTurn: Double
        /// The leaving glyph softens as it goes.
        var lockBlur: CGFloat
        var dialBlur: CGFloat
    }

    static let quarter: Double = 90 // literal-ok: a quarter turn
    static let soften: CGFloat = RDimension.space1

    static func face(open: Bool, reduceMotion: Bool) -> Face {
        let turn = reduceMotion ? 0 : quarter
        let blur = reduceMotion ? 0 : soften
        return open
            ? Face(lockOpacity: 0, dialOpacity: 1, lockTurn: turn, dialTurn: 0, lockBlur: blur, dialBlur: 0)
            : Face(lockOpacity: 1, dialOpacity: 0, lockTurn: 0, dialTurn: -turn, lockBlur: 0, dialBlur: blur)
    }

    /// The glyph's change: a settling spring with visible mass; with Reduce Motion a plain short fade.
    static func morph(reduceMotion: Bool) -> Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationSlow) : RMotion.settle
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
        PrivacyOrb(compact: compact, face: PrivacyDial.face(open: open, reduceMotion: reduceMotion), angle: angle)
            .overlay { PrivacyDialMarks(open: open, angle: angle) }
            .animation(PrivacyDial.morph(reduceMotion: reduceMotion), value: open)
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
            // the dial is in before it turns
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
        // back to the lock: the page is exactly as it was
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

/// The safe dial's face, drawn in the lit disc in the lock's own white: a knurled edge of short marks with a longer
/// one each quarter, a hub, and the index mark the combination is read against. It turns with `angle`.
struct PrivacyDialFace: View {
    let angle: Double

    private static let marks = 24 // literal-ok: marks round the face
    private static let edge: CGFloat = 26 // literal-ok: inside the 76 disc's rim
    private static let hub: CGFloat = 18 // literal-ok: the knob at the centre

    var body: some View {
        ZStack {
            ForEach(0 ..< Self.marks, id: \.self) { mark in
                let long = mark % 6 == 0 // literal-ok: a long mark each quarter
                RShape.pill
                    .fill(RColor.glowPrimaryForeground.opacity(long ? 1 : RNumber.opacityDimmed * 2))
                    .frame(width: RDimension.sizeBorderRing, height: long ? RDimension.space2 : RDimension.space1)
                    .offset(y: -Self.edge)
                    .rotationEffect(.degrees(Double(mark) * 360 / Double(Self.marks))) // literal-ok: round the face
            }
            Circle()
                .strokeBorder(RColor.glowPrimaryForeground, lineWidth: RDimension.sizeBorderRing)
                .frame(width: Self.hub, height: Self.hub)
            // the index: from the hub toward the top mark
            RShape.pill
                .fill(RColor.glowPrimaryForeground)
                .frame(width: RDimension.sizeBorderRing, height: RDimension.space2)
                .offset(y: -(Self.hub / 2 + RDimension.space1))
        }
        .rotationEffect(.degrees(angle))
        .accessibilityHidden(true)
    }
}
