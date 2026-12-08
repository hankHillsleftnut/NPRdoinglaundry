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
    /// Change 48 (dreaming E1, F238 F243): the blue dot's slow breath, in and out (the picked prototype's 2.2 s).
    static let dreamBreath: Animation = .easeInOut(duration: 2.2).repeatForever(autoreverses: true)
    /// The quill's nib ticking as it writes (the prototype's 0.42 s, there and back).
    static let quillNib: Animation = .easeInOut(duration: 0.42).repeatForever(autoreverses: true)
    /// The ink line drawn out under the nib, then lifting away (the prototype's 1.1 s).
    static let quillStroke: Animation = .easeInOut(duration: 1.1).repeatForever(autoreverses: true)

    /// A plain clock for something whose curves live in what reads the progress (the ink bleed's `look(at:)`):
    /// the value runs 0 to 1 at an even rate and the reader shapes it. Never a move on its own.
    static func clock(_ duration: Double) -> Animation {
        .linear(duration: duration)
    }

    /// C1 (7 Dec): the system keyboard going down, measured (Spotted in Prod 84 and 1039: 0.36 · 0.88, rms 0.5%,
    /// gone in about 270 ms). For what rides the keyboard down beside it (the tab bar coming back after a swipe
    /// lowered the keys); the keyboard itself is the system's.
    static let keyboardFall: Animation = .spring(response: 0.36, dampingFraction: 0.88)

    /// N46 (Retro Demo): iOS's own app open, measured frame by frame (width and centre fit one spring, rms 0.002).
    static let appOpen: Animation = .spring(response: 0.28, dampingFraction: 0.96)

    /// N47 (Retro Demo): the genie's pour, one critically damped move of about half a second (designed, near macOS's).
    static let geniePour: Animation = .spring(response: 0.46, dampingFraction: 1)

    /// N23 (Retro Demo): the keyboard's own rise, measured from the film (19% at 23 ms, 64% at 83 ms, 93% at 178 ms).
    static let keyboardRise: Animation = .timingCurve(0.2, 0.6, 0.2, 1, duration: 0.3)

    /// F507: wet ink thins in-out over its settle (the stream prototype's ease-in-out), read as a unit curve.
    static let inkSettle = UnitCurve.easeInOut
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

    /// `motion.spring.throwFlight` carrying a release on one axis (C3 A: a page thrown into its tile keeps the
    /// finger's own speed on each axis).
    static func throwFlightReleased(velocity: Double) -> Animation {
        released(response: RNumber.motionSpringThrowFlightResponse, damping: RNumber.motionSpringThrowFlightDamping, velocity: velocity)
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

// MARK: - The Face ID lock (F570, B1 · glide)

extension RMotion {
    /// F570: the lock's springs, as picked on the B1 film and kept by its stability pass (0 flags over 1,260 frames
    /// at 120 fps). Responses in seconds; every one is critically damped (no overshoot). They are numbers, not
    /// `Animation`s, because the map is drawn by a display link from `RSpringTrack` and `RSpringChase` (a spring chasing a spring has no `Animation`).
    enum Lock {
        /// F659: a replayed arrival draws its parts at their start for this long (ms) before they whoosh in.
        static let replayFrame = 34
        /// The camera's lead as the page lands on a launch.
        static let leadLand = 0.70
        /// The camera's lead while Face ID looks: the creep.
        static let leadCreep = 1.90
        /// The camera's lead at yes.
        static let leadYes = 0.20
        /// The camera itself chasing its lead, before yes and from yes.
        static let follow = 0.50
        static let followYes = 0.85
        /// The orbs taking on colour: as Face ID starts, at yes, on a miss, on "try again".
        static let wake = 1.30
        static let wakeYes = 0.30
        static let wakeMiss = 0.70
        static let wakeRetry = 0.90
        /// "You" going unlit on a miss, and lit again on "try again".
        static let unlit = 0.45
        static let relit = 0.35
        /// Round 5 (F627, F638): the name under the web leaves on its own clock from yes, one squared
        /// smoothstep over this long (under 2% 108 ms after yes, gone at 140 ms), on every path, so it is never over the journal.
        static let nameOut = 0.14
        /// The miss's line and buttons: in (100 ms after the miss) and out.
        static let missIn = 0.42
        static let missInDelay = 0.10
        static let missOut = 0.26
        /// The journal's lines settling in, newest first, and the box, tabs and title developing in place.
        static let line = 0.57
        static let lineStagger = 0.055
        /// Lines past the eighth share its delay: they are above the screen, and none should wait for seconds.
        static let lineStaggerCap = 8
        static let furniture = 0.55
        static let boxDelay = 0.22
        static let tabsDelay = 0.27
        static let titleDelay = 0.36
        /// The map fading in on a launch (one smoothstep).
        static let land = 0.45
        /// Reduce Motion: the map dissolves, and the journal dissolves in 60 ms later, one smoothstep each.
        static let reducedFade = 0.16
        static let reducedDelay = 0.06
    }
}

extension RMotion {
    /// F570: the miss's line and buttons arriving (100 ms after the miss, so the map sleeps first) and leaving.
    static let lockMissIn: Animation = .spring(response: Lock.missIn, dampingFraction: 1).delay(Lock.missInDelay)
    static let lockMissOut: Animation = .spring(response: Lock.missOut, dampingFraction: 1)
}

extension RMotion {
    /// F570: a part of the page under the lock arriving, `delay` after its release (the time the map's inner ring
    /// takes to pass the camera). Lines settle on one spring, staggered; the box, tabs and title develop on
    /// another. No overshoot on either (motion standard: none for scale). Reduce Motion: one 160 ms dissolve for
    /// everything at once; the look applies the smoothstep, so the ramp itself is straight.
    static func lockArrival(_ role: LockArrivalRole, after delay: Double, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .linear(duration: Lock.reducedFade).delay(delay)
        }
        switch role {
        case .line:
            return .spring(response: Lock.line, dampingFraction: 1).delay(delay + role.delay)
        case .box, .tabs, .title, .whole:
            return .spring(response: Lock.furniture, dampingFraction: 1).delay(delay + role.delay)
        }
    }

    /// F614: a touch during the arrival finishes what is left of it on the house's standard curve, for every part
    /// at once. `duration.slow` (280 ms): the curve is front-loaded, so the page is nine tenths there within about
    /// 70 ms and the rest is a soft tail; at `duration.fast` the film showed it as a one-frame cut.
    /// Reduce Motion: the same; nothing travels under it anyway.
    static let lockArrivalHurry: Animation = standard(lockArrivalHurryDuration)
    static let lockArrivalHurryDuration = RNumber.motionDurationSlow
}
