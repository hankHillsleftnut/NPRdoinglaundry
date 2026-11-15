//
//  RTicketTiles.swift
//  C41.4: the code's tiles on the ticket stub. A code is 8 characters (F161) or 13 (every older code): the
//  row is 8 wide tiles, 4 · 4, and re-flows to 13 narrow ones, 4 · 4 · 4 · 1, only when a ninth character
//  is typed. A character lands whole in the frame it is typed: no blur, no fade (founder 14 Nov, change 40:
//  characters showed late and faint). The caret's blink lives in here, so nothing outside redraws for it.
//
import SwiftUI

/// Where each tile sits, as plain numbers (tested without rendering). There are always 13 tiles: in the row
/// of 8 the last five wait just past the right edge, clipped away. On the ninth character every tile slides
/// left by the same travel as the row tightens, so the older code's tiles come in from the right and no two
/// tiles ever cross.
struct RTicketTileRow: Equatable {
    static let count = TicketCode.longLength
    static let height = RDimension.fontSize2xl
    /// A tile in the row of 13 (board `2HYN-0`: 20 × 28).
    static let narrow = RDimension.space5
    /// A tile in the row of 8.
    static let wide = RDimension.space8
    /// Between two tiles of one group (board `2HYN-0`).
    static let gap: CGFloat = 3 // literal-ok: board 2HYN-0, tiles 3 apart inside a group

    /// The row's width: the stub's, inside its padding.
    let width: CGFloat
    /// 8 or 13.
    let slots: Int

    struct Frame: Equatable {
        var x: CGFloat
        var width: CGFloat
    }

    var isShort: Bool {
        slots <= TicketCode.shortLength
    }

    func isShown(_ index: Int) -> Bool {
        index < slots
    }

    func frame(_ index: Int) -> Frame {
        guard isShort else { return long(index) }
        if index < TicketCode.shortLength {
            return short(index)
        }
        var parked = long(index)
        parked.x += travel
        return parked
    }

    /// 4 · 4: the first group against the left edge, the second against the right.
    private func short(_ index: Int) -> Frame {
        let step = Self.wide + Self.gap
        let group = 4 * Self.wide + 3 * Self.gap // literal-ok: four tiles and the three gaps between them
        let x = index < 4 ? CGFloat(index) * step : width - group + CGFloat(index - 4) * step
        return Frame(x: x, width: Self.wide)
    }

    /// 4 · 4 · 4 · 1, edge to edge: three equal spaces between the groups, never under 8. On the narrowest
    /// phone (SE) that is 16 wider than the row, so it reaches 8 into the stub's padding on each side, as it
    /// always has.
    private func long(_ index: Int) -> Frame {
        let tiles = CGFloat(Self.count) * Self.narrow + 9 * Self.gap // literal-ok: 13 tiles, 3 gaps in each group of 4
        let between = max((width - tiles) / 3, RDimension.space2) // literal-ok: three spaces between four groups
        let start = min((width - tiles - 3 * between) / 2, 0) // literal-ok: centred when wider than the row
        let group = index / 4
        let x = start + CGFloat(index) * Self.narrow + CGFloat(index - group) * Self.gap + CGFloat(group) * between
        return Frame(x: x, width: Self.narrow)
    }

    /// A tile part of the way through the re-flow: 0 is the row of 8, 1 the row of 13. Every tile moves on
    /// this one number, so a character, its tile and the caret can never come apart on the way.
    static func frame(_ index: Int, width: CGFloat, long: CGFloat) -> Frame {
        let from = RTicketTileRow(width: width, slots: TicketCode.shortLength).frame(index)
        let to = RTicketTileRow(width: width, slots: TicketCode.longLength).frame(index)
        return Frame(x: from.x + (to.x - from.x) * long, width: from.width + (to.width - from.width) * long)
    }

    /// How far outside its width the row may draw (the narrow phone's overhang, the caret's ring).
    static let overhang = RDimension.space3

    /// How far the waiting tiles sit to the right in the row of 8: the first of them clear of the row's edge
    /// and its overhang.
    private var travel: CGFloat {
        let eighth = long(TicketCode.shortLength - 1)
        return width + Self.overhang - (eighth.x + eighth.width)
    }
}

/// The code tiles: `surface.control`, the sunken shade, mono 14. Printed codes don't scale with Dynamic Type.
/// In typed mode the next empty tile carries the caret and the tiles not yet reached sit back.
struct RTicketTiles: View {
    var tiles: String
    /// 8 or 13 (`TicketCode.slots`).
    var slots: Int
    /// The row's width.
    var width: CGFloat
    var typed = false
    var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RTicketTileStrip(tiles: tiles, long: slots > TicketCode.shortLength ? 1 : 0, width: width, typed: typed)
            // the re-flow is the one thing here that moves; a character never rides an animation of its own
            .animation(reduceMotion ? nil : RMotion.snappy, value: slots)
            .opacity(dimmed ? RNumber.opacityDisabled : 1)
            .dynamicTypeSize(.large)
    }
}

/// The tiles at one moment of the re-flow (`long` 0…1, animated as one number).
private struct RTicketTileStrip: View, Animatable {
    var tiles: String
    var long: CGFloat
    var width: CGFloat
    var typed: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: CGFloat {
        get { long }
        set { long = newValue }
    }

    var body: some View {
        let characters = Array(tiles)
        return ZStack(alignment: .topLeading) {
            ForEach(0 ..< RTicketTileRow.count, id: \.self) { index in
                tile(index, characters: characters)
            }
        }
        .frame(width: width, height: RTicketTileRow.height, alignment: .topLeading)
        // the tiles waiting past the right edge stay out of sight; the caret's ring and SE's wider row keep their room
        .mask { Rectangle().padding(.horizontal, -RTicketTileRow.overhang).padding(.vertical, -RDimension.space1) }
    }

    private func tile(_ index: Int, characters: [Character]) -> some View {
        let frame = RTicketTileRow.frame(index, width: width, long: long)
        let reached = !typed || index <= characters.count
        return Text(index < characters.count ? String(characters[index]) : "")
            .rText(.ticketTile)
            .foregroundStyle(RColor.textPrimary)
            .contentTransition(.identity)
            .frame(width: frame.width, height: RTicketTileRow.height)
            .rSunken(RDimension.radiusSmall)
            .overlay {
                if contrast == .increased {
                    RShape.rect(RDimension.radiusSmall).strokeBorder(RColor.borderControl, lineWidth: RDimension.sizeBorderDefault)
                }
            }
            .overlay {
                // a new ring on each tile: it lands solid with the key, then starts its blink, and rides the re-flow
                if typed, index == characters.count {
                    RTicketCaret()
                        .transition(.identity)
                }
            }
            .opacity(reached ? 1 : 0.6) // literal-ok: board 2IT1-0, tiles not yet reached
            .offset(x: frame.x)
    }
}

/// The ring on the next empty tile. Its blink is its own, so nothing else redraws for it.
private struct RTicketCaret: View {
    @State private var on = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RShape.rect(RDimension.radiusSmall)
            .strokeBorder(RColor.textPrimary, lineWidth: RDimension.sizeBorderRing - RDimension.sizeBorderHairline) // literal-ok: 1.5 ring
            .padding(-RDimension.sizeBorderDefault)
            .opacity(on || reduceMotion ? 1 : 0)
            .task {
                guard !reduceMotion else { return }
                withAnimation(RMotion.standard(RNumber.motionDurationShimmer / 2).repeatForever(autoreverses: true)) { on = false }
            }
    }
}
