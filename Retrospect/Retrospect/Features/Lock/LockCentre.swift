//
//  LockCentre.swift
//  Round 5 of the Face ID lock (F617 etched, F627 and F638): the drawings the lock renders once into bitmaps.
//  The centre is a paper disc with the Face ID mark pressed into it (no blue at rest; the mark lights as Face ID
//  looks and fully at yes); after a miss a soft shadow fills the disc from its foot and its cast shortens. Under
//  the web sits the name, "retrospect", pressed very lightly into the page. Numbers are the round 5 build spec's
//  (pipeline/plans/faceid-lock-3dec/b-web-refine-3dec/round-5/BUILD-SPEC.md §2.2, §2.4), in the map's own points
//  for the centre (the map's 0.9 and the screen's scale come after) and in screen points for the name.
//
import SwiftUI
import UIKit

enum LockCentrePieces {
    /// The paper disc, and the mark pressed into it.
    static let disc: CGFloat = 68 // literal-ok: round 5 BUILD-SPEC §2.2 disc
    static let mark: CGFloat = 30 // literal-ok: round 5 BUILD-SPEC §2.2 glyph
    /// The halo round the disc and the sky light the lit mark spills onto it (gradient layers, not bitmaps).
    static let halo: CGFloat = 140 // literal-ok: round 5 BUILD-SPEC §2.2 halo
    static let spill: CGFloat = 64 // literal-ok: round 5 BUILD-SPEC §2.2 spill
    /// The halo's wash reaches its edge colour this far out, then fades to clear.
    static let haloEdge = 0.62 // literal-ok: round 5 BUILD-SPEC §2.2 halo stop
    /// The spill's opacity at its fullest.
    static let spillPeak = 0.9 // literal-ok: round 5 BUILD-SPEC §2.2 spill
    /// The mark's bitmap: the mark with room for its lip and its glow.
    static let markBox: CGFloat = 42 // literal-ok: 30 + room for the 1.6 glow and the 0.8 lip

    /// The disc: paper from top to bottom, a lit top edge, a soft low edge, a hairline outside, a contact shadow,
    /// and the fine ring 6 pt inside its edge. Its cast is drawn apart (`Cast`) so a miss can shorten it.
    struct Disc: View {
        private static let ring: CGFloat = 56 // literal-ok: round 5 BUILD-SPEC §2.2 fine ring
        private static let hairline: CGFloat = 0.5 // literal-ok: round 5 BUILD-SPEC §2.2, 0.5 ring and fine ring
        private static let ringOpacity = 0.8 // literal-ok: round 5 BUILD-SPEC §2.2 fine ring at 80%
        private static let edge: CGFloat = 1 // literal-ok: inset 0 1 0 and 0 -1 1, one point
        private static let soft: CGFloat = 0.5 // literal-ok: CSS blur 1 is a Gaussian of 0.5

        var body: some View {
            let side = LockCentrePieces.disc
            ZStack {
                // contact 0 1 2
                Circle().fill(RColor.depthShadowContact).frame(width: side, height: side).blur(radius: Self.edge).offset(y: Self.edge)
                // the 0.5 hairline just outside it
                Circle().fill(RColor.lockDiscEdge).frame(width: side + Self.hairline + Self.hairline, height: side + Self.hairline + Self.hairline)
                ZStack {
                    // inset 0 1 0: a lit crescent along the top, the paper over the rest
                    Circle().fill(RColor.lockDiscLit)
                    Circle().fill(LinearGradient(colors: [RColor.lockDiscTop, RColor.lockDiscBottom], startPoint: .top, endPoint: .bottom))
                        .offset(y: Self.edge)
                    // inset 0 -1 1: a soft low edge along the bottom
                    Circle().stroke(RColor.lockDiscLowEdge, lineWidth: Self.edge * 2).offset(y: -Self.edge).blur(radius: Self.soft)
                }
                .frame(width: side, height: side)
                .clipShape(Circle())
                Circle().strokeBorder(RColor.lockDiscFineRing, lineWidth: Self.hairline)
                    .frame(width: Self.ring, height: Self.ring)
                    .opacity(Self.ringOpacity)
            }
        }
    }

    /// The disc's cast: 0 9 18 −6 lit, 0 3 7 −6 after a miss (round 5 §1.9). A CSS cast is the disc shrunk by
    /// its spread, moved down, blurred by half its blur.
    struct Cast: View {
        let missed: Bool
        private static let spread: CGFloat = 6 // literal-ok: round 5 cast spread −6
        private static let lit = (y: CGFloat(9), blur: CGFloat(18)) // literal-ok: round 5 cast 0 9 18 −6
        private static let dim = (y: CGFloat(3), blur: CGFloat(7)) // literal-ok: round 5 cast after a miss 0 3 7 −6

        var body: some View {
            let cast = missed ? Self.dim : Self.lit
            let side = LockCentrePieces.disc - Self.spread * 2
            Circle().fill(RColor.depthShadowCast)
                .frame(width: side, height: side)
                .blur(radius: cast.blur / 2)
                .offset(y: cast.y)
        }
    }

    /// After a miss: a soft shadow filling the disc from its foot (a circle centred 118% down, 20% at the foot to
    /// 7% at 78% of the way out to the disc's farthest corner).
    struct Shade: View {
        /// The disc's, or a small orb's.
        var side = LockCentrePieces.disc
        private static let centre = UnitPoint(x: 0.5, y: 1.18) // literal-ok: round 5 shade at 50% 118%
        private static let stop = 0.78 // literal-ok: round 5 shade stop

        var body: some View {
            let side = side
            // CSS: a circle's default size reaches the box's farthest corner
            let reach = hypot(side / 2, side * Self.centre.y)
            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: RColor.lockShadeFoot, location: 0),
                        .init(color: RColor.lockShadeTop, location: Self.stop),
                        .init(color: RColor.lockShadeTop, location: 1),
                    ],
                    center: Self.centre, startRadius: 0, endRadius: reach
                ))
                .frame(width: side, height: side)
        }
    }

    /// The Face ID mark, pressed: unlit, its lip (white, 0.8 lower) under its groove; lit, the accent with a soft
    /// glow under it. The two are separate bitmaps so the light can come up on its own.
    struct Mark: View {
        let lit: Bool
        /// Increase Contrast: the groove at 60% in light (its lip is already at full).
        let contrast: Bool
        @Environment(\.colorScheme) private var scheme

        private static let lip: CGFloat = 0.8 // literal-ok: round 5 BUILD-SPEC §2.2 lip
        private static let glow: CGFloat = 1.6 // literal-ok: round 5 BUILD-SPEC §2.2 glow blur
        private static let glowOpacity = 0.55 // literal-ok: round 5 BUILD-SPEC §2.2 glow at 55%

        var body: some View {
            let stroke = StrokeStyle(lineWidth: LockFaceMark.stroke(at: LockCentrePieces.mark), lineCap: .round, lineJoin: .round)
            let mark = LockFaceMark().stroke(style: stroke).frame(width: LockCentrePieces.mark, height: LockCentrePieces.mark)
            ZStack {
                if lit {
                    mark.foregroundStyle(RColor.accentDefault).blur(radius: Self.glow).opacity(Self.glowOpacity)
                    mark.foregroundStyle(RColor.accentDefault)
                } else {
                    mark.foregroundStyle(RColor.lockGrooveLip).offset(y: Self.lip)
                    mark.foregroundStyle(RColor.lockGrooveDefault)
                    if contrast, scheme == .light {
                        // Increase Contrast: the groove twice over is 1 − 0.64² ≈ 60% (its lip is already full)
                        mark.foregroundStyle(RColor.lockGrooveDefault)
                    }
                }
            }
        }
    }
}

/// Round 5's glass for the lock's small orbs (lock only, BUILD-SPEC §1.7 and §3.2; `RYouMapRest` keeps its own):
/// under the washes of colour a contact shadow, a cast and a frosted fill; over them a soft top highlight, a second
/// fine ring inside, and a low inner edge. `RYouMapRest`'s rim (its top light and hairline) goes on top.
enum LockGlass {
    /// The cast, the contact shadow and the fill.
    struct Under: View {
        let far: Bool

        private struct Look {
            let contact: CGFloat
            let castY: CGFloat
            let castBlur: CGFloat
            let spread: CGFloat
        }

        private static let near = Look(contact: 1, castY: 8, castBlur: 16, spread: 6) // literal-ok: round 5 0 1 2, 0 8 16 −6
        private static let small = Look(contact: 0.5, castY: 3, castBlur: 7, spread: 3) // literal-ok: round 5 0 0.5 1, 0 3 7 −3

        var body: some View {
            let side = far ? RYouMapRest.Geometry.farOrb : RYouMapRest.Geometry.innerOrb
            let look = far ? Self.small : Self.near
            ZStack {
                Circle().fill(RColor.depthShadowCast)
                    .frame(width: side - look.spread - look.spread, height: side - look.spread - look.spread)
                    .blur(radius: look.castBlur / 2)
                    .offset(y: look.castY)
                Circle().fill(RColor.depthShadowContact).frame(width: side, height: side).blur(radius: look.contact).offset(y: look.contact)
                Circle().fill(RColor.lockGlassFill).frame(width: side, height: side)
            }
        }
    }

    /// The highlight, the second ring inside and the low edge, which sit over the washes.
    struct Over: View {
        let far: Bool

        /// The highlight: an ellipse 62% by 40% of the orb (as radii), centred 4% down.
        private static let highlight = CGSize(width: 1.24, height: 0.8) // literal-ok: round 5 ellipse 62% 40%
        private static let highlightTop: CGFloat = 0.04 // literal-ok: round 5 at 50% 4%
        private static let ringInset: (near: CGFloat, far: CGFloat) = (5, 2.5) // literal-ok: round 5 inner ring
        private static let hairline: CGFloat = 0.5 // literal-ok: round 5 inner ring 0.5
        private static let edge: CGFloat = 1 // literal-ok: inset 0 −1 1.5
        private static let soft: CGFloat = 0.75 // literal-ok: CSS blur 1.5 is a Gaussian of 0.75

        var body: some View {
            let side = far ? RYouMapRest.Geometry.farOrb : RYouMapRest.Geometry.innerOrb
            let inset = far ? Self.ringInset.far : Self.ringInset.near
            ZStack {
                ZStack {
                    Ellipse()
                        .fill(EllipticalGradient(
                            colors: [RColor.lockGlassHighlight, RColor.lockGlassHighlight.opacity(0)],
                            center: .center,
                            endRadiusFraction: 0.5
                        ))
                        .frame(width: side * Self.highlight.width, height: side * Self.highlight.height)
                        .position(x: side / 2, y: side * Self.highlightTop)
                    Circle().stroke(RColor.lockDiscLowEdge, lineWidth: Self.edge + Self.edge).offset(y: -Self.edge).blur(radius: Self.soft)
                }
                .frame(width: side, height: side)
                .clipShape(Circle())
                Circle().strokeBorder(RColor.lockGlassInnerRing, lineWidth: Self.hairline)
                    .frame(width: side - inset - inset, height: side - inset - inset)
            }
        }
    }
}

/// The Face ID mark, drawn (not SF Symbols' `faceid`, whose weight differs): four corners and a face on a 56 grid,
/// stroked at 3.4 of it. Round 5 `scene.js` `FACE`.
struct LockFaceMark: Shape {
    private static let grid: CGFloat = 56 // literal-ok: round 5 mark grid
    private static let weight: CGFloat = 3.4 // literal-ok: round 5 mark stroke on the 56 grid

    /// The stroke for the mark drawn `side` points square (1.82 at 30).
    static func stroke(at side: CGFloat) -> CGFloat {
        weight * side / grid
    }

    /// One corner: from the start of its straight, a quarter turn about `centre` from `angle`, to the end of the other.
    private struct Corner {
        let start: CGPoint
        let centre: CGPoint
        let angle: CGFloat
        let end: CGPoint
    }

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / Self.grid
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit)
        }
        // every number below is the round 5 mark's own path on its 56 grid
        let corner: CGFloat = 9 // literal-ok: corner radius on the grid
        let path = UIBezierPath()
        // the four corners: (start of the straight, arc centre, start angle, end of the other straight)
        let corners = [
            Corner(start: point(4, 18), centre: point(13, 13), angle: .pi, end: point(18, 4)), // literal-ok: top left
            Corner(start: point(38, 4), centre: point(43, 13), angle: -.pi / 2, end: point(52, 18)), // literal-ok: top right
            Corner(start: point(52, 38), centre: point(43, 43), angle: 0, end: point(38, 52)), // literal-ok: bottom right
            Corner(start: point(18, 52), centre: point(13, 43), angle: .pi / 2, end: point(4, 38)), // literal-ok: bottom left
        ]
        for item in corners {
            path.move(to: item.start)
            path.addArc(withCenter: item.centre, radius: corner * unit, startAngle: item.angle, endAngle: item.angle + .pi / 2, clockwise: true)
            path.addLine(to: item.end)
        }
        // the eyes
        path.move(to: point(19.5, 21.5)) // literal-ok: left eye
        path.addLine(to: point(19.5, 26.5)) // literal-ok: left eye
        path.move(to: point(36.5, 21.5)) // literal-ok: right eye
        path.addLine(to: point(36.5, 26.5)) // literal-ok: right eye
        // the nose: down, a small turn, a short step left
        path.move(to: point(28, 21.5)) // literal-ok: nose
        path.addLine(to: point(28, 31)) // literal-ok: nose
        path.addArc(withCenter: point(26, 31), radius: 2 * unit, startAngle: 0, endAngle: .pi / 2, clockwise: true) // literal-ok: nose turn
        path.addLine(to: point(25, 33)) // literal-ok: nose
        // the smile: an arc of radius 12.5 from (19, 38.5) to (37, 38.5), its centre above the chord
        let smile: CGFloat = 12.5 // literal-ok: smile radius
        let half: CGFloat = 9 // literal-ok: half the smile's chord
        let rise = (smile * smile - half * half).squareRoot()
        let tilt = atan2(rise, half)
        path.move(to: point(19, 38.5)) // literal-ok: smile start
        path.addArc(
            withCenter: point(28, 38.5 - rise), radius: smile * unit, // literal-ok: smile centre
            startAngle: .pi - tilt, endAngle: tilt, clockwise: false
        )
        return Path(path.cgPath)
    }
}

/// The name under the web (F627): "retrospect" in the ink title's face (Exposure, axis −20) at a fixed 20 pt,
/// tracking −0.035 em, `text.secondary`, pressed into the page. It is the logo: not localised and not scaled by
/// Dynamic Type. Drawn in a fixed box with its baseline at `baseline`, so the layer can put it on a whole point.
struct LockNamePicture: View {
    /// How deep the letters are pressed: an inner shadow under each letter's top edge and a lit lip below it.
    struct Press: Equatable {
        let innerDrop: CGFloat
        let innerBlur: CGFloat
        let lipDrop: CGFloat
        let lipBlur: CGFloat

        /// The pick (round 5 §2.4): a very light press. Dark has the same drops with tighter blurs.
        static let shallow = Press(innerDrop: 0.5, innerBlur: 0.22, lipDrop: 0.5, lipBlur: 0.15) // literal-ok: round 5 §2.4 shallow
        static let shallowDark = Press(innerDrop: 0.5, innerBlur: 0.10, lipDrop: 0.5, lipBlur: 0.07) // literal-ok: round 5 §2.4 shallow, dark
    }

    /// Nil: printed ink with no press (Increase Contrast).
    let press: Press?
    let scheme: ColorScheme

    static let text = "retrospect"
    /// The ink title's face (`RTextStyle.inkTitle`: Exposure at axis −20).
    static var face: String {
        if case let .inky(axis) = RTextStyle.inkTitle.family {
            return ExposureFont.postScriptName(axis: axis, italic: false)
        }
        return ExposureFont.postScriptName(axis: -20, italic: false) // literal-ok: the ink title's axis
    }

    static let size: CGFloat = 20 // literal-ok: round 5 BUILD-SPEC §2.4, fixed 20 pt
    static let tracking: CGFloat = -0.035 // literal-ok: round 5 BUILD-SPEC §2.4, −0.035 em (the ink title's)
    /// The bitmap, wide and tall enough for the word, its press and a 4 pt blur on every side.
    static let box = CGSize(width: 160, height: 48) // literal-ok: the word is about 104 wide; room for a 4 pt blur
    static let baseline: CGFloat = 30 // literal-ok: ascender about 15 above, descender 5 below, 12 for the blur

    var body: some View {
        let depth = scheme == .dark && press != nil ? Press.shallowDark : press
        ZStack(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
            Color.clear
                .frame(width: Self.box.width, height: Self.box.height)
                .alignmentGuide(.firstTextBaseline) { _ in Self.baseline }
            word(depth)
        }
        .frame(width: Self.box.width, height: Self.box.height)
    }

    @ViewBuilder
    private func word(_ depth: Press?) -> some View {
        let text = Text(verbatim: Self.text)
            .font(.custom(Self.face, fixedSize: Self.size))
            .tracking(Self.tracking * Self.size)
            .lineLimit(1)
            .fixedSize()
        if let depth {
            text
                .foregroundStyle(RColor.textSecondary.shadow(.inner(color: RColor.lockNameInner, radius: depth.innerBlur, y: depth.innerDrop)))
                .shadow(color: RColor.lockNameLip, radius: depth.lipBlur, y: depth.lipDrop)
        } else {
            text.foregroundStyle(RColor.textSecondary)
        }
    }
}
