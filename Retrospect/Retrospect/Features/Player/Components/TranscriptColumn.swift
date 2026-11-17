//
//  TranscriptColumn.swift
//  P.lyrics (changes 12 and 13, F114 F116 F123 F247; Paper board "3 · Player and brief text", option B,
//  the founder's pick): the episode's words read like lyrics. The line being read is bright
//  (`text.primary`) and lifted a little (`motion.scale.lyricLine`, 1.06: F247, "subtle, not a big jump");
//  every other line, read or to come, is much fainter (`text.disabled`, the colour 3B draws). Size and
//  brightness ease together on one no-bounce spring (`RMotion.lyricLine`, as fast as the glide), and the
//  column follows the voice with the line being read a third of the way down. A touch pauses the
//  follow for `followResume`.
//  Short linear masks fade only the other lines into the page at the column's edges (`TranscriptEdges`).
//
import SwiftUI

extension RTextStyle {
    /// A read-along line (Paper 26PC-0: display-inky at ink-card, text-xl, tracking-card, leading-snug). Every
    /// line is this size; the line being read only lifts by `motion.scale.lyricLine` (F247).
    static let transcriptLine = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSizeXl,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.3,
        relativeTo: .title2
    )
}

/// How the lyrics look and move: pure, so the tests read it without a screen.
struct LyricsLook: Equatable {
    /// What a line wears.
    enum Ink: Equatable {
        /// The line being read: `text.primary`, lifted a little.
        case playing
        /// Any other line while one is being read: `text.disabled` (F123 "even more faint").
        case around
        /// No line is being read (untimed words, or another item playing): readable.
        case resting

        var color: Color {
            switch self {
            case .playing: RColor.textPrimary
            case .around: RColor.textDisabled
            case .resting: RColor.textSecondary
            }
        }
    }

    var accessibilitySize = false
    var reduceMotion = false

    func ink(line: Int, current: Int?) -> Ink {
        guard let current else { return .resting }
        return line == current ? .playing : .around
    }

    /// The scale the line being read lifts to (F247: subtle, "around 1.04–1.08×"); 1 under Reduce Motion
    /// (principle 8: no scale).
    var lift: CGFloat {
        reduceMotion ? 1 : CGFloat(RNumber.motionScaleLyricLine)
    }

    /// The scale at one moment of the change (0 resting … 1 being read).
    func scale(progress: Double) -> CGFloat {
        1 + (lift - 1) * CGFloat(min(max(progress, 0), 1))
    }

    /// Lines wrap at the column's width over the lift, so the lifted line still fits the column and
    /// a line never re-wraps as it lifts.
    func wrapWidth(column: CGFloat) -> CGFloat {
        column / lift
    }

    /// The row's height: always room for the lifted line, whether it is being read or not. The lift is
    /// drawn only (a scale), never a layout change, so a line change never moves the rows under the
    /// column's glide (F248: a resizing row under the anchored scroll made the glide jump at its 4th frame).
    func rowHeight(line: CGFloat) -> CGFloat {
        line * lift
    }

    /// The column's glide (kept as it was: F247 "the scrolling is good"); nil under Reduce Motion.
    var glide: Animation? {
        reduceMotion ? nil : RMotion.standard(RNumber.motionDurationTranscriptFollow)
    }

    /// Size and brightness change together on one spring with no bounce, as fast as the glide (F247); a
    /// 140 ms cross-fade of the ink under Reduce Motion.
    var emphasis: Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.lyricLine
    }

    /// Where the line being read lands: a third of the way down (3B), or its first row at the top of the
    /// column at accessibility sizes (lines several rows tall; no row is cut).
    var followAnchor: UnitPoint {
        accessibilitySize ? .top : UnitPoint(x: 0.5, y: 1.0 / 3.0) // literal-ok: a third of the way down (3B)
    }

    /// Scroll room under the last line, so even the last line can reach the follow anchor.
    func followRoom(column: CGFloat) -> CGFloat {
        column * (1 - followAnchor.y)
    }
}

/// The follow: on until a finger touches the column; back `followResume` after the finger lifts.
struct LyricsFollow: Equatable {
    enum Action: Equatable {
        case none, pause, resume
    }

    private(set) var touching = false
    private var releasedAt: Date?

    /// The scroll view's phase wiring: a held finger pauses even before it starts a drag.
    mutating func phaseChanged(from old: ScrollPhase, to new: ScrollPhase, at date: Date) -> Action {
        switch new {
        case .tracking, .interacting:
            touched(at: date)
            return .pause
        case .idle:
            // A pull past the ends can bounce through .animating before becoming idle.
            guard touching, old != .idle else { return .none }
            released(at: date)
            return .resume
        default:
            return .none
        }
    }

    mutating func touched(at _: Date) {
        touching = true
        releasedAt = nil
    }

    mutating func released(at date: Date) {
        guard touching else { return }
        touching = false
        releasedAt = date
    }

    func follows(at date: Date) -> Bool {
        if touching {
            return false
        }
        guard let releasedAt else { return true }
        return date.timeIntervalSince(releasedAt) >= RNumber.motionDurationFollowResume
    }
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
    /// The line the column is brought to.
    @State private var position: Int?
    /// The column's own height (the scroll room under the last line).
    @State private var columnHeight: CGFloat = 0
    @State private var follow = LyricsFollow()
    /// The column has been put on its first line (without a glide).
    @State private var placed = false
    @State private var resume: Task<Void, Never>?

    private var look: LyricsLook {
        LyricsLook(accessibilitySize: dynamicTypeSize.isAccessibilitySize, reduceMotion: reduceMotion)
    }

    private var edges: TranscriptEdges {
        TranscriptEdges(
            compact: compactHeight,
            reduceTransparency: reduceTransparency,
            accessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space0) {
                VStack(alignment: .leading, spacing: RDimension.space6) {
                    ForEach(Array(transcript.lines.enumerated()), id: \.element.id) { index, line in
                        if let onTapLine {
                            Button {
                                onTapLine(index)
                            } label: {
                                row(line, index: index)
                            }
                            .buttonStyle(TranscriptLineStyle())
                            .accessibilityHint("shows why this is here")
                            .accessibilityIdentifier("player.line.\(index)")
                        } else {
                            row(line, index: index)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.top, RDimension.space2)
                // room under the last line, so even the last line can reach the follow anchor. A view, not a
                // content margin: a margin shrinks the box the scroll anchor is measured in, which put the
                // line being read near the top instead of a third of the way down (strip, 14 Nov).
                Color.clear
                    .frame(height: look.followRoom(column: columnHeight))
                    .accessibilityHidden(true)
            }
        }
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position, anchor: look.followAnchor)
        // F346: a drag on the words scrolls them; anywhere else on the card it pulls the card down
        .rSheetWords()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
        // the column follows the voice (3B: "it scrolls itself as Retro talks"), unless a finger has it
        .onChange(of: current, initial: true) { _, _ in
            guard follow.follows(at: .now) else { return }
            // F317: the column opens already on the line being read (laid out from the first frame); only a
            // change of line glides
            guard placed else {
                placed = true
                position = edges.followedLine(current: current, in: transcript)
                return
            }
            glideToCurrent()
        }
        .onChange(of: dynamicTypeSize) { _, _ in
            guard let id = edges.followedLine(current: current, in: transcript) else { return }
            position = id
        }
        .onScrollPhaseChange { old, new in
            switch follow.phaseChanged(from: old, to: new, at: .now) {
            case .pause:
                resume?.cancel()
            case .resume:
                resumeLater()
            case .none:
                break
            }
        }
        .onDisappear { resume?.cancel() }
        // Only our per-line masks draw the edges; the system's soft edge must not dim the current line.
        .modifier(TranscriptScrollEdges())
        .accessibilityIdentifier("player.transcript")
    }

    private func row(_ line: Flows.TranscriptLine, index: Int) -> some View {
        let ink = look.ink(line: index, current: current)
        return LyricLine(text: line.text, ink: ink, look: look, edges: edges, column: columnHeight)
    }

    private func glideToCurrent() {
        guard let id = edges.followedLine(current: current, in: transcript) else { return }
        guard position == id else {
            withAnimation(look.glide) { position = id }
            return
        }
        // the binding already names this line (your own scroll moved the column, not the binding): clear it,
        // then name the line again on the next turn, so the column really glides back (F248 scroll take)
        position = nil
        Task { @MainActor in
            withAnimation(look.glide) { position = id }
        }
    }

    /// Back to the voice `followResume` after the finger lifts, unless it touches again first.
    private func resumeLater() {
        resume?.cancel()
        resume = Task { @MainActor in
            try? await Task.sleep(for: .seconds(RNumber.motionDurationFollowResume))
            guard !Task.isCancelled, follow.follows(at: .now) else { return }
            glideToCurrent()
        }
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

/// One line. Only lines not being read fade into the page at the column's edges.
private struct LyricLine: View {
    let text: String
    let ink: LyricsLook.Ink
    let look: LyricsLook
    let edges: TranscriptEdges
    /// The column's height: where the bottom band ends.
    let column: CGFloat

    /// The line's frame in the scroll view's visible coordinates.
    @State private var line = CGRect.zero

    var body: some View {
        let isPlaying = ink == .playing
        let stops = edges.stops(line: line, viewport: column, isCurrent: isPlaying)
        ZStack {
            LyricRow(text: text, ink: ink, look: look, progress: isPlaying ? 1 : 0)
                .modifier(LyricEdgeMask(stops: stops))
        }
        .animation(look.emphasis, value: isPlaying)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { frame in
            // only a line under (or leaving) a band redraws as the column glides: the lines in between keep
            // their state, so a glide re-renders two or three lines a frame, not all of them (F248)
            let wasSoft = !edges.softness(line: line, viewport: column).isEmpty
            let isSoft = !edges.softness(line: frame, viewport: column).isEmpty
            if wasSoft || isSoft || line == .zero {
                line = frame
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityValue(isPlaying ? "being read" : "")
    }
}

/// Keep the animated row in one place in the hierarchy as its edge fade changes.
struct LyricEdgeMask: ViewModifier {
    let stops: [Gradient.Stop]

    func body(content: Content) -> some View {
        content.mask {
            Group {
                if stops.isEmpty {
                    RColor.textPrimary
                } else {
                    LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                }
            }
            // The current line loses its fade at once; only the row's ink and lift animate.
            .transaction { $0.animation = nil }
        }
    }
}

/// The line at one moment of the change (0 resting … 1 being read). Animatable, so the lift and the ink move
/// together on every frame; the row's size never changes. The ink is two copies of the same words in the same place
/// (one layout, so no double print): the bright copy fades in over the faint one, a true blend of the two
/// colours.
private struct LyricRow: View, Animatable {
    let text: String
    let ink: LyricsLook.Ink
    let look: LyricsLook
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        LyricRowLayout(look: look) {
            ZStack(alignment: .topLeading) {
                Text(verbatim: text)
                    .rText(.transcriptLine)
                    .foregroundStyle(ink == .resting ? LyricsLook.Ink.resting.color : LyricsLook.Ink.around.color)
                Text(verbatim: text)
                    .rText(.transcriptLine)
                    .foregroundStyle(LyricsLook.Ink.playing.color)
                    .opacity(min(max(progress, 0), 1))
            }
            // the words take the height they need: never cut to "…" by a rounding of the row (strip, F247 take)
            .fixedSize(horizontal: false, vertical: true)
            .scaleEffect(look.scale(progress: progress), anchor: .topLeading)
        }
    }
}

/// The words wrap at the column's width over the lift; the row is always as tall as the lifted words.
private struct LyricRowLayout: SwiftUI.Layout {
    let look: LyricsLook

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? RDimension.space0
        let line = subviews.first?.sizeThatFits(ProposedViewSize(width: look.wrapWidth(column: width), height: nil)).height ?? RDimension.space0
        return CGSize(width: width, height: look.rowHeight(line: line))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let width = look.wrapWidth(column: bounds.width)
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            subview.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: height)
            )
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

    /// Scroll room under the last line: the bottom band on every phone (F56: the line being read is
    /// followed everywhere, so the last lines rise out of the band instead of fading at the column's foot).
    /// At an accessibility size, a whole column (so even the last line can reach the top).
    func followRoom(column: CGFloat) -> CGFloat {
        accessibilitySize ? column : bottomBand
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
