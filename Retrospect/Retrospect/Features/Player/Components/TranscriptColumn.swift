//
//  TranscriptColumn.swift
//  PS.sheet.a: the episode's words in the player sheet (Paper ON-11 26OZ-0): Exposure at text-xl,
//  20 between lines. The line being read is dark (`text.primary`); every other line, already read
//  or still to come, is dim (`text.tertiary`; founder c-lsyb3w). Short linear masks fade only the
//  other lines into the page at the edges, without a blurred copy or a tint over the current line.
//
import SwiftUI

extension RTextStyle {
    /// A transcript line (Paper 26PC-0: display-inky at ink-card, text-xl, tracking-card, leading-snug).
    static let transcriptLine = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSizeXl,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.3,
        relativeTo: .title2
    )
}

struct TranscriptColumn: View {
    let transcript: Flows.Transcript
    /// The line being read; nil lights none.
    let current: Int?
    /// A tap on a line, with its index (PC-2 → why this is here). Nil: the lines are plain text (ON-11).
    var onTapLine: ((Int) -> Void)?

    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The line the column is brought to; nil leaves the words where they lie (the 17 Pro, as drawn).
    @State private var position: Int?
    /// The column's own height (the scroll room an accessibility size needs under the last line).
    @State private var columnHeight: CGFloat = 0

    private var edges: TranscriptEdges {
        TranscriptEdges(
            compact: compactHeight,
            reduceTransparency: reduceTransparency,
            accessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space5) {
                ForEach(Array(transcript.lines.enumerated()), id: \.element.id) { index, line in
                    if let onTapLine {
                        Button {
                            onTapLine(index)
                        } label: {
                            lineText(line, index: index)
                        }
                        .buttonStyle(TranscriptLineStyle())
                        .accessibilityHint("shows why this is here")
                        .accessibilityIdentifier("player.line.\(index)")
                    } else {
                        lineText(line, index: index)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.top, RDimension.space2)
        }
        .scrollIndicators(.hidden)
        // room under the last line so the last line read can be brought into view (at rest the words sit
        // where they did: the margin only adds scroll room below them)
        .contentMargins(.bottom, edges.followRoom(column: columnHeight), for: .scrollContent)
        .scrollPosition(id: $position, anchor: edges.followAnchor)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
        // the line being read is brought into view, whole and sharp, on every phone (F56): centred between
        // the bands (QA batch 8), its first row at the top of the column at accessibility sizes, where the
        // bands are off (QA batch 9). At rest on the first lines the words sit where Paper draws them (the
        // scroll can't pass its top). The follow glides (no motion under Reduce Motion).
        .onChange(of: current, initial: true) { _, line in
            guard let id = edges.followedLine(current: line, in: transcript) else { return }
            withAnimation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationTranscriptFollow)) {
                position = id
            }
        }
        .onChange(of: dynamicTypeSize) { _, _ in
            guard let id = edges.followedLine(current: current, in: transcript) else { return }
            position = id
        }
        // Only our per-line masks draw the edges; the system's soft edge must not dim the current line.
        .modifier(TranscriptScrollEdges())
        .accessibilityIdentifier("player.transcript")
    }

    private func lineText(_ line: Flows.TranscriptLine, index: Int) -> some View {
        TranscriptLineText(text: line.text, isCurrent: index == current, edges: edges)
    }
}

private struct TranscriptScrollEdges: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

/// Only non-current lines fade into the page at the column's edges.
private struct TranscriptLineText: View {
    let text: String
    let isCurrent: Bool
    let edges: TranscriptEdges
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The line's frame in the scroll view's visible coordinates, and the column's height.
    @State private var place = TranscriptEdges.Place()

    var body: some View {
        let stops = edges.stops(line: place.line, viewport: place.viewport, isCurrent: isCurrent)
        ZStack {
            if stops.isEmpty {
                words
            } else {
                words
                    .mask {
                        LinearGradient(
                            stops: stops,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }
        }.onGeometryChange(for: TranscriptEdges.Place.self) { proxy in
            // the scroll view's bounds leave out its bottom content margin: add it back, so the bands
            // are measured from the column's real bottom edge
            TranscriptEdges.Place(
                line: proxy.frame(in: .scrollView),
                viewport: (proxy.bounds(of: .scrollView)?.height ?? 0) + edges.followRoom(column: 0)
            )
        } action: { place = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityValue(isCurrent ? "being read" : "")
    }

    private var words: some View {
        let style = RTextStyle.transcriptLine
        let size = style.scaledSize(at: dynamicTypeSize)
        // split on ordinary whitespace only: a no-break space is the author's way of keeping two words together
        let tokens = text.split(whereSeparator: { $0.isWhitespace && $0 != "\u{00A0}" && $0 != "\u{202F}" }).map(String.init)
        return TranscriptWordsLayout(lineHeight: size * style.leading) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { index, word in
                let token = index == tokens.count - 1 ? word : word + " "
                ZStack(alignment: .leading) {
                    // Both weights take part in measurement, even while this line is regular.
                    Text(verbatim: token).bold().hidden()
                    Text(verbatim: token).hidden()
                    Text(verbatim: token)
                        .bold(isCurrent)
                }
                .rText(.transcriptLine)
            }
        }
        .foregroundStyle(isCurrent ? RColor.textPrimary : RColor.textTertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Word boxes reserve the larger width of both weights. Playback changes their ink, never their
/// positions or the paragraph's height. Long words still receive the column's width and may wrap.
struct TranscriptWordsLayout: SwiftUI.Layout {
    let lineHeight: CGFloat

    static func frames(width: CGFloat, sizes: [CGSize], lineHeight: CGFloat) -> [CGRect] {
        var x = RDimension.space0
        var y = RDimension.space0
        var rowHeight = lineHeight
        return sizes.map { size in
            if x > 0, x + size.width > width {
                x = RDimension.space0
                y += rowHeight
                rowHeight = lineHeight
            }
            let frame = CGRect(x: x, y: y, width: size.width, height: size.height)
            x += size.width
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let sizes = sizes(width: proposal.width, subviews: subviews)
        let width = proposal.width ?? sizes.reduce(RDimension.space0) { $0 + $1.width }
        let frames = Self.frames(width: width, sizes: sizes, lineHeight: lineHeight)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? RDimension.space0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let frames = Self.frames(width: bounds.width, sizes: sizes(width: bounds.width, subviews: subviews), lineHeight: lineHeight)
        for (index, subview) in subviews.enumerated() {
            let frame = frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func sizes(width: CGFloat?, subviews: Subviews) -> [CGSize] {
        subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified)
            guard let width, ideal.width > width else { return ideal }
            return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }
}

/// Linear alpha ramps for words at the edges. Current lines, Reduce Transparency and accessibility
/// sizes receive no mask. Nothing moves: the fade only follows the line's measured position.
struct TranscriptEdges: Equatable {
    /// A line's frame in the scroll view's visible coordinates, and the column's height.
    struct Place: Equatable {
        var line: CGRect = .zero
        var viewport: CGFloat = 0
    }

    /// Mask samples down a line; exact band boundaries are included as well.
    static let samples = 8 // literal-ok: mask resolution, not a size
    var compact = false
    var reduceTransparency = false
    /// An accessibility text size: the bands are off, nothing softens, the line being read is followed.
    var accessibilitySize = false

    private var topBand: CGFloat {
        RProgressiveBlurStyle.transcriptTop.band
    }

    var bottomBand: CGFloat {
        RProgressiveBlurStyle.transcriptBottom.band
    }

    /// 0 (fully visible) … 1 (faded into the surface) at `y` points down the column.
    func strength(y: CGFloat, viewport: CGFloat) -> CGFloat {
        fade(y: y, viewport: viewport)
    }

    /// The band's strength at evenly spaced points down a line, top to bottom (`samples + 1` values).
    /// Empty when no point of the line is under a band, and always for the line being read (QA batch 6:
    /// it must stay legible wherever it sits): the line is drawn once, sharp.
    func softness(line: CGRect, viewport: CGFloat, isCurrent: Bool = false) -> [Double] {
        guard !isCurrent, !accessibilitySize, line.height > 0 else { return [] }
        let values = (0 ... Self.samples).map { step in
            Double(strength(y: line.minY + CGFloat(step) / CGFloat(Self.samples) * line.height, viewport: viewport))
        }
        return values.contains { $0 > 0 } ? values : []
    }

    /// How far words have faded into the surface: 1 at the column's edge, 0 inside the band.
    func fade(y: CGFloat, viewport: CGFloat) -> CGFloat {
        guard !reduceTransparency, !accessibilitySize, viewport > 0 else { return 0 }
        let top = max(0, 1 - y / topBand)
        let bottom = max(0, 1 - (viewport - y) / bottomBand)
        return min(1, max(top, bottom))
    }

    /// One alpha mask: fully transparent at the surface edge, fully opaque inside the band.
    func stops(line: CGRect, viewport: CGFloat, isCurrent: Bool = false) -> [Gradient.Stop] {
        guard !softness(line: line, viewport: viewport, isCurrent: isCurrent).isEmpty else { return [] }
        let samples = (0 ... Self.samples).map { CGFloat($0) / CGFloat(Self.samples) }
        // Including the ramp boundaries keeps the fade linear even across a long paragraph.
        let boundaries = [RDimension.space0, topBand, viewport - bottomBand, viewport]
            .map { ($0 - line.minY) / line.height }
            .filter { $0 > 0 && $0 < 1 }
        return Set(samples + boundaries).sorted().map { location in
            let opacity = 1 - Double(fade(y: line.minY + location * line.height, viewport: viewport))
            // a mask reads only alpha: any opaque token colour carries it
            return Gradient.Stop(color: RColor.textPrimary.opacity(opacity), location: location)
        }
    }

    /// Scroll room under the last line: the bottom band on a short phone (so the last line read can be
    /// centred), none on the 17 Pro (the words stay where Paper draws them).
    /// At an accessibility size, a whole column (so even the last line can reach the top).
    func followRoom(column: CGFloat) -> CGFloat {
        if accessibilitySize {
            return column
        }
        return compact ? bottomBand : 0
    }

    /// Where the followed line lands: centred between the bands on a short phone; at an accessibility
    /// size (no bands, lines several rows tall) its first row at the top of the column, so no row is cut.
    var followAnchor: UnitPoint {
        accessibilitySize ? .top : .center
    }

    /// The line the column brings into view: the line being read, wherever it is (F56). The first lines
    /// stay where Paper draws them: the scroll cannot go above its top, so centring line 0 leaves the
    /// column at rest, and the follow only starts to move the words once the reading is past the middle.
    func followedLine(current: Int?, in transcript: Flows.Transcript) -> Int? {
        guard let current, transcript.lines.indices.contains(current) else { return nil }
        return transcript.lines[current].id
    }

    /// Transcript edges use alpha only; there is no blurred layer.
    func radius(line _: CGRect, viewport _: CGFloat) -> CGFloat {
        RDimension.space0
    }
}

/// A tappable line looks exactly like a plain one at rest; pressed, it dims (no scale: a paragraph
/// that shrinks reflows the column).
private struct TranscriptLineStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? RNumber.opacityPressed : 1)
    }
}
