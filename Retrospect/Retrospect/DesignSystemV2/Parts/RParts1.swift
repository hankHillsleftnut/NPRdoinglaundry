//
//  RParts1.swift
//  M14 sub-components, group 1 (S01, S02, S03, S11, S15): the icon well, hairlines,
//  the source status dot and the SF Symbol wrapper. Values from the approved ON-6
//  and ST-3 boards (c:settings-row/source, c:hairline/inset-icon); tokens only.
//
import SwiftUI

// MARK: - S15 · SF Symbol wrapper

/// Icon sizes from size.icon.*.
enum RIconSize {
    case small, regular, large
    /// The tab bar's 22 (c:tab-bar/item).
    case tab
    /// size.icon.inWell (18): a glyph inside a small wash circle (the player header's buttons).
    case inWell
    /// size.icon.check (14): the check before a chosen quick answer (RChoicePill).
    case check

    var points: CGFloat {
        switch self {
        case .inWell: RDimension.sizeIconInWell
        case .small: RDimension.sizeIconSmall
        case .regular: RDimension.sizeIconDefault
        case .large: RDimension.sizeIconLarge
        case .tab: RDimension.sizeTabIcon
        case .check: RDimension.sizeIconCheck
        }
    }
}

/// An icon at a token size and tint. Callers name an SF Symbol; with the ink icons on (F133, F148 D1:
/// every live icon is ink), the name maps through `RGlyph.bySymbol` to the ink drawing and RIcon draws it,
/// filling its frame as drawn on the 24 grid (D10: the SF scale literals no longer apply). A name with no
/// drawing, or the switch off, draws the SF Symbol as before.
struct RSymbol: View {
    let name: String
    var size: RIconSize = .regular
    var tint: Color = RColor.iconDefault
    var weight: Font.Weight = .regular
    /// Glyph point size as a share of the frame. Some symbols draw larger than Paper's inked
    /// set at the same frame (↗ needs 0.66 to match its 8.5pt mark), so they set their own.
    var glyphScale: CGFloat = RSymbol.defaultGlyphScale
    /// Ink only: when this changes the icon plays its tap motion once (a filmed act; others stay still).
    var act: AnyHashable?
    /// Ink only: play the icon's arrival once as it appears (a status in front of you, an empty mark).
    var arrives = false

    /// Glyph point size as a share of the frame, for most symbols.
    static let defaultGlyphScale: CGFloat = 0.82 // literal-ok: SF Symbol point size maps to its frame

    var body: some View {
        if DesignV2.inkIcons, let glyph = RGlyph(symbol: name) {
            RIcon(glyph, size: size.points, tint: tint, weight: RIconWeight(weight), act: act, arrives: arrives)
        } else {
            symbol
        }
    }

    private var symbol: some View {
        Image(systemName: name)
            .font(.system(size: size.points * glyphScale, weight: weight)) // literal-ok: an SF Symbol sized to its frame, not text
            .foregroundStyle(tint)
            .frame(width: size.points, height: size.points)
            .accessibilityHidden(true)
    }
}

// MARK: - S01 · Icon well

/// A 32pt wash square with a 20pt symbol (source rows, settings rows).
struct RIconWell: View {
    let symbol: String
    var tint: Color = RColor.iconDefault
    /// surface.wash, or status.dangerSubtle for a danger row (part 26).
    var fill: Color = RColor.surfaceWash
    /// The glyph's share of its 20 frame (RSymbol). Some boards draw it at 18 (evidence rows).
    var glyphScale: CGFloat = RSymbol.defaultGlyphScale

    var body: some View {
        RSymbol(name: symbol, tint: tint, glyphScale: glyphScale)
            .frame(width: RDimension.sizeSourceIcon, height: RDimension.sizeSourceIcon)
            .background(fill, in: RShape.rect(RDimension.radiusDefault))
    }
}

// MARK: - S02 / S03 · Hairlines

/// A hairline divider: full width, or inset to start after a row's icon well.
/// F355 (founder, 16 Nov: "the stroke between daily brief and sources is thicker than the stroke between sources and
/// account"): the line was half a point, which is a pixel and a half on a 3x screen, so each one came out one or
/// two pixels thick depending on where its row happened to end. It is now exactly one device pixel, on every
/// screen, so every divider is the same thickness wherever it lands.
struct RHairline: View {
    enum Inset { case full, afterIcon }
    var inset: Inset = .full
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    /// One device pixel, in points; Increase Contrast: a 1pt border.control line (part 22).
    static func thickness(scale: CGFloat, increased: Bool) -> CGFloat {
        increased ? RDimension.sizeBorderDefault : RDimension.sizeBorderDefault / max(scale, 1)
    }

    var body: some View {
        (contrast == .increased ? RColor.borderControl : RColor.borderStrong)
            .frame(height: Self.thickness(scale: displayScale, increased: contrast == .increased))
            .padding(.leading, inset == .afterIcon ? RDimension.sizeSourceIcon + RDimension.space3 : .zero)
            .accessibilityHidden(true)
    }
}

// MARK: - S11 · Source status

/// connected / problem / syncing / unavailable, as a dot (or spinner) plus its word.
enum RSourceStatus: Equatable {
    case connected, problem, syncing, unavailable

    var label: String {
        switch self {
        case .connected: "connected"
        case .problem: "reconnect"
        case .syncing: "syncing"
        case .unavailable: "unavailable"
        }
    }

    var color: Color {
        switch self {
        case .connected: RColor.sourceConnected
        case .problem: RColor.sourceProblem
        case .syncing: RColor.sourceSyncing
        case .unavailable: RColor.sourceUnavailable
        }
    }
}

struct RStatusDot: View {
    let status: RSourceStatus

    var body: some View {
        HStack(spacing: RDimension.space2) {
            if status == .syncing {
                RSpinner().accessibilityHidden(true)
            } else {
                Circle()
                    .fill(status.color)
                    .frame(width: RDimension.sizeStepDot, height: RDimension.sizeStepDot)
            }
            Text(status.label)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .contentTransition(.interpolate)
        }
        .animation(RMotion.standard(RNumber.motionDurationFast), value: status)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
struct RParts1Gallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space4) {
            HStack(spacing: RDimension.space3) {
                RIconWell(symbol: "calendar")
                RIconWell(symbol: "heart")
                RIconWell(symbol: "music.note")
                RIconWell(symbol: "envelope")
                RIconWell(symbol: "doc.text")
            }
            RHairline(inset: .afterIcon)
            RHairline()
            VStack(alignment: .leading, spacing: RDimension.space3) {
                RStatusDot(status: .connected)
                RStatusDot(status: .problem)
                RStatusDot(status: .syncing)
                RStatusDot(status: .unavailable)
            }
        }
        .padding(RDimension.spaceScreenMargin)
    }
}

#Preview("parts 1") { RParts1Gallery() }
#endif
