//
//  RTicketShape.swift
//  C41.1: the invitation as an object. A continuous rounded rectangle with two real cuts (notches)
//  centred on the left and right edges at the perforation, subtracted from the path, never circles
//  painted in the page colour. The shadow goes on this shape, so it bends around the bites. The two
//  halves (`body` above the perforation, `stub` below) keep their half-bites and take small corners
//  where they were torn apart. Paper: round 2 board `2HXP-0`, notches r10 at y 264.
//
import SwiftUI

/// The ticket's measures, from the board: 354 wide on a 402 phone, 389 tall, the perforation at 264;
/// on a short screen the gift band is 104 instead of 132 and everything below moves up.
struct TicketGeometry: Equatable {
    let width: CGFloat
    let compact: Bool

    static let notchRadius: CGFloat = 10 // literal-ok: board 2HXP-0, a cut of radius 10
    static let holeRowHeight = RDimension.space5

    /// F319 (founder, 16 Nov: "too much space now between a place in retrospect, kept for you [and the
    /// perforation]. It should be a little bit more balanced"): the band is taller on a full-size ticket, so the
    /// label, the headline and the perforation sit on an even rhythm (24 above the label, about as much under
    /// the headline's second line). The short ticket keeps 104: its face has no room to give.
    var meshHeight: CGFloat {
        compact ? 104 : 126
    } // literal-ok: board 2HXR-0's 104 on SE; 126 leaves the headline 24 clear of the holes (F319)
    /// The perforation's centre line.
    var perforationY: CGFloat {
        compact ? 236 : 264
    } // literal-ok: board 2HXP-0
    var height: CGFloat {
        perforationY + 125
    } // literal-ok: board 2HYN-0, the stub is 115 below the row's far edge
    var stubHeight: CGFloat {
        height - perforationY - Self.holeRowHeight / 2
    }
}

struct RTicketShape: Shape {
    enum Part { case whole, body, stub }

    var part: Part = .whole
    var geometry: TicketGeometry

    func path(in rect: CGRect) -> Path {
        let big = RDimension.radiusCard
        // change 41 · F200: the halves meet square at the seam, so each torn half keeps its half-notches
        let small = RDimension.space0
        let seam = geometry.perforationY
        let base: Path = switch part {
        case .whole:
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: big, bottomLeading: big, bottomTrailing: big, topTrailing: big), style: RCorner.style)
                .path(in: rect)
        case .body:
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: big, bottomLeading: small, bottomTrailing: small, topTrailing: big), style: RCorner.style)
                .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: seam))
        case .stub:
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: small, bottomLeading: big, bottomTrailing: big, topTrailing: small), style: RCorner.style)
                .path(in: CGRect(x: rect.minX, y: seam, width: rect.width, height: rect.height - seam))
        }
        var cuts = Path()
        for x in [rect.minX, rect.maxX] {
            let radius = TicketGeometry.notchRadius
            cuts.addEllipse(in: CGRect(x: x - radius, y: seam - radius, width: radius * 2, height: radius * 2))
        }
        // change 41 · F206: the perforation is real holes through the paper, so the page shows through, the
        // shadow and the edge follow each hole, and each torn half keeps a half-hole at every one
        for x in Self.holeCentres(width: rect.width) {
            let hole = Self.holeRadius
            cuts.addEllipse(in: CGRect(x: rect.minX + x - hole, y: seam - hole, width: hole * 2, height: hole * 2))
        }
        return base.subtracting(cuts)
    }

    /// Where RTicketHoles laid its dots: 21, space-between, 20 in from each side.
    static func holeCentres(width: CGFloat) -> [CGFloat] {
        let dot = RDimension.sizeStepDot
        let span = width - 2 * RDimension.space5 - dot
        let count = TearMath.holeCount
        return (0 ..< count).map { RDimension.space5 + dot / 2 + span * CGFloat($0) / CGFloat(count - 1) }
    }

    static let holeRadius = (RDimension.sizeStepDot + RDimension.sizeBorderDefault) / 2
}

extension View {
    /// The ticket's depth (board `2IV3-0`, "shadow follows the cut"): paper fill, inner strokes and
    /// the drop-shadow stack, all on the cut shape. `shadowed: false` leaves the shadow to a group.
    func rTicketSurface(_ shape: RTicketShape, shadowed: Bool = true) -> some View {
        // a stroke twice the inset's width, clipped to the shape, leaves the inset half inside
        let inset = RDimension.sizeBorderDefault * 2
        return background {
            // change 41 · F207: the paper has a fine fibre grain, drawn once from a cached tile
            ZStack {
                RColor.backgroundRaised
                RPaperGrain()
            }
            .clipShape(shape)
        }
        .overlay {
            ZStack(alignment: .top) {
                shape.stroke(RColor.depthStrokeInner, lineWidth: inset).clipShape(shape)
                shape.stroke(RColor.depthStrokeInnerTop, lineWidth: inset)
                    .clipShape(shape)
                    .mask(alignment: .top) { Rectangle().frame(height: RDimension.sizeBorderDefault) }
                // the rim: light mode's warm hairline; on night a faint light edge, so the paper never
                // sinks into the canvas where its shadow can't show (TEAR.motion, founder 27 Oct)
                shape.stroke(RTicketRim.color, lineWidth: RDimension.sizeBorderHairline)
            }
            // founder 7 Dec: the gap covers the holes too (they reach past the strokes' band), so a hole's rim is only
            // ever `RTicketHoleRims`, the same all the way round, never the outline's top light on its upper half
            .mask { RTicketSeamGap(shape: shape, band: (RTicketShape.holeRadius + inset) * 2) }
        }
        .modifier(RTicketShadow(amount: shadowed ? 1 : 0))
    }

    func rTicketShadow(enabled: Bool) -> some View {
        modifier(RTicketShadow(amount: enabled ? 1 : 0))
    }

    /// The same shadow at a share of its strength (0…1), for a hand-over between two shadows that
    /// must never pop (the tear's stub leaving the body).
    func rTicketShadow(amount: Double) -> some View {
        modifier(RTicketShadow(amount: min(max(amount, 0), 1)))
    }
}

/// Contact `0 1 1` and cast `0 10 14` (no ambient, no spread), as drawn. SwiftUI's radius is half
/// the CSS blur. Off (amount 0) the colours are transparent, so the view's identity never changes.
private struct RTicketShadow: ViewModifier {
    let amount: Double

    func body(content: Content) -> some View {
        content
            .shadow(color: RColor.depthShadowContact.opacity(amount), radius: 0.5, y: 1) // literal-ok: board 2IV3-0
            .shadow(color: RColor.depthShadowCast.opacity(amount), radius: 7, y: 10) // literal-ok: board 2IV3-0
    }
}

/// Where a half's edge strokes may draw: everywhere but the perforation between the notches. Paper
/// draws the perforation as punched circles only (founder 27 Oct: "there isn't a line that goes
/// through the circles; it's just circles"), so the body's and the stub's edges along it carry no
/// stroke, joined, tearing or torn; the paper parts through the bridges with no line drawn.
struct RTicketSeamGap: View {
    let shape: RTicketShape
    let band: CGFloat

    var body: some View {
        let geometry = shape.geometry
        ZStack(alignment: .topLeading) {
            Rectangle()
            if shape.part != .whole {
                Rectangle()
                    .frame(width: geometry.width - TicketGeometry.notchRadius * 2, height: band) // literal-ok: between the two notches
                    .offset(x: TicketGeometry.notchRadius, y: geometry.perforationY - band / 2)
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
    }
}

/// The ticket's outside edge (`depth.stroke.rim`). Debug builds can draw it as before the rim
/// (`-TicketRim off`), for the dark-mode question card's side-by-side; release always draws the rim.
enum RTicketRim {
    static var color: Color {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "TicketRim") == "off" {
            return RColor.depthStrokeOuter
        }
        #endif
        return RColor.depthStrokeRim
    }
}

/// Proto F207: a fine, low-contrast paper grain. One 96 px tile of soft noise and short fibres, made once
/// and tiled; darkens a touch in light mode and lifts a touch in dark, never enough to look dirty.
struct RPaperGrain: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private static let tile: UIImage = {
        let side = 96 // literal-ok: tile size in pixels
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let cg = context.cgContext
            for y in 0 ..< side {
                for x in 0 ..< side {
                    let alpha = next() * 0.5 // literal-ok: per-pixel grain strength
                    cg.setFillColor(UIColor(white: next() < 0.5 ? 0 : 1, alpha: alpha).cgColor) // literal-ok: grain is black or white noise
                    cg.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            // a few short fibres
            cg.setLineWidth(0.6) // literal-ok: fibre width in pixels
            for _ in 0 ..< 40 { // literal-ok: fibres per tile
                let start = CGPoint(x: next() * Double(side), y: next() * Double(side))
                let angle = next() * .pi
                let length = 3 + next() * 7 // literal-ok: fibre length in pixels
                cg.setStrokeColor(UIColor(white: next() < 0.5 ? 0 : 1, alpha: 0.35).cgColor) // literal-ok: fibre strength
                cg.move(to: start)
                cg.addLine(to: CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length))
                cg.strokePath()
            }
        }
        // one tile pixel per screen pixel (3x): a fine grain, not a coarse one
        return image.cgImage.map { UIImage(cgImage: $0, scale: 3, orientation: .up) } ?? image // literal-ok: screen scale
    }()

    var body: some View {
        Image(uiImage: Self.tile)
            .resizable(resizingMode: .tile)
            .opacity(contrast == .increased ? 0 : (scheme == .dark ? 0.05 : 0.07)) // literal-ok: grain strength per scheme
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
