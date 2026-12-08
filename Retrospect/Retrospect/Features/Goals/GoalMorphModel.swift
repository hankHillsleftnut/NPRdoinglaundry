//
//  GoalMorphModel.swift
//  Goals B, "slide then rise": which goal is lifted and where it is on its way. The way out runs on clocks from the
//  tap (NOTES §5 beats 1 to 4). A pull follows the finger. The way home runs the card's place and shape on their
//  springs from where it was let go, and the days follow `m`, how far home the card is (beat 6). The pose at any
//  moment is a pure function of the phase and the time (`GoalMorphPose.make`), so a frame can be drawn for any date.
//
import Observation
import SwiftUI

/// The lifted card at one moment.
struct GoalMorphPose: Equatable {
    /// 1 the card, 0 the page.
    var k: Double = 0
    /// The lifted card's centre, in the overlay's space.
    var centre: CGPoint = .zero
    /// Degrees; it tips with a pull.
    var rotation: Double = 0
    /// The way home: 1 where it was let go, 0 at the card. 1 on the way out.
    var m: Double = 1
    /// Seconds since the tap, for the days' clocks; frozen once the card is let go for home.
    var openElapsed: Double = .infinity
    /// Reduce Motion's cross-fade; 1 otherwise.
    var opacity: Double = 1
    /// The press coming back off the card after the tap.
    var scale: Double = 1
    /// How far the page is off its place, 0 to 1 over 40 pt.
    var away: Double = 0

    static func make(phase: GoalMorphModel.Phase, at date: Date, home: CGPoint, mid: CGPoint) -> GoalMorphPose {
        var pose = GoalMorphPose(centre: mid)
        switch phase {
        case .page:
            break
        case let .opening(start):
            let time = date.timeIntervalSince(start)
            pose.k = 1 - GoalMorphMath.travel(GoalMorphSpec.lift, time)
            pose.centre = CGPoint(
                x: GoalMorphMath.lerp(mid.x, home.x, pose.k),
                y: GoalMorphMath.lerp(mid.y, home.y, pose.k)
            )
            pose.openElapsed = max(time, 0)
            pose.scale = 1 - (1 - RNumber.motionScalePress) * (1 - GoalMorphMath.travel(GoalMorphSpec.pressBack, time))
        case let .pulling(translation):
            pose.k = GoalMorphMath.fold(distance: hypot(translation.width, translation.height))
            pose.centre = CGPoint(x: mid.x + translation.width, y: mid.y + translation.height)
            pose.rotation = tilt(translation)
        case let .cancelling(start, from, velocity):
            let time = date.timeIntervalSince(start)
            let spring = GoalMorphSpec.cancel
            pose.centre = CGPoint(
                x: GoalMorphMath.fly(spring, from: mid.x + from.width, to: mid.x, velocity: velocity.width, time: time),
                y: GoalMorphMath.fly(spring, from: mid.y + from.height, to: mid.y, velocity: velocity.height, time: time)
            )
            let fold = GoalMorphMath.fold(distance: hypot(from.width, from.height))
            pose.k = GoalMorphMath.clamp(Double(GoalMorphMath.fly(spring, from: CGFloat(fold), to: 0, velocity: 0, time: time)))
            pose.rotation = Double(GoalMorphMath.fly(spring, from: CGFloat(tilt(from)), to: 0, velocity: 0, time: time))
        case let .home(start, from, velocity, kRelease, openElapsed):
            let time = date.timeIntervalSince(start)
            let spring = GoalMorphSpec.flight
            pose.centre = CGPoint(
                x: GoalMorphMath.fly(spring, from: mid.x + from.width, to: home.x, velocity: velocity.width, time: time),
                y: GoalMorphMath.fly(spring, from: mid.y + from.height, to: home.y, velocity: velocity.height, time: time)
            )
            let shape = GoalMorphMath.fly(GoalMorphSpec.shrink, from: CGFloat(kRelease), to: 1, velocity: 0, time: time)
            pose.k = GoalMorphMath.clamp(Double(shape))
            pose.rotation = Double(GoalMorphMath.fly(spring, from: CGFloat(tilt(from)), to: 0, velocity: 0, time: time))
            pose.m = GoalMorphMath.reversal(k: pose.k, kRelease: kRelease)
            pose.openElapsed = openElapsed
        case let .fadeIn(start):
            pose.opacity = GoalMorphMath.clamp(date.timeIntervalSince(start) / RNumber.motionDurationFast)
        case let .fadeOut(start):
            pose.opacity = 1 - GoalMorphMath.clamp(date.timeIntervalSince(start) / RNumber.motionDurationFast)
        }
        let off = hypot(pose.centre.x - mid.x, pose.centre.y - mid.y)
        pose.away = GoalMorphMath.clamp(Double(off / GoalMorphSpec.awayDistance))
        return pose
    }

    /// It tips against the pull, up to 6 degrees at 300 pt down.
    private static func tilt(_ translation: CGSize) -> Double {
        -GoalMorphSpec.tilt * GoalMorphMath.clamp(Double(translation.height / GoalMorphSpec.foldDistance), -1, 1)
    }
}

@Observable
@MainActor
final class GoalMorphModel {
    /// The goal that is lifted, and what its resting card measured.
    struct Opened: Equatable {
        let goal: GoalSummary
        let weeks: GoalWeeks
        /// The resting card's frame on the screen: where it lifts from and flies home to.
        var slot: CGRect
        let headHeight: CGFloat
        let trendHeight: CGFloat
    }

    enum Phase: Equatable {
        /// The way out, on clocks from the tap.
        case opening(start: Date)
        /// The page, at rest.
        case page
        /// A finger has the page.
        case pulling(translation: CGSize)
        /// Let go short: back to the page.
        case cancelling(start: Date, from: CGSize, velocity: CGSize)
        /// Let go for home, from `from` off the page's place at `velocity`, with the shape at `kRelease`.
        case home(start: Date, from: CGSize, velocity: CGSize, kRelease: Double, openElapsed: Double)
        /// Reduce Motion: the page cross-fades in and out where it is; nothing travels.
        case fadeIn(start: Date)
        case fadeOut(start: Date)
    }

    private(set) var opened: Opened?
    private(set) var phase: Phase = .page
    /// Bumped when the page lands and when the card lands home: the soft tap.
    private(set) var landings = 0
    /// How far the page was scrolled when it was let go.
    private(set) var scroll: CGFloat = 0
    /// How far the page is scrolled now (not observed: it changes every frame of a scroll and draws nothing).
    @ObservationIgnored var liveScroll: CGFloat = 0
    @ObservationIgnored private var clock: Task<Void, Never>?

    /// A goal is up: a second card tapped meanwhile is ignored (09 B6).
    var isBusy: Bool {
        opened != nil
    }

    /// The card whose place shows the empty slot: the one that is lifted. Under Reduce Motion the card stays put.
    /// Kept apart from the phase, so the list is not drawn again for every frame of a pull.
    private(set) var liftedID: String?

    func isLifted(_ goalID: String) -> Bool {
        liftedID == goalID
    }

    /// The frames only need a clock while something is on its way.
    var isMoving: Bool {
        switch phase {
        case .page, .pulling: false
        default: true
        }
    }

    var isAtRest: Bool {
        phase == .page
    }

    func pose(at date: Date, home: CGPoint, mid: CGPoint) -> GoalMorphPose {
        GoalMorphPose.make(phase: phase, at: date, home: home, mid: mid)
    }

    // MARK: the way out

    func open(_ opened: Opened, reduceMotion: Bool, now: Date = .now) {
        guard self.opened == nil else { return }
        self.opened = opened
        scroll = 0
        liveScroll = 0
        if reduceMotion {
            phase = .fadeIn(start: now)
            after(RNumber.motionDurationFast) { $0.phase = .page }
        } else {
            liftedID = opened.goal.id
            phase = .opening(start: now)
            after(GoalMorphSpec.landing) { model in
                model.landings += 1
                model.after(GoalMorphSpec.openSettle - GoalMorphSpec.landing) { model in
                    if case .opening = model.phase {
                        model.phase = .page
                    }
                }
            }
        }
    }

    /// The resting card moved (the list was laid out again): home moves with it.
    func slotMoved(_ goalID: String, to frame: CGRect) {
        guard opened?.goal.id == goalID, opened?.slot != frame else { return }
        opened?.slot = frame
    }

    // MARK: the way back

    /// The bar's back button, VoiceOver's escape, or "turn off" landing: home from wherever the card is.
    func close(from pose: GoalMorphPose, mid: CGPoint, reduceMotion: Bool, now: Date = .now) {
        guard opened != nil else { return }
        switch phase {
        case .home, .fadeOut: return
        default: break
        }
        if reduceMotion {
            phase = .fadeOut(start: now)
            after(RNumber.motionDurationFast) { $0.finish() }
            return
        }
        let from = CGSize(width: pose.centre.x - mid.x, height: pose.centre.y - mid.y)
        goHome(from: from, velocity: .zero, kRelease: pose.k, openElapsed: pose.openElapsed, now: now)
    }

    /// A finger pulls the page: it follows 1:1 and folds toward the card's shape with distance.
    func pull(_ translation: CGSize) {
        switch phase {
        case .page:
            scroll = liveScroll
            phase = .pulling(translation: translation)
        case .pulling:
            phase = .pulling(translation: translation)
        default:
            break
        }
    }

    /// The finger lets go: home past 140 pt plus 0.166 s of its speed, else back to the page.
    func release(_ translation: CGSize, velocity: CGSize, now: Date = .now) {
        guard case .pulling = phase else { return }
        if GoalMorphMath.goesHome(translation: translation, velocity: velocity) {
            let fold = GoalMorphMath.fold(distance: hypot(translation.width, translation.height))
            goHome(from: translation, velocity: velocity, kRelease: fold, openElapsed: .infinity, now: now)
        } else {
            phase = .cancelling(start: now, from: translation, velocity: velocity)
            after(GoalMorphSpec.homeSettle) { model in
                if case .cancelling = model.phase {
                    model.phase = .page
                }
            }
        }
    }

    /// The goal is gone (turned off): nothing to fly home to.
    func finish() {
        clock?.cancel()
        clock = nil
        opened = nil
        liftedID = nil
        phase = .page
        scroll = 0
        liveScroll = 0
    }

    private func goHome(from: CGSize, velocity: CGSize, kRelease: Double, openElapsed: Double, now: Date) {
        if case .page = phase {
            scroll = liveScroll
        }
        phase = .home(start: now, from: from, velocity: velocity, kRelease: kRelease, openElapsed: openElapsed)
        after(GoalMorphSpec.homeSettle) { model in
            model.landings += 1
            model.finish()
        }
    }

    /// One thing at a time: a new wait replaces the last.
    private func after(_ seconds: Double, _ then: @escaping @MainActor @Sendable (GoalMorphModel) -> Void) {
        clock?.cancel()
        clock = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            then(self)
        }
    }
}
