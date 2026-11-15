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
        guard !reduceMotion, let tear, !(tear.whole && stub == .fallen) else { return nil }
        return tear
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
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : Self.printTilt * Double(1 - printProgress)),
                axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: Self.perspective
            )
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
            RTicketBody(geometry: geometry, face: face, hiddenHoles: hidden)
                .offset(y: stub == .fallen ? -2 : 0) // the body settles back 2pt
                .rTicketShadow(enabled: !joined)
        }
        .compositingGroup()
        .rTicketShadow(enabled: joined)
    }

    @ViewBuilder private var stubLayers: some View {
        let piece = RTicketStubPiece(
            geometry: geometry, tiles: tiles, date: date, label: label, liveTiles: liveTiles, hiddenHoles: hidden
        )
        switch stub {
        case .joined:
            ZStack(alignment: .topLeading) {
                // the torn length hangs from the tear point; the rest is still attached
                piece
                    .mask(alignment: .leading) { Rectangle().frame(width: max(tearX, .zero)) }
                    .rotationEffect(
                        .degrees(-TearMath.droop(progress: tearProgress)),
                        anchor: UnitPoint(x: tearProgress, y: geometry.perforationY / geometry.height)
                    )
                    .shadow(color: RColor.depthShadowCast.opacity(tearProgress), radius: 3, y: 3) // literal-ok: soft shadow under the torn edge
                piece
                    .mask(alignment: .trailing) { Rectangle().frame(width: max(geometry.width - tearX, .zero)) }
            }
        case .fallen:
            piece
                .rotationEffect(.degrees(Self.fallenAngle), anchor: UnitPoint(x: 0.5, y: (geometry.perforationY + geometry.height) / 2 / geometry.height))
                .offset(y: Self.dropGap(compact: geometry.compact))
                .rTicketShadow(enabled: true)
        }
    }

    private var accessibilityLabel: String {
        let from = face?.from.map { "invitation from \($0)" } ?? "invitation"
        return liveTiles ? "\(from), admits one" : "\(from), admits one, code \(TicketCode.spelled(tiles))"
    }
}
