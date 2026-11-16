//
//  RCheckpointBar.swift
//  Changes 45 and 46 (F150, F152, F220, F221, F228): the first run's progress as one line with checkpoint
//  circles fused into it by smooth fillets (one path: a snake that has eaten the circles). The ink fills it like
//  a liquid: its front is a meniscus that leans as it runs and sloshes back as it settles. Each circle swells as a
//  continuous function of where the front is: it starts the instant the front touches its edge, crests while it
//  fills and rests at full size, so nothing waits on a step. The unfilled line is a hair darker than a track so it
//  reads. The "knows you" meter is the same bar, bouncier (a springy overshoot and a wobble).
//  F326 (founder, 16 Nov: "the black UI needs to fill that blob"): a front that has reached a circle fills all of
//  it. The liquid runs ahead as it enters a circle, so by the time it rests there the whole swelling is ink, its
//  far side and the fillet back to the line too; before, the meniscus cut the circle's far side off and left a
//  grey sliver. Past the circle the front waits for the line to catch up, so it never steps back.
//
import SwiftUI

/// Each checkpoint circle's radius, animatable together.
struct RCheckpointRadii: VectorArithmetic {
    var values: [CGFloat]

    static var zero: RCheckpointRadii {
        RCheckpointRadii(values: [])
    }

    private static func combine(_ lhs: RCheckpointRadii, _ rhs: RCheckpointRadii, _ op: (CGFloat, CGFloat) -> CGFloat) -> RCheckpointRadii {
        let count = max(lhs.values.count, rhs.values.count)
        return RCheckpointRadii(values: (0 ..< count).map {
            op($0 < lhs.values.count ? lhs.values[$0] : 0, $0 < rhs.values.count ? rhs.values[$0] : 0)
        })
    }

    static func + (lhs: RCheckpointRadii, rhs: RCheckpointRadii) -> RCheckpointRadii {
        combine(lhs, rhs, +)
    }

    static func - (lhs: RCheckpointRadii, rhs: RCheckpointRadii) -> RCheckpointRadii {
        combine(lhs, rhs, -)
    }

    mutating func scale(by rhs: Double) {
        values = values.map { $0 * CGFloat(rhs) }
    }

    var magnitudeSquared: Double {
        values.reduce(0) { $0 + Double($1 * $1) }
    }
}

/// The line with its circles as one outline. Where the line meets a circle a fillet rounds the corner.
struct RCheckpointShape: Shape {
    var stops: [CGFloat]
    var radii: RCheckpointRadii
    var thickness: CGFloat = RDimension.sizeProgress
    var fillet: CGFloat = RDimension.space2

    var animatableData: RCheckpointRadii {
        get { radii }
        set { radii = newValue }
    }

    /// A circle's centre along a bar of `width`; the last sits a radius in from the end.
    static func centre(_ stop: CGFloat, width: CGFloat) -> CGFloat {
        stop * (width - RCheckpointBar.big)
    }

    /// How far from a circle's centre its swelling runs before the outline is the plain line again: the circle and
    /// the fillet that rounds it into the line.
    static func reach(radius: CGFloat, thickness: CGFloat = RDimension.sizeProgress, fillet: CGFloat = RDimension.space2) -> CGFloat {
        let line = thickness / 2
        guard radius > line else { return 0 }
        // the fillet shrinks with a small circle, so a swelling circle grows out of the line
        let soft = min(fillet, (radius - line) * 2)
        return max((radius + soft) * (radius + soft) - (line + soft) * (line + soft), 0).squareRoot()
    }

    /// Half the outline's height at `x`.
    private func half(_ x: CGFloat, width: CGFloat) -> CGFloat {
        let line = thickness / 2
        var height = line
        if x < line {
            height = max(line * line - (line - x) * (line - x), 0).squareRoot()
        } else if x > width - line {
            height = max(line * line - (x - (width - line)) * (x - (width - line)), 0).squareRoot()
        }
        for (index, stop) in stops.enumerated() where index < radii.values.count {
            let radius = radii.values[index]
            guard radius > line else { continue }
            let distance = abs(x - Self.centre(stop, width: width))
            let soft = min(fillet, (radius - line) * 2)
            let reach = Self.reach(radius: radius, thickness: thickness, fillet: fillet)
            let touch = reach * radius / (radius + soft)
            if distance <= touch {
                height = max(height, max(radius * radius - distance * distance, 0).squareRoot())
            } else if distance < reach {
                height = max(height, (line + soft) - max(soft * soft - (reach - distance) * (reach - distance), 0).squareRoot())
            }
        }
        return height
    }

    func path(in rect: CGRect) -> Path {
        let step = RDimension.sizeBorderHairline // literal-ok: sampled every half point
        let xs = Array(stride(from: CGFloat(0), through: rect.width, by: step))
        var path = Path()
        for (index, x) in xs.enumerated() {
            let point = CGPoint(x: rect.minX + x, y: rect.midY - half(x, width: rect.width))
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        for x in xs.reversed() {
            path.addLine(to: CGPoint(x: rect.minX + x, y: rect.midY + half(x, width: rect.width)))
        }
        path.closeSubpath()
        return path
    }
}

/// The filled part: up to the front, which ends in a meniscus that leans with `lean` (−1…1).
struct RLiquidMask: Shape {
    var progress: CGFloat
    var lean: CGFloat
    /// The bar's checkpoints: the front runs ahead through each, so a reached circle is filled whole (F326).
    var stops: [CGFloat] = []

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, lean) }
        set { progress = newValue.first; lean = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let start = RCheckpointBar.grow(progress)
        let bulge = rect.height * RCheckpointBar.meniscus * start
        // the curve's furthest point lands on the tip (3/4 of the control's reach)
        let front = RCheckpointBar.front(progress: progress, width: rect.width, height: rect.height, stops: stops)
        let base = front - bulge * RCheckpointBar.cubicReach
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + base + lean * bulge, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.minX + base - lean * bulge, y: rect.maxY),
            control1: CGPoint(x: rect.minX + base + bulge + lean * bulge, y: rect.midY),
            control2: CGPoint(x: rect.minX + base + bulge - lean * bulge, y: rect.midY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct RCheckpointBar: View {
    /// 0…1.
    let fraction: Double
    var stops: [CGFloat] = RCheckpointBar.flowStops
    /// The "knows you" meter: a springier fill with more slosh.
    var bouncy = false
    /// What VoiceOver says in place of "progress" and a percentage.
    var label: String?

    /// The first run's checkpoints, evenly spaced: connect, your episode, home.
    static let flowStops: [CGFloat] = [1.0 / 3, 2.0 / 3, 1] // literal-ok: thirds
    /// A reached circle's radius, and a waiting one's.
    static let big = RDimension.space2 + RDimension.sizeBorderDefault
    static let small = RDimension.space1
    /// The meniscus' depth, as a share of the bar's height.
    static let meniscus: CGFloat = 0.4 // literal-ok: a shallow liquid edge
    /// How far the swell crests past full size while a circle fills, as a share of its radius.
    static let crest: CGFloat = 0.35 // literal-ok: a visible crest

    @State private var shown: CGFloat = 0
    @State private var lean: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The front grows in over the first eighth, so nothing shows before the first answer.
    static func grow(_ progress: CGFloat) -> CGFloat {
        min(max(progress * 8, 0), 1) // literal-ok: an eighth of the bar
    }

    /// Where the liquid's front reaches: a reached circle's far edge at its stop, never past it.
    static func tip(progress: CGFloat, width: CGFloat) -> CGFloat {
        RCheckpointShape.centre(progress, width: width) + big * grow(progress)
    }

    /// The meniscus' furthest point, as a share of its control points' reach (a cubic's 3/4).
    static let cubicReach: CGFloat = 0.75 // literal-ok: a cubic's reach

    /// F326: how far past a filled circle's far edge the ink runs so the whole swelling is ink: the fillet back to
    /// the line, and the meniscus' own depth (its top and bottom trail its middle by that much).
    static func cover(height: CGFloat) -> CGFloat {
        RCheckpointShape.reach(radius: big) - big + height * meniscus * cubicReach
    }

    /// Where the ink's front is drawn. On the plain line it is `tip`. Entering a circle it runs ahead, further the
    /// further in it is, so a front resting on a checkpoint has filled all of that circle; past the circle it waits
    /// there until the line catches up. Always forward as `progress` grows.
    static func front(progress: CGFloat, width: CGFloat, height: CGFloat, stops: [CGFloat]) -> CGFloat {
        let tip = Self.tip(progress: progress, width: width)
        let extra = Self.cover(height: height)
        return stops.reduce(tip) { front, stop in
            let centre = RCheckpointShape.centre(stop, width: width)
            let into = min(max((tip - (centre - big)) / (2 * big), 0), 1)
            return max(front, min(tip, centre + big) + extra * into)
        }
    }

    /// A circle's radius for a front at `tip`: small until the front touches its near edge, then growing with
    /// how far into it the front has come, cresting past full size while it fills, full once it is filled.
    static func radius(tip: CGFloat, centre: CGFloat) -> CGFloat {
        let into = min(max((tip - (centre - big)) / (2 * big), 0), 1)
        return small + (big - small) * into + big * crest * sin(.pi * into)
    }

    /// The fraction held to 0...1.
    private static func unit(_ value: Double) -> Double { min(max(value, .zero), 1) }

    var body: some View {
        RCheckpointFill(front: shown, lean: lean, stops: stops)
            .frame(height: Self.big * 2) // literal-ok: a circle's diameter
            .onChange(of: fraction, initial: true) { old, new in
                let target = CGFloat(Self.unit(new))
                guard !reduceMotion else {
                    withAnimation(RMotion.standard(RNumber.motionDurationFast)) { shown = target }
                    return
                }
                withAnimation(bouncy ? RMotion.pop : RMotion.settle) { shown = target }
                // the front leans forward while it runs, then sloshes back past upright and settles
                guard new > old else { return }
                withAnimation(RMotion.snappy) { lean = bouncy ? 0.9 : 0.6 } // literal-ok: the front's lean while it runs
                withAnimation(RMotion.pop.delay(RNumber.motionDurationFast)) { lean = 0 }
            }
            .accessibilityElement()
            .accessibilityLabel(label ?? "progress")
            .accessibilityValue(label == nil ? "\(Int((Self.unit(fraction) * 100).rounded())) percent" : "")
    }
}

/// Drawn from the front's own position every frame, so the swell follows the liquid with no step or delay.
private struct RCheckpointFill: View, Animatable {
    var front: CGFloat
    var lean: CGFloat
    let stops: [CGFloat]

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(front, lean) }
        set { front = newValue.first; lean = newValue.second }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let tip = RCheckpointBar.tip(progress: front, width: width)
            let radii = RCheckpointRadii(values: stops.map { RCheckpointBar.radius(tip: tip, centre: RCheckpointShape.centre($0, width: width)) })
            let shape = RCheckpointShape(stops: stops, radii: radii)
            ZStack {
                shape.fill(RColor.borderStrong)
                shape.fill(RColor.inkDefault)
                    .mask { RLiquidMask(progress: front, lean: lean, stops: stops) }
            }
        }
    }
}
