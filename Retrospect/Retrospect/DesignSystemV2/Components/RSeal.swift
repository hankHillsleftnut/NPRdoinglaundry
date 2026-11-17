//
//  RSeal.swift
//  Change 50 (F155, F231): the seal pressed onto first home's welcome card, in the privacy icon's lit blue
//  (the glow.primary gradient, its bloom, top rim and ring), on a scalloped edge with the lock glyph; and
//  the stretchy arrow that points down to the journal box. Both are shapes, so they draw once and only
//  move (scale, rotation, the arrow's reach) after that.
//
import SwiftUI

/// A seal's scalloped edge: a circle with 18 soft bumps. Insettable, so the lit-blue rim can follow it.
struct RSealShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> RSealShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2 - insetAmount
        let bump = outer * 0.06 // literal-ok: the scallop depth, a share of the radius
        let scallops = 18.0 // literal-ok: the seal's bumps
        let steps = 180 // literal-ok: points round the edge
        var path = Path()
        for index in 0 ... steps {
            let angle = Double(index) / Double(steps) * 2 * .pi
            let radius = outer - bump + bump * CGFloat(cos(angle * scallops))
            let point = CGPoint(x: centre.x + radius * CGFloat(cos(angle)), y: centre.y + radius * CGFloat(sin(angle)))
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}

/// The seal itself: the privacy disc's lit blue on the scalloped edge, with the lock.
struct RSeal: View {
    var body: some View {
        let shape = RSealShape()
        ZStack {
            shape.fill(LinearGradient(
                colors: [RColor.glowPrimaryGradientTop, RColor.glowPrimaryGradientBottom], startPoint: .top, endPoint: .bottom
            ))
            shape.inset(by: RDimension.space1)
                .fill(RadialGradient(
                    colors: [RColor.glowPrimaryBloomLit, .clear], center: UnitPoint(x: 0.5, y: 0.2), // literal-ok: the bloom sits high
                    startRadius: 0, endRadius: RDimension.space6
                ))
            shape.strokeBorder(RColor.glowPrimaryRim, lineWidth: RDimension.sizeBorderDefault)
                .mask(alignment: .top) { Rectangle().frame(height: RDimension.space2) }
            shape.strokeBorder(RColor.glowPrimaryRing, lineWidth: RDimension.sizeBorderHairline)
            shape.inset(by: RDimension.space2)
                .strokeBorder(RColor.glowPrimaryRing.opacity(RNumber.opacityDimmed), lineWidth: RDimension.sizeBorderHairline)
            RSymbol(name: "lock.fill", size: .small, tint: RColor.glowPrimaryForeground)
        }
        .shadow(color: RColor.glowPrimaryHalo, radius: RDimension.space1 + 2, y: RDimension.space1 / 2)
        .accessibilityHidden(true)
    }
}

/// A hand-drawn arrow tied to a small circle (F332): it leaves the circle at the top right, beside the words,
/// curves out to the left and comes back down, so its head points down at what it means (the journal box).
/// `stretch` (0…1) reaches it further and pulls the bow straighter, so it can reach for the box and spring back.
/// This shape is the dotted line only; the circle is `RStretchArrowDot` and the solid head `RStretchArrowHead`.
struct RStretchArrow: Shape {
    var stretch: CGFloat

    var animatableData: CGFloat {
        get { stretch }
        set { stretch = newValue }
    }

    /// The circle the arrow is tied to.
    static let dot = RDimension.space1 + 2 // literal-ok: a 6pt circle, three of the dotted line's dots wide
    /// How far down the arrow's room the circle sits: the centre line of the words beside it.
    static let startY = RDimension.space3
    /// The head's length along the arrow, and its half angle in radians.
    static let headLength = RDimension.space2 + RDimension.sizeBorderDefault
    static let headSpread: CGFloat = 0.5 // literal-ok: the head's half angle, radians
    /// How round the head's three corners are (founder, 16 Nov: "this arrow should have rounded corners"): the radius
    /// of the dotted line's own round dots, doubled, so the head reads as soft as the line.
    static let headCorner = RDimension.sizeBorderRing

    /// Where the arrow leaves its circle: the room's right edge, on the words' line.
    static func start(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.maxX - dot / 2, y: rect.minY + startY)
    }

    /// The head's point, reaching further as it stretches.
    static func tip(in rect: CGRect, stretch: CGFloat) -> CGPoint {
        let reach = rect.height * (0.72 + 0.28 * stretch) // literal-ok: rests at 72% of its room, reaches all of it
        return CGPoint(x: rect.minX + rect.width * 0.34, y: rect.minY + reach) // literal-ok: left of the circle, over the box
    }

    /// The curve's two pulls: straight out to the left of the circle, then in over the tip, so the line curves left
    /// and comes back down, and the head arrives from above.
    static func pulls(in rect: CGRect, stretch: CGFloat) -> (out: CGPoint, over: CGPoint) {
        let start = Self.start(in: rect)
        let tip = Self.tip(in: rect, stretch: stretch)
        let drop = tip.y - start.y
        let out = CGPoint(x: rect.minX - rect.width * (0.2 - 0.2 * stretch), y: start.y) // literal-ok: the bow, straighter as it reaches
        let over = CGPoint(x: tip.x - rect.width * 0.1, y: tip.y - drop * 0.5) // literal-ok: comes in from above, nearly straight down
        return (out, over)
    }

    /// The way the head points: along the curve's last direction.
    static func heading(in rect: CGRect, stretch: CGFloat) -> CGFloat {
        let tip = Self.tip(in: rect, stretch: stretch)
        let over = Self.pulls(in: rect, stretch: stretch).over
        return atan2(tip.y - over.y, tip.x - over.x)
    }

    func path(in rect: CGRect) -> Path {
        let pulls = Self.pulls(in: rect, stretch: stretch)
        var path = Path()
        path.move(to: Self.start(in: rect))
        path.addCurve(to: Self.tip(in: rect, stretch: stretch), control1: pulls.out, control2: pulls.over)
        return path
    }
}

/// The arrow's head (F332: "the actual tip of the arrow should be filled in. It should not be dashed"; then "this
/// arrow should have rounded corners"): one closed, filled triangle at the tip, turned to the curve's last direction,
/// with its point and both base corners rounded. `corners` is the sharp triangle the rounded one sits inside.
struct RStretchArrowHead: Shape {
    var stretch: CGFloat

    var animatableData: CGFloat {
        get { stretch }
        set { stretch = newValue }
    }

    /// The head's three corners: its point, then the two ends of its base.
    static func corners(in rect: CGRect, stretch: CGFloat) -> [CGPoint] {
        let tip = RStretchArrow.tip(in: rect, stretch: stretch)
        let angle = RStretchArrow.heading(in: rect, stretch: stretch)
        let side = RStretchArrow.headLength / cos(RStretchArrow.headSpread)
        let turns: [CGFloat] = [-1, 1]
        return [tip] + turns.map { turn in
            CGPoint(
                x: tip.x - side * cos(angle + turn * RStretchArrow.headSpread),
                y: tip.y - side * sin(angle + turn * RStretchArrow.headSpread)
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        let corners = Self.corners(in: rect, stretch: stretch)
        var path = Path()
        // start on the middle of the base, then round each corner in turn
        path.move(to: CGPoint(x: (corners[1].x + corners[2].x) / 2, y: (corners[1].y + corners[2].y) / 2))
        for index in [2, 0, 1] { // literal-ok: the triangle's corners, in drawing order
            let next = corners[(index + 1) % corners.count]
            path.addArc(tangent1End: corners[index], tangent2End: next, radius: RStretchArrow.headCorner)
        }
        path.closeSubpath()
        return path
    }
}

/// The small circle the arrow starts from, on the words' line (F332).
struct RStretchArrowDot: Shape {
    func path(in rect: CGRect) -> Path {
        let centre = RStretchArrow.start(in: rect)
        let radius = RStretchArrow.dot / 2
        return Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }
}
