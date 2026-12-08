//
//  RProgressBlur+Glass.swift
//  N47's milk glass foot and HD edge B's milk top: the glass tint's stops, and the plain edge they step back to under
//  Increase Contrast. Split out of `RProgressBlur.swift` only for size.
//
import SwiftUI

extension RTintCurve {
    /// N47: 25 stops of 1 - (1 - peak)^smootherstep(t), as a share of `peak` (the gradient scales it back).
    static func glassStops(peak: Double) -> [Double] {
        let p = min(max(peak, 0.01), 0.999) // literal-ok: keeps the log finite
        return (0 ... 24).map { index in // literal-ok: stop count
            let t = Double(index) / 24 // literal-ok: stop count
            let eased = t * t * t * (t * (t * 6 - 15) + 10) // literal-ok: smootherstep
            return (1 - pow(1 - p, eased)) / p
        }
    }
}

extension RProgressiveBlurStyle {
    /// Increase Contrast: the milk top and the glass foot step back to the plain page edges (no lighter, thinner veil).
    var plainEdge: Self {
        if milkGlass {
            return .pageTop(tint: colourOnlyTint)
        }
        if glassFoot {
            return .pageBottom(tint: tint?.end ?? RColor.backgroundCanvas)
        }
        return self
    }
}
