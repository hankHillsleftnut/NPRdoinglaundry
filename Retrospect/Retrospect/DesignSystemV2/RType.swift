//
//  RType.swift
//  The type roles used in the approved Paper screens (design-system/tokens: --font-*, --text-*,
//  --tracking-*, --leading-*). Hand-built because type composites don't generate cleanly:
//  every size, tracking and leading value comes from RDimension / the token table below.
//
import CoreText
import SwiftUI
import UIKit

/// Font families, by their token names. PostScript names were read from the font files.
enum RFamily {
    /// --font-display: Hedvig Letters Serif.
    static let display = "HedvigLettersSerif-24ptRegular"
    /// Hedvig's one axis, optical size ('opsz', 12 to 24); the named instance above is 24.
    static let opticalSizeAxis = 0x6F70_737A // literal-ok: the OpenType tag 'opsz'

    /// Hedvig at an optical size of its own (F543: Retro's replies are cut for 17), at `size`. The axis changes
    /// the letters' shapes and widths, never the vertical metrics, so the line box is the named instance's.
    /// Built once for each cut and size (`RTypeCache`): a landing line asks on every frame.
    /// Bold Text: Hedvig has one weight, so text in this cut doesn't thicken with the setting (the sans around it does).
    static func display(opticalSize: CGFloat, size: CGFloat) -> UIFont? {
        RTypeCache.font(RTypeCache.Cut(opticalSize: opticalSize, size: size)) {
            guard let base = UIFont(name: display, size: size) else { return nil }
            let variation = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
            return UIFont(descriptor: base.fontDescriptor.addingAttributes([variation: [opticalSizeAxis: opticalSize]]), size: size)
        }
    }

    /// --font-label: Geist.
    static func label(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium: return "Geist-Medium"
        case .semibold, .bold: return "Geist-SemiBold"
        default: return "Geist-Regular"
        }
    }
}

/// One text role: family, size, tracking (em) and leading (multiple of size), as in Paper.
struct RTextStyle {
    /// `reading`: Hedvig at its optical size for running text (F543), sized like the system families.
    enum Family { case inky(axis: Int), display, reading(opticalSize: CGFloat), text, label, mono }

    let family: Family
    let size: CGFloat
    let weight: Font.Weight
    let tracking: CGFloat // em
    let leading: CGFloat // line height ÷ size
    let relativeTo: Font.TextStyle

    var font: Font {
        font(scaledSize: size)
    }

    /// The font at a size already scaled for Dynamic Type. Custom families scale themselves through
    /// `relativeTo`; the system families take the scaled size directly, since `.system(size:)` is fixed.
    func font(scaledSize: CGFloat) -> Font {
        switch family {
        case let .inky(axis):
            // --font-weight-ink-title / -ink-card select an Exposure axis, not a weight
            return .custom(ExposureFont.postScriptName(axis: axis, italic: false), size: size, relativeTo: relativeTo)
        case .display:
            return .custom(RFamily.display, size: size, relativeTo: relativeTo)
        case let .reading(opticalSize):
            // the size is already scaled: the cut stays at its reading size as the text grows
            return RFamily.display(opticalSize: opticalSize, size: scaledSize).map { Font($0) }
                ?? .custom(RFamily.display, fixedSize: scaledSize)
        case .label:
            return .custom(RFamily.label(weight), size: size, relativeTo: relativeTo)
        case .text:
            return .system(size: scaledSize, weight: weight)
        case .mono:
            return .system(size: scaledSize, weight: weight, design: .monospaced).monospacedDigit()
        }
    }

    /// The font's own line height at a scaled size, the box SwiftUI gives one line before any spacing.
    /// Measured once per family, weight and size, never on every body pass.
    func naturalLineHeight(scaledSize: CGFloat) -> CGFloat {
        let name: String? = switch family {
        case let .inky(axis): ExposureFont.postScriptName(axis: axis, italic: false)
        case .display, .reading: RFamily.display
        case .label: RFamily.label(weight)
        case .text, .mono: nil
        }
        // A11: a plain value for the key (the old one built a string on every pass of every text)
        let key = RTypeCache.Line(name: name, mono: isMono, weight: weight.uiWeight.rawValue, size: scaledSize)
        return RTypeCache.lineHeight(key) {
            let uiFont = name.flatMap { UIFont(name: $0, size: scaledSize) }
                ?? (isMono
                    ? UIFont.monospacedSystemFont(ofSize: scaledSize, weight: weight.uiWeight)
                    : UIFont.systemFont(ofSize: scaledSize, weight: weight.uiWeight))
            return uiFont.lineHeight
        }
    }

    /// The ink faces whose Paper leading is tighter than the font's own line box (Exposure's is
    /// 1.2 × size, so --leading-tight 1.1): their lines are drawn at Paper's pitch (`RPaperPitch`).
    /// At the style's own leading; the modifier asks with the leading it applies at the size.
    var drawsAtPaperPitch: Bool {
        drawsAtPaperPitch(leading: leading, scaledSize: size)
    }

    /// The same question with the leading actually applied at a size (accessibility sizes cap it
    /// with `accessibilityLeading`, which can bring a looser ink style under the font's box).
    func drawsAtPaperPitch(leading applied: CGFloat, scaledSize: CGFloat) -> Bool {
        guard case .inky = family else { return false }
        return applied * scaledSize < naturalLineHeight(scaledSize: scaledSize)
    }

    private var isMono: Bool {
        if case .mono = family {
            return true
        }
        return false
    }

    /// Line height ÷ size at accessibility sizes, from the type.ax3 tokens (title 61/52, xl 52/44,
    /// body 48/40, md 43/36, sm 39/32): Paper sets about 1.2× there, not the default leading, so
    /// AX3 rows don't grow about 4pt a line beyond what Paper draws.
    var accessibilityLeading: CGFloat {
        switch relativeTo {
        case .largeTitle, .title: 61 / 52
        case .title2, .title3: 52 / 44
        case .subheadline, .footnote: 43 / 36
        case .caption, .caption2: 39 / 32
        default: 48 / 40
        }
    }

    /// `size` scaled the way iOS scales `relativeTo` at this Dynamic Type size.
    /// A11: worked out once for each style, size and text size. It used to make a trait collection and font
    /// metrics on every pass of every text (about 1 ms across one pass of the journal).
    func scaledSize(at dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        RTypeCache.scaled(RTypeCache.Scale(style: relativeTo, size: size, textSize: dynamicTypeSize)) {
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
            return UIFontMetrics(forTextStyle: relativeTo.uiTextStyle).scaledValue(for: size, compatibleWith: traits)
        }
    }
}

/// Measured line heights, scaled sizes and cut fonts, keyed by plain values (thread-safe). Each is fixed for a key:
/// a font's line height at a size, what iOS scales a size to at a text size, Hedvig at an optical size.
enum RTypeCache {
    struct Line: Hashable {
        let name: String?
        let mono: Bool
        let weight: CGFloat
        let size: CGFloat
    }

    struct Scale: Hashable {
        let style: Font.TextStyle
        let size: CGFloat
        let textSize: DynamicTypeSize
    }

    /// Hedvig at an optical size and a point size.
    struct Cut: Hashable {
        let opticalSize: CGFloat
        let size: CGFloat
    }

    /// The tables, behind one lock.
    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var lines: [Line: CGFloat] = [:]
        var scales: [Scale: CGFloat] = [:]
        var fonts: [Cut: UIFont] = [:]
    }

    private static let store = Store()

    static func lineHeight(_ key: Line, measure: () -> CGFloat) -> CGFloat {
        store.lock.lock()
        defer { store.lock.unlock() }
        if let cached = store.lines[key] {
            return cached
        }
        let measured = measure()
        store.lines[key] = measured
        return measured
    }

    /// A font that is fixed for its key. A font that can't be made (the file isn't registered yet) is asked for again.
    static func font(_ key: Cut, make: () -> UIFont?) -> UIFont? {
        store.lock.lock()
        defer { store.lock.unlock() }
        if let cached = store.fonts[key] {
            return cached
        }
        let made = make()
        store.fonts[key] = made
        return made
    }

    static func scaled(_ key: Scale, measure: () -> CGFloat) -> CGFloat {
        store.lock.lock()
        defer { store.lock.unlock() }
        if let cached = store.scales[key] {
            return cached
        }
        let measured = measure()
        store.scales[key] = measured
        return measured
    }

    /// How many sizes have been worked out (tests).
    static var scaledCount: Int {
        store.lock.lock()
        defer { store.lock.unlock() }
        return store.scales.count
    }
}

private extension Font.Weight {
    var uiWeight: UIFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

extension RTextStyle {
    /// Exposure axes: --font-weight-ink-title → exposure.title (−20), ink-card → exposure.card (−10)
    static let inkHero = RTextStyle(
        family: .inky(axis: -20),
        size: RDimension.fontSizeHero,
        weight: .regular,
        tracking: RNumber.fontTrackingHero,
        leading: 1.1,
        relativeTo: .largeTitle
    )
    /// Screen titles and the onboarding question (--text-3xl, ink title).
    static let inkTitle = RTextStyle(
        family: .inky(axis: -20),
        size: RDimension.fontSize3xl,
        weight: .regular,
        tracking: RNumber.fontTrackingTitle,
        leading: 1.1,
        relativeTo: .largeTitle
    )
    /// Card headlines and quotes (--text-xl, ink card).
    static let inkCard = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSizeXl,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.1,
        relativeTo: .title2
    )
    /// Sheet titles ("sign out?") and section display lines (--font-display, --text-2xl).
    static let displayTitle = RTextStyle(
        family: .display,
        size: RDimension.fontSize2xl,
        weight: .regular,
        tracking: RNumber.fontTrackingTitle,
        leading: 1.1,
        relativeTo: .title
    )

    /// Retro's replies in the journal (F505, F543): Hedvig 17 / 25 at optical size 17, the same size as the
    /// person's own words; a hair of tracking (the stream prototype's -0.005 em).
    static let retroReading = RTextStyle(
        family: .reading(opticalSize: RDimension.fontSizeBody),
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: -0.005, // literal-ok: F550 "make it natural": Hedvig as drawn, the stream prototype's -0.005 em
        leading: 25 / RDimension.fontSizeBody, // literal-ok: F543's 25 pt line at 17
        relativeTo: .body
    )

    /// Reading text: messages, transcripts (--text-body, leading normal).
    static let bodyReading = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.45,
        relativeTo: .body
    )
    /// Controls and row titles (--text-body, leading snug).
    static let body = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .body
    )
    static let bodyMedium = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .medium,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .body
    )
    static let buttonLabel = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .semibold,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .body
    )
    /// Supporting lines (--text-md).
    static let textMd = RTextStyle(
        family: .text,
        size: RDimension.fontSizeMd,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .subheadline
    )
    static let textMdMedium = RTextStyle(
        family: .text,
        size: RDimension.fontSizeMd,
        weight: .medium,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .subheadline
    )

    /// Geist labels: metadata, section labels, pills (founder 20 Oct: Geist for labels, mono only for figures).
    static let label = RTextStyle(
        family: .label,
        size: RDimension.fontSizeSm,
        weight: .regular,
        tracking: RNumber.fontTrackingLabel,
        leading: 1.3,
        relativeTo: .caption
    )
    static let labelMedium = RTextStyle(
        family: .label,
        size: RDimension.fontSizeSm,
        weight: .medium,
        tracking: RNumber.fontTrackingLabel,
        leading: 1.3,
        relativeTo: .caption
    )
    /// One-line meta and status lines: the offline line, an evidence row's date and kind, an
    /// error message (Paper EOL-0, 1FZ1-0, 20R-0: Geist 12, leading snug, no tracking, unlike `.label`).
    static let metaLine = RTextStyle(
        family: .label,
        size: RDimension.fontSizeSm,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .caption
    )
    /// Pill labels (Paper c:pill: --font-label, --text-md, medium, --tracking-label, --leading-tight).
    static let pill = RTextStyle(
        family: .label,
        size: RDimension.fontSizeMd,
        weight: .medium,
        tracking: RNumber.fontTrackingLabel,
        leading: 1.1,
        relativeTo: .subheadline
    )
    /// Row-action pills: connect, play, export (Paper c:pill/raised/action: --text-sm, medium, --leading-snug).
    static let pillAction = RTextStyle(
        family: .label,
        size: RDimension.fontSizeSm,
        weight: .medium,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .footnote
    )
    /// Tab bar labels (--text-xs, --tracking-label).
    static let tab = RTextStyle(
        family: .label,
        size: RDimension.fontSizeXs,
        weight: .regular,
        tracking: RNumber.fontTrackingLabel,
        leading: 1.3,
        relativeTo: .caption2
    )
    static let tabSelected = RTextStyle(
        family: .label,
        size: RDimension.fontSizeXs,
        weight: .medium,
        tracking: RNumber.fontTrackingLabel,
        leading: 1.3,
        relativeTo: .caption2
    )

    /// Figures only: times, counts, "1 of 3".
    static let figure = RTextStyle(
        family: .mono,
        size: RDimension.fontSizeXs,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .caption2
    )
}

private struct RTextModifier: ViewModifier {
    let style: RTextStyle
    /// Only a bare `Text` draws at Paper's pitch: the line maths needs one text and nothing else.
    var paperPitch = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.rPaperLineBoxes) private var paperLineBoxes
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        // tracking and leading are proportions of the size, so they follow the scaled size too
        let size = style.scaledSize(at: dynamicTypeSize)
        // Paper's line box is leading × size; SwiftUI gives each line the font's own height. The
        // difference goes between lines and, as in CSS, half above and half below the text, so a
        // single line is as tall as Paper draws it too. Tighter leading than the font's own
        // height can't shrink a SwiftUI line with spacing, so the ink faces draw their lines at
        // Paper's pitch instead (`RPaperPitch`); every other face keeps the font's own height.
        let leading = dynamicTypeSize.isAccessibilitySize ? min(style.leading, style.accessibilityLeading) : style.leading
        let natural = style.naturalLineHeight(scaledSize: size)
        let extra = max(0, leading * size - natural)
        // an ink title that 214 draws at Paper's pitch is already in Paper's box: it never takes
        // the Paper line-box trim too (that would trim it twice); everything else may
        let atPitch = paperPitch && style.drawsAtPaperPitch(leading: leading, scaledSize: size)
        let styled = content
            .font(style.font(scaledSize: size))
            .tracking(style.tracking * size)
            .lineSpacing(extra)
            .padding(
                .vertical,
                paperLineBoxes && !atPitch
                    ? RPaperLineBox.halfLeading(box: leading * size, natural: natural, scale: displayScale)
                    : extra / 2
            )
        if atPitch {
            let pitch = RPaperPitch(pitch: leading * size, naturalLineHeight: natural)
            RPaperPitchLayout(pitch: pitch) {
                styled.textRenderer(pitch)
            }
            // Paper's line box, as CSS sets it: half of the font's extra height trims above the
            // first line and below the last (founder 26 Oct, "fit the lines to Paper")
            .padding(.vertical, pitch.halfLeading)
        } else {
            styled
        }
    }
}

/// Paper's line boxes for SwiftUI text (used under `rPaperLineBoxes`).
enum RPaperLineBox {
    /// Half the difference between Paper's line box and the line SwiftUI draws, above the first line
    /// and below the last. Paper lays text out as CSS does and rounds each text box up to a whole
    /// point (17 × 1.3 = 22.1 draws 23 tall); a box tighter than the font (the inky titles at
    /// leading-tight) trims the font's line instead of growing to it. Negative trims.
    static func halfLeading(box: CGFloat, natural: CGFloat, scale: CGFloat) -> CGFloat {
        // a hair under a whole point stays that point (floating-point products like 30 × 1.1)
        let rounded = (box - RNumber.paperLineBoxSlack).rounded(.up)
        return (rounded - onPixels(natural, scale: scale)) / 2
    }

    /// SwiftUI lays a line out on whole device pixels, rounding the font's height up (SF 14's 16.71
    /// is 17 on a 3x screen), so Paper's box is measured against that height, not the raw one.
    static func onPixels(_ height: CGFloat, scale: CGFloat) -> CGFloat {
        guard scale > 0 else { return height }
        return (height * scale - RNumber.paperLineBoxSlack).rounded(.up) / scale
    }
}

extension RNumber {
    /// How far under a whole point a line box may fall and still round to it (30 × 1.1 = 33.000…04).
    static let paperLineBoxSlack: CGFloat = 0.001 // literal-ok: floating-point slack, not a size
}

extension EnvironmentValues {
    /// Text below lays its line boxes out as Paper draws them (`RPaperLineBox`):
    /// rounded up to whole points, tight leading trimmed. Opted in per screen as each one is
    /// matched to Paper (ON-6 first), so screens already approved don't move.
    @Entry var rPaperLineBoxes = false
}

extension View {
    /// Applies one of the approved text roles.
    func rText(_ style: RTextStyle) -> some View { modifier(RTextModifier(style: style)) }
}

extension Text {
    /// Applies one of the approved text roles; on a bare `Text` an ink style also sets its lines
    /// Paper's pitch apart (`RPaperPitch`). Swift picks this over the `View` one for a `Text`.
    func rText(_ style: RTextStyle) -> some View { modifier(RTextModifier(style: style, paperPitch: true)) }
}
