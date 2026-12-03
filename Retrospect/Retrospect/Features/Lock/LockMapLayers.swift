//
//  LockMapLayers.swift
//  F570 (the Face ID lock, B1 · glide): the layers `LockMapView` moves. An orb is three softness levels of three
//  bitmaps each (the faint disc, the washes of colour, the rim); "you" is the lit sphere at three softnesses with
//  its rings, its bloom and the unlit disc of a miss; the lock is a few strokes on the icons' 24 grid whose shackle
//  lifts. Each `draw` sets transforms and opacities only: nothing is laid out, drawn or allocated in a frame.
//
import QuartzCore
import SwiftUI
import UIKit

/// What every part of a frame needs to know.
struct LockDrawContext {
    /// The map's 0.9, times this screen's points for one of the film's.
    let mapScale: Double
    let unit: Double
    /// The soft bitmaps have been rendered.
    let softReady: Bool
    /// The orbs' colour, 0 to 1.
    let waking: Double
}

/// One orb. The container carries place, size and opacity; group opacity is off, so each bitmap is composited at
/// the container's opacity times its own with no off-screen pass (the disc is faint, so the result is the same).
@MainActor
final class LockOrbLayers {
    let container = CALayer()
    /// By softness level.
    let base: [CALayer]
    let wash: [CALayer]
    let rim: [CALayer]

    private static let floor: Float = 0.003 // literal-ok: F570 B1 paint floor

    init() {
        base = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        wash = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        rim = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        container.allowsGroupOpacity = false
        for level in 0 ..< LockMapSprites.levels {
            container.addSublayer(base[level])
            container.addSublayer(wash[level])
            container.addSublayer(rim[level])
        }
    }

    /// A layer for a bitmap that is scaled while it moves: smooth when smaller, smooth at its edge, never snapped.
    static func bitmapLayer() -> CALayer {
        let layer = CALayer()
        layer.minificationFilter = .trilinear
        layer.allowsEdgeAntialiasing = true
        layer.opacity = 0
        return layer
    }

    /// Gives a layer its bitmap, centred on its container's origin, at the bitmap's size in the map's points.
    static func set(_ layer: CALayer, _ sprite: LockSprite?) {
        layer.contents = sprite?.image
        layer.bounds = CGRect(origin: .zero, size: sprite?.size ?? .zero)
    }

    func draw(_ now: LockMapFrame.Orb, blurs: [CGFloat], in context: LockDrawContext) {
        let opacity = Float(now.opacity)
        container.isHidden = opacity <= Self.floor || now.scale <= 0
        guard !container.isHidden else { return }
        let scale = context.mapScale * now.scale
        container.opacity = opacity
        container.position = now.centre
        container.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        let mix = LockMapSprites.mix(
            wanted: now.blur * context.unit, sharp: blurs[0] * scale, mid: blurs[1] * scale, soft: blurs[2] * scale, softReady: context.softReady
        )
        set(level: 0, mix.sharp, context.waking)
        set(level: 1, mix.mid, context.waking)
        set(level: 2, mix.soft, context.waking)
    }

    private func set(level: Int, _ share: Double, _ waking: Double) {
        base[level].opacity = Float(share)
        rim[level].opacity = Float(share)
        wash[level].opacity = Float(share * waking)
    }
}

/// "You": under the lit sphere sit the unlit disc (a miss), the canvas and glow rings, and the bloom.
@MainActor
final class LockSelfLayers {
    let container = CALayer()
    let unlit = LockOrbLayers.bitmapLayer()
    let rings = LockOrbLayers.bitmapLayer()
    let bloomAsleep = LockOrbLayers.bitmapLayer()
    let bloomAwake = LockOrbLayers.bitmapLayer()
    /// By softness level.
    let sphere: [CALayer]

    private static let floor = 0.003 // literal-ok: F570 B1 paint floor
    /// Once "you" is this lit the unlit disc under it is not drawn (it is fully covered).
    static let fullyLit = 0.997 // literal-ok: F570 B1

    init() {
        sphere = (0 ..< LockMapSprites.levels).map { _ in LockOrbLayers.bitmapLayer() }
        container.allowsGroupOpacity = false
        for layer in [unlit, rings, bloomAsleep, bloomAwake] + sphere {
            container.addSublayer(layer)
        }
    }

    func draw(_ picture: LockMapFrame, in context: LockDrawContext) {
        container.isHidden = picture.body <= Self.floor || picture.selfScale <= 0
        guard !container.isHidden else { return }
        let scale = context.mapScale * picture.selfScale
        container.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        let lit = LockMapLayout.smoothstep(picture.sample.lit)
        let body = picture.body
        unlit.opacity = picture.sample.lit < Self.fullyLit ? Float(body) : 0
        rings.opacity = Float(body * picture.rim * lit)
        // the bloom widens as the map stirs
        let stirred = min(max(context.waking / LockMapScript.stirring, 0), 1)
        bloomAsleep.opacity = Float(body * lit * (1 - stirred))
        bloomAwake.opacity = Float(body * lit * stirred)
        let blurs = LockMapSprites.selfBlur
        let mix = LockMapSprites.mix(
            wanted: picture.bodyBlur * context.unit, sharp: blurs[0] * scale, mid: blurs[1] * scale, soft: blurs[2] * scale,
            softReady: context.softReady
        )
        sphere[0].opacity = Float(body * lit * mix.sharp)
        sphere[1].opacity = Float(body * lit * mix.mid)
        sphere[2].opacity = Float(body * lit * mix.soft)
    }
}

/// The lock in "you": the icons' stroke lock (1.75 on the 24 grid) as shape layers, so its shackle can lift with
/// the pop spring. Lit it is the colour of a glyph on the primary; after a miss a second lock in the text colour
/// shows through. Only transforms, a stroke end and opacities change in a frame.
@MainActor
final class LockGlyphLayers {
    let container = CALayer()
    private let lit = CALayer()
    private let unlit = CALayer()
    /// The lit lock's shackle: the arc with its free leg, which lifts whole; and the leg that stays in the body,
    /// which grows as the arc rises.
    private let shackle = CAShapeLayer()
    private let leg = CAShapeLayer()
    private var litStrokes: [CAShapeLayer] = []
    private var unlitStrokes: [CAShapeLayer] = []
    private var litDot = CAShapeLayer()
    private var unlitDot = CAShapeLayer()

    // The lock on the 24 grid (the film's `lock`, the ink lock's own measurements).
    private static let grid: CGFloat = 24 // literal-ok: the icon grid
    private static let size: CGFloat = 26 // literal-ok: F570 B1 the lock in "you", in the map's points
    private static let stroke: CGFloat = 1.75 // literal-ok: icon stroke at 24
    private static let bodyRect = CGRect(x: 5.25, y: 10.75, width: 13.5, height: 9.75) // literal-ok: ink lock body
    private static let bodyCorner: CGFloat = 3 // literal-ok: ink lock body
    private static let legX: (left: CGFloat, right: CGFloat) = (8.25, 15.75) // literal-ok: ink lock shackle legs
    private static let shoulder: CGFloat = 8.25 // literal-ok: ink lock, where the legs meet the arc
    private static let keyhole = (centre: CGPoint(x: 12, y: 15.6), radius: CGFloat(1.15)) // literal-ok: ink lock keyhole
    /// The shackle rises 3.1 of the grid; the pop overshoots by about a tenth, so the leg is drawn with room.
    private static let lift: CGFloat = 3.1 // literal-ok: F570 B1 shackle lift
    private static let liftRoom: CGFloat = 3.1 * 1.3 // literal-ok: F570 room for the pop's overshoot
    private static let floor = 0.003 // literal-ok: F570 B1 paint floor

    init() {
        container.bounds = CGRect(x: 0, y: 0, width: Self.grid, height: Self.grid)
        for group in [unlit, lit] {
            group.frame = container.bounds
            container.addSublayer(group)
        }
        let body = UIBezierPath(roundedRect: Self.bodyRect, cornerRadius: Self.bodyCorner).cgPath
        let dot = UIBezierPath(arcCenter: Self.keyhole.centre, radius: Self.keyhole.radius, startAngle: 0, endAngle: 2 * .pi, clockwise: true).cgPath
        // lifting: the arc and its free leg, as one piece
        let arc = UIBezierPath()
        arc.move(to: CGPoint(x: Self.legX.left, y: Self.shoulder))
        Self.addArch(to: arc)
        // and the leg that stays in the body, drawn up to the highest the arc goes
        let stay = UIBezierPath()
        stay.move(to: CGPoint(x: Self.legX.left, y: Self.bodyRect.minY))
        stay.addLine(to: CGPoint(x: Self.legX.left, y: Self.shoulder - Self.liftRoom))
        // shut: both legs down to the body
        let shut = UIBezierPath()
        shut.move(to: CGPoint(x: Self.legX.left, y: Self.bodyRect.minY))
        shut.addLine(to: CGPoint(x: Self.legX.left, y: Self.shoulder))
        Self.addArch(to: shut)

        shackle.path = arc.cgPath
        leg.path = stay.cgPath
        let litBody = CAShapeLayer()
        litBody.path = body
        litStrokes = [litBody, shackle, leg]
        litDot.path = dot
        let unlitBody = CAShapeLayer()
        unlitBody.path = body
        let unlitShackle = CAShapeLayer()
        unlitShackle.path = shut.cgPath
        unlitStrokes = [unlitBody, unlitShackle]
        unlitDot.path = dot
        for stroke in litStrokes + unlitStrokes {
            stroke.fillColor = nil
            stroke.lineWidth = Self.stroke
            stroke.lineCap = .round
            stroke.lineJoin = .round
        }
        for layer in litStrokes + [litDot] {
            layer.frame = lit.bounds
            lit.addSublayer(layer)
        }
        for layer in unlitStrokes + [unlitDot] {
            layer.frame = unlit.bounds
            unlit.addSublayer(layer)
        }
    }

    /// The shackle's arc from the top of its left leg (where `path` is) over to its right, then that leg down
    /// to the body.
    private static func addArch(to path: UIBezierPath) {
        path.addArc(withCenter: CGPoint(x: grid / 2, y: shoulder), radius: grid / 2 - legX.left, startAngle: .pi, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: legX.right, y: bodyRect.minY))
    }

    func tint(lit: CGColor, unlit: CGColor) {
        litStrokes.forEach { $0.strokeColor = lit }
        litDot.fillColor = lit
        unlitStrokes.forEach { $0.strokeColor = unlit }
        unlitDot.fillColor = unlit
    }

    func draw(_ picture: LockMapFrame, in context: LockDrawContext) {
        container.isHidden = picture.glyph <= Self.floor || picture.selfScale <= 0
        guard !container.isHidden else { return }
        let scale = context.mapScale * picture.selfScale * Double(Self.size / Self.grid)
        container.opacity = Float(picture.glyph)
        container.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        let litNow = LockMapLayout.smoothstep(picture.sample.lit)
        lit.opacity = Float(litNow)
        unlit.isHidden = picture.sample.lit >= LockSelfLayers.fullyLit
        unlit.opacity = Float(1 - litNow)
        // the arc rises with its free leg; the leg in the body grows to meet it
        let up = Self.lift * min(max(CGFloat(picture.sample.shackle), 0), Self.liftRoom / Self.lift)
        shackle.setAffineTransform(CGAffineTransform(translationX: 0, y: -up))
        let rest = Self.bodyRect.minY - Self.shoulder
        leg.strokeEnd = (rest + up) / (rest + Self.liftRoom)
    }
}
