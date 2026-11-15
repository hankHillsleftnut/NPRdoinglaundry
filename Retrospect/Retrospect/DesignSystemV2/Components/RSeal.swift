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

/// A hand-drawn arrow curving down to what it points at. `stretch` (0…1) reaches it further and pulls the
/// curve straighter, so it can reach for the box and spring back.
struct RStretchArrow: Shape {
    var stretch: CGFloat

    var animatableData: CGFloat {
        get { stretch }
        set { stretch = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let reach = rect.height * (0.72 + 0.28 * stretch) // literal-ok: rests at 72% of its room, reaches all of it
        let start = CGPoint(x: rect.minX + rect.width * 0.2, y: rect.minY) // literal-ok: starts left of centre
        let end = CGPoint(x: rect.midX, y: rect.minY + reach)
        let bend = CGPoint(x: start.x + rect.width * (0.9 - 0.5 * stretch), y: rect.minY + reach * 0.45) // literal-ok: the bow
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: bend)
        // the head, turned to the curve's last direction
        let angle = atan2(end.y - bend.y, end.x - bend.x)
        let size = RDimension.space2 + RDimension.sizeBorderDefault
        let spread = 0.55 // literal-ok: the head's half angle, radians
        for side in [-1.0, 1.0] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x - size * cos(angle + side * spread), y: end.y - size * sin(angle + side * spread)))
        }
        return path
    }
}
