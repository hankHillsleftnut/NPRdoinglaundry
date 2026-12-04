//
//  LockMapFrame.swift
//  F570 (the Face ID lock, B1 · glide): where everything in the map is at one moment. `LockMapLayout` is the map
//  for one screen (the same map as sign-in: `RYouMapRest.Geometry`, at scale 0.9, centred at 43.7% of the height);
//  `LockMapFrame.update` turns one `LockMapScript.Sample` into the position, scale, opacity and blur of every ring,
//  orb, line, of the etched centre and of the name under the web (round 5, F627 and F638). Pure, and it writes into
//  the arrays it already has, so a frame allocates nothing.
//
//  The camera's travel drives it all (BUILD-SPEC §4). Each ring sits at a depth; its scale is depth / (depth −
//  travel), true perspective, so the nearer ring grows and passes sooner. Fades run on travel, not on size
//  (STABILITY 1: near-even in time, with a flat tail), and each orb has its own fade end, a hair before the travel
//  at which it would touch a side of this screen (STABILITY 2).
//
import CoreGraphics
import Foundation

struct LockMapLayout: Equatable {
    /// Depths, in camera-travel units: the outer ring is nearest.
    static let outerDepth = 1.0 // literal-ok: F570 B1 depth
    static let innerDepth = 1.5 // literal-ok: F570 B1 depth
    static let selfDepth = 2.2 // literal-ok: F570 B1 depth
    /// `RYouMapRest`'s own scale knob, so the outer ring has room at the sides.
    static let mapScale = 0.9 // literal-ok: F570 B1 (STABILITY 2)
    /// The film's screen: every point scales with the width from here.
    static let designWidth = 393.0 // literal-ok: F570 B1 film width
    /// The film's screen height: on an iPad the map also fits this proportion of the window's height (r5.1 §6).
    static let designHeight = 852.0 // literal-ok: F570 B1 film height
    /// On an iPad the map is drawn no smaller than this and no larger than `largestUnit`, against the film
    /// (F647, r5.1 §6: a 320-wide Slide Over is 0.81; an 11-inch iPad upright is capped).
    static let smallestUnit = 0.8 // literal-ok: round 5 BUILD-SPEC r5.1 §6, scale floor
    static let largestUnit = 1.4 // literal-ok: round 5 BUILD-SPEC §6 iPad rule, scale cap
    /// The map's centre: 372 of 852 down the screen.
    static let centreHeight = 372.0 / 852.0 // literal-ok: F570 B1 centre, 43.7%
    /// A ring is no longer drawn once the camera is this close to it (4% of its depth).
    static let nearCut = 0.04 // literal-ok: F570 B1 near plane
    /// An orb is gone this much travel before it would touch a side, and never later than its ring's cap.
    static let edgeMargin = 0.012 // literal-ok: F570 B1 (STABILITY 2)
    static let outerFadeCap = 0.5 // literal-ok: F570 B1 (STABILITY 2)
    static let innerFadeCap = 0.9 // literal-ok: F570 B1 (STABILITY 2)
    /// The inner ring's orbs start to fade once the creep is behind them; the outer ring's fade with the creep.
    static let innerFadeStart = 0.07 // literal-ok: F570 B1 (STABILITY 13)
    /// A line stops this far short of its orb, and a ring's arc this far short of each orb on it (F508).
    static let clearance = 2.5 // literal-ok: round 5 BUILD-SPEC §1.6, 2.5 pt clear of the glass
    /// Where a line leaves the centre, at rest, in the film's points (round 5: lines fade in from here).
    static let lineStart = 36.0 // literal-ok: round 5 BUILD-SPEC §2.2
    /// The name's ink top sits a group gap under the web's lowest edge: the outer ring's line, as the spec's formula
    /// measures it (a far orb low on the ring reaches about 9 pt further down; it is still clear).
    /// Not scaled with the screen: it is type, not map.
    static let nameGap = Double(RDimension.space6) // SPACING.md group 24 (`RSpace.group`, not on this branch yet)
    /// The height of the name's "t" at 24 pt: its baseline is this far under its ink top.
    static let nameInk = 15.1 // literal-ok: round 5 BUILD-SPEC r5.1 §2.4, Exposure −20 at 24 pt (F647 recessed)

    /// One orb of the map and the line from "you" to it.
    struct Orb: Equatable {
        /// From the map's centre, at rest.
        let offset: CGPoint
        let diameter: Double
        let far: Bool
        let depth: Double
        /// The travel over which it fades.
        let fadeStart: Double
        let fadeEnd: Double
        /// The line's direction, its orb's distance, and where the line leaves "you".
        let direction: CGPoint
        let distance: Double
        /// Where its line passes under ANOTHER orb (F508: nothing shows through the glass): the stretch along the
        /// line, from the map's centre, that is left out, at rest. It grows with the scale of the ring that orb is
        /// on (`gapOnOuter`). Nil: the line crosses no other orb.
        var gap: ClosedRange<Double>?
        var gapOnOuter = false
    }

    let size: CGSize
    /// Points on this screen for one point of the film.
    let unit: Double
    let centre: CGPoint
    /// The four inner orbs, then the five outer ones, in `RYouMapRest`'s order.
    let orbs: [Orb]
    let innerRadius: Double
    let outerRadius: Double
    /// Where a line leaves the centre, at rest.
    let lineStart: Double
    /// One device pixel, in points: the rings are a pixel wide at rest.
    let pixel: Double
    /// The name's baseline, from the formula; the layer puts its bitmap on the nearest device pixel (r5.1 §2.4).
    let nameBaseline: Double
    /// Increase Contrast: rings and lines are 1.6 times as strong and the asleep orbs sit at 0.8.
    let contrast: Bool

    /// `pad`: an iPad window (F647, r5.1 §6): the map fits the window's width and its height, between 0.8 and 1.4.
    /// A phone scales with its width alone (§6.1).
    init(size: CGSize, contrast: Bool = false, displayScale: Double = 3, pad: Bool = false) {
        self.size = size
        self.contrast = contrast
        pixel = 1 / max(displayScale, 1)
        let fits = min(Double(size.width), Double(size.height) * Self.designWidth / Self.designHeight) / Self.designWidth
        let unit = pad ? min(max(fits, Self.smallestUnit), Self.largestUnit) : Double(size.width) / Self.designWidth
        let scale = Self.mapScale * unit
        let centre = CGPoint(x: size.width / 2, y: size.height * Self.centreHeight)
        self.unit = unit
        self.centre = centre
        innerRadius = Double(RYouMapRest.Geometry.innerRing) * scale
        outerRadius = Double(RYouMapRest.Geometry.outerRing) * scale
        lineStart = Self.lineStart * unit
        nameBaseline = Double(centre.y) + outerRadius + Self.nameGap + Self.nameInk
        func orb(_ at: CGPoint, diameter: CGFloat, far: Bool) -> Orb {
            let offset = CGPoint(x: at.x * scale, y: at.y * scale)
            let radius = Double(diameter) * scale / 2
            let depth = far ? Self.outerDepth : Self.innerDepth
            // the scale at which it would touch a side, the top or the bottom of this screen
            let side = Double(centre.x) / (abs(Double(offset.x)) + radius)
            let room = offset.y < 0 ? Double(centre.y) : Double(size.height - centre.y)
            let edgeScale = min(side, room / (abs(Double(offset.y)) + radius))
            let distance = hypot(Double(offset.x), Double(offset.y))
            return Orb(
                offset: offset, diameter: radius * 2, far: far, depth: depth,
                fadeStart: far ? 0 : Self.innerFadeStart,
                fadeEnd: min(far ? Self.outerFadeCap : Self.innerFadeCap, depth * (1 - 1 / edgeScale) - Self.edgeMargin),
                direction: CGPoint(x: Double(offset.x) / distance, y: Double(offset.y) / distance),
                distance: distance
            )
        }
        let placed = RYouMapRest.Geometry.inner.map { orb($0, diameter: RYouMapRest.Geometry.innerOrb, far: false) }
            + RYouMapRest.Geometry.far.map { orb($0, diameter: RYouMapRest.Geometry.farOrb, far: true) }
        orbs = Self.cutUnderOtherOrbs(placed, clear: Self.clearance * unit)
    }

    /// Finds, for each orb's line, the stretch that would pass under another orb (its disc plus the 2 pt gap) and
    /// marks it to be left out. Every orb sits on a ray from the centre and only moves along it, so what a line
    /// crosses never changes with the camera: only how far along, which follows that orb's ring.
    private static func cutUnderOtherOrbs(_ orbs: [Orb], clear: Double) -> [Orb] {
        var cut = orbs
        for index in orbs.indices {
            let line = orbs[index]
            for (other, orb) in orbs.enumerated() where other != index {
                let along = Double(orb.offset.x * line.direction.x + orb.offset.y * line.direction.y)
                let across = abs(Double(orb.offset.x * line.direction.y - orb.offset.y * line.direction.x))
                let reach = orb.diameter / 2 + clear
                guard across < reach, along > 0 else { continue }
                let half = (reach * reach - across * across).squareRoot()
                // one gap a line: if a line ever crossed two orbs, the gap runs from the first to the last
                let low = min(cut[index].gap?.lowerBound ?? along - half, along - half)
                let high = max(cut[index].gap?.upperBound ?? along + half, along + half)
                cut[index].gap = low ... high
                cut[index].gapOnOuter = orb.far
            }
        }
        return cut
    }

    /// Perspective: how large a thing at `depth` is drawn after `travel`. 0 once the camera is at it (not drawn).
    static func scale(depth: Double, travel: Double) -> Double {
        depth - travel > depth * nearCut ? depth / (depth - travel) : 0
    }

    /// x²(3 − 2x), clamped to 0…1.
    static func smoothstep(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// A fade over a stretch of travel, squared: a long flat tail, so the last frame before nothing is already nothing.
    static func gone(_ travel: Double, from start: Double, to end: Double) -> Double {
        let left = 1 - smoothstep((travel - start) / (end - start))
        return left * left
    }
}

struct LockMapFrame: Equatable {
    struct Ring: Equatable {
        var scale = 1.0
        var opacity = 0.0
        /// On screen, in points (already grown with the ring's scale).
        var lineWidth = 0.0
    }

    struct Orb: Equatable {
        var centre = CGPoint.zero
        var scale = 1.0
        var opacity = 0.0
        /// On screen, in points.
        var blur = 0.0
    }

    struct Line: Equatable {
        var start = CGPoint.zero
        var length = 0.0
        var width = 0.0
        var opacity = 0.0
        /// The stretch left out where the line would pass under another orb, measured from `start`. Empty
        /// (both 0) when it crosses none, or when the crossing is outside what is drawn.
        var gapFrom = 0.0
        var gapTo = 0.0
    }

    /// The inner ring, then the outer ring.
    private(set) var rings = [Ring(), Ring()]
    /// In `LockMapLayout.orbs`' order, with the line to each.
    private(set) var orbs: [Orb]
    private(set) var lines: [Line]
    /// The etched centre (round 5, F617): its scale, and its body's opacity and blur (the paper disc, the halo,
    /// the spill and the shade all take these).
    private(set) var selfScale = 1.0
    private(set) var body = 0.0
    private(set) var bodyBlur = 0.0
    /// The Face ID mark pressed into it: gone in the first third of the travel, never blurred.
    private(set) var glyph = 0.0
    /// How lit the centre is: `smoothstep(lit)`, 1 lit and 0 after a miss (the shade fills it as this falls).
    private(set) var awake = 1.0
    /// The mark's light: `(1 − (1 − waking)²) × awake`, 48% while Face ID looks and 1 at yes.
    private(set) var on = 0.0
    /// The halo round the centre: `waking × awake × 0.8`.
    private(set) var halo = 0.0
    /// The name under the web (F627): its opacity and its blur in points.
    private(set) var name = 0.0
    private(set) var nameBlur = 0.0
    /// The soft light "you" opens into, and its diameter on screen.
    private(set) var light = 0.0
    private(set) var lightDiameter = 0.0
    private(set) var sample = LockMapScript.Sample()

    init(layout: LockMapLayout) {
        orbs = Array(repeating: Orb(), count: layout.orbs.count)
        lines = Array(repeating: Line(), count: layout.orbs.count)
    }

    /// The film's numbers (scene-b1.js `model`), each from the stability pass.
    private enum Look {
        static let innerRing = 0.62 // literal-ok: round 5 BUILD-SPEC §2.3, r92 at 62%
        static let outerRing = 0.35 // literal-ok: Paper 1F5K-0 r158 at 35%
        static let innerRingFade = (0.20, 0.70) // literal-ok: F570 B1 travel
        static let outerRingFade = (0.07, 0.24) // literal-ok: F570 B1 travel
        static let lineWidth = 0.5 // literal-ok: round 5 BUILD-SPEC §2.3, lines 0.5
        /// A line shorter than this (film points) fades, so a very short line is never a dot.
        static let shortLine = 12.0 // literal-ok: round 5 BUILD-SPEC §2.3
        static let innerAsleep = 0.72 // literal-ok: round 5 BUILD-SPEC §1.8, asleep orb
        static let innerAsleepContrast = 0.8 // literal-ok: F570 BUILD-SPEC 9, Increase Contrast
        static let farAsleep = 0.34 // literal-ok: round 5 BUILD-SPEC §1.8, asleep far orb
        static let farAwake = 0.6 // literal-ok: round 5 scene.js, far orb awake
        static let lineAsleep = 0.5 // literal-ok: round 5 BUILD-SPEC §1.5
        static let farLine = 0.6 // literal-ok: F570 B1 outer lines
        static let contrast = 1.6 // literal-ok: F570 BUILD-SPEC 9, Increase Contrast
        static let halo = 0.8 // literal-ok: round 5 BUILD-SPEC §2.2, the halo
        static let farBlur = (rest: 1.2, more: 10.0, from: 1.10, over: 1.0) // literal-ok: round 5 BUILD-SPEC §1.8; F570 B1 depth of field
        static let innerBlur = (more: 12.0, from: 1.12, over: 1.6) // literal-ok: F570 B1 depth of field (STABILITY 8, 17)
        static let bodyFade = (from: 1.4, over: 3.0) // literal-ok: F570 B1 "you" by scale
        static let bodyBlur = (more: 20.0, from: 1.15, over: 4.2) // literal-ok: F570 B1 "you" depth of field
        static let glyphFade = (0.06, 0.74) // literal-ok: F570 B1 travel (STABILITY 7, 9)
        static let light = (peak: 0.85, from: 1.3, over: 1.6, fadeFrom: 2.9, fadeOver: 3.7) // literal-ok: F570 B1 the light
        static let lightDiameter = 104.0 // literal-ok: F570 B1 the light, in the map's points
    }

    /// The light's diameter at rest, on this screen.
    static func lightRest(_ layout: LockMapLayout) -> Double {
        Look.lightDiameter * LockMapLayout.mapScale * layout.unit
    }

    /// Lays the map out for one moment. Nothing is allocated: the arrays are written in place.
    mutating func update(_ sample: LockMapScript.Sample, layout: LockMapLayout) {
        self.sample = sample
        let travel = sample.travel
        let presence = sample.presence
        let boost = layout.contrast ? Look.contrast : 1
        let inner = LockMapLayout.scale(depth: LockMapLayout.innerDepth, travel: travel)
        let outer = LockMapLayout.scale(depth: LockMapLayout.outerDepth, travel: travel)
        let own = LockMapLayout.scale(depth: LockMapLayout.selfDepth, travel: travel)
        selfScale = own

        rings[0] = Ring(
            scale: inner,
            opacity: inner <= 0 ? 0 : min(1, Look.innerRing * boost) * LockMapLayout
                .gone(travel, from: Look.innerRingFade.0, to: Look.innerRingFade.1) * presence,
            lineWidth: layout.pixel * max(inner, 0).squareRoot()
        )
        rings[1] = Ring(
            scale: outer,
            opacity: outer <= 0 ? 0 : min(1, Look.outerRing * boost) * LockMapLayout
                .gone(travel, from: Look.outerRingFade.0, to: Look.outerRingFade.1) * presence,
            lineWidth: layout.pixel * max(outer, 0).squareRoot()
        )

        updateOrbs(sample, layout: layout, inner: inner, outer: outer, own: own)

        body = own <= 0 ? 0 : (1 - LockMapLayout.smoothstep((own - Look.bodyFade.from) / Look.bodyFade.over)) * presence
        bodyBlur = Look.bodyBlur.more * LockMapLayout.smoothstep((own - Look.bodyBlur.from) / Look.bodyBlur.over)
        glyph = LockMapLayout.gone(travel, from: Look.glyphFade.0, to: Look.glyphFade.1) * presence
        awake = LockMapLayout.smoothstep(sample.lit)
        let rest = 1 - sample.waking
        on = (1 - rest * rest) * awake
        halo = sample.waking * awake * Look.halo
        name = sample.name
        nameBlur = sample.nameBlur
        let fadeOut = own <= 0 ? 0 : 1 - LockMapLayout.smoothstep((own - Look.light.fadeFrom) / Look.light.fadeOver)
        // with no travel (Reduce Motion) "you" never grows, so the light is never lit
        light = Look.light.peak * LockMapLayout.smoothstep((own - Look.light.from) / Look.light.over) * fadeOut
        lightDiameter = Self.lightRest(layout) * own
    }

    /// The orbs and the line from "you" to each.
    private mutating func updateOrbs(_ sample: LockMapScript.Sample, layout: LockMapLayout, inner: Double, outer: Double, own: Double) {
        let travel = sample.travel
        let presence = sample.presence
        let boost = layout.contrast ? Look.contrast : 1
        let innerAsleep = layout.contrast ? Look.innerAsleepContrast : Look.innerAsleep
        for index in layout.orbs.indices {
            let orb = layout.orbs[index]
            let scale = orb.far ? outer : inner
            let fade = scale <= 0 ? 0 : LockMapLayout.gone(travel, from: orb.fadeStart, to: orb.fadeEnd) * presence
            let base = orb.far
                ? Look.farAsleep + (Look.farAwake - Look.farAsleep) * sample.waking
                : innerAsleep + (1 - innerAsleep) * sample.waking
            // depth of field: closer is softer, starting past the creep's reach
            let blur = orb.far
                ? Look.farBlur.rest + Look.farBlur.more * LockMapLayout.smoothstep((scale - Look.farBlur.from) / Look.farBlur.over)
                : Look.innerBlur.more * LockMapLayout.smoothstep((scale - Look.innerBlur.from) / Look.innerBlur.over)
            orbs[index] = Orb(
                centre: CGPoint(x: Double(layout.centre.x) + Double(orb.offset.x) * scale, y: Double(layout.centre.y) + Double(orb.offset.y) * scale),
                scale: scale, opacity: base * fade, blur: blur
            )
            // the line from 36 pt out of the centre to 2.5 pt short of the orb: always there, faint while asleep
            let from = layout.lineStart * own
            let to = orb.distance * scale - (orb.diameter / 2 + LockMapLayout.clearance * layout.unit) * scale
            let strength = Look.lineAsleep + (1 - Look.lineAsleep) * sample.waking
            // the stretch under another orb, which sits on its own ring and so grows with that ring
            var gapFrom = 0.0
            var gapTo = 0.0
            let crossed = orb.gapOnOuter ? outer : inner
            if let gap = orb.gap, crossed > 0, to > from {
                gapFrom = min(max(gap.lowerBound * crossed - from, 0), to - from)
                gapTo = min(max(gap.upperBound * crossed - from, 0), to - from)
            }
            lines[index] = Line(
                start: CGPoint(x: Double(layout.centre.x) + Double(orb.direction.x) * from, y: Double(layout.centre.y) + Double(orb.direction.y) * from),
                length: max(to - from, 0),
                width: Look.lineWidth * max(scale, 0).squareRoot(),
                opacity: to <= from ? 0 : min(1, strength * (orb.far ? Look.farLine : 1) * boost) * fade
                    * LockMapLayout.smoothstep((to - from) / (Look.shortLine * layout.unit)),
                gapFrom: gapFrom, gapTo: gapTo
            )
        }
    }
}
