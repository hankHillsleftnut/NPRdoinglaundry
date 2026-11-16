//
//  DrawerTurn.swift
//  B.drawer-b3 (change 7 · F145 F194 F204 F209): the numbers of the journal drawer's turn, B3-L1 as the
//  founder picked it on his phone (prototype `proto/journal-v2-14nov`). Pure, so the turn is tested
//  without rendering. Two pages on a darker desk (`background.gutter`), a wide gutter between them;
//  as they pass they dip to `motion.scale.behindSheet` and come back, each page's surface growing by
//  what the scale takes away so its edges stay on the screen's; the corners are the display's own at
//  every moment; a pull past either end stops within 28 pt; a release never starts faster than the
//  spring can settle inside that stop.
//
import CoreGraphics
import Foundation

enum DrawerTurn {
    /// The gutter between the two pages while they turn (B3: the wide gutter).
    static var gap: CGFloat {
        RDimension.space4
    }

    /// F204: the furthest the journal goes past either end, open or closed. The pull is rubber-banded
    /// toward it and never passes it (28 pt).
    static var overshoot: CGFloat {
        RDimension.space6 + RDimension.space1
    }

    /// F204: the fastest a release may start the spring, as a share of the distance left per second. Up
    /// to 10 the sheet spring passes its target by under 1% (under 3 pt across the whole travel), so it
    /// settles well inside the overshoot stop however hard the flick.
    static let releaseCap: Double = 10

    /// The hairline fades in over the first sixth of the turn (it is the page's edge, not a frame).
    static let edgeRamp: CGFloat = 6

    /// The depth on the turn: 1 at rest, `motion.scale.behindSheet` halfway, on a sine. Held to the
    /// travel, so the rubber band past either end never deepens it.
    static func depth(progress: CGFloat) -> CGFloat {
        let held = min(max(progress, 0), 1)
        return 1 - (1 - CGFloat(RNumber.motionScaleBehindSheet)) * sin(CGFloat.pi * held)
    }

    /// F204, F209: how far a page's surface runs past the screen's top and bottom, so after the depth
    /// scale (about the screen's centre) its edges sit exactly on the screen's edges. Zero at rest.
    static func bleed(screenHeight: CGFloat, depth: CGFloat) -> CGFloat {
        guard depth > 0 else { return 0 }
        return screenHeight * (1 - depth) / (2 * depth)
    }

    /// F209: the page's corner, drawn before the depth scale, so on screen it is the display corner itself.
    /// F300, F306: `flat` while a swipe between the shell's pages has the journal: it is a flat sheet beside
    /// the next page, edge to edge, with no corner of its own (the only corners are the screen's).
    static func corner(display: CGFloat, depth: CGFloat, flat: Bool = false) -> CGFloat {
        guard !flat else { return 0 }
        guard depth > 0 else { return display }
        return display / depth
    }

    /// The journal's leading edge: its resting place plus the finger, 1:1 inside the travel, stiffening
    /// past either end toward the 28 pt stop and never past it.
    static func position(isOpen: Bool, drag: CGFloat, travel: CGFloat) -> CGFloat {
        let raw = (isOpen ? travel : 0) + drag
        if raw < 0 {
            return RGesture.rubberBand(overshoot: raw, range: overshoot)
        }
        if raw > travel {
            return travel + RGesture.rubberBand(overshoot: raw - travel, range: overshoot)
        }
        return raw
    }

    /// The release's start speed toward its rest (a share of the distance left per second), capped both ways:
    /// an outward flick (away from the rest) is held to the same cap, so it can't carry the drawer past the 28 pt stop.
    static func releaseSpeed(velocity: CGFloat, distance: CGFloat) -> Double {
        max(-releaseCap, min(RGesture.release(velocity: velocity, distance: distance), releaseCap))
    }

    /// F194: one tick as the drawer comes to rest somewhere new; nothing for a spring back to where it was.
    static func ticks(landedOpen: Bool, restedOpen: Bool) -> Bool {
        landedOpen != restedOpen
    }

    /// How much of the conversation page's hairline shows at this point of the turn.
    static func edgeShown(progress: CGFloat) -> CGFloat {
        min(max(progress * edgeRamp, 0), 1)
    }
}
