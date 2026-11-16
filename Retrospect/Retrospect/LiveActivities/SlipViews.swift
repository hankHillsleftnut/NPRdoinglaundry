//
//  SlipViews.swift
//  L-live (changes 53 and 54, F170 pick D "the slip"; F280 compliance and F281 purpose pass): the
//  slip's views, shared by the widget extension (the real Live Activities) and the app (the DEBUG
//  gallery that films them). Board D (state/references/live-activity-D-slip-board-14nov.png) placed
//  as the spec board says (state/research/live-activity-spec-board.png; live-activities-compliance-15nov.md):
//  - Lock screen: a paper slip on the activity's tint, at least 84 tall, 14 margins; a tear-off stub
//    behind a dashed perforation; one serif line and one small line; one round control inset 20 on
//    the right, top and bottom alike (concentric).
//  - Dynamic Island: always black, light ink. Expanded wraps the camera: the stub's facts sit beside
//    it (.leading, .trailing), the tear runs across, the slip and its control go below (.bottom).
//    Compact is one idea in one colour and one face; minimal shows the live number, never a logo.
//  - StandBy: the lock view as is (the system scales it 2x), on the default background, the tear inset.
//  - Dimmed (Always-On): no animation, and big fills become strokes.
//  - Watch and CarPlay (.small): one view, no buttons.
//  Every element answers one question at a glance (F281): is it recording, for how long, how do I
//  stop it, did it land. We never draw the outer corner: the system clips every surface.
//  Colours are tokens (SlipPalette). Sizes the tokens don't have are the boards', in `SlipMetrics`.
//
import AppIntents
import SwiftUI

/// The boards' measurements (board D and the spec board), named once.
enum SlipMetrics {
    /// The lock screen's least height (HIG: 84 to 160) and its standard margin.
    static let lockMinHeight: CGFloat = 84
    static let margin: CGFloat = 14
    /// The control's inset at 84 tall: right = top = bottom, so it sits concentric.
    static let controlInset: CGFloat = 20
    /// The stub's width; its content starts a margin in.
    static let stub: CGFloat = 78
    /// The perforation: 1.5 wide, dashes of the guess-edge length; inset where an edge could cut it.
    static let ruleWidth: CGFloat = 1.5
    static let ruleDash: [CGFloat] = [SlipSpace.dash, 3]
    /// The one round control (stop, play, pause): Apple's minimum hit target.
    static let control: CGFloat = 44
    static let stopGlyph: CGFloat = 14
    static let stopGlyphCorner: CGFloat = 3
    /// A dimmed control's ring (Always-On: strokes, not fills).
    static let dimmedRing: CGFloat = 1.5
    static let dimmedInk: Double = 0.7
    /// The "filed" stamp: a ring set a little crooked, as a hand stamp lands.
    static let stamp: CGFloat = 54
    static let stampSmall: CGFloat = 22
    static let stampStroke: CGFloat = 2
    static let stampTilt: Double = -9
    /// The red "rec" dot.
    static let recDot: CGFloat = 7
    static let recDotIsland: CGFloat = 9
    /// Type: the slip's serif line, its small line, the stub's numbers, the island's words.
    static let ink: CGFloat = 21
    static let inkSession: CGFloat = 19
    static let inkPlaying: CGFloat = 18
    /// The Watch and CarPlay line (152 to 240 wide): one line that fits the whole thought's title.
    static let inkSmall: CGFloat = 17
    static let detail: CGFloat = 13
    static let small: CGFloat = 12
    static let stubClock: CGFloat = 20
    static let stubNumber: CGFloat = 28
    static let stubPart: CGFloat = 24
    static let islandWord: CGFloat = 15
    static let islandClock: CGFloat = 26
    static let compactWord: CGFloat = 13
    static let compactClock: CGFloat = 15
    static let minimalClock: CGFloat = 11.5
    /// Compact sides stay narrow (52.33 on a 393 phone); the minimal view at most 45.
    static let compactMaxWidth: CGFloat = 52
    static let minimalMaxWidth: CGFloat = 45
    /// The progress line while a session plays.
    static let progressWidth: CGFloat = 200
}

/// The slip's three faces: Exposure for the line, Geist for the small words, SF Mono for numbers.
enum SlipFont {
    static func ink(_ size: CGFloat) -> Font {
        .custom("ExposureTrial--10", size: size, relativeTo: .title3)
    }

    /// Small words are Geist Medium at the least (HIG: medium weight or higher).
    static func label(_ size: CGFloat, semibold: Bool = false) -> Font {
        .custom(semibold ? "Geist-SemiBold" : "Geist-Medium", size: size, relativeTo: .caption)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Exposure's tracking on the board: −0.02 em.
    static func tracking(_ size: CGFloat) -> CGFloat {
        size * -0.02
    }
}

/// Where the lock-screen view is drawn: on the lock screen, or in StandBy (the tear inset).
enum SlipSurface: Equatable {
    case lockScreen, standBy
}

// MARK: - Parts

/// The perforation. Vertical between the stub and the slip; horizontal across the expanded island.
/// `inset` keeps it off an edge that could cut it (StandBy).
struct SlipRule: View {
    var axis: Axis = .vertical
    var inset: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            Path { path in
                if axis == .vertical {
                    path.move(to: CGPoint(x: SlipMetrics.ruleWidth / 2, y: inset))
                    path.addLine(to: CGPoint(x: SlipMetrics.ruleWidth / 2, y: proxy.size.height - inset))
                } else {
                    path.move(to: CGPoint(x: inset, y: SlipMetrics.ruleWidth / 2))
                    path.addLine(to: CGPoint(x: proxy.size.width - inset, y: SlipMetrics.ruleWidth / 2))
                }
            }
            .stroke(SlipPalette.mapEdge, style: StrokeStyle(lineWidth: SlipMetrics.ruleWidth, dash: SlipMetrics.ruleDash))
        }
        .frame(width: axis == .vertical ? SlipMetrics.ruleWidth : nil, height: axis == .horizontal ? SlipMetrics.ruleWidth : nil)
        .accessibilityHidden(true)
    }
}

/// The "filed" stamp: a crooked green ring with the word (or a tick, small).
struct SlipStamp: View {
    var size: CGFloat = SlipMetrics.stamp

    var body: some View {
        ZStack {
            Circle().strokeBorder(SlipPalette.statusSuccess, lineWidth: size > SlipMetrics.stampSmall ? SlipMetrics.stampStroke : SlipMetrics.ruleWidth)
            if size > SlipMetrics.control - 1 {
                Text("filed")
                    .font(SlipFont.label(SlipMetrics.detail, semibold: true))
                    .foregroundStyle(SlipPalette.statusSuccess)
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(SlipPalette.statusSuccess)
            }
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(SlipMetrics.stampTilt))
        .accessibilityLabel("filed")
    }
}

/// The red dot, filled; a ring when dimmed.
struct SlipDot: View {
    var size: CGFloat = SlipMetrics.recDot
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Group {
            if dimmed {
                Circle().strokeBorder(SlipPalette.statusDanger, lineWidth: SlipMetrics.ruleWidth)
            } else {
                Circle().fill(SlipPalette.statusDanger)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The dot and "rec": the stub's small grey word on the lock screen, red on the island.
struct SlipRec: View {
    var island = false

    var body: some View {
        HStack(spacing: 5) {
            SlipDot(size: island ? SlipMetrics.recDotIsland : SlipMetrics.recDot)
            Text("rec")
                .font(SlipFont.label(island ? SlipMetrics.islandWord : SlipMetrics.small))
                .foregroundStyle(island ? SlipPalette.statusDanger : SlipPalette.textLabel)
        }
    }
}

/// The one round control: ink circle (stop or pause) or the lit blue (play). Dimmed: a ring.
struct SlipControl: View {
    enum Glyph { case stop, pause, play }
    let glyph: Glyph
    var size: CGFloat = SlipMetrics.control
    @Environment(\.isLuminanceReduced) private var dimmed

    private var glyphInk: Color {
        if dimmed {
            return SlipPalette.textPrimary.opacity(SlipMetrics.dimmedInk)
        }
        return glyph == .play ? .white : SlipPalette.surfaceSecondaryAction
    }

    var body: some View {
        ZStack {
            if dimmed {
                Circle().strokeBorder(SlipPalette.textPrimary.opacity(SlipMetrics.dimmedInk), lineWidth: SlipMetrics.dimmedRing)
            } else if glyph == .play {
                Circle().fill(LinearGradient(
                    colors: [SlipPalette.glowPrimaryGradientTop, SlipPalette.glowPrimaryGradientBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ))
            } else {
                Circle().fill(SlipPalette.inkDefault)
            }
            switch glyph {
            case .stop:
                RoundedRectangle(cornerRadius: SlipMetrics.stopGlyphCorner, style: .continuous)
                    .fill(glyphInk)
                    .frame(width: SlipMetrics.stopGlyph, height: SlipMetrics.stopGlyph)
            case .play:
                Image(systemName: "play.fill")
                    .font(.system(size: size * 0.34, weight: .bold))
                    .foregroundStyle(glyphInk)
                    .offset(x: size * 0.03)
            case .pause:
                Image(systemName: "pause.fill")
                    .font(.system(size: size * 0.34, weight: .bold))
                    .foregroundStyle(glyphInk)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}

/// Text that blurs from one value to the next (Apple's Live Activity default, made explicit so the
/// in-app gallery films the same thing). The old words leave first (exit, base), then the new ones
/// arrive (standard, slow): never two lines printed over each other (F50, F236). 0.48 s in all.
/// Reduce Motion and the dimmed always-on screen: a cross-fade (the system runs none when dimmed).
struct SlipSwap<Content: View>: View {
    let key: String
    /// The filed stamp lands instead of blurring in: the one earned moment, on pop (spec §3).
    var lands = false
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        content()
            .id(key)
            .transition(reduceMotion || dimmed ? .opacity : Self.handOver(lands: lands))
    }

    static func handOver(lands: Bool) -> AnyTransition {
        .asymmetric(
            insertion: lands
                ? AnyTransition.scale(scale: 1.35).combined(with: .opacity).animation(SlipMotion.pop.delay(SlipMotion.durationBase))
                : AnyTransition(.blurReplace).animation(SlipMotion.standard(SlipMotion.durationSlow).delay(SlipMotion.durationBase)),
            removal: AnyTransition(.blurReplace).animation(SlipMotion.exit(SlipMotion.durationBase))
        )
    }
}

/// The slip's lines: an optional small kicker, the serif title, an optional small detail. One element.
private struct SlipLines: View {
    let title: String
    let detail: String?
    var kicker: String?
    var size: CGFloat = SlipMetrics.ink
    var spacing: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let kicker {
                Text(kicker)
                    .font(SlipFont.label(SlipMetrics.small))
                    .foregroundStyle(SlipPalette.textLabel)
                    .lineLimit(1)
            }
            SlipSwap(key: title) {
                Text(title)
                    .font(SlipFont.ink(size))
                    .tracking(SlipFont.tracking(size))
                    .foregroundStyle(SlipPalette.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail {
                SlipSwap(key: detail) {
                    Text(detail)
                        .font(SlipFont.label(SlipMetrics.detail))
                        .foregroundStyle(SlipPalette.textLabel)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Capture

/// The capture slip on the lock screen and in StandBy (the system scales StandBy 2x; we never do).
struct CaptureSlip: View {
    let state: CaptureActivityAttributes.ContentState
    var stale = false
    var surface: SlipSurface = .lockScreen

    private var lines: CaptureCopy.Lines {
        CaptureCopy.lines(for: state, stale: stale)
    }

    private var stops: Bool {
        state.phase == .recording && !stale
    }

    var body: some View {
        HStack(spacing: 0) {
            SlipSwap(key: stubKey, lands: state.phase == .filed && !stale) { CaptureStub(state: state, stale: stale) }
                .padding(.leading, SlipMetrics.margin)
                .frame(width: SlipMetrics.stub, alignment: .leading)
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true)
            SlipRule(inset: surface == .standBy ? SlipMetrics.margin : 0)
            HStack(spacing: SlipSpace.space2) {
                SlipLines(title: lines.title, detail: lines.detail)
                    .padding(.vertical, SlipMetrics.margin)
                if stops {
                    Button(intent: StopCaptureIntent()) {
                        SlipControl(glyph: .stop)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop recording")
                    .transition(.opacity)
                }
            }
            .padding(.leading, SlipSpace.space4)
            .padding(.trailing, stops ? SlipMetrics.controlInset : SlipMetrics.margin)
        }
        .frame(minHeight: SlipMetrics.lockMinHeight)
        .fixedSize(horizontal: false, vertical: true)
        .animation(SlipMotion.standard(SlipMotion.durationSlow), value: state)
        .accessibilityElement(children: .contain)
    }

    private var stubKey: String {
        if stale {
            return "stale"
        }
        return state.phase == .saved || state.phase == .kept ? "processing" : state.phase.rawValue
    }
}

/// The stub: the running timer, the length, the stamp, or the mic that couldn't start.
private struct CaptureStub: View {
    let state: CaptureActivityAttributes.ContentState
    var stale = false

    var body: some View {
        switch state.phase {
        case .recording where !stale:
            VStack(alignment: .leading, spacing: 2) {
                Text(timerInterval: state.startedAt ... state.startedAt.addingTimeInterval(CaptureCopy.recordingCap), countsDown: false)
                    .font(SlipFont.mono(SlipMetrics.stubClock))
                    .monospacedDigit()
                    .foregroundStyle(SlipPalette.textPrimary)
                SlipRec()
            }
        case .filed:
            SlipStamp()
        case .failed:
            Image(systemName: "mic.slash")
                .font(.system(size: SlipMetrics.stubClock, weight: .medium))
                .foregroundStyle(SlipPalette.textLabel)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Text(CaptureCopy.clock(state.length ?? 0))
                    .font(SlipFont.mono(SlipMetrics.stubClock))
                    .foregroundStyle(SlipPalette.textPrimary)
                Text("kept")
                    .font(SlipFont.label(SlipMetrics.small))
                    .foregroundStyle(SlipPalette.textLabel)
            }
        }
    }
}

/// Expanded island, beside the camera on the left: what compact leading shows, larger.
struct CaptureIslandExpandedLeading: View {
    let state: CaptureActivityAttributes.ContentState

    var body: some View {
        Group {
            switch state.phase {
            case .recording: SlipRec(island: true)
            case .filed:
                HStack(spacing: 6) {
                    SlipStamp(size: SlipMetrics.stampSmall)
                    Text("filed").font(SlipFont.label(SlipMetrics.islandWord)).foregroundStyle(SlipPalette.statusSuccess)
                }
            case .saved, .kept, .processing:
                Text("kept").font(SlipFont.label(SlipMetrics.islandWord)).foregroundStyle(SlipPalette.textLabel)
            case .failed:
                Image(systemName: "mic.slash").font(.system(size: SlipMetrics.islandWord, weight: .semibold)).foregroundStyle(SlipPalette.textLabel)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

/// Expanded island, beside the camera on the right: the time, large.
struct CaptureIslandExpandedTrailing: View {
    let state: CaptureActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.phase == .recording {
                Text(timerInterval: state.startedAt ... state.startedAt.addingTimeInterval(CaptureCopy.recordingCap), countsDown: false)
                    .multilineTextAlignment(.trailing)
            } else if state.phase != .failed {
                Text(CaptureCopy.clock(state.length ?? 0))
            }
        }
        .font(SlipFont.mono(SlipMetrics.islandClock, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(SlipPalette.textPrimary)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

/// Expanded island, below the camera: the tear across, then the slip and its control.
struct CaptureIslandExpandedBottom: View {
    let state: CaptureActivityAttributes.ContentState
    var stale = false

    var body: some View {
        let lines = CaptureCopy.lines(for: state, stale: stale)
        VStack(spacing: SlipSpace.space2) {
            SlipRule(axis: .horizontal)
            HStack(spacing: SlipSpace.space2) {
                SlipLines(title: lines.title, detail: lines.detail)
                if state.phase == .recording, !stale {
                    Button(intent: StopCaptureIntent()) {
                        SlipControl(glyph: .stop)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop recording")
                }
            }
        }
        .animation(SlipMotion.standard(SlipMotion.durationSlow), value: state)
    }
}

/// Compact: one idea, one colour, one face, snug to the camera (red while recording, green filed).
struct CaptureIslandLeading: View {
    let state: CaptureActivityAttributes.ContentState

    var body: some View {
        Group {
            switch state.phase {
            case .recording:
                HStack(spacing: 4) {
                    SlipDot(size: SlipMetrics.recDot)
                    Text("rec").font(SlipFont.label(SlipMetrics.compactWord)).foregroundStyle(SlipPalette.statusDanger)
                }
            case .processing:
                Image(systemName: "ellipsis").font(.system(size: SlipMetrics.compactWord, weight: .bold)).foregroundStyle(SlipPalette.textPrimary)
            case .filed, .saved, .kept:
                SlipStamp(size: SlipMetrics.stampSmall)
            case .failed:
                Image(systemName: "mic.slash").font(.system(size: SlipMetrics.compactWord, weight: .semibold)).foregroundStyle(SlipPalette.textLabel)
            }
        }
        .frame(maxWidth: SlipMetrics.compactMaxWidth, alignment: .leading)
    }
}

struct CaptureIslandTrailing: View {
    let state: CaptureActivityAttributes.ContentState

    private var ink: Color {
        switch state.phase {
        case .recording: SlipPalette.statusDanger
        case .filed, .saved, .kept: SlipPalette.statusSuccess
        case .failed: SlipPalette.textLabel
        case .processing: SlipPalette.textPrimary
        }
    }

    var body: some View {
        Group {
            if state.phase == .recording {
                Text(timerInterval: state.startedAt ... state.startedAt.addingTimeInterval(CaptureCopy.recordingCap), countsDown: false)
                    .font(SlipFont.mono(SlipMetrics.compactClock, weight: .semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            } else if let word = CaptureCopy.islandWord(for: state) {
                SlipSwap(key: word) {
                    Text(word).font(SlipFont.label(SlipMetrics.compactWord)).lineLimit(1)
                }
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: SlipMetrics.compactMaxWidth, alignment: .trailing)
    }
}

/// Minimal: the live time while recording, never a logo (HIG; the Timer app's pattern).
struct CaptureIslandMinimal: View {
    let state: CaptureActivityAttributes.ContentState

    var body: some View {
        Group {
            switch state.phase {
            case .recording:
                Text(timerInterval: state.startedAt ... state.startedAt.addingTimeInterval(CaptureCopy.recordingCap), countsDown: false)
                    .font(SlipFont.mono(SlipMetrics.minimalClock, weight: .semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .foregroundStyle(SlipPalette.statusDanger)
            case .filed, .saved, .kept: SlipStamp(size: SlipMetrics.stampSmall - 2)
            default: CaptureIslandLeading(state: state)
            }
        }
        .frame(maxWidth: SlipMetrics.minimalMaxWidth)
    }
}

/// The iOS 27 limited-width island: a 28 pt circle, leading only (the dot or the stamp).
struct CaptureIslandLimited: View {
    let state: CaptureActivityAttributes.ContentState

    var body: some View {
        switch state.phase {
        case .recording: SlipDot(size: SlipMetrics.recDotIsland)
        case .filed, .saved, .kept: SlipStamp(size: SlipMetrics.stampSmall - 4)
        default: CaptureIslandLeading(state: state)
        }
    }
}

/// Watch Smart Stack and CarPlay (.small): the dot and the time, one serif line, no buttons.
struct CaptureSmall: View {
    let state: CaptureActivityAttributes.ContentState
    var stale = false

    var body: some View {
        VStack(alignment: .leading, spacing: SlipSpace.space1) {
            HStack(spacing: 6) {
                if state.phase == .recording, !stale {
                    SlipDot(size: SlipMetrics.recDot)
                    Text(timerInterval: state.startedAt ... state.startedAt.addingTimeInterval(CaptureCopy.recordingCap), countsDown: false)
                        .font(SlipFont.mono(SlipMetrics.stubClock, weight: .semibold))
                        .monospacedDigit()
                } else {
                    CaptureIslandLeading(state: state)
                }
            }
            .foregroundStyle(SlipPalette.textPrimary)
            Text(CaptureCopy.lines(for: state, stale: stale).title)
                .font(SlipFont.ink(SlipMetrics.inkSmall))
                .tracking(SlipFont.tracking(SlipMetrics.inkSmall))
                .foregroundStyle(SlipPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SlipMetrics.margin)
    }
}

// MARK: - Session

/// The session ticket on the lock screen and in StandBy.
struct SessionSlip: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState
    var stale = false
    var surface: SlipSurface = .lockScreen

    private var lines: SessionCopy.Lines {
        SessionCopy.lines(attributes, state, stale: stale)
    }

    private var titleSize: CGFloat {
        state.phase == .playing ? SlipMetrics.inkPlaying : SlipMetrics.inkSession
    }

    var body: some View {
        HStack(spacing: 0) {
            SessionStub(lines: lines, playing: state.phase == .playing)
                .padding(.leading, SlipMetrics.margin)
                .frame(width: SlipMetrics.stub, alignment: .leading)
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true)
            SlipRule(inset: surface == .standBy ? SlipMetrics.margin : 0)
            HStack(spacing: SlipSpace.space2) {
                VStack(alignment: .leading, spacing: SlipSpace.space2) {
                    SlipLines(title: lines.title, detail: nil, kicker: lines.kicker, size: titleSize, spacing: SlipSpace.space1)
                    SessionProgress(state: state)
                }
                .padding(.vertical, SlipMetrics.margin)
                SessionControl(attributes: attributes, state: state, stale: stale)
            }
            .padding(.leading, SlipSpace.space4)
            .padding(.trailing, SlipMetrics.controlInset)
        }
        .frame(minHeight: SlipMetrics.lockMinHeight)
        .fixedSize(horizontal: false, vertical: true)
        .animation(SlipMotion.standard(SlipMotion.durationSlow), value: state)
        .accessibilityElement(children: .contain)
    }
}

private struct SessionStub: View {
    let lines: SessionCopy.Lines
    let playing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SlipSwap(key: lines.stubNumber) {
                Text(lines.stubNumber)
                    .font(SlipFont.mono(playing ? SlipMetrics.stubPart : SlipMetrics.stubNumber))
                    .foregroundStyle(SlipPalette.textPrimary)
            }
            SlipSwap(key: lines.stubWord) {
                Text(lines.stubWord)
                    .font(SlipFont.label(SlipMetrics.small))
                    .foregroundStyle(SlipPalette.textLabel)
            }
        }
    }
}

private struct SessionProgress: View {
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        if state.phase == .playing, let start = state.partStartedAt, let end = state.partEndsAt, end > start {
            ProgressView(timerInterval: start ... end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(SlipPalette.playerProgress)
                .frame(maxWidth: SlipMetrics.progressWidth)
                .accessibilityLabel("Progress")
        }
    }
}

/// One real control: play (ready) and pause (playing) are AudioPlaybackIntents; listened shows the stamp.
private struct SessionControl: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState
    var stale = false

    var body: some View {
        switch state.phase {
        case .ready where !stale, .playing:
            Button(intent: SessionPlayPauseIntent(episodeID: attributes.episodeID)) {
                SlipControl(glyph: state.phase == .playing ? .pause : .play)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.phase == .playing ? "Pause" : "Play")
        case .listened:
            SlipStamp(size: SlipMetrics.control)
        default:
            EmptyView()
        }
    }
}

/// Expanded island beside the camera: the minutes (or the part) on the left…
struct SessionIslandExpandedLeading: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        let lines = SessionCopy.lines(attributes, state)
        HStack(alignment: .firstTextBaseline, spacing: SlipSpace.space1) {
            Text(lines.stubNumber).font(SlipFont.mono(SlipMetrics.islandClock, weight: .semibold)).foregroundStyle(SlipPalette.textPrimary)
            Text(lines.stubWord).font(SlipFont.label(SlipMetrics.small)).foregroundStyle(SlipPalette.textLabel)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

/// …and the one control on the right.
struct SessionIslandExpandedTrailing: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState
    var stale = false

    var body: some View {
        SessionControl(attributes: attributes, state: state, stale: stale)
            .frame(maxHeight: .infinity, alignment: .center)
    }
}

/// Below the camera: the tear, then the kicker and the title (and the progress while playing).
struct SessionIslandExpandedBottom: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState
    var stale = false

    var body: some View {
        let lines = SessionCopy.lines(attributes, state, stale: stale)
        VStack(alignment: .leading, spacing: SlipSpace.space2) {
            SlipRule(axis: .horizontal)
            SlipLines(
                title: lines.title, detail: nil, kicker: lines.kicker,
                size: state.phase == .playing ? SlipMetrics.inkPlaying : SlipMetrics.inkSession, spacing: SlipSpace.space1
            )
            SessionProgress(state: state)
        }
        .animation(SlipMotion.standard(SlipMotion.durationSlow), value: state)
    }
}

/// Compact: the ticket and "12m" (or "2/4" and the wave), both in the accent, one face.
struct SessionIslandLeading: View {
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.phase == .playing {
                Text("\(min(max(1, state.part), max(1, state.parts)))/\(max(1, state.parts))")
                    .font(SlipFont.mono(SlipMetrics.compactClock, weight: .semibold))
            } else {
                Image(systemName: "ticket.fill").font(.system(size: SlipMetrics.compactClock, weight: .semibold))
            }
        }
        .foregroundStyle(SlipPalette.accentDefault)
        .frame(maxWidth: SlipMetrics.compactMaxWidth, alignment: .leading)
    }
}

struct SessionIslandTrailing: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.phase == .playing {
                Image(systemName: "waveform").font(.system(size: SlipMetrics.compactClock, weight: .semibold))
            } else {
                Text(SessionCopy.compact(attributes)).font(SlipFont.mono(SlipMetrics.compactClock, weight: .semibold))
            }
        }
        .foregroundStyle(SlipPalette.accentDefault)
        .frame(maxWidth: SlipMetrics.compactMaxWidth, alignment: .trailing)
    }
}

/// Minimal: the minutes, or the part while playing.
struct SessionIslandMinimal: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        Text(state.phase == .playing ? "\(state.part)/\(max(1, state.parts))" : SessionCopy.compact(attributes))
            .font(SlipFont.mono(SlipMetrics.minimalClock, weight: .semibold))
            .foregroundStyle(SlipPalette.accentDefault)
            .frame(maxWidth: SlipMetrics.minimalMaxWidth)
    }
}

/// Limited width (iOS 27): the ticket in a 28 pt circle, leading only.
struct SessionIslandLimited: View {
    var body: some View {
        Image(systemName: "ticket.fill")
            .font(.system(size: SlipMetrics.small, weight: .semibold))
            .foregroundStyle(SlipPalette.accentDefault)
    }
}

/// Watch and CarPlay (.small): the ticket and the minutes, one serif line, no buttons.
struct SessionSmall: View {
    let attributes: SessionActivityAttributes
    let state: SessionActivityAttributes.ContentState
    var stale = false

    var body: some View {
        let lines = SessionCopy.lines(attributes, state, stale: stale)
        VStack(alignment: .leading, spacing: SlipSpace.space1) {
            HStack(spacing: 6) {
                Image(systemName: state.phase == .playing ? "waveform" : "ticket.fill")
                    .font(.system(size: SlipMetrics.compactClock, weight: .semibold))
                    .foregroundStyle(SlipPalette.accentDefault)
                Text(lines.stubNumber + " " + lines.stubWord)
                    .font(SlipFont.mono(SlipMetrics.islandWord, weight: .semibold))
                    .foregroundStyle(SlipPalette.textPrimary)
            }
            Text(lines.title)
                .font(SlipFont.ink(SlipMetrics.inkSmall))
                .tracking(SlipFont.tracking(SlipMetrics.inkSmall))
                .foregroundStyle(SlipPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SlipMetrics.margin)
    }
}
