//
//  PlayerSheet.swift
//  PS.sheet.a: the player sheet as Paper ON-11 draws it (26NO-0; the same sheet as PC-2 1FV9-0), built
//  from the player parts that exist: the header, the transcript (flexes and scrolls), "correct this
//  part", RScrubber and RTransport, with Paper's gaps (16, 20, 24). The scrubber names the chapter by
//  its title alone, as ON-11 does, over the grey downloaded stretch (founder Q4 = B). Founder answers,
//  26 Oct: "correct this part" is drawn as Paper draws it and does nothing yet (Q1 = C); "…" opens the
//  build note's menu, whose rows only close it for now (Q2 = B); share opens the system share sheet
//  (Q3 = B). The space under the transport is the caller's: it depends on the safe area
//  (`PlayerSheetScreen`) or on the host.
//  `PlayerSheetScreen` stands the sheet on the underlay for a screen that opens as a sheet (the tease);
//  inside the app the RSheetHost presents the same `PlayerSheet` (PS.sheet.c).
//
import SwiftUI

/// The "…" menu opens through the nearest `rMenuHost()` above the sheet, installed at screen level
/// (`PlayerSheetScreen` here; the page under RSheetHost in PS.sheet.c), never on the padded content.
struct PlayerSheet: View {
    let model: PlayerSheetModel
    /// How the scrubber names the chapter: ON-11's title alone by default; PC-2's episode mode passes
    /// `.counted` ("2 of 4 · the river", PCD-12) until RScrubber has Paper's "chapter 2 · the river".
    var partLabel: RScrubber.PartLabel = .title
    /// A tap on a transcript line (PC-2, SCREEN-MAP row 76: why this is here); nil keeps the lines
    /// plain text, as ON-11 draws them.
    var onTapLine: ((Int) -> Void)?

    var body: some View {
        PlayerSheetChrome(
            title: model.title, shareText: model.shareText, onCollapse: model.collapse,
            playback: model.playback, partLabel: partLabel, more: moreRows
        ) {
            PlayerSheetWords(model: model, onTapLine: onTapLine)
        }
        .accessibilityAction(.escape) { model.collapse() }
        .sensoryFeedback(RHaptic.confirm, trigger: model.givenVerdict)
    }

    private var moreRows: [RMenuRow] {
        Self.moreRows(for: model)
    }

    /// The "…" rows (founder Q2 = B): drawn as the build note describes them; choosing one only closes
    /// the menu until chapters and downloads exist, and VoiceOver says so.
    static func moreRows(for model: PlayerSheetModel) -> [RMenuRow] {
        model.menuItems.map { entry in
            switch entry {
            case let .feedback(item):
                RMenuRow(
                    id: item.rawValue,
                    title: item.title,
                    symbol: item.symbol,
                    selected: model.givenVerdict == item.verdict,
                    accessibilityNote: model.givenVerdict == item.verdict ? "chosen" : nil
                ) { model.give(item.verdict) }
            case let .more(item):
                moreRow(item)
            }
        }
    }

    /// A row drawn ahead of its destination: the same before and after the episode has answered.
    static func moreRow(_ item: PlayerSheetModel.MoreItem) -> RMenuRow {
        RMenuRow(
            id: item.rawValue,
            title: item.title,
            symbol: item.symbol,
            opensMore: item.opensMore,
            accessibilityNote: PlayerSheetModel.notAvailableYet
        ) {}
    }
}

/// Where the words go on the sheet: the chapter being read (when it has a name) over the transcript, exactly as
/// PS.sheet.a laid them out. The lyrics redesign (changes 12–13) replaces this view and nothing around it.
struct PlayerSheetWords: View {
    let model: PlayerSheetModel
    var onTapLine: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            if let reading = model.readingTitle {
                Text(reading)
                    .rText(.playerHeaderTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .lineLimit(1) // as the header above it: a long chapter name never eats the transcript's room
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("player.readingTitle")
            }
            TranscriptColumn(transcript: model.transcript, current: model.currentLine, onTapLine: onTapLine)
                .frame(maxHeight: .infinity)
        }
    }
}

/// Everything on the sheet that is not the words: the header, the correction pill, the scrubber and the
/// transport, in `PlayerSheetLayout`'s places, around whatever stands where the words go. `PlayerSheet` puts
/// the transcript there; the episode sheet puts loading lines there while the episode is on its way
/// (P.load-box), so the sheet is one object from the moment it rises and only the words arrive.
struct PlayerSheetChrome<Words: View>: View {
    let title: String
    let shareText: String
    let onCollapse: () -> Void
    let playback: any Flows.Playback
    var partLabel: RScrubber.PartLabel = .title
    var more: [RMenuRow]?
    @ViewBuilder let words: () -> Words

    var body: some View {
        PlayerSheetLayout {
            PlayerSheetHeader(title: title, shareText: shareText, onCollapse: onCollapse)
            words()
            CorrectThisPart()
                .frame(maxWidth: .infinity, alignment: .leading)
            RScrubber(playback: playback, partLabel: partLabel)
            RTransport(playback: playback, more: more)
        }
    }
}

extension View {
    /// F57: the player as a full page (the `.page` detent: the episode route). The host starts the page's surface
    /// at the top safe area (below the status bar and the Dynamic Island); the content sits a little below that
    /// edge, not on it.
    func playerPageTop() -> some View {
        padding(.top, RDimension.space4)
    }
}

/// The transcript takes all remaining room; its bottom meets the correction pill. The other
/// sections keep their intrinsic heights, including when the transport has a status message.
struct PlayerSheetLayout: SwiftUI.Layout {
    private static let gaps = [RDimension.space0, RDimension.space0, RDimension.space2, RDimension.space3]

    static func frames(in size: CGSize, heights: [CGFloat]) -> [CGRect] {
        let fixedHeight = heights.enumerated().filter { $0.offset != 1 }.reduce(RDimension.space0) { $0 + $1.element }
        let transcriptHeight = max(RDimension.space0, size.height - fixedHeight - RDimension.space1 - gaps.reduce(RDimension.space0, +))
        var y = RDimension.space1
        return heights.indices.map { index in
            let height = index == 1 ? transcriptHeight : heights[index]
            let frame = CGRect(x: RDimension.space0, y: y, width: size.width, height: height)
            y += height
            if index < gaps.count {
                y += gaps[index]
            }
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let heights = sectionHeights(proposal: proposal, subviews: subviews)
        return CGSize(
            width: proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? RDimension.space0,
            height: proposal.height ?? heights.reduce(RDimension.space1, +) + Self.gaps.reduce(RDimension.space0, +)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let frames = Self.frames(in: bounds.size, heights: sectionHeights(proposal: ProposedViewSize(bounds.size), subviews: subviews))
        for (index, subview) in subviews.enumerated() {
            let frame = frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func sectionHeights(proposal: ProposedViewSize, subviews: Subviews) -> [CGFloat] {
        subviews.enumerated().map { index, subview in
            index == 1 ? RDimension.space0 : subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)).height
        }
    }
}

/// "correct this part" (26OU-0 / 26OV-0) exactly as Paper draws it: a 36 wash pill, 16 inline, the
/// correct glyph (a speech bubble with a line, SF) and the words in Geist md medium. Founder Q1 = C: it
/// is cosmetic until the correction flow is drawn (G6), so it is a plain view, not a button: no press,
/// no dimming, no navigation, and VoiceOver hears that it isn't available yet.
struct CorrectThisPart: View {
    static let words = "correct this part"

    var body: some View {
        HStack(spacing: RDimension.space2) {
            RSymbol(name: "text.bubble", size: .small)
            Text(Self.words)
                .rText(.playerHeaderTitle)
                .foregroundStyle(RColor.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, RDimension.space4)
        .frame(height: RDimension.sizeControlMedium)
        .background(RColor.surfaceWash, in: RShape.pill)
        // AX sizes: the pill keeps its size like the transport (its words never truncate)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.words)
        .accessibilityValue(PlayerSheetModel.notAvailableYet)
        .accessibilityIdentifier("player.correct")
    }
}

/// A sheet that is open from the start, standing on the underlay (26NO-0). The underlay and the sheet's
/// surface are backgrounds and may run under the status bar and the home indicator; everything on the
/// sheet stays inside the safe area (plan-screens §10). The surface starts where Paper draws it (48 from
/// the top) when the status bar is taller, right under a shorter one (SE); the transport keeps Paper's
/// 40 from the screen's bottom edge where the home indicator leaves room for it.
struct PlayerSheetScreen<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            RSheetPanel(surfaceRise: max(insets.top - RDimension.space12, RDimension.space0)) {
                content()
                    .padding(.bottom, max(RDimension.space10 - insets.bottom, RDimension.space0))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { RColor.backgroundUnderlay.ignoresSafeArea() }
        // the "…" menu's host sits at the screen, outside every padding, so its veil covers the
        // whole screen and a tap anywhere outside the menu closes it (QA 198 M1)
        .rMenuHost()
    }
}

#if DEBUG
#Preview("tease · as drawn") {
    PlayerSheetScreen {
        PlayerSheet(model: PlayerSheetModel(
            playback: SamplePlayback(scenario: .teaseStill, clock: ContinuousClock()),
            transcript: SampleTranscript.tease,
            onCollapse: {}
        ))
    }
}

#Preview("tease · paused") {
    PlayerSheetScreen {
        PlayerSheet(model: PlayerSheetModel(
            playback: SamplePlayback(scenario: .teasePaused, clock: ContinuousClock()),
            transcript: SampleTranscript.tease,
            onCollapse: {}
        ))
    }
}

#Preview("tease · ended") {
    PlayerSheetScreen {
        PlayerSheet(model: PlayerSheetModel(
            playback: SamplePlayback(scenario: .teaseEnded, clock: ContinuousClock()),
            transcript: SampleTranscript.tease,
            onCollapse: {}
        ))
    }
}
#endif
