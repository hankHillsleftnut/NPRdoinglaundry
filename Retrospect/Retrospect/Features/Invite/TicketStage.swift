//
//  TicketStage.swift
//  PI2.1–PI2.3: the one ticket the whole moment happens on. It prints out of the slot (a rise
//  clipped above the lip, tilted about the lip and easing flat), is torn along the perforation
//  (the torn length of the stub droops behind the finger, the holes passed fall away), and then
//  the stub drops clear: 72 below the body at -14.8 degrees, kept. One instance throughout, driven
//  by values, never swapped for another view. The handle's gesture lives outside the tilt.
//
import SwiftUI

/// What the stub is doing.
enum TicketStubState: Equatable {
    /// Whole: joined to the body (the tear may be under way).
    case joined
    /// Torn: fallen clear and kept.
    case fallen
}

struct TicketStage: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    let geometry: TicketGeometry
    var face: Session.TicketFace?
    var tiles: String
    var date: String
    var label: RTicketStubLabel = .admitsOne
    /// The typed ticket: the page draws the tiles live over the stub (`InviteCodeEntry`), so typing never
    /// redraws the paper, its bend or its shadow. `tiles` is empty then.
    var liveTiles = false
    /// 0...1 along the perforation; the tear point is `tearProgress` of the width.
    var tearProgress: CGFloat = 0
    var stub: TicketStubState = .joined
    /// 0 = still inside the printer, 1 = printed.
    var printProgress: CGFloat = 1
    /// Reduce Motion: no tilt, no rise.
    var reduceMotion = false
    /// TEAR.motion: the tear's frame from its simulation. When set (never under Reduce Motion) the stub
    /// is one sheet that peels, snaps and falls (TearTicket); otherwise the two-state drawing below.
    var tear: TearFrame?

    /// How far below the body the stub lands, and at what angle (board `2II6-0`, T4).
    static func dropGap(compact: Bool) -> CGFloat { compact ? 56 : 72 } // literal-ok: board T4 gap 72, SE 56
    static let fallenAngle: Double = -14.8 // literal-ok: board T4 `2II7-0`
    static let printTilt: Double = -14 // literal-ok: build note, rotation3DEffect -14 about the slot
    static let perspective: CGFloat = 0.6 // literal-ok: build note

    /// The stage's layout height: the whole ticket, or the body with the fallen stub under it. Paper T5
    /// (`2INA-0`) lays out body (to the perforation's centre), the 72 gap, then the whole stub piece from
    /// the perforation's centre (its half row of holes included), so "you're in" sits under all of it.
    var height: CGFloat {
        switch stub {
        case .joined: geometry.height
        case .fallen: geometry.height + Self.dropGap(compact: geometry.compact)
        }
    }

    /// How far the fallen stub's lowest point hangs below the stage's layout box. The stub is tilted about
    /// its own centre, so its low corner (rounded, `radiusCard`) swings down past where its flat edge lay.
    static func fallenOverhang(_ geometry: TicketGeometry) -> CGFloat {
        let tilt = abs(fallenAngle) * .pi / 180
        let halfWidth = geometry.width / 2
        let halfHeight = (geometry.height - geometry.perforationY) / 2
        let corner = RDimension.radiusCard
        return (halfWidth - corner) * sin(tilt) + (halfHeight - corner) * cos(tilt) + corner - halfHeight
    }

    /// From the stage's layout box down to the words under a fallen stub ("you're in"): clear of the
    /// stub's lowest point by one gap (founder, 14 Nov: the words sat on the stub's low corner).
    static func wordsGap(_ geometry: TicketGeometry) -> CGFloat {
        fallenOverhang(geometry) + (geometry.compact ? RDimension.spaceUnderStubCompact : RDimension.spaceUnderStub)
    }

    /// The simulation's frame, when it draws the tear: from the first touch-down on, whole or torn,
    /// so the paper never swaps drawings mid-tear. A ticket that was already torn when the page
    /// opened (a relaunch at "you're in") keeps the two-state drawing.
    private var physical: TearFrame? {
        // change 41 · F206/F207: the same progressive peel, drawn with transforms only (`stubLayers`), never the
        // per-frame simulation, Metal bend and shadow stack that ran at 6 fps on the phone
        nil
    }

    /// The lip's mask: a fully printed ticket is unclipped, with room below for the peeling, falling stub.
    private var lipBottom: CGFloat {
        guard printProgress >= 1 else { return RDimension.space0 }
        return -RDimension.space16 - (physical == nil ? RDimension.space0 : TearTicket.room)
    }

    private var tearX: CGFloat {
        tearProgress * geometry.width
    }

    private var hidden: Int {
        stub == .fallen ? TearMath.holeCount : TearMath.hiddenHoles(progress: tearProgress)
    }

    var body: some View {
        let rise = reduceMotion ? 0 : (1 - printProgress) * geometry.height
        ticket
            .offset(y: rise)
            .frame(width: geometry.width, height: height, alignment: .top)
            // change 41 · F208: no 3D tilt while printing either; the ticket only rises out of the slot
            .opacity(reduceMotion ? Double(printProgress) : 1)
            .mask(alignment: .top) {
                // the paper is only ever visible above the lip; once printed nothing clips it
                Rectangle()
                    .padding(.horizontal, -RDimension.space10)
                    .padding(.top, -RDimension.space16)
                    .padding(.bottom, lipBottom)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(stub == .fallen ? "ticket.torn" : "ticket.whole")
    }

    @ViewBuilder private var ticket: some View {
        if let physical {
            TearTicket(
                geometry: geometry, frame: physical, face: face, tiles: tiles, date: date, label: label, liveTiles: liveTiles
            )
        } else {
            drawnTicket
        }
    }

    private var drawnTicket: some View {
        let joined = stub == .joined
        return ZStack(alignment: .topLeading) {
            stubLayers
            // change 41 · F208: the top piece never moves back; it only rises with the page after the tear
            RTicketBody(geometry: geometry, face: face, hiddenHoles: hidden)
                // F225: the top piece's torn edge has its whole outline round every half-hole too
                .overlay(alignment: .topLeading) {
                    StubTornEdge(part: .body, geometry: geometry, strength: StubTornEdge.strength)
                        .opacity(stub == .fallen ? 1 : 0)
                }
                .rTicketShadow(enabled: !joined)
        }
        .compositingGroup()
        .rTicketShadow(enabled: joined)
    }

    /// Proto F206/F207: the stub as vertical strips, each the same piece drawn once and masked to its strip.
    /// The torn length (left of the finger) curls down along an arc, more the further it is from the tear
    /// point, like paper bending as it peels; the rest stays attached. Torn, every strip takes its share of
    /// the one fallen pose (−14.8°, 72 below), so the paper flattens as it drops. Rotations and offsets
    /// only: nothing is redrawn per frame, nothing scales, nothing tilts in depth.
    static let strips = 96 // literal-ok: F216, about 3.7pt each on a 354 ticket: the curl reads as a smooth curve
    /// The bend: radians of curl per point of torn length.
    private var curl: CGFloat {
        CGFloat(TearMath.droopDegrees * 1.65 * .pi / 180) / geometry.width // literal-ok: a little over twice the old droop across the ticket
    }

    /// How far the curling stub's lowest corner hangs below the flat ticket, at a tear progress: the
    /// words under the ticket make way by this much, so the paper never covers them.
    static func hang(_ geometry: TicketGeometry, progress: CGFloat) -> CGFloat {
        let torn = max(progress, 0) * geometry.width
        let kappa = CGFloat(TearMath.droopDegrees * 1.65 * .pi / 180) / geometry.width // literal-ok: the strips' bend
        let angle = kappa * torn
        let stub = geometry.height - geometry.perforationY
        return max(0, (1 - cos(angle)) / kappa + stub * (cos(angle) - 1) + geometry.width / CGFloat(strips) * sin(angle))
    }

    private struct StripPose {
        var angle: Double
        var offset: CGSize
        /// F225: how far this strip has turned out of the page (the curl), degrees about its own right edge.
        var curl: Double = 0
    }

    /// F227: 2.5D. The torn length bends DOWN in the plane along an arc (seen from the front), each strip
    /// rotated in plane and placed by arc length, so the paper never squeezes. Depth only from shade and shadow.
    private var turn: CGFloat {
        CGFloat(TearMath.droopDegrees * 1.65 * .pi / 180) / geometry.width // literal-ok: F216's curl
    }

    private func pose(strip index: Int) -> StripPose {
        let width = geometry.width / CGFloat(Self.strips)
        let hingeX = CGFloat(index + 1) * width
        let seam = geometry.perforationY
        if stub == .fallen {
            // one rigid pose for the whole stub, written per strip about its own hinge
            let centre = CGPoint(x: geometry.width / 2, y: (seam + geometry.height) / 2)
            let angle = Self.fallenAngle * .pi / 180
            let dx = hingeX - centre.x
            let dy = seam - centre.y
            let moved = CGPoint(x: centre.x + dx * cos(angle) - dy * sin(angle), y: centre.y + dx * sin(angle) + dy * cos(angle))
            return StripPose(angle: Self.fallenAngle, offset: CGSize(width: moved.x - hingeX, height: moved.y - seam + Self.dropGap(compact: geometry.compact)))
        }
        let torn = tearX - hingeX // paper length from the tear point to this strip's right edge
        guard torn > 0 else { return StripPose(angle: 0, offset: .zero) }
        // laid along the curl by its own length: each strip's edge sits where the paper before it ends
        let kappa = max(turn, 0.0001) // literal-ok: avoids a divide by zero
        let bend = kappa * torn
        let point = CGPoint(x: tearX - sin(bend) / kappa, y: seam + (1 - cos(bend)) / kappa)
        let mid = Double(kappa * (torn + width / 2)) * 180 / .pi
        return StripPose(angle: -mid, offset: CGSize(width: point.x - hingeX, height: point.y - seam), curl: mid)
    }

    private var stubLayers: some View {
        let live = RTicketStubPiece(
            geometry: geometry, tiles: tiles, date: date, label: label, liveTiles: liveTiles, hiddenHoles: hidden
        )
        // the piece is flattened to one picture once (per look), so each strip only places that picture
        let picture = StubPicture.image(
            for: live.environment(\.colorScheme, scheme), key: "\(tiles)|\(date)|\(label)|\(liveTiles)|\(geometry.width)|\(scheme)|\(contrast)",
            scale: displayScale
        )
        let piece = ZStack(alignment: .topLeading) {
            if let picture {
                Image(uiImage: picture).resizable().frame(width: geometry.width, height: geometry.height)
            } else {
                live
            }
            // F212: once apart, the stub's torn top edge reads: its rim and a soft inner shade follow
            // every half-hole (F212 strength B; F215 light outline)
            StubTornEdge(geometry: geometry, strength: StubTornEdge.strength)
                .opacity(stub == .fallen ? 1 : 0)
        }
        let width = geometry.width / CGFloat(Self.strips)
        let seam = geometry.perforationY / geometry.height
        return ZStack(alignment: .topLeading) {
            ForEach(0 ..< Self.strips, id: \.self) { index in
                let pose = pose(strip: index)
                piece
                    // F237: the shade is baked into this strip's own paper first (clipped to the stub's
                    // silhouette, so corners, notches and holes stay clear), then the strip is cut out with a
                    // hair of overlap. Opaque paper over opaque paper: neighbours never double up or stripe.
                    .overlay {
                        Color.black.opacity(0.3 * sin(pose.curl * .pi / 180)) // literal-ok: F227 the bent paper's shade (depth only by shade)
                            .clipShape(RTicketShape(part: .stub, geometry: geometry))
                    }
                    .mask(alignment: .topLeading) {
                        Rectangle()
                            .frame(width: width + RDimension.sizeBorderDefault, height: geometry.height)
                            .offset(x: CGFloat(index) * width - RDimension.sizeBorderHairline)
                    }
                    .rotationEffect(.degrees(pose.angle), anchor: UnitPoint(x: CGFloat(index + 1) / CGFloat(Self.strips), y: seam))
                    .offset(pose.offset)
            }
        }
        .compositingGroup()
        // the torn length's soft shade, and the stub's own shadow once it lies apart
        .shadow(color: RColor.depthShadowCast.opacity(stub == .fallen ? 0 : min(tearProgress * 2, 0.6)), radius: 3, y: 3) // literal-ok: torn-edge shade
        .rTicketShadow(enabled: stub == .fallen)
        // F212 B: a slightly firmer contact shadow under the torn stub, so its holes cast a visible edge
        .shadow(color: RColor.depthShadowContact.opacity(stub == .fallen && StubTornEdge.strength == .firm && scheme == .dark ? 1 : 0), radius: 1, y: 1)
    }

    private var accessibilityLabel: String {
        let from = face?.from.map { "invitation from \($0)" } ?? "invitation"
        return liveTiles ? "\(from), admits one" : "\(from), admits one, code \(TicketCode.spelled(tiles))"
    }
}

/// Proto F206/F207: the stub flattened to one picture, made once per look and kept, so a tear frame only
/// moves strips of it. A new look (the torn date, a new label) is drawn off the moment: the last picture
/// stays up until the new one is ready, so no frame ever waits on the drawing.
@MainActor
@Observable
final class StubPicture {
    static let shared = StubPicture()
    @ObservationIgnored private var cache: [String: UIImage] = [:]
    @ObservationIgnored private var last: UIImage?
    @ObservationIgnored private var pending: Set<String> = []
    private(set) var version = 0

    static func image(for view: some View, key: String, scale: CGFloat) -> UIImage? {
        shared.image(for: view, key: key, scale: scale)
    }

    private func image(for view: some View, key: String, scale: CGFloat) -> UIImage? {
        _ = version
        if let hit = cache[key] {
            last = hit
            return hit
        }
        guard let last else {
            return render(view, key: key, scale: scale)
        }
        if !pending.contains(key) {
            pending.insert(key)
            let content = AnyView(view)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(RNumber.motionDurationSlow * 3)) // literal-ok: after the fall settles
                _ = self.render(content, key: key, scale: scale)
                self.pending.remove(key)
                self.version += 1
            }
        }
        return last
    }

    private func render(_ view: some View, key: String, scale: CGFloat) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.uiImage else { return nil }
        if cache.count > 8 { // literal-ok: a handful of looks
            cache.removeAll()
        }
        cache[key] = image
        last = image
        return image
    }
}

/// Proto F212: the torn top edge of the stub. The rim follows the paper's outline (half-holes included) in
/// a band along the tear; under it, a soft inner shade darkest at the edge, as paper's own torn lip.
struct StubTornEdge: View {
    enum Strength { case soft, firm }

    var part: RTicketShape.Part = .stub

    /// F212: the founder's pick, B.
    static let strength: Strength = .firm

    let geometry: TicketGeometry
    let strength: Strength
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RTicketShape(part: part, geometry: geometry)
        let band = RDimension.space3
        ZStack {
            if scheme == .dark {
                // F215: dark kept as he liked it (the inner shade and the rim); the top piece only gets the rim
                shape.stroke(
                    part == .body ? Color.clear : RColor.depthShadowSunken,
                    lineWidth: strength == .firm ? RDimension.sizeBorderRing * 2 : RDimension.sizeBorderRing
                )
                .blur(radius: strength == .firm ? 1 : 0.75) // literal-ok: a soft inner shade
                .clipShape(shape)
                // F225: the rim goes all the way round each half-hole, drawn whole (never clipped)
                shape.stroke(RTicketRim.color, lineWidth: RDimension.sizeBorderHairline)
            } else {
                // F215 light: no dark shade. The ticket's own light outline (rTicketSurface's inner stroke and
                // rim) carries on along the torn edge and round every half-hole
                let inset = RDimension.sizeBorderDefault * 2
                shape.stroke(RColor.depthStrokeInner, lineWidth: inset).clipShape(shape)
                shape.stroke(RColor.depthStrokeInnerTop, lineWidth: inset).clipShape(shape)
                shape.stroke(RTicketRim.color, lineWidth: RDimension.sizeBorderHairline)
            }
        }
        .frame(width: geometry.width, height: geometry.height)
        .mask(alignment: .topLeading) {
            Rectangle()
                .frame(width: geometry.width, height: band * 2) // literal-ok: the band either side of the tear
                .offset(y: geometry.perforationY - band)
        }
        .allowsHitTesting(false)
    }
}
