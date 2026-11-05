//
//  RGesture.swift
//  The shared gesture math under Sheet Rise and Drawer Slide, and later Dock
//  (design-system/principles/interaction-patterns.md, "The shared engine"). Pure functions, no
//  view and no state, so the rules are unit-tested (RGestureTests). No new numbers: the spring comes
//  from the token (`RMotion.sheet(velocity:)`), the give from `motion.gesture.rubberBand`.
//
import CoreGraphics

enum RGesture {
    /// Turns a release into a spring's start speed: how fast the finger was heading to where the
    /// object will settle (points per second, positive toward the target), over how far it still has
    /// to go (points). The answer is the fraction of the remaining distance covered per second, which
    /// is what `RMotion.released` takes. A target under a point away has nothing to carry.
    static func release(velocity: CGFloat, distance: CGFloat) -> Double {
        guard abs(distance) >= 1 else { return 0 }
        return Double(velocity / abs(distance))
    }

    /// A pull past an edge, stiffening the further it goes the way iOS scrolling does:
    /// `(1 - 1/(x·c/d + 1))·d`. Starts at slope `c` (motion.gesture.rubberBand) and never passes
    /// `range`. Negative overshoot comes back negative, so a caller can pass either direction.
    static func rubberBand(overshoot: CGFloat, range: CGFloat) -> CGFloat {
        guard range > 0, overshoot != 0 else { return 0 }
        let x = abs(overshoot)
        let c = CGFloat(RNumber.motionGestureRubberBand)
        let banded = (1 - 1 / (x * c / range + 1)) * range
        return overshoot < 0 ? -banded : banded
    }

    /// Whether a drag goes through or springs back: its projected end (where the finger was heading)
    /// has passed `share` of the travel. Direction is the caller's: pass the distance in the
    /// direction that commits (positive).
    static func commits(projected: CGFloat, travel: CGFloat, share: Double) -> Bool {
        guard travel > 0 else { return false }
        return projected > travel * CGFloat(share)
    }
}
