//
//  FeatherMotion.swift
//  F369 (founder, 16 Nov: "the animation for the feather, I want it to be more elegant"): how the quill in the
//  dreaming dot moves. Option 0 is the picked prototype's nib tick, kept as it is for comparison; options 1 to 3
//  are slower, weightless takes for him to pick from (films in pipeline/state/w8-16nov/options/). Each new option
//  is a pure pose for a moment in time, so it can be tested, filmed frame by frame, and drawn at the screen's own
//  rate with nothing blurred and nothing moved back on the Z axis. The numbers below are the options' own (points
//  inside the 64 pt dot, seconds, degrees); the picked one's become tokens when he picks.
//
import CoreGraphics
import Foundation

/// Where the quill and its ink line are at one moment. Points are inside the dot: x to the right, y down.
struct FeatherPose: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    /// Degrees, clockwise.
    var turn: Double = 0
    /// How much of the line is drawn, 0...1.
    var ink: CGFloat = 1
    var inkOpacity: Double = 1
    /// The quill's own opacity (an option's arrival).
    var opacity: Double = 1

    /// Reduce Motion: the quill at rest on a written line.
    static let rest = FeatherPose()
}

enum FeatherMotion: Int, CaseIterable {
    /// Option 0, today's: the nib ticks every 0.42 s as the line is drawn out and back (`DreamingDot`'s own animations).
    case tick = 0
    /// Option 1, "weightless": the feather hangs on still air, swaying slowly; the line under it lengthens as it nears.
    case drift = 1
    /// Option 2, "one calm line": the nib glides one slow line, lifts, floats back and settles down again.
    case stroke = 2
    /// Option 3, "falls and settles": the feather drifts down into the dot once, then writes softly, a slow rock.
    case settle = 3

    /// F369: the motion the app ships. The founder's pick is this one line.
    static let picked: FeatherMotion = .stroke // F373: founder picked "one that draws a line from left to right" (option 2)

    /// The motion on screen: `picked`, or in a DEBUG build the launch argument `-FeatherMotion 0|1|2|3`.
    static var current: FeatherMotion {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-FeatherMotion"), flag + 1 < arguments.endIndex,
           let number = Int(arguments[flag + 1]), let forced = FeatherMotion(rawValue: number) {
            return forced
        }
        #endif
        return picked
    }

    /// The quill's pose `time` seconds after the dot appeared. `tick` has none: it runs on its own animations.
    func pose(at time: TimeInterval) -> FeatherPose {
        let time = max(time, 0)
        var pose: FeatherPose
        switch self {
        case .tick: return .rest
        case .drift: pose = Self.drift(time)
        case .stroke: pose = Self.stroke(time)
        case .settle: pose = Self.settle(time)
        }
        let arrived = Self.ease(time / Shape.arrival)
        pose.opacity = arrived
        pose.inkOpacity *= arrived
        return pose
    }

    // MARK: - Shapes

    /// Where the ink line grows from: under the feather for the drift (it is the feather's nearness), from its
    /// start for a written line.
    var inkFromCentre: Bool {
        self == .drift
    }

    private enum Shape {
        /// Every new option fades in over this, so nothing pops on.
        static let arrival = 0.6
        /// How far the nib rises off the paper between lines.
        static let lift: CGFloat = 3
        /// How far the nib travels along a full line.
        static let travel: CGFloat = 10
    }

    /// Option 1: two slow sways that never line up, so it never reads as a loop. The feather swings like something
    /// hung from above (it leans the way it drifts), and its line is longest and darkest when it hangs lowest.
    private static func drift(_ time: TimeInterval) -> FeatherPose {
        let swing = sin(2 * .pi * time / 5.6)
        let flutter = sin(2 * .pi * time / 3.7 + 1.3)
        let bob = cos(2 * .pi * time / 4.4)
        let near = (1 + bob) / 2
        return FeatherPose(
            x: 5 + 3 * swing,
            y: -2.4 + 2 * bob,
            turn: 5 * swing + 1.5 * flutter,
            ink: 0.55 + 0.45 * near,
            inkOpacity: 0.5 + 0.5 * near
        )
    }

    /// Option 2: one line in 2.2 s (it leans into the stroke as it speeds up), a sprung lift, a float back through
    /// the air while the line fades, and a sprung landing. 5 s a round.
    private static func stroke(_ time: TimeInterval) -> FeatherPose {
        let at = time.truncatingRemainder(dividingBy: 5)
        switch at {
        case ..<2.2:
            let share = at / 2.2
            return FeatherPose(x: Shape.travel * ease(share), turn: 2 - 6 * speed(share), ink: ease(share))
        case ..<3:
            let up = spring(at - 2.2, response: 0.7, damping: 0.8)
            return FeatherPose(x: Shape.travel, y: -Shape.lift * up, turn: 2 + 2 * up)
        case ..<4.2:
            let share = (at - 3) / 1.2
            return FeatherPose(
                x: Shape.travel * (1 - ease(share)), y: -Shape.lift - sin(.pi * share),
                turn: 4 - 2 * ease(share), inkOpacity: 1 - ease(share * 1.4)
            )
        default:
            let down = spring(at - 4.2, response: 0.6, damping: 0.85)
            return FeatherPose(y: -Shape.lift * (1 - down), turn: 2, ink: 0, inkOpacity: 0)
        }
    }

    /// Option 3: the fall is a slow sprung drop with a side-to-side sway that dies away (a falling leaf); once down,
    /// the nib writes a line in 2.6 s with a small lean and step, rests while the line fades, and writes again.
    private static func settle(_ time: TimeInterval) -> FeatherPose {
        let fade = exp(-time / 0.7)
        let fallen = spring(time, response: 1.5, damping: 0.9)
        var pose = FeatherPose(
            x: 4 * fade * sin(2 * .pi * time / 1.4),
            y: -12 * (1 - fallen),
            turn: -6 * fade * cos(2 * .pi * time / 1.4),
            ink: 0
        )
        guard time >= 1.6 else { return pose }
        let at = (time - 1.6).truncatingRemainder(dividingBy: 4.4)
        if at < 2.6 {
            let share = at / 2.6
            pose.x += 3 * ease(share)
            pose.turn -= 4 * speed(share)
            pose.ink = ease(share)
        } else {
            let share = (at - 2.6) / 1.8
            pose.x += 3 * (1 - ease(share))
            pose.ink = 1
            pose.inkOpacity = 1 - ease(share * 1.5)
        }
        return pose
    }

    // MARK: - Curves

    /// 0 to 1 with no speed and no push at either end (smootherstep): things start and stop without a jolt.
    static func ease(_ share: Double) -> Double {
        let u = min(max(share, 0), 1)
        return min(u * u * u * (u * (6 * u - 15) + 10), 1)
    }

    /// How fast `ease` is moving at `share`, 0...1 (1 at the middle): what a lean follows.
    static func speed(_ share: Double) -> Double {
        let u = min(max(share, 0), 1)
        return 16 * u * u * (1 - u) * (1 - u)
    }

    /// A spring from 0 to 1, started at rest (`damping` under 1).
    static func spring(_ time: TimeInterval, response: Double, damping: Double) -> Double {
        let omega = 2 * .pi / response
        let damped = omega * (1 - damping * damping).squareRoot()
        let decay = exp(-damping * omega * time)
        return 1 - decay * (cos(damped * time) + damping * omega / damped * sin(damped * time))
    }
}
