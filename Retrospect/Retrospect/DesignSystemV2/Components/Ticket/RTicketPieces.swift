//
//  RTicketPieces.swift
//  C41.2–C41.5: the ticket's two halves, each drawn in the ticket's full frame so they can be
//  moved apart without re-laying anything out. The body is the gift band and the words; the stub
//  is "admits one", the code tiles (`RTicketTiles`) and the date. Both carry the perforation's holes, so a torn
//  half keeps its half-bites. Values: board `2HXP-0` (anatomy), read 21 Oct.
//
import SwiftUI

extension RTextStyle {
    /// The ticket's title (board `2HXS-0`): ink at 28, card weight, title tracking, tight leading.
    static let ticketTitle = RTextStyle(
        family: .inky(axis: -10), size: RDimension.fontSize2xl, weight: .regular,
        tracking: RNumber.fontTrackingTitle, leading: 1.1, relativeTo: .title
    )
    /// The page titles on the invite pages (30, card weight).
    static let inviteTitle = RTextStyle(
        family: .inky(axis: -10), size: RDimension.fontSize3xl, weight: .regular,
        tracking: RNumber.fontTrackingTitle, leading: 1.1, relativeTo: .largeTitle
    )
    /// The ticket's small print: Geist 11.
    static let ticketSmall = RTextStyle(
        family: .label, size: RDimension.fontSizeXs, weight: .regular,
        tracking: RNumber.fontTrackingLabel, leading: 1.3, relativeTo: .caption2
    )
    static let ticketSmallMedium = RTextStyle(
        family: .label, size: RDimension.fontSizeXs, weight: .medium,
        tracking: RNumber.fontTrackingLabel, leading: 1.3, relativeTo: .caption2
    )
    /// A printed figure: mono 11 (serial, date).
    static let ticketFigure = RTextStyle(
        family: .mono, size: RDimension.fontSizeXs, weight: .regular,
        tracking: RNumber.fontTrackingNone, leading: 1.3, relativeTo: .caption2
    )
    /// A code tile: mono 14.
    static let ticketTile = RTextStyle(
        family: .mono, size: RDimension.fontSizeMd, weight: .regular,
        tracking: RNumber.fontTrackingNone, leading: 1.3, relativeTo: .subheadline
    )
}

/// How a ticket's date and serial read on its face.
enum TicketText {
    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// `2026-10-19` as "19 oct 2026"; anything else as given.
    static func date(_ iso: String?) -> String {
        guard let iso else { return "" }
        let parts = iso.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1 ... 12).contains(month)
        else { return iso }
        return "\(day) \(months[month - 1]) \(year)"
    }

    /// `412` as "no. 0412".
    static func serial(_ number: Int?) -> String {
        guard let number else { return "" }
        let digits = String(number)
        return "no. " + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    static func from(_ face: Session.TicketFace?) -> String {
        guard let name = face?.from, !name.isEmpty else { return "an invitation" }
        return "an invitation · from \(name)"
    }
}

/// Founder 7 Dec (decided, layout C, "the ticket says it"): what the ticket tells the person, printed on the stub
/// just under the perforation, where the finger goes. A failure takes the instruction's place; nothing is
/// written under the ticket.
struct RTicketInstruction: Equatable {
    enum Tone: Equatable {
        /// What to do next ("tear along here →"), beside "admits one".
        case lead
        /// A state the person waits on ("printing your ticket…"), beside "admits one".
        case quiet
        /// Something went wrong: the whole line, in place of "admits one".
        case warning
    }

    var words: String
    var tone: Tone = .lead
}

/// What the stub's top line says.
enum RTicketStubLabel: Equatable {
    case admitsOne, used, expired

    var words: String {
        switch self {
        case .admitsOne: "admits one"
        case .used: "already used"
        case .expired: "expired"
        }
    }
}

// MARK: - Holes

/// The perforation's 21 holes, space-between with 20 of padding. Holes the tear has passed are
/// gone; each half keeps the half of the others that falls inside its own shape.
struct RTicketHoles: View {
    var hidden = 0
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: RDimension.space0) {
            ForEach(0 ..< TearMath.holeCount, id: \.self) { index in
                if index > 0 {
                    Spacer(minLength: 0)
                }
                Circle()
                    .fill(Color.clear) // change 41 · F206: the shape cuts the real hole; nothing painted
                    .overlay(Circle().strokeBorder(
                        contrast == .increased ? RColor.borderControl : RColor.depthStrokeOuter,
                        lineWidth: contrast == .increased ? RDimension.sizeBorderDefault : RDimension.sizeBorderHairline
                    ))
                    .frame(width: RDimension.sizeStepDot, height: RDimension.sizeStepDot)
                    .opacity(index < hidden ? 0 : 1)
            }
        }
        .padding(.horizontal, RDimension.space5)
        .frame(height: TicketGeometry.holeRowHeight)
        .opacity(0) // change 41 · F206: the holes are cut in RTicketShape; the painted row only keeps its room
        .accessibilityHidden(true)
    }
}

/// Founder 7 Dec (decided, round two): every hole is a complete punched circle with its rim drawn all the way
/// round (before, only the top light edge read). Each half draws the half of every ring on its own side (the
/// piece's clip keeps it there), so joined the two halves make whole rims, and a torn half keeps a rimmed
/// half-hole at every one: a scalloped edge.
struct RTicketHoleRims: View {
    enum Holes: Equatable {
        /// The holes the tear has passed (index below the count): each half draws its own half of their rims, so a
        /// torn edge keeps rimmed half-holes.
        case torn(Int)
        /// The holes still joined (index from the count on): drawn whole, in one pass over both halves, so every
        /// joined hole is the same circle all the way round (founder 7 Dec: "a little bit more consistent").
        case joined(Int)
    }

    let geometry: TicketGeometry
    var holes: Holes = .torn(TearMath.holeCount)
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let radius = RTicketShape.holeRadius
        let increased = contrast == .increased
        let seam = geometry.perforationY
        Canvas { context, size in
            // the paper only: never inside a hole, so what shows is the paper side of each stroke, the same on
            // every hole and on both halves
            var paper = Path(CGRect(origin: .zero, size: size))
            for x in RTicketShape.holeCentres(width: geometry.width) {
                paper.addEllipse(in: CGRect(x: x - radius, y: seam - radius, width: radius * 2, height: radius * 2))
            }
            context.clip(to: paper, style: FillStyle(eoFill: true))
            for (index, x) in RTicketShape.holeCentres(width: geometry.width).enumerated() {
                switch holes {
                case let .torn(count) where index >= count: continue
                case let .joined(count) where index < count: continue
                default: break
                }
                let ring = Path(ellipseIn: CGRect(x: x - radius, y: seam - radius, width: radius * 2, height: radius * 2))
                // the paper's inner edge, then the rim, as round the ticket's own outline
                context.stroke(ring, with: .color(RColor.depthStrokeInner), lineWidth: RDimension.sizeBorderDefault * 2)
                context.stroke(
                    ring, with: .color(increased ? RColor.borderControl : RTicketRim.color),
                    lineWidth: (increased ? RDimension.sizeBorderDefault : RDimension.sizeBorderHairline) * 2
                )
            }
        }
        .frame(width: geometry.width, height: geometry.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Body

/// The gift band and the words, in the ticket's full frame, clipped to the body's cut.
struct RTicketBody: View {
    let geometry: TicketGeometry
    var face: Session.TicketFace?
    var hiddenHoles = 0

    var body: some View {
        let shape = RTicketShape(part: .body, geometry: geometry)
        ZStack(alignment: .topLeading) {
            VStack(spacing: RDimension.space0) {
                // change 41 · F149: today's vivid band, made the person's own by a seed from their invitation
                RTicketGift(width: geometry.width, height: geometry.meshHeight, seed: "\(face?.from ?? "")\(face?.serial ?? 0)")
                faceText
            }
            RTicketHoles(hidden: hiddenHoles)
                .offset(y: geometry.perforationY - TicketGeometry.holeRowHeight / 2)
            RTicketHoleRims(geometry: geometry, holes: .torn(hiddenHoles))
        }
        .frame(width: geometry.width, height: geometry.height, alignment: .topLeading)
        .clipShape(shape)
        .rTicketSurface(shape, shadowed: false)
    }

    private var faceText: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            HStack(alignment: .firstTextBaseline) {
                Text(TicketText.from(face)).rText(.labelMedium).foregroundStyle(RColor.textLabel)
                Spacer(minLength: RDimension.space2)
                Text(TicketText.serial(face?.serial)).rText(.ticketFigure).foregroundStyle(RColor.textTertiary)
            }
            Text("a place in retrospect, kept for you.")
                .rText(.ticketTitle)
                .foregroundStyle(RColor.textPrimary)
                .lineLimit(3)
                .minimumScaleFactor(0.8) // literal-ok: the printed face is fixed in height
                .fixedSize(horizontal: false, vertical: true)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.top, RDimension.space6)
        .padding(.horizontal, RDimension.space6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentTransition(.interpolate)
        .animation(RMotion.standard(RNumber.motionDurationBase), value: face)
    }
}

// MARK: - Stub

/// The stub's three rows ("admits one", the tiles, the date) where they sit in the ticket's full frame. The
/// stub draws it whole; the typed ticket's live tiles (`InviteCodeEntry`) lay the same column over it with
/// only the tiles showing, so the two can never drift apart.
struct RTicketStubColumn<Tiles: View>: View {
    let geometry: TicketGeometry
    var date: String
    var label: RTicketStubLabel = .admitsOne
    /// What the ticket says on its stub (nil: the printed "one use · yours alone").
    var instruction: RTicketInstruction?
    /// False for the live layer: the words keep their room and draw nothing.
    var words = true
    @ViewBuilder var tiles: Tiles

    /// The tile row's width: the stub's, inside its padding.
    static func rowWidth(_ geometry: TicketGeometry) -> CGFloat {
        geometry.width - 2 * RDimension.space6 // literal-ok: the stub's padding, both sides
    }

    var body: some View {
        VStack(spacing: RDimension.space3) {
            topLine
                .opacity(words ? 1 : 0)
            tiles
            HStack(alignment: .firstTextBaseline) {
                Text(date).rText(.ticketFigure).foregroundStyle(RColor.textTertiary)
                Spacer(minLength: RDimension.space2)
                Text("retrospect").rText(.ticketSmallMedium).foregroundStyle(RColor.textLabel)
            }
            .opacity(words ? 1 : 0)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.top, RDimension.space3)
        .padding(.horizontal, RDimension.space6)
        .padding(.bottom, RDimension.space5)
        .frame(width: geometry.width, alignment: .top)
        .offset(y: geometry.perforationY + TicketGeometry.holeRowHeight / 2)
    }

    /// One line, always one line tall, so the tiles and the date never move when the words change.
    private var topLine: some View {
        HStack(alignment: .firstTextBaseline) {
            if instruction?.tone != .warning {
                Text(label.words).rText(.labelMedium).foregroundStyle(RColor.textPrimary)
                    .rBlurReplace()
                Spacer(minLength: RDimension.space2)
            }
            ZStack(alignment: instruction?.tone == .warning ? .leading : .trailing) {
                switch instruction?.tone {
                case nil:
                    Text("one use · yours alone").rText(.ticketSmall).foregroundStyle(RColor.textLabel)
                case .lead?:
                    instructionText(.ticketSmallMedium, RColor.textLink)
                case .quiet?:
                    instructionText(.ticketSmall, RColor.textSecondary)
                case .warning?:
                    instructionText(.ticketSmallMedium, RColor.textPrimary)
                }
            }
            .frame(maxWidth: instruction?.tone == .warning ? .infinity : nil, alignment: .leading)
            .animation(RMotion.standard(RNumber.motionDurationBase), value: instruction)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75) // literal-ok: the printed line is fixed in height; a long failure shrinks a little, never wraps
        .accessibilityIdentifier("ticket.instruction")
    }

    private func instructionText(_ style: RTextStyle, _ color: Color) -> some View {
        Text(instruction?.words ?? "")
            .rText(style)
            .foregroundStyle(color)
            .id(instruction?.words)
            .transition(RTicketWords.handOver)
    }
}

/// The ticket's printed words hand over as the page's did: the old line leaves before the new one comes.
enum RTicketWords {
    static let handOver = AnyTransition.asymmetric(
        insertion: AnyTransition(.blurReplace).animation(RMotion.standard(RNumber.motionDurationSlow).delay(RNumber.motionDurationFast)),
        removal: AnyTransition.opacity.animation(RMotion.exit(RNumber.motionDurationFast))
    )
}

struct RTicketStubPiece: View {
    let geometry: TicketGeometry
    var tiles: String
    var date: String
    var label: RTicketStubLabel = .admitsOne
    var instruction: RTicketInstruction?
    /// The typed ticket: the tiles are drawn live over the stub (`InviteCodeEntry`), so a keystroke never
    /// redraws the paper or its shadow. The stub keeps the row's room and draws nothing in it.
    var liveTiles = false
    var hiddenHoles = 0

    var body: some View {
        let shape = RTicketShape(part: .stub, geometry: geometry)
        ZStack(alignment: .topLeading) {
            RTicketHoles(hidden: hiddenHoles)
                .offset(y: geometry.perforationY - TicketGeometry.holeRowHeight / 2)
            RTicketHoleRims(geometry: geometry, holes: .torn(hiddenHoles))
            RTicketStubColumn(geometry: geometry, date: date, label: label, instruction: instruction) {
                // the hand-over from the live tiles is a cut, in one frame: the same tiles in the same place
                if liveTiles {
                    Color.clear.frame(height: RTicketTileRow.height)
                        .transition(.identity)
                } else {
                    RTicketTiles(
                        tiles: tiles, slots: TicketCode.slots(for: tiles.count), width: RTicketStubColumn<EmptyView>.rowWidth(geometry),
                        dimmed: label != .admitsOne
                    )
                    .transition(.identity)
                }
            }
            .animation(RMotion.standard(RNumber.motionDurationBase), value: label)
        }
        .frame(width: geometry.width, height: geometry.height, alignment: .topLeading)
        .clipShape(shape)
        .rTicketSurface(shape, shadowed: false)
    }
}

// MARK: - Handle

/// The tear handle (board `2I67-0`): a 32 raised disc with a chevron, in a 44 hit area, sitting on
/// the left notch. Held, it lifts. It is never lit: "begin" is the one lit object.
struct RTicketHandle: View {
    var held = false

    var body: some View {
        Circle()
            .fill(RColor.backgroundRaised)
            .overlay(Circle().stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline))
            .overlay(alignment: .top) {
                Circle().stroke(RColor.depthStrokeInnerTop, lineWidth: RDimension.sizeBorderRing)
                    .clipShape(Circle())
                    .mask(alignment: .top) { Rectangle().frame(height: RDimension.sizeBorderDefault) }
            }
            .overlay(RSymbol(name: "chevron.right", size: .small, tint: RColor.iconDefault, weight: .semibold))
            .frame(width: RDimension.sizeControlSmall, height: RDimension.sizeControlSmall)
            .shadow(color: RColor.depthShadowContact, radius: held ? 1 : 0.75, y: held ? 2 : 1) // literal-ok: board 2IDJ-0 lifted
            .shadow(color: RColor.depthShadowCast, radius: held ? 9 : 5, y: held ? 8 : 4) // literal-ok: board 2I67-0, 2IDJ-0
            .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
            .contentShape(Rectangle())
            .accessibilityIdentifier("ticket.handle")
    }
}

// MARK: - Nudge

/// Founder 7 Dec (decided, round two): the tag nudges. A short slide along the perforation toward the tear
/// (`motion.tear.nudgeDistance`), out and back, twice, then a rest (`nudgeRest`), repeating until it's touched.
/// A slide only: no pulse, no breathe, no scale. Off under Reduce Motion (the hold has its own fill).
struct RTicketNudge: ViewModifier {
    var active: Bool
    @State private var start = Date.now

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: nil, paused: !active)) { context in
            content.offset(x: active ? Self.offset(at: context.date.timeIntervalSince(start)) : 0)
        }
        // caught mid-slide, it settles home on the house spring rather than jumping
        .animation(RMotion.settle, value: active)
        .onChange(of: active) { _, now in
            if now {
                start = .now
            }
        }
    }

    /// The slide at `seconds` into the loop: a rest first (the ticket has only just printed), then two nudges.
    /// Each nudge goes out quickly (ease-out over the first share of its beat) and comes back softly
    /// (ease-in-out over the rest), so it reads as "this way", never as a bounce.
    static func offset(at seconds: Double) -> CGFloat {
        let beat = RNumber.motionTearNudgeBeat
        let rest = RNumber.motionTearNudgeRest
        let local = max(seconds, 0).truncatingRemainder(dividingBy: rest + beat * 2)
        guard local >= rest else { return 0 }
        let progress = (local - rest).truncatingRemainder(dividingBy: beat) / beat
        let out = Self.outShare
        let shaped: Double = if progress < out {
            1 - pow(1 - progress / out, 3) // literal-ok: cubic ease-out
        } else {
            1 - Self.smoothstep((progress - out) / (1 - out))
        }
        return RDimension.motionTearNudgeDistance * CGFloat(shaped)
    }

    /// The share of a beat spent going out.
    static let outShare = 0.38 // literal-ok: out fast, back slow (founder 7 Dec: a nudge, not a pulse)

    private static func smoothstep(_ value: Double) -> Double {
        let clamped = min(max(value, 0), 1)
        return clamped * clamped * (3 - 2 * clamped) // literal-ok: smoothstep
    }
}
