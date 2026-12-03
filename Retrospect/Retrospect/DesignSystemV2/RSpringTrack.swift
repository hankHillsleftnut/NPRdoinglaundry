//
//  RSpringTrack.swift
//  F570 (the Face ID lock, B1): springs as pure functions of time, for motion a display link draws frame by frame.
//  A track is one spring that is re-aimed, never restarted: a new target (or a new response) keeps the position and
//  the speed it has at that moment, so nothing steps when the plan changes mid-flight. A chase is a spring following
//  another spring: when the one in front is re-aimed the follower's speed AND its acceleration stay continuous,
//  which is the soft start of the lock's camera. Both are solved exactly (no stepping), so a late frame reads the
//  same curve as an early one and 60 and 120 fps see the same motion.
//
//  A spring's `response` and `damping` mean what they mean in `RMotion` and SwiftUI: the natural frequency is
//  2π / response, and damping 1 is critical (no overshoot).
//
import Foundation

/// One spring aimed at a target, as a function of time. Damping from just above 0 to 1 (critical).
struct RSpringTrack: Equatable {
    private(set) var target: Double
    /// Position and speed at `start`, the last moment it was aimed.
    private var origin: Double
    private var speed: Double
    private var start: Double
    private var omega: Double
    private var damping: Double

    /// At rest at `value` until it is aimed.
    init(at value: Double) {
        target = value
        origin = value
        speed = 0
        start = 0
        omega = 1
        damping = 1
    }

    /// Aims the spring at `target` from where it is at `time`, keeping its position and speed.
    mutating func aim(at target: Double, response: Double, damping: Double = 1, time: Double) {
        let now = state(at: time)
        origin = now.value
        speed = now.velocity
        start = time
        self.target = target
        omega = 2 * .pi / max(response, .leastNonzeroMagnitude)
        self.damping = min(max(damping, 0.01), 1) // literal-ok: F570 the solved range, under-damped to critical
    }

    func value(at time: Double) -> Double {
        state(at: time).value
    }

    func velocity(at time: Double) -> Double {
        state(at: time).velocity
    }

    /// Position and speed at `time` (before the last aim: as it was then).
    func state(at time: Double) -> (value: Double, velocity: Double) {
        let elapsed = max(0, time - start)
        let offset = origin - target
        if damping >= 1 {
            // critically damped: (A + Bt) e^(-wt)
            let slope = speed + omega * offset
            let decay = exp(-omega * elapsed)
            return (target + (offset + slope * elapsed) * decay, (speed - omega * slope * elapsed) * decay)
        }
        // under-damped: e^(-at) (C cos + S sin)
        let rate = damping * omega
        let ring = omega * (1 - damping * damping).squareRoot()
        let sine = (speed + rate * offset) / ring
        let decay = exp(-rate * elapsed)
        let cosine = cos(ring * elapsed)
        let sinus = sin(ring * elapsed)
        return (
            target + decay * (offset * cosine + sine * sinus),
            decay * (speed * cosine - (rate * sine + offset * ring) * sinus)
        )
    }

    /// Close enough to its target, and slow enough, to be drawn as still.
    func isSettled(at time: Double, within distance: Double = RSpringTrack.restDistance) -> Bool {
        let now = state(at: time)
        return abs(now.value - target) < distance && abs(now.velocity) < distance * omega
    }

    /// A ten-thousandth of the travel: far under a pixel for every value the lock draws.
    static let restDistance = 1e-4 // literal-ok: F570 rest threshold

    /// A critically damped track from `time` on, as target + (a + b·t) e^(-w·t).
    fileprivate struct Critical {
        let target: Double
        let a: Double
        let b: Double
        let omega: Double
    }

    fileprivate func critical(at time: Double) -> Critical {
        let now = state(at: time)
        let offset = now.value - target
        return Critical(target: target, a: offset, b: now.velocity + omega * offset, omega: omega)
    }
}

/// A critically damped spring that follows a critically damped lead (two springs in series). The lead is re-aimed
/// at each moment of the story; the follower only ever sees the lead's position, so its own speed and acceleration
/// never step. `value(at:)` is the follower.
struct RSpringChase: Equatable {
    private(set) var lead: RSpringTrack
    /// The follower's position and speed at `start`, the last moment either spring changed.
    private var origin: Double
    private var speed: Double
    private var start: Double
    private var omega: Double

    /// Both at rest at `value`; the follower answers with `response`.
    init(at value: Double, response: Double) {
        lead = RSpringTrack(at: value)
        origin = value
        speed = 0
        start = 0
        omega = 2 * .pi / max(response, .leastNonzeroMagnitude)
    }

    /// Re-aims the lead at `time`. With `follower`, the follower's response changes at the same moment. Position
    /// and speed of both are kept.
    mutating func aim(at target: Double, response: Double, follower: Double? = nil, time: Double) {
        let now = state(at: time)
        origin = now.value
        speed = now.velocity
        start = time
        lead.aim(at: target, response: response, time: time)
        if let follower {
            omega = 2 * .pi / max(follower, .leastNonzeroMagnitude)
        }
    }

    func value(at time: Double) -> Double {
        state(at: time).value
    }

    func velocity(at time: Double) -> Double {
        state(at: time).velocity
    }

    /// The follower's position and speed at `time`: the exact answer to x'' + 2w x' + w² x = w² lead(t).
    func state(at time: Double) -> (value: Double, velocity: Double) {
        let elapsed = max(0, time - start)
        let front = lead.critical(at: start)
        let gap = omega - front.omega
        let leadDecay = exp(-front.omega * elapsed)
        let ownDecay = exp(-omega * elapsed)
        let square = omega * omega
        if abs(gap) < RSpringChase.sameResponse * omega {
            // the two springs answer alike: the forced part is w² (a t²/2 + b t³/6) e^(-wt)
            let free = origin - front.target
            let slope = speed + omega * free
            let forced = square * (front.a * elapsed * elapsed / 2 + front.b * elapsed * elapsed * elapsed / 6)
            let forcedSlope = square * (front.a * elapsed + front.b * elapsed * elapsed / 2)
            let body = free + slope * elapsed + forced
            return (front.target + body * ownDecay, (slope + forcedSlope - omega * body) * ownDecay)
        }
        // forced part (c + d t) e^(-w1 t), free part (e + f t) e^(-w2 t)
        let forcedSlope = square * front.b / (gap * gap)
        let forced = (square * front.a - 2 * gap * forcedSlope) / (gap * gap)
        let free = origin - front.target - forced
        let freeSlope = speed - forcedSlope + front.omega * forced + omega * free
        let forcedNow = forced + forcedSlope * elapsed
        let freeNow = free + freeSlope * elapsed
        return (
            front.target + forcedNow * leadDecay + freeNow * ownDecay,
            (forcedSlope - front.omega * forcedNow) * leadDecay + (freeSlope - omega * freeNow) * ownDecay
        )
    }

    /// Both springs are close enough to the lead's target, and slow enough, to be drawn as still.
    func isSettled(at time: Double, within distance: Double = RSpringTrack.restDistance) -> Bool {
        let now = state(at: time)
        return lead.isSettled(at: time, within: distance) && abs(now.value - lead.target) < distance && abs(now.velocity) < distance * omega
    }

    /// The first moment after `time` the follower reaches `value` on its way up, to a ten-thousandth of a second;
    /// nil if it does not within `limit` seconds.
    func crossing(of value: Double, after time: Double, limit: Double = RSpringChase.searchLimit) -> Double? {
        guard self.value(at: time) < value else { return time }
        var low = time
        var high = time
        while high - time < limit {
            high += RSpringChase.searchStep
            if self.value(at: high) >= value {
                // halve the bracket down to a ten-thousandth of a second
                while high - low > RSpringChase.crossingPrecision {
                    let middle = (low + high) / 2
                    if self.value(at: middle) >= value {
                        high = middle
                    } else {
                        low = middle
                    }
                }
                return high
            }
            low = high
        }
        return nil
    }

    /// Responses within a millionth of each other are solved as equal (the general answer divides by their gap).
    static let sameResponse = 1e-6 // literal-ok: F570 numerical guard
    static let searchStep = 1.0 / 120 // literal-ok: F570 one 120 fps frame
    static let searchLimit = 5.0 // literal-ok: F570 seconds; every lock spring has landed long before
    static let crossingPrecision = 1e-4 // literal-ok: F570 seconds
}
