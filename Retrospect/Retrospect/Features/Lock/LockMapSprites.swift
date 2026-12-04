//
//  LockMapSprites.swift
//  F570 (the Face ID lock, B1 · glide): the map's pieces as bitmaps. Each orb is `RYouMapRest`'s own drawing
//  (`RYouMapRest.Piece`), rendered once, so the lock is the same map as sign-in and a frame only moves layers:
//  no SwiftUI body, no live blur and no live shadow runs while the camera travels (BUILD-SPEC §6). Round 5 (F617,
//  F627, F638): the centre is the etched paper disc with the Face ID mark pressed into it (`LockCentrePieces`), and
//  the name "retrospect" sits pressed into the page under the web (`LockNamePicture`).
//
//  Blur is baked. Depth of field needs each orb to soften as it comes close, and a Gaussian drawn fresh every
//  frame is the costliest thing a layer can ask for, so every orb is rendered at three softnesses and the two
//  nearest are cross-faded (`LockMapSprites.mix`). Mixing two blurs gives the blur whose variance is the weighted
//  mean of theirs, so the weights come from the squares of the radii. Shadows are part of the bitmaps.
//
//  What the first frame needs (the asleep map) is rendered at once; the washes of colour and the soft levels are
//  rendered over the next turns of the main loop, before anything can ask for them (colour comes in on a 1.3 s
//  spring, and blur starts only after yes).
//
import SwiftUI
import UIKit

/// One rendered piece: the bitmap, and its size in the map's own points (before the map's 0.9 and the screen's
/// scale), padded so its shadow and its blur are not cut.
struct LockSprite {
    let image: CGImage
    let size: CGSize
}

@MainActor
final class LockMapSprites {
    /// Softness levels: sharp, mid and soft.
    static let levels = 3
    /// Blur radius of each level in the map's own points. An inner orb is on screen at up to 2.4 times its size
    /// and a far one at 2, so these are 0, 6 and 12 pt on screen for an inner orb at its largest; a far orb rests
    /// at round 5's 1.2 and reaches 11.2.
    static let innerBlur: [CGFloat] = [0, 2.8, 5.6] // literal-ok: F570 baked depth of field (BUILD-SPEC 6)
    static let farBlur: [CGFloat] = [1.2 / 0.9, 3.4, 6.4] // literal-ok: F570 baked depth of field; round 5 far blur 1.2 at rest
    /// The centre is on screen at up to 4.4 times its size before it has dissolved: 0, 8 and 17 pt there.
    static let selfBlur: [CGFloat] = [0, 2, 4.4] // literal-ok: F570 baked depth of field (BUILD-SPEC 6)
    /// The name leaves with up to 4 pt of blur (on screen; the name is never scaled).
    static let nameBlur: [CGFloat] = [0, 2, 4] // literal-ok: round 5 BUILD-SPEC §4, the name out
    /// Pixels per point of each level, as a multiple of the screen's: the sharp level is seen at up to twice its
    /// size, the soft ones carry no detail.
    static let detail: [CGFloat] = [2, 1, 1] // literal-ok: F570 rasterise for the largest sharp size
    /// Room around a piece for its cast (Paper: 0 7 15 -5 at most), and around the centre's disc for its cast
    /// (round 5: 0 9 18 -6).
    static let orbRoom: CGFloat = 16 // literal-ok: F570 room for Paper's cast
    static let selfRoom: CGFloat = 30 // literal-ok: round 5 room for the disc's cast, 9 down and 18 soft
    /// A Gaussian is under half a percent of its peak three radii out.
    static let blurReach: CGFloat = 3 // literal-ok: three sigma

    /// The washes of each orb (inner 0...3, then far 0...4), and the base and rim shared by each size, by level.
    private(set) var washes: [[LockSprite?]]
    private(set) var innerBase: [LockSprite?] = Array(repeating: nil, count: levels)
    private(set) var innerRim: [LockSprite?] = Array(repeating: nil, count: levels)
    private(set) var farBase: [LockSprite?] = Array(repeating: nil, count: levels)
    private(set) var farRim: [LockSprite?] = Array(repeating: nil, count: levels)
    /// Round 5: the shadow that fills each size of orb after a miss, by level.
    private(set) var innerShade: [LockSprite?] = Array(repeating: nil, count: levels)
    private(set) var farShade: [LockSprite?] = Array(repeating: nil, count: levels)
    /// The etched centre: the paper disc and the shade of a miss by level, the disc's cast lit and after a miss,
    /// and the mark (its groove with its lip, and its light with its glow).
    private(set) var disc: [LockSprite?] = Array(repeating: nil, count: levels)
    private(set) var shade: [LockSprite?] = Array(repeating: nil, count: levels)
    private(set) var castAwake: LockSprite?
    private(set) var castMissed: LockSprite?
    private(set) var groove: LockSprite?
    private(set) var light: LockSprite?
    /// The name under the web, by softness level (its baseline is `LockNamePicture.baseline` from its top).
    private(set) var name: [LockSprite?] = Array(repeating: nil, count: levels)

    private let scheme: ColorScheme
    private let displayScale: CGFloat
    private let contrast: Bool
    private let mark: LockMarkKind
    private var pending: [() -> Void] = []
    /// Called after each later batch has been rendered, so the layers can take the new bitmaps.
    var onMore: (() -> Void)?

    static let innerCount = RYouMapRest.Geometry.inner.count
    static let orbCount = RYouMapRest.Geometry.inner.count + RYouMapRest.Geometry.far.count

    init(scheme: ColorScheme, displayScale: CGFloat, contrast: Bool = false, mark: LockMarkKind = .face) {
        self.scheme = scheme
        self.mark = mark
        self.displayScale = max(displayScale, 1)
        self.contrast = contrast
        washes = Array(repeating: Array(repeating: nil, count: Self.levels), count: Self.orbCount)
        // the asleep map, for the first frame: orbs, the centre lit, its mark, and the name
        for job in sharedJobs(level: 0) {
            job()
        }
        disc[0] = renderCentre(LockCentrePieces.Disc(), side: LockCentrePieces.disc + Self.selfRoom * 2, blur: 0, detail: Self.detail[0])
        castAwake = renderCentre(LockCentrePieces.Cast(missed: false), side: LockCentrePieces.disc + Self.selfRoom * 2, blur: 0, detail: 1)
        groove = renderCentre(
            LockCentrePieces.Mark(lit: false, kind: mark, contrast: contrast),
            side: LockCentrePieces.markBox,
            blur: 0,
            detail: Self.detail[0]
        )
        name[0] = renderName(blur: 0)
        // then colour, the miss, the light, then softness: one bitmap a turn of the main loop, so no turn is held for long
        pending = washJobs(level: 0)
        pending.append { [weak self] in
            guard let self else { return }
            light = renderCentre(
                LockCentrePieces.Mark(lit: true, kind: mark, contrast: contrast),
                side: LockCentrePieces.markBox,
                blur: 0,
                detail: Self.detail[0]
            )
        }
        pending.append { [weak self] in
            guard let self else { return }
            castMissed = renderCentre(LockCentrePieces.Cast(missed: true), side: LockCentrePieces.disc + Self.selfRoom * 2, blur: 0, detail: 1)
        }
        pending.append { [weak self] in
            guard let self else { return }
            shade[0] = renderCentre(LockCentrePieces.Shade(), side: LockCentrePieces.disc + Self.selfRoom * 2, blur: 0, detail: Self.detail[0])
        }
        for level in 1 ..< Self.levels {
            pending += sharedJobs(level: level) + washJobs(level: level)
            pending.append { [weak self] in
                guard let self else { return }
                let blur = Self.selfBlur[level]
                let side = LockCentrePieces.disc + (Self.selfRoom + blur * Self.blurReach) * 2
                disc[level] = renderCentre(LockCentrePieces.Disc(), side: side, blur: blur, detail: Self.detail[level])
                shade[level] = renderCentre(LockCentrePieces.Shade(), side: side, blur: blur, detail: Self.detail[level])
            }
            pending.append { [weak self] in
                guard let self else { return }
                name[level] = renderName(blur: Self.nameBlur[level])
            }
        }
        continueLater()
    }

    /// Everything has been rendered.
    var isComplete: Bool {
        pending.isEmpty
    }

    /// Renders what is left now (a yes that came before the later bitmaps: rare, and still before any blur shows).
    func finishNow() {
        guard !pending.isEmpty else { return }
        let jobs = pending
        pending = []
        for job in jobs {
            job()
        }
        onMore?()
    }

    private func continueLater() {
        guard !pending.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !pending.isEmpty else { return }
            pending.removeFirst()()
            onMore?()
            continueLater()
        }
    }

    /// The glass under and over the washes, and the shade of a miss, each size of orb shares, at one level.
    private func sharedJobs(level: Int) -> [() -> Void] {
        let detail = Self.detail[level]
        return [false, true].flatMap { far -> [() -> Void] in
            let blur = far ? Self.farBlur[level] : Self.innerBlur[level]
            let size = far ? RYouMapRest.Geometry.farOrb : RYouMapRest.Geometry.innerOrb
            let side = size + (Self.orbRoom + blur * Self.blurReach) * 2
            return [
                { [weak self] in
                    guard let self else { return }
                    let sprite = renderCentre(LockGlass.Under(far: far), side: side, blur: blur, detail: detail)
                    if far {
                        farBase[level] = sprite
                    } else {
                        innerBase[level] = sprite
                    }
                },
                { [weak self] in
                    guard let self else { return }
                    let over = ZStack {
                        LockGlass.Over(far: far)
                        RYouMapRest.Piece(kind: far ? .far(0, .rim) : .inner(0, .rim))
                    }
                    let sprite = renderCentre(over, side: side, blur: blur, detail: detail)
                    if far {
                        farRim[level] = sprite
                    } else {
                        innerRim[level] = sprite
                    }
                },
                { [weak self] in
                    guard let self else { return }
                    let sprite = renderCentre(LockCentrePieces.Shade(side: size), side: side, blur: blur, detail: detail)
                    if far {
                        farShade[level] = sprite
                    } else {
                        innerShade[level] = sprite
                    }
                },
            ]
        }
    }

    /// Each orb's washes of colour, at one level.
    private func washJobs(level: Int) -> [() -> Void] {
        (0 ..< Self.orbCount).map { index in
            { [weak self] in
                let far = index >= Self.innerCount
                let blur = far ? Self.farBlur[level] : Self.innerBlur[level]
                self?.washes[index][level] = self?.render(
                    far ? .far(index - Self.innerCount, [.washes, .uncast]) : .inner(index, [.washes, .uncast]),
                    room: Self.orbRoom + blur * Self.blurReach, blur: blur, detail: Self.detail[level]
                )
            }
        }
    }

    /// One piece of the map, blurred by `blur`, with `room` around it, at `detail` times the screen's scale.
    private func render(_ kind: RYouMapRest.Piece.Kind, room: CGFloat, blur: CGFloat, detail: CGFloat) -> LockSprite? {
        let side = Self.side(of: kind) + room * 2
        return Self.bitmap(
            RYouMapRest.Piece(kind: kind).blur(radius: blur),
            side: side, scheme: scheme, scale: displayScale * detail
        )
    }

    /// One of the centre's pieces, `side` square in the map's points, blurred by `blur`.
    private func renderCentre(_ view: some View, side: CGFloat, blur: CGFloat, detail: CGFloat) -> LockSprite? {
        Self.bitmap(view.blur(radius: blur), side: side, scheme: scheme, scale: displayScale * detail)
    }

    /// The name, in screen points (it is never scaled), with its baseline at `LockNamePicture.baseline`.
    private func renderName(blur: CGFloat) -> LockSprite? {
        let box = LockNamePicture.box
        let renderer = ImageRenderer(
            content: LockNamePicture(
                press: contrast ? nil : scheme == .dark ? .recessedDark(pixel: 1 / displayScale) : .recessed
            )
            .blur(radius: blur)
            .frame(width: box.width, height: box.height)
            .environment(\.colorScheme, scheme)
        )
        renderer.scale = displayScale
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return nil }
        return LockSprite(image: image, size: box)
    }

    private static func side(of kind: RYouMapRest.Piece.Kind) -> CGFloat {
        switch kind {
        case .inner: RYouMapRest.Geometry.innerOrb
        case .far: RYouMapRest.Geometry.farOrb
        }
    }

    private static func bitmap(_ view: some View, side: CGFloat, scheme: ColorScheme, scale: CGFloat) -> LockSprite? {
        let renderer = ImageRenderer(
            content: view
                .frame(width: side, height: side)
                .environment(\.colorScheme, scheme)
        )
        renderer.scale = scale
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return nil }
        return LockSprite(image: image, size: CGSize(width: side, height: side))
    }

    // MARK: - Mixing softness

    /// How much of each softness level to show.
    struct Softness: Equatable {
        var sharp = 1.0
        var mid = 0.0
        var soft = 0.0
    }

    /// How much of each level to show for a blur of `wanted`, when the mid and soft levels are `mid` and `soft`
    /// on screen (and the sharp one `sharp`, which is 0 for all but the far orbs). The two levels either side of
    /// `wanted` share it by variance. A plain cross-fade of two see-through pictures dips in the middle (each hides
    /// some of the other), so the pair is lifted to keep the orb's weight. A level that has not been rendered yet
    /// (`softReady`: the later bitmaps arrive a few turns after the first frame) gives its share to the sharper one.
    nonisolated static func mix(wanted: Double, sharp: Double, mid: Double, soft: Double, softReady: Bool) -> Softness {
        guard softReady, wanted > sharp else { return Softness() }
        if wanted >= soft {
            return Softness(sharp: 0, mid: 0, soft: 1)
        }
        let upperIsMid = wanted < mid
        let low = upperIsMid ? sharp * sharp : mid * mid
        let high = upperIsMid ? mid * mid : soft * soft
        let share = high > low ? min(max((wanted * wanted - low) / (high - low), 0), 1) : 1
        let lift = 1 / (1 - crossFadeDip * share * (1 - share))
        return upperIsMid
            ? Softness(sharp: (1 - share) * lift, mid: share * lift, soft: 0)
            : Softness(sharp: 0, mid: (1 - share) * lift, soft: share * lift)
    }

    /// Two half see-through pictures cross-faded at 50:50 cover an eighth less than either alone.
    nonisolated static let crossFadeDip = 0.5 // literal-ok: F570 the orbs are about half see-through
}
