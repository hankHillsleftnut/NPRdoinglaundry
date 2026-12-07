//
//  TearTicket.swift
//  TEAR.motion: the ticket drawn from a tear frame (TearSimulation). One structure from the first
//  touch to rest, never a branch swap, so the stub is never cross-faded: it is the same view while
//  it peels, hangs, snaps, falls and lies kept. The stub is one sheet bent by TearBend.metal.
//
//  Shadows (founder, 27 Oct: "nothing should flash"): one family, the ticket's own (board 2IV3-0),
//  never switched on or off. Joined, one shadow falls round both pieces; as the stub falls it hands
//  over, eased by `frame.apart`, to each piece's own shadow, the resting pose's. The soft shade under
//  the torn edge grows with the tear and fades out over the fall.
//
import SwiftUI

struct TearTicket: View {
    let geometry: TicketGeometry
    let frame: TearFrame
    var face: Session.TicketFace?
    var tiles: String
    var date: String
    var label: RTicketStubLabel = .admitsOne
    var instruction: RTicketInstruction?
    /// The typed ticket: the tiles are drawn live over the stub, not in it.
    var liveTiles = false

    /// Room below the stub for the curve and the fall to draw into (a distortion only draws inside its
    /// layer): a full 17° peel of the widest stub hangs about 80 below its line.
    static let room: CGFloat = 150 // literal-ok: drawing room for the bend, not layout

    var body: some View {
        let width = geometry.width
        let stub = frame.stub
        let padded = geometry.height + Self.room
        let anchor = UnitPoint(x: stub.anchor.x / width, y: stub.anchor.y / padded)
        let apart = frame.apart
        return ZStack(alignment: .topLeading) {
            RTicketStubPiece(
                geometry: geometry, tiles: tiles, date: date, label: label, instruction: instruction, liveTiles: liveTiles,
                hiddenHoles: frame.hiddenHoles
            )
            .frame(width: width, height: padded, alignment: .top)
            .distortionEffect(
                ShaderLibrary.tearBend(
                    .float(stub.bendFront), .float(geometry.perforationY), .float(stub.bendAngle * .pi / 180),
                    .float(stub.bendLength), .float(RNumber.motionTearCurveExponent)
                ),
                maxSampleOffset: CGSize(width: width, height: Self.room)
            )
            // the soft shade under the torn edge while it hangs (TicketStage's, at 60%), fading as it falls
            .shadow(color: RColor.depthShadowCast.opacity(stub.shadow * 0.6 * (1 - apart)), radius: 3, y: 3) // literal-ok: torn-edge shade
            // change 41 · F208: in plane only. No 3D tilt and no lift scale: nothing recedes or shrinks
            .rotationEffect(.degrees(stub.angle), anchor: anchor)
            .rTicketShadow(amount: apart)
            .offset(stub.offset)
            // change 41 · F207/F208: the top piece holds still while the stub tears (no recoil, no lean)
            RTicketBody(geometry: geometry, face: face, hiddenHoles: frame.hiddenHoles)
                .rTicketShadow(amount: apart)
            // the holes still joined, whole, over both pieces (as TicketStage draws them at rest)
            RTicketHoleRims(geometry: geometry, holes: .joined(frame.hiddenHoles))
                .opacity(1 - apart)
        }
        .frame(width: width, height: geometry.height, alignment: .topLeading)
        .compositingGroup()
        .rTicketShadow(amount: 1 - apart)
        // the poses are the simulation's, frame by frame: a frame's change is never animated (the
        // label's blur-replace keeps its own: it changes without a new frame)
        .animation(nil, value: frame)
    }
}
