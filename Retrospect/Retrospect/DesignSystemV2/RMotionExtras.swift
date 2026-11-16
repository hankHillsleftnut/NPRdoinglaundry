//
//  RMotionExtras.swift
//  Motion tokens that don't fit the generator's spring and cubic-bezier shapes
//  (design-system/principles/motion-system.md §2).
//
import SwiftUI

extension RMotion {
    /// motion.curve.reveal: long and calm, for the first-insight moment and the splash.
    static let reveal: Animation = .smooth(duration: RNumber.motionDurationReveal, extraBounce: 0.02)

    /// motion.duration.spin, repeating: continuous rotation follows real time, the one
    /// place a linear ramp is right (motion-system §1). Spinners only.
    static let spin: Animation = .linear(duration: RNumber.motionDurationSpin).repeatForever(autoreverses: false)

    /// The read-along's line change (F247): a spring with no bounce, as fast as the column's glide
    /// (motion.duration.transcriptFollow), so size and brightness ease in together with no overshoot pop.
    static let lyricLine: Animation = .smooth(duration: RNumber.motionDurationTranscriptFollow)
}

// MARK: - Released with the finger's speed, and the one Reduce Motion gate (interaction-patterns.md)

extension RMotion {
    /// A token spring that starts at the finger's speed instead of at rest (principle 3, keep momentum).
    /// `velocity` is the speed toward the target as a fraction of the distance still to go, per second
    /// (`RGesture.release(velocity:distance:)`); zero is the plain spring.
    static func released(response: Double, damping: Double, velocity: Double) -> Animation {
        .interpolatingSpring(Spring(response: response, dampingRatio: damping), initialVelocity: velocity)
    }

    /// `motion.spring.sheet` carrying a release (a sheet settling at its detent, a drawer opening or closing).
    static func sheetReleased(velocity: Double) -> Animation {
        released(response: RNumber.motionSpringSheetResponse, damping: RNumber.motionSpringSheetDamping, velocity: velocity)
    }

    /// `motion.spring.sheetDismiss` carrying a release (a sheet leaving after a flick).
    static func sheetDismissReleased(velocity: Double) -> Animation {
        released(response: RNumber.motionSpringSheetDismissResponse, damping: RNumber.motionSpringSheetDismissDamping, velocity: velocity)
    }

    /// F313, the player opening in place: the page behind settles back over the hold and the fade together.
    static let playerOpen: Animation = standard(RNumber.motionDurationPlayerOpenHold + RNumber.motionDurationPlayerOpenFade)

    /// F313: the player's content fades in and its corners settle, after the hold.
    static let playerReveal: Animation = standard(RNumber.motionDurationPlayerOpenFade).delay(RNumber.motionDurationPlayerOpenHold)

    /// `motion.spring.playerDismiss` carrying a release (the player leaving downward).
    static func playerDismissReleased(velocity: Double) -> Animation {
        released(response: RNumber.motionSpringPlayerDismissResponse, damping: RNumber.motionSpringPlayerDismissDamping, velocity: velocity)
    }

    /// `motion.spring.playerReturn` carrying a release (the player springing back up).
    static func playerReturnReleased(velocity: Double) -> Animation {
        released(response: RNumber.motionSpringPlayerReturnResponse, damping: RNumber.motionSpringPlayerReturnDamping, velocity: velocity)
    }

    /// The one Reduce Motion gate: a spatial motion becomes the 140ms cross-fade (principle 8).
    static func gated(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? standard(RNumber.motionDurationFast) : animation
    }
}

extension View {
    /// `.animation(_:value:)` with the Reduce Motion gate inside it, so a screen never types the ternary.
    func rAnimation(_ animation: Animation, value: some Equatable) -> some View {
        modifier(RGatedAnimation(animation: animation, value: value))
    }
}

private struct RGatedAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(RMotion.gated(animation, reduceMotion: reduceMotion), value: value)
    }
}
