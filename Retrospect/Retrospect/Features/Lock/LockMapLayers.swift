//
//  LockMapLayers.swift
//  F570 (the Face ID lock, B1 · glide): the layers `LockMapView` moves. An orb is three softness levels of three
//  bitmaps each (the faint disc, the washes of colour, the rim). Round 5 (F617, F627, F638): the centre is the
//  etched paper disc (its halo, cast, disc and shade by softness, and the sky spill), the Face ID mark pressed into
//  it (groove and light), and the name under the web. Each `draw` sets transforms and opacities only: nothing is
//  laid out, drawn or allocated in a frame.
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
    /// After a miss, how much of the shade fills each orb (`1 − smoothstep(lit)`).
    var dim = 0.0
}

/// One orb. The container carries place, size and opacity; group opacity is off, so each bitmap is composited at
/// the container's opacity times its own with no off-screen pass (the glass is see-through, so the result is the
/// same). Round 5: the glass under the washes, the washes, the shade of a miss, then the glass over them and the rim.
@MainActor
final class LockOrbLayers {
    let container = CALayer()
    /// By softness level.
    let base: [CALayer]
    let wash: [CALayer]
    let shade: [CALayer]
    let rim: [CALayer]

    private static let floor: Float = 0.003 // literal-ok: F570 B1 paint floor

    init() {
        base = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        wash = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        shade = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        rim = (0 ..< LockMapSprites.levels).map { _ in Self.bitmapLayer() }
        container.allowsGroupOpacity = false
        for level in 0 ..< LockMapSprites.levels {
            container.addSublayer(base[level])
            container.addSublayer(wash[level])
            container.addSublayer(shade[level])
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
        set(level: 0, mix.sharp, context)
        set(level: 1, mix.mid, context)
        set(level: 2, mix.soft, context)
    }

    private func set(level: Int, _ share: Double, _ context: LockDrawContext) {
        base[level].opacity = Float(share)
        rim[level].opacity = Float(share)
        wash[level].opacity = Float(share * context.waking)
        let shaded = share * context.dim
        shade[level].isHidden = shaded <= Double(Self.floor)
        shade[level].opacity = Float(shaded)
    }
}

/// The etched centre's body: the halo, the cast (lit and after a miss), the paper disc by softness, the sky
/// spill round the lit mark, and the shade of a miss by softness. All take the body's fade and blur; the halo and
/// spill are soft gradients, so they are drawn as gradients and need no softer copies.
@MainActor
final class LockCentreLayers {
    let container = CALayer()
    let halo = CAGradientLayer()
    let castAwake = LockOrbLayers.bitmapLayer()
    let castMissed = LockOrbLayers.bitmapLayer()
    /// By softness level.
    let disc: [CALayer]
    let spill = CAGradientLayer()
    let shade: [CALayer]

    private static let floor = 0.003 // literal-ok: F570 B1 paint floor

    init() {
        disc = (0 ..< LockMapSprites.levels).map { _ in LockOrbLayers.bitmapLayer() }
        shade = (0 ..< LockMapSprites.levels).map { _ in LockOrbLayers.bitmapLayer() }
        container.allowsGroupOpacity = false
        for (gradient, side) in [(halo, LockCentrePieces.halo), (spill, LockCentrePieces.spill)] {
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            gradient.opacity = 0
        }
        halo.locations = [0, NSNumber(value: LockCentrePieces.haloEdge), 1]
        for layer in [halo, castAwake, castMissed] + disc + [spill] + shade {
            container.addSublayer(layer)
        }
    }

    func tint(washCentre: CGColor, washEdge: CGColor, clear: CGColor, spill: CGColor, spillClear: CGColor) {
        halo.colors = [washCentre, washEdge, clear]
        self.spill.colors = [spill, spillClear]
    }

    private static func show(_ layer: CALayer, _ opacity: Double) {
        layer.isHidden = opacity <= floor
        if !layer.isHidden {
            layer.opacity = Float(opacity)
        }
    }

    func draw(_ picture: LockMapFrame, in context: LockDrawContext) {
        container.isHidden = picture.body <= Self.floor || picture.selfScale <= 0
        guard !container.isHidden else { return }
        let scale = context.mapScale * picture.selfScale
        container.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        let body = picture.body
        let dim = 1 - picture.awake
        Self.show(halo, body * picture.halo)
        Self.show(castAwake, body * picture.awake)
        Self.show(castMissed, body * dim)
        Self.show(spill, body * picture.on * LockCentrePieces.spillPeak)
        let blurs = LockMapSprites.selfBlur
        let mix = LockMapSprites.mix(
            wanted: picture.bodyBlur * context.unit, sharp: blurs[0] * scale, mid: blurs[1] * scale, soft: blurs[2] * scale,
            softReady: context.softReady
        )
        for (level, share) in [mix.sharp, mix.mid, mix.soft].enumerated() {
            Self.show(disc[level], body * share)
            Self.show(shade[level], body * dim * share)
        }
    }
}

/// The Face ID mark pressed into the centre: its groove (with its lit lip), and its light over it, which comes up
/// as Face ID looks (48%) and fully at yes. It is never blurred; it fades in the first third of the travel.
@MainActor
final class LockMarkLayers {
    let container = CALayer()
    let groove = LockOrbLayers.bitmapLayer()
    let light = LockOrbLayers.bitmapLayer()

    private static let floor = 0.003 // literal-ok: F570 B1 paint floor

    init() {
        container.allowsGroupOpacity = false
        container.addSublayer(groove)
        container.addSublayer(light)
    }

    func draw(_ picture: LockMapFrame, in context: LockDrawContext) {
        container.isHidden = picture.glyph <= Self.floor || picture.selfScale <= 0
        guard !container.isHidden else { return }
        let scale = context.mapScale * picture.selfScale
        container.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        groove.opacity = Float(picture.glyph)
        let lit = picture.glyph * picture.on
        light.isHidden = lit <= Self.floor
        light.opacity = Float(lit)
    }
}

/// The name under the web (F627): one bitmap at three softnesses, never scaled, its baseline on a whole point. It
/// holds, sharp, until yes, and leaves on its own 140 ms clock (`LockMapScript.Sample.name`).
@MainActor
final class LockNameLayers {
    let container = CALayer()
    /// By softness level.
    let levels: [CALayer]

    private static let floor = 0.003 // literal-ok: F570 B1 paint floor

    init() {
        levels = (0 ..< LockMapSprites.levels).map { _ in
            let layer = CALayer()
            layer.opacity = 0
            return layer
        }
        container.allowsGroupOpacity = false
        for layer in levels {
            container.addSublayer(layer)
        }
    }

    /// Puts the name's baseline on `baseline`, centred on `axis`, with its box's origin on the nearest device pixel
    /// (r5.1 §2.4: the baseline is only a whole point on some widths). The box is a whole, even number of pixels
    /// wide at 2× and 3×, and the bitmap is never drawn scaled.
    func place(axis: Double, baseline: Double, pixel: Double) {
        let box = LockNamePicture.box
        let left = ((axis - box.width / 2) / pixel).rounded() * pixel
        let top = ((baseline - LockNamePicture.baseline) / pixel).rounded() * pixel
        container.frame = CGRect(x: left, y: top, width: box.width, height: box.height)
        for layer in levels {
            layer.frame = container.bounds
        }
    }

    func draw(_ picture: LockMapFrame, in context: LockDrawContext) {
        container.isHidden = picture.name <= Self.floor
        guard !container.isHidden else { return }
        let blurs = LockMapSprites.nameBlur
        let mix = LockMapSprites.mix(wanted: picture.nameBlur, sharp: blurs[0], mid: blurs[1], soft: blurs[2], softReady: context.softReady)
        levels[0].opacity = Float(picture.name * mix.sharp)
        levels[1].opacity = Float(picture.name * mix.mid)
        levels[2].opacity = Float(picture.name * mix.soft)
    }
}
