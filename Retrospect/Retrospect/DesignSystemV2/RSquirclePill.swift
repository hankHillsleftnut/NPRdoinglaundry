//
//  RSquirclePill.swift
//  Founder 10 Dec, on the answer bar: "it should still be a pill, but with squircle". A capsule's ends are half
//  circles, and SwiftUI's continuous capsule is almost the same at full radius, so the curve meets the straight
//  edge abruptly. Here each end is half a superellipse that reaches a little further along the edge, so the curve
//  eases into the flat top and bottom the way an app icon's corners do, and it stays a pill. A box no wider than
//  its ends (the 32pt mic well) is a whole superellipse: the same squircle, round.
//
import SwiftUI

struct RSquirclePill: InsettableShape {
    /// The superellipse's exponent: 2 is a circle; higher is squarer. 2.6 eases in without losing the pill.
    static let exponent = 2.6 // literal-ok: founder 10 Dec pick, the eased pill end
    /// How far each end reaches along the edge, in half-heights (1 is a capsule's end).
    static let reach: CGFloat = 1.25 // literal-ok: founder 10 Dec pick, the eased pill end
    /// Points per end; fine enough that no facet shows at 3x on the widest end.
    static let samples = 48 // literal-ok: path resolution

    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard box.width > 0, box.height > 0 else { return Path() }
        let b = box.height / 2
        let a = min(b * Self.reach, box.width / 2)
        let power = 2 / Self.exponent
        var path = Path()
        path.move(to: CGPoint(x: box.minX + a, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX - a, y: box.minY))
        // trailing end, top to bottom, then leading end, bottom to top
        for (centre, side, from, to) in [(box.maxX - a, 1.0, -Double.pi / 2, Double.pi / 2), (box.minX + a, -1.0, Double.pi / 2, -Double.pi / 2)] {
            for i in 0 ... Self.samples {
                let t = from + (to - from) * Double(i) / Double(Self.samples)
                let x = centre + CGFloat(side) * a * CGFloat(pow(abs(cos(t)), power))
                let y = box.midY + b * CGFloat((sin(t) < 0 ? -1 : 1) * pow(abs(sin(t)), power))
                path.addLine(to: CGPoint(x: x, y: y))
            }
            if side > 0 {
                path.addLine(to: CGPoint(x: box.minX + a, y: box.maxY))
            }
        }
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> RSquirclePill {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

extension RShape {
    /// The answer bar and everything that follows its outline (founder 10 Dec: a pill, with squircle ends).
    static var composer: RSquirclePill {
        RSquirclePill()
    }
}
